-- GHDL testbench for the copper's STORE and LDA (R14)+ (copper_spec.md v0.12, section 3.3)
--   ghdl -a --std=08 -frelaxed sample/copper_*.vhdl sample/copper.vhdl tb_copper_store.vhd
--   ghdl --elab-run --std=08 -frelaxed tb_copper_store
-- A behavioural sample RAM and register bus; reads of $0D return the next byte of a
-- pattern, as SERIN does with the FIFO.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_copper_store is
end entity;

architecture sim of tb_copper_store is
  constant TCLK : time := 17.438 ns;
  signal clk : std_logic := '0';
  signal reset_n : std_logic := '0';
  signal tick_15k : std_logic := '0';
  signal cpu_we : std_logic := '0';
  signal cpu_addr : std_logic_vector(4 downto 0) := (others => '0');
  signal cpu_di : std_logic_vector(7 downto 0) := (others => '0');
  signal cpu_do : std_logic_vector(7 downto 0);
  signal ram_req, ram_we, ram_ack : std_logic := '0';
  signal ram_addr : std_logic_vector(15 downto 0);
  signal ram_wdata, ram_rdata : std_logic_vector(7 downto 0) := (others => '0');
  signal bus_req, bus_we, bus_ack : std_logic := '0';
  signal bus_addr, bus_wdata, bus_rdata : std_logic_vector(7 downto 0) := (others => '0');
  signal done : boolean := false;

  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  shared variable mem : mem_t := (others => (others => '0'));
  signal serin_n : natural := 0;              -- bytes taken from "SERIN"
  signal serin_base : natural := 0;
  signal last_wa, last_wd : std_logic_vector(7 downto 0) := (others => '0');   -- the last register write

  function pat(i : natural) return std_logic_vector is
  begin
    return std_logic_vector(to_unsigned((i * 37 + 11) mod 256, 8));
  end function;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  process (clk)
    variable n : natural := 0;
  begin
    if rising_edge(clk) then
      if n = 3821 then n := 0; tick_15k <= '1'; else n := n + 1; tick_15k <= '0'; end if;
    end if;
  end process;

  dut : entity work.copper
    generic map (ENABLE => true)
    port map (clk => clk, reset_n => reset_n, tick_15k => tick_15k,
              cpu_we => cpu_we, cpu_addr => cpu_addr, cpu_di => cpu_di, cpu_do => cpu_do,
              sig_any => open, sig_clear => '0',
              ram_req => ram_req, ram_we => ram_we, ram_addr => ram_addr, ram_wdata => ram_wdata,
              ram_ack => ram_ack, ram_rdata => ram_rdata,
              area_en => (others => '1'),
              bus_req => bus_req, bus_we => bus_we, bus_addr => bus_addr, bus_wdata => bus_wdata,
              bus_ack => bus_ack, bus_rdata => bus_rdata);

  -- sample RAM: ack a clock after the request, read data with the ack
  ram : process (clk)
  begin
    if rising_edge(clk) then
      ram_ack <= '0';
      if ram_req = '1' and ram_ack = '0' then
        ram_ack <= '1';
        if ram_we = '1' then
          mem(to_integer(unsigned(ram_addr))) := ram_wdata;
        else
          ram_rdata <= mem(to_integer(unsigned(ram_addr)));
        end if;
      end if;
    end if;
  end process;

  -- register bus: $0D pops the next pattern byte, $0B (LEVEL) reads $FF
  regbus : process (clk)
  begin
    if rising_edge(clk) then
      bus_ack <= '0';
      if bus_req = '1' and bus_ack = '0' then
        bus_ack <= '1';
        if bus_we = '1' then
          last_wa <= bus_addr; last_wd <= bus_wdata;
        else
          if bus_addr = x"0D" then
            bus_rdata <= pat(serin_base + serin_n);
            serin_n <= serin_n + 1;
          elsif bus_addr = x"0B" then
            bus_rdata <= x"FF";
          else
            bus_rdata <= x"00";
          end if;
        end if;
      end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable a : natural;
    variable acc : unsigned(8 downto 0);
    variable b : std_logic_vector(7 downto 0);

    procedure tick(n : natural := 1) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure host(r : natural; d : natural) is    -- copper register $D280 + r
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5));
      cpu_di <= std_logic_vector(to_unsigned(d, 8));
      cpu_we <= '1'; tick; cpu_we <= '0'; tick(31);
    end procedure;

    procedure poke(ad : natural; bytes : std_logic_vector) is   -- bytes, MSB first
      constant n : natural := bytes'length / 8;
      variable bb : std_logic_vector(bytes'length - 1 downto 0);
    begin
      bb := bytes;
      for i in 0 to n - 1 loop
        mem(ad + i) := bb(bb'left - 8 * i downto bb'left - 8 * i - 7);
      end loop;
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then report "FAIL: " & msg severity error; errors := errors + 1; end if;
    end procedure;

    procedure start(t : natural; ad : natural) is
    begin
      host(22, ad mod 256);    -- CADDRL
      host(23, ad / 256);      -- CADDRH
      host(29, 0);             -- CBASE
      host(24, t);             -- CSTART
    end procedure;

    procedure wait_stopped(t : natural) is
    begin
      for i in 1 to 2000 loop
        cpu_addr <= std_logic_vector(to_unsigned(24, 5)); tick(64);   -- CSTART read: running mask
        exit when cpu_do(t) = '0';
      end loop;
    end procedure;
  begin
    -- program 1 at $1000: 40 x STORE $0D into $20F0.. (R14/R15 carry at $2100), then a
    -- second pass with LDA (R14)+ for SIO's checksum, into R1
    poke(16#1000#, x"C0F0" & x"C90E" &    -- LDA #$F0, STA R14
                    x"C020" & x"C90F" &    -- LDA #$20, STA R15
                    x"C028" & x"C900" &    -- LDA #40, STA R0
                    x"CA0D" &              -- $100C: STORE $0D
                    x"F80C1000" &          -- DJNZ $100C, R0
                    x"C0F0" & x"C90E" &    -- $1012: LDA #$F0, STA R14
                    x"C020" & x"C90F" &    -- LDA #$20, STA R15
                    x"C028" & x"C900" &    -- LDA #40, STA R0
                    x"C000" & x"C901" &    -- LDA #0, STA R1
                    x"D5" &                -- $1022: LDA (R14)+
                    x"C301" &              -- ADD R1
                    x"F52A10" &            -- JNC $102A
                    x"C201" &              -- ADD #1
                    x"C901" &              -- $102A: STA R1
                    x"F8221000" &          -- DJNZ $1022, R0
                    x"D3");                -- STOP
    -- program 5 at $1400: LDA (R14)+ keeps C, both ways, over a page boundary; then out by MOVA
    poke(16#1400#, x"C0FF" & x"C90E" & x"C030" & x"C90F" &   -- R15:R14 = $30FF
                    x"C000" & x"C401" &    -- LDA #0, SUB #1 (C = 1)
                    x"D5" & x"C902" &      -- LDA (R14)+, STA R2
                    x"F51F14" &            -- JNC $141F
                    x"C200" &              -- $1412: ADD #0 (C = 0)
                    x"D5" & x"C903" &      -- LDA (R14)+, STA R3
                    x"F41F14" &            -- JC $141F
                    x"D5" & x"C820" &      -- $141A: LDA (R14)+, MOVA $20
                    x"D3" & x"0000" &      -- $141D: STOP
                    x"D2");                -- RET: an error
    -- program 6 at $1500: LDA (R14)+ at $0200, the first free byte, into R2; then at $01FF: error
    poke(16#1500#, x"C000" & x"C90E" & x"C002" & x"C90F" & x"D5" & x"C902" &
                    x"C0FF" & x"C90E" & x"C001" & x"C90F" & x"C007" & x"D5" & x"C903" & x"D3");
    -- program 7 at $1600: LDA (R14)+ at $FFFF, and after the wrap: error
    poke(16#1600#, x"C0FF" & x"C90E" & x"C90F" & x"D5" & x"C902" & x"D5" & x"C903" & x"D3");
    -- program 2 at $1100: STORE with the pointer in the context area: error
    poke(16#1100#, x"C000" & x"C90E" & x"C001" & x"C90F" & x"CA0D" & x"D3");
    -- program 4 at $1300: one STORE at $FE00, one at $FFFF, and one after the wrap: error
    poke(16#1300#, x"C000" & x"C90E" & x"C0FE" & x"C90F" & x"CA0D" &
                    x"C0FF" & x"C90E" & x"C0FF" & x"C90F" & x"CA0D" & x"CA0D" & x"D3");
    -- program 3 at $1200: STORE from a protected address ($0C): stores 0, no bus read
    poke(16#1200#, x"C000" & x"C90E" & x"C030" & x"C90F" & x"CA0C" & x"D3");
    mem(16#3000#) := x"AA";

    tick(10);
    reset_n <= '1';
    tick(10);
    host(21, 1);             -- CCTRL: run

    report "1. STORE x40 across a page, and the checksum";
    start(0, 16#1000#);
    wait_stopped(0);
    check(serin_n = 40, "1: 40 reads of $0D, got " & integer'image(serin_n));
    acc := (others => '0');
    for i in 0 to 39 loop
      a := 16#20F0# + i;
      check(mem(a) = pat(i), "1: byte " & integer'image(i));
      acc := ('0' & acc(7 downto 0)) + ('0' & unsigned(pat(i)));
      if acc(8) = '1' then acc := ('0' & acc(7 downto 0)) + 1; end if;
    end loop;
    check(mem(16#2118#) = x"00", "1: nothing past the end");
    check(mem(16#001E#) = x"18" and mem(16#001F#) = x"21", "1: R15:R14 = $2118");
    check(mem(16#0011#) = std_logic_vector(acc(7 downto 0)), "1: checksum in R1");
    cpu_addr <= std_logic_vector(to_unsigned(25, 5)); tick(2);
    check(cpu_do(0) = '0', "1: no error");

    report "2. pointer in the context area";
    b := mem(16#0100#);
    serin_base <= 1000;
    start(1, 16#1100#);
    wait_stopped(1);
    cpu_addr <= std_logic_vector(to_unsigned(25, 5)); tick(2);
    check(cpu_do(1) = '1', "2: thread 1 error flag");
    check(mem(16#0100#) = b, "2: context not written");

    report "2b. pointer wraps past $FFFF into the context area";
    host(21, 3);             -- CCTRL: run, STOPALL (clears errors)
    b := mem(16#0000#);
    a := serin_base + serin_n;
    start(3, 16#1300#);
    wait_stopped(3);
    cpu_addr <= std_logic_vector(to_unsigned(25, 5)); tick(2);
    check(cpu_do(3) = '1', "2b: thread 3 error flag");
    check(mem(16#FE00#) = pat(a) and mem(16#FFFF#) = pat(a + 1), "2b: the top of the RAM is free");
    check(mem(16#0000#) = b, "2b: context not written");

    report "3. protected register: stores 0";
    host(21, 3);             -- CCTRL: run, STOPALL (clears errors)
    a := serin_n;
    start(2, 16#1200#);
    wait_stopped(2);
    check(mem(16#3000#) = x"00", "3: 0 stored");
    check(serin_n = a, "3: no bus read");
    check(mem(16#009E#) = x"01" and mem(16#009F#) = x"30", "3: pointer + 1");

    report "4. LDA (R14)+: C stays, page carry, MOVA of the byte";
    host(21, 3);
    mem(16#30FF#) := x"5A"; mem(16#3100#) := x"C3"; mem(16#3101#) := x"96";
    start(4, 16#1400#);
    wait_stopped(4);
    cpu_addr <= std_logic_vector(to_unsigned(25, 5)); tick(2);
    check(cpu_do = x"00", "4: C kept, no error");
    check(mem(16#0112#) = x"5A" and mem(16#0113#) = x"C3", "4: the bytes in R2 and R3");
    check(last_wa = x"20" and last_wd = x"96", "4: MOVA wrote the third byte");
    check(mem(16#011E#) = x"02" and mem(16#011F#) = x"31", "4: R15:R14 = $3102");
    check(mem(16#30FF#) = x"5A" and mem(16#3100#) = x"C3" and mem(16#3101#) = x"96", "4: the RAM is not written");

    report "5. LDA (R14)+ in the context area";
    mem(16#0200#) := x"77";
    start(5, 16#1500#);
    wait_stopped(5);
    cpu_addr <= std_logic_vector(to_unsigned(25, 5)); tick(2);
    check(cpu_do = x"20", "5: thread 5 error flag");
    check(mem(16#0152#) = x"77", "5: $0200 can be read");
    check(mem(16#0146#) = x"07", "5: ACC as it was");
    check(mem(16#015E#) = x"FF" and mem(16#015F#) = x"01", "5: the pointer as it was");

    report "5b. LDA (R14)+ past $FFFF";
    host(21, 3);
    mem(16#FFFF#) := x"66";
    start(6, 16#1600#);
    wait_stopped(6);
    cpu_addr <= std_logic_vector(to_unsigned(25, 5)); tick(2);
    check(cpu_do = x"40", "5b: thread 6 error flag");
    check(mem(16#0192#) = x"66", "5b: $FFFF can be read");
    check(mem(16#019E#) = x"00" and mem(16#019F#) = x"00", "5b: the pointer wrapped");

    report "6. speed, clocks an instruction";
    for k in 0 to 2 loop                       -- 64 of one instruction, after setting the pointer; then a loop
      poke(16#1800#, x"C000" & x"C90E" & x"C040" & x"C90F" & x"BF0019" & x"D8" & x"D3");
      if k = 2 then                            -- the checksum loop of program 1, over 128 bytes
        poke(16#1808#, x"C080" & x"C900" & x"C000" & x"C901" &
                        x"D5" & x"C301" & x"F51818" & x"C201" & x"C901" & x"F8101800" & x"D8" & x"D3");
        for i in 0 to 127 loop mem(16#4000# + i) := pat(i); end loop;
      end if;
      for i in 0 to 63 loop
        if k = 0 then mem(16#1900# + i) := x"D5";
        else mem(16#1900# + 2 * i) := x"CA"; mem(16#1901# + 2 * i) := x"0D"; end if;
      end loop;
      host(21, 3);
      cpu_addr <= std_logic_vector(to_unsigned(26, 5));      -- CSIG
      start(7, 16#1800#);
      cpu_addr <= std_logic_vector(to_unsigned(26, 5));
      a := 0;
      while cpu_do(0) = '0' and a < 20000 loop tick; a := a + 1; end loop;
      check(a < 20000, "6: finished");
      if k = 0 then report "note: 64 LDA (R14)+: " & integer'image(a) & " clocks";
      elsif k = 2 then report "note: SIO checksum of 128 bytes: " & integer'image(a) & " clocks";
      else report "note: 64 STORE: " & integer'image(a) & " clocks"; end if;
    end loop;

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
