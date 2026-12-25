-- GHDL testbench for the copper's tick sources (copper_spec.md section 5): scanlines, and exact
-- milliseconds with CCTRL bit 3. A thread writes a register on every tick; the testbench counts
-- the clocks between the writes. Then LDA TICK.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_copper_tick is
end entity;

architecture sim of tb_copper_tick is
  constant TCLK   : time := 17.438 ns;
  constant LINE   : natural := 500;            -- clocks per "scanline" here (really about 3,650)
  constant MS     : natural := 57344;          -- clocks per ms, the copper's default
  signal clk      : std_logic := '0';
  signal reset_n  : std_logic := '0';
  signal tick_15k : std_logic := '0';
  signal cpu_we   : std_logic := '0';
  signal cpu_addr : std_logic_vector(4 downto 0) := (others => '0');
  signal cpu_di   : std_logic_vector(7 downto 0) := (others => '0');
  signal cpu_do   : std_logic_vector(7 downto 0);
  signal ram_req, ram_we, ram_ack : std_logic := '0';
  signal ram_addr : std_logic_vector(15 downto 0);
  signal ram_wdata, ram_rdata : std_logic_vector(7 downto 0) := (others => '0');
  signal bus_req, bus_ack : std_logic := '0';
  signal done     : boolean := false;
  signal now_clk  : natural := 0;              -- clock number
  signal writes   : natural := 0;              -- register writes so far (one per tick)
  signal last     : natural := 0;              -- the clock of the last one
  signal data     : natural := 0;              -- the last one's data
  signal bus_wdata : std_logic_vector(7 downto 0);
  signal gap      : natural := 0;              -- clocks between the last two

  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  signal mem : mem_t := (16#1000# => x"00", 16#1001# => x"55",                      -- MOVE 0,$55
                         16#1002# => x"40",                                         -- WAIT 1
                         16#1003# => x"C6", 16#1004# => x"00", 16#1005# => x"10",   -- JUMP $1000
                         16#1100# => x"FE", 16#1101# => x"F0", 16#1102# => x"00",   -- LDA TICK; MOVA 0
                         16#1103# => x"40",                                         -- WAIT 1
                         16#1104# => x"C6", 16#1105# => x"00", 16#1106# => x"11",   -- JUMP $1100
                         others => x"00");
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  dut : entity work.copper
    port map (clk => clk, reset_n => reset_n, tick_15k => tick_15k,
              cpu_we => cpu_we, cpu_addr => cpu_addr, cpu_di => cpu_di, cpu_do => cpu_do,
              sig_any => open, sig_clear => '0',
              ram_req => ram_req, ram_we => ram_we, ram_addr => ram_addr, ram_wdata => ram_wdata,
              ram_ack => ram_ack, ram_rdata => ram_rdata,
              area_en => (others => '1'),
              bus_req => bus_req, bus_we => open, bus_addr => open, bus_wdata => bus_wdata,
              bus_ack => bus_ack, bus_rdata => x"00");

  process (clk)
    variable n : natural := 0;
  begin
    if rising_edge(clk) then
      now_clk <= now_clk + 1;
      tick_15k <= '0';
      n := n + 1;
      if n = LINE then n := 0; tick_15k <= '1'; end if;

      ram_ack <= '0';
      if ram_req = '1' and ram_ack = '0' then
        ram_ack <= '1';
        ram_rdata <= mem(to_integer(unsigned(ram_addr)));
        if ram_we = '1' then mem(to_integer(unsigned(ram_addr))) <= ram_wdata; end if;
      end if;

      bus_ack <= '0';
      if bus_req = '1' and bus_ack = '0' then
        bus_ack <= '1';
        writes <= writes + 1;
        data <= to_integer(unsigned(bus_wdata));
        gap <= now_clk - last;
        last <= now_clk;
      end if;
    end if;
  end process;

  process
    variable errors : natural := 0;
    variable t0     : natural;
    variable v      : natural;

    procedure host(r : natural; d : natural) is    -- copper register $D280 + r
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5));
      cpu_di <= std_logic_vector(to_unsigned(d, 8));
      cpu_we <= '1'; wait until rising_edge(clk);
      cpu_we <= '0'; wait until rising_edge(clk);
      t0 := now_clk;
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then report "FAIL: " & msg severity error; errors := errors + 1; end if;
    end procedure;

    procedure next_tick(limit : natural; msg : string) is
      variable w : natural;
    begin
      w := writes;
      for i in 1 to limit loop
        wait until rising_edge(clk);
        exit when writes /= w;
      end loop;
      check(writes /= w, msg & ": no tick in " & integer'image(limit) & " clocks");
    end procedure;

    -- n ticks exactly p clocks apart (the program takes the same time on each)
    procedure gaps(n : natural; p : natural; msg : string) is
    begin
      next_tick(p + 200, msg);
      for i in 1 to n loop
        next_tick(p + 200, msg);
        check(gap = p, msg & ": gap " & integer'image(gap) & ", not " & integer'image(p));
      end loop;
    end procedure;
  begin
    for i in 1 to 10 loop wait until rising_edge(clk); end loop;
    reset_n <= '1';

    report "1. a shorter period written late in a long one";
    for i in 1 to 100 * LINE loop wait until rising_edge(clk); end loop;   -- 100 lines into the default 312
    host(27, 16); host(28, 0);            -- CTICK = 16
    host(22, 0); host(23, 16); host(29, 0); host(24, 0);   -- start thread 0 at $1000
    host(21, 1);                          -- run, scanlines
    next_tick(1000, "1: the start");
    gaps(4, 16 * LINE, "1: 16 scanlines");

    report "2. ms: CTICK = 1, SYNC";
    host(27, 1); host(28, 0);
    host(21, 16#0D#);                     -- run, SYNC, MS
    cpu_addr <= "10101"; wait until rising_edge(clk);
    check(cpu_do = x"09", "2: CCTRL reads run and MS");
    next_tick(1000, "2: SYNC's tick");
    next_tick(MS + 200, "2: the first ms");
    check(last - t0 >= MS and last - t0 < MS + 100, "2: the first ms after SYNC, " & integer'image(last - t0));
    gaps(5, MS, "2: 1 ms");

    report "3. ms: CTICK = 3, restarted by the CTICKH write";
    host(27, 3); host(28, 0);
    next_tick(3 * MS + 200, "3");
    check(last - t0 >= 3 * MS and last - t0 < 3 * MS + 100, "3: a whole period first, " & integer'image(last - t0));
    gaps(2, 3 * MS, "3: 3 ms");

    report "4. a CCTRL write without MS goes back to scanlines";
    host(21, 1);
    cpu_addr <= "10101"; wait until rising_edge(clk);
    check(cpu_do = x"01", "4: CCTRL reads run only");
    gaps(4, 3 * LINE, "4: 3 scanlines");

    report "5. LDA TICK: one more on each tick, and it wraps";
    host(21, 3); host(27, 1); host(28, 0);
    host(22, 0); host(23, 16#11#); host(24, 1);
    next_tick(1000, "5: the start");
    for i in 1 to 300 loop
      v := data;
      next_tick(2 * LINE, "5");
      wait until rising_edge(clk);
      check(data = (v + 1) mod 256, "5: tick " & integer'image(data) & " after " & integer'image(v));
    end loop;

    report "5b. it stands still while frozen, like the waits";
    host(21, 0); v := data;
    for i in 1 to 5 * LINE loop wait until rising_edge(clk); end loop;
    host(21, 1); next_tick(100, "5b");
    wait until rising_edge(clk);
    check(data = (v + 1) mod 256, "5b: tick " & integer'image(data) & " after " & integer'image(v));

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
