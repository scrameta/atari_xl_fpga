-- GHDL testbench for the copper's STORE / STOREA (copper_spec.md v0.8, section 3.3)
--   ghdl -a --std=08 -frelaxed sample/copper.vhdl tb_copper_store.vhd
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
        if bus_we = '0' then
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
    variable c : std_logic;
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
    -- program 1 at $1000: 40 x STOREA $0D into $20F0.. (R14/R15 carry at $2100),
    -- the checksum into R1
    poke(16#1000#, x"F2F0" & x"F10E" &    -- LDA #$F0, STA R14
                    x"F220" & x"F10F" &    -- LDA #$20, STA R15
                    x"F228" & x"F100" &    -- LDA #40, STA R0
                    x"F200" & x"F400" &    -- LDA #0, ADD #0 (C = 0)
                    x"CD0D" &              -- $1010: STOREA $0D
                    x"FD101000" &          -- DJNZ $1010, R0
                    x"F101" &              -- STA R1
                    x"FF");                -- STOP
    -- program 2 at $1100: STORE with the pointer in the context area: error
    poke(16#1100#, x"F200" & x"F10E" & x"F201" & x"F10F" & x"CC0D" & x"FF");
    -- program 4 at $1300: one STORE at $FE00, one at $FFFF, and one after the wrap: error
    poke(16#1300#, x"F200" & x"F10E" & x"F2FE" & x"F10F" & x"CC0D" &
                    x"F2FF" & x"F10E" & x"F2FF" & x"F10F" & x"CC0D" & x"CC0D" & x"FF");
    -- program 3 at $1200: STORE from a protected address ($0C): stores 0, no bus read
    poke(16#1200#, x"F200" & x"F10E" & x"F230" & x"F10F" & x"CC0C" & x"FF");
    mem(16#3000#) := x"AA";

    tick(10);
    reset_n <= '1';
    tick(10);
    host(21, 1);             -- CCTRL: run

    report "1. STOREA x40 across a page";
    start(0, 16#1000#);
    wait_stopped(0);
    check(serin_n = 40, "1: 40 reads of $0D, got " & integer'image(serin_n));
    acc := (others => '0'); c := '0';
    for i in 0 to 39 loop
      a := 16#20F0# + i;
      check(mem(a) = pat(i), "1: byte " & integer'image(i));
      acc := ('0' & acc(7 downto 0)) + ('0' & unsigned(pat(i)));
      if c = '1' then acc := acc + 1; end if;
      c := acc(8);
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

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
