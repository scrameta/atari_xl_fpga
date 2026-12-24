-- GHDL testbench for the copper's pending starts (copper_spec.md section 6): a start to a busy
-- thread frees the latch at once and is taken at the thread's next WAIT or STOP.
--   1 a busy thread: latch time, order, base and parameters (0 to 4), registers left alone
--   2 a third start waits in the latch; five parameters wait in the latch
--   3 CKILL and STOPALL cancel a pending start; KILL, FORK and an error don't
--   4 freeze
--   5 a pending start on a thread in a WAIT loop, and ticks while it is pending
--   6 CKILL of another thread at every clock around a WAIT and a STOP
--   7 random starts to all threads: each one runs once, whole, and in its thread's order
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_copper_pend is
end entity;

architecture sim of tb_copper_pend is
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
  signal bus_addr, bus_wdata : std_logic_vector(7 downto 0) := (others => '0');
  signal done : boolean := false;
  signal slow : boolean := false;               -- random waits on the RAM and the bus
  signal line_clks : natural := 1000000;        -- clocks per scanline: no ticks unless a test wants them

  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  shared variable mem : mem_t := (others => (others => '0'));
  type log_t is array (0 to 65535) of std_logic_vector(15 downto 0);   -- register writes: address, data
  shared variable log : log_t;
  signal nlog : natural := 0;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  process (clk)
    variable n : natural := 0;
  begin
    if rising_edge(clk) then
      tick_15k <= '0'; n := n + 1;
      if n >= line_clks then n := 0; tick_15k <= '1'; end if;
    end if;
  end process;

  dut : entity work.copper
    port map (clk => clk, reset_n => reset_n, tick_15k => tick_15k,
              cpu_we => cpu_we, cpu_addr => cpu_addr, cpu_di => cpu_di, cpu_do => cpu_do,
              sig_any => open, sig_clear => '0',
              ram_req => ram_req, ram_we => ram_we, ram_addr => ram_addr, ram_wdata => ram_wdata,
              ram_ack => ram_ack, ram_rdata => ram_rdata,
              area_en => (others => '1'),
              bus_req => bus_req, bus_we => bus_we, bus_addr => bus_addr, bus_wdata => bus_wdata,
              bus_ack => bus_ack, bus_rdata => x"00");

  ram : process (clk)
    variable s1, s2 : positive := 7;
    variable x : real;
  begin
    if rising_edge(clk) then
      ram_ack <= '0';
      uniform(s1, s2, x);
      if ram_req = '1' and ram_ack = '0' and (not slow or x < 0.3) then
        ram_ack <= '1';
        if ram_we = '1' then mem(to_integer(unsigned(ram_addr))) := ram_wdata;
        else ram_rdata <= mem(to_integer(unsigned(ram_addr))); end if;
      end if;
    end if;
  end process;

  regbus : process (clk)
    variable s1, s2 : positive := 9;
    variable x : real;
  begin
    if rising_edge(clk) then
      bus_ack <= '0';
      uniform(s1, s2, x);
      if bus_req = '1' and bus_ack = '0' and (not slow or x < 0.05) then
        bus_ack <= '1';
        if bus_we = '1' then
          log(nlog) := bus_addr & bus_wdata;
          nlog <= nlog + 1;
        end if;
      end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable n0, clks, k, v : natural;
    type cnt_t is array (natural range <>) of integer;
    variable seen : cnt_t(0 to 4095);
    variable last, stage, num : cnt_t(0 to 15);
    variable s1, s2 : positive := 3;
    variable x : real;

    procedure tick(n : natural := 1) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then report "FAIL: " & msg severity error; errors := errors + 1; end if;
    end procedure;

    procedure wr(r : natural; d : natural) is      -- a write without the 6502's gap
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5));
      cpu_di <= std_logic_vector(to_unsigned(d, 8));
      cpu_we <= '1'; tick; cpu_we <= '0';
    end procedure;

    procedure host(r : natural; d : natural) is
    begin
      wr(r, d); tick(31);
    end procedure;

    procedure rd(r : natural) is
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5)); tick(2);
    end procedure;

    procedure latch_free(n : out natural; limit : natural := 200000) is   -- clocks until bit 6 is 0
      variable c : natural := 0;
    begin
      cpu_addr <= std_logic_vector(to_unsigned(21, 5)); tick(2);
      while cpu_do(6) = '1' and c < limit loop tick; c := c + 1; end loop;
      n := c;
    end procedure;

    procedure idle is                              -- until no thread runs
      variable c : natural := 0;
    begin
      rd(24);
      while cpu_do /= x"00" and c < 60000 loop tick; c := c + 1; end loop;
      check(c < 60000, "threads never stop"); tick(200);
    end procedure;

    -- start thread t at ad with base b and n parameters p, p+1, ...
    procedure start(t, ad, b, n, p : natural) is
    begin
      for i in 0 to n - 1 loop host(30, (p + i) mod 256); end loop;
      host(22, ad mod 256); host(23, ad / 256); host(29, b); host(24, t);
    end procedure;

    procedure poke(ad : natural; bytes : std_logic_vector) is
      variable bb : std_logic_vector(bytes'length - 1 downto 0) := bytes;
    begin
      for i in 0 to bytes'length / 8 - 1 loop
        mem(ad + i) := bb(bb'left - 8 * i downto bb'left - 8 * i - 7);
      end loop;
    end procedure;

    procedure expect(i : natural; v : std_logic_vector(15 downto 0); msg : string) is
    begin
      check(i < nlog and log(i) = v, msg & ": write " & integer'image(i) & " is $" & to_hstring(log(i)) & ", not $" & to_hstring(v));
    end procedure;

    procedure stopall is
    begin
      host(21, 3); tick(400);
    end procedure;
  begin
    -- BUSY $1000: a long loop (about 200 x 2 instructions), then MOVE 0,$EE; STOP
    poke(16#1000#, x"F2C8" & x"F10A" & x"C1" & x"C2" & x"FD04100A" & x"00EE" & x"FF");
    -- ECHO $1100: R0..R4 to registers 1..5, then ACC as started (0) and STOP
    poke(16#1100#, x"F006" & x"F300F001" & x"F301F002" & x"F302F003" & x"F303F004" & x"F304F005" & x"FF");
    -- BUSYW $1200: the loop, MOVE 0,$DD, WAIT 1, MOVE 0,$BB (must not run if a start is pending), STOP
    poke(16#1200#, x"F2C8" & x"F10A" & x"C1" & x"C2" & x"FD04120A" & x"00DD" & x"40" & x"00BB" & x"FF");
    -- BUSYE $1300: the loop, then a reserved opcode
    poke(16#1300#, x"F2C8" & x"F10A" & x"C1" & x"C2" & x"FD04130A" & x"FE");
    -- KILL1 $1400: KILL 1, STOP     FORK1 $1410: FORK 1,$1420, STOP    $1420: MOVE 0,$F1, WAIT 1, MOVE 0,$F2, STOP
    poke(16#1400#, x"E9FF");
    poke(16#1410#, x"E12014FF");
    poke(16#1420#, x"00F14000F2FF");
    -- REFW $1500: a WAIT inside a REF inside a CALL (stack in use, ACC and C set), then loops
    poke(16#1500#, x"C70815" & x"00BB" & x"FF" & x"0000" & x"F2FF" & x"F402" & x"C1C2" & x"801615" & x"00BC" & x"C8" & x"0000" & x"40");
    -- SPIN $1600: JUMP $1600
    poke(16#1600#, x"C60016");
    -- WAITER $1700: MOVE 0,$A1; WAIT 64; MOVE 0,$A2; STOP     STOPPER $1800: MOVE 0,$A1; STOP; MOVE 0,$A2; STOP
    poke(16#1700#, x"00A1" & x"7F" & x"00A2" & x"FF");
    poke(16#1800#, x"00A1" & x"FF" & x"00A2" & x"FF");
    -- NOP2 $1900: LDA #0, STOP
    poke(16#1900#, x"F200FF");
    -- RND $1A00: one record: base+7 <= $55, R0..R3, R5 x a loop, WAIT 1 or STOP
    poke(16#1A00#, x"0755" & x"F300F001" & x"F301F002" & x"F302F003" & x"F303F004" & x"F220F10A" & x"FD161A0A" & x"0744" & x"FF");
    poke(16#1A80#, x"0755" & x"F300F001" & x"F301F002" & x"F302F003" & x"F303F004" & x"F220F10A" & x"FD961A0A" & x"0744" & x"40" & x"0766" & x"FF");

    tick(10); reset_n <= '1'; tick(10);
    host(21, 1);

    report "1. a start to a busy thread";
    for n in 0 to 4 loop
      for i in 0 to 4 loop mem(16#0050# + i) := std_logic_vector(to_unsigned(16#90# + i, 8)); end loop;   -- thread 1 R0..R4
      n0 := nlog;
      start(1, 16#1000#, 16#40#, 0, 0);
      start(1, 16#1100#, 16#A0#, n, 16#11#);
      latch_free(clks);
      check(clks < 400, "1: latch busy for " & integer'image(clks) & " clocks");
      check(nlog = n0, "1: the first program still runs");
      rd(24); check(cpu_do = x"02", "1: running mask");
      idle;
      check(nlog = n0 + 7, "1: 7 writes, got " & integer'image(nlog - n0));
      expect(n0, x"40EE", "1: the first program finished");
      expect(n0 + 1, x"A600", "1: ACC = 0");
      for i in 0 to 4 loop
        if i < n then expect(n0 + 2 + i, std_logic_vector(to_unsigned((16#A1# + i) * 256 + 16#11# + i, 16)), "1: parameter");
        else expect(n0 + 2 + i, std_logic_vector(to_unsigned((16#A1# + i) * 256 + 16#90# + i, 16)), "1: register left alone"); end if;
      end loop;
    end loop;

    report "2. a third start, and one with 5 parameters, wait in the latch";
    n0 := nlog;
    start(1, 16#1000#, 16#40#, 0, 0);
    start(1, 16#1200#, 16#A0#, 0, 0);
    latch_free(clks); check(clks < 400, "2: second start");
    start(1, 16#1100#, 16#B0#, 1, 16#77#);
    latch_free(clks); check(clks > 1000 and clks < 20000, "2: third start waited " & integer'image(clks));
    idle;
    check(nlog = n0 + 8, "2: 8 writes, got " & integer'image(nlog - n0));
    expect(n0, x"40EE", "2: first"); expect(n0 + 1, x"A0DD", "2: second"); expect(n0 + 3, x"B177", "2: third");
    n0 := nlog;
    start(1, 16#1000#, 16#40#, 0, 0);
    start(1, 16#1100#, 16#A0#, 5, 16#21#);
    latch_free(clks); check(clks > 1000 and clks < 20000, "2: five parameters waited " & integer'image(clks));
    idle;
    expect(n0, x"40EE", "2: 5 par first"); expect(n0 + 6, x"A525", "2: fifth parameter");
    -- another thread isn't blocked by a pending start
    n0 := nlog;
    start(1, 16#1000#, 16#40#, 0, 0);
    start(1, 16#1100#, 16#A0#, 0, 0);
    start(2, 16#1100#, 16#B0#, 1, 16#31#);
    tick(1500);
    check(nlog = n0 + 6, "2: thread 2 ran meanwhile"); idle;
    check(nlog = n0 + 13, "2: all ran");

    report "3. what cancels a pending start";
    n0 := nlog;
    start(1, 16#1000#, 16#40#, 0, 0); start(1, 16#1100#, 16#A0#, 0, 0); latch_free(clks);
    host(25, 2); rd(24); check(cpu_do = x"00", "3: CKILL running mask"); idle; tick(20000);
    check(nlog = n0, "3: CKILL cancels both");
    start(1, 16#1000#, 16#40#, 0, 0); start(1, 16#1100#, 16#A0#, 0, 0); latch_free(clks);
    stopall; tick(20000);
    check(nlog = n0, "3: STOPALL cancels both");
    host(21, 1);
    start(1, 16#1000#, 16#40#, 0, 0); start(1, 16#1100#, 16#A0#, 0, 0); start(0, 16#1400#, 0, 0, 0); idle;
    check(nlog = n0 + 6, "3: KILL stops the program only"); expect(n0, x"A600", "3: KILL");
    n0 := nlog;
    start(1, 16#1000#, 16#40#, 0, 0); start(1, 16#1100#, 16#A0#, 0, 0); start(0, 16#1410#, 16#80#, 0, 0); idle;
    check(nlog = n0 + 7, "3: FORK, then the pending start"); expect(n0, x"80F1", "3: FORK"); expect(n0 + 1, x"A600", "3: after FORK");
    n0 := nlog;
    start(1, 16#1300#, 16#40#, 0, 0); start(1, 16#1100#, 16#A0#, 0, 0); idle;
    check(nlog = n0 + 6, "3: error, then the pending start"); rd(25); check(cpu_do = x"00", "3: a start clears the error");

    report "4. freeze";
    n0 := nlog;
    start(1, 16#1000#, 16#40#, 0, 0); tick(200);
    host(21, 0); tick(100); rd(21); check(cpu_do(5) = '1', "4: frozen");
    start(1, 16#1100#, 16#A0#, 2, 16#41#); latch_free(clks); check(clks < 400, "4: latch free while frozen");
    rd(21); check(cpu_do(5) = '1', "4: still frozen"); tick(20000); check(nlog = n0, "4: nothing runs");
    host(21, 1); idle;
    check(nlog = n0 + 7, "4: both ran"); expect(n0, x"40EE", "4: first"); expect(n0 + 3, x"A242", "4: second");

    report "5. a pending start replaces a program at its WAIT, whatever its stack";
    line_clks <= 150; host(27, 1); host(28, 0);        -- a tick every 150 clocks
    for i in 1 to 40 loop
      n0 := nlog;
      start(1, 16#1200#, 16#40#, 0, 0); tick(i);
      start(1, 16#1100#, 16#A0#, 0, 0); idle;
      check(nlog = n0 + 7, "5: writes"); expect(n0, x"40DD", "5: up to the WAIT"); expect(n0 + 1, x"A600", "5: then the start");
    end loop;
    line_clks <= 1000000;
    host(27, 0); host(28, 0);
    for i in 0 to 200 loop                              -- the start arrives at every point of a short nested program
      stopall; host(21, 1);
      host(29, 16#40#); host(22, 0); host(23, 16#15#); wr(24, 1); tick(i);
      host(29, 16#A0#); host(23, 16#11#); n0 := nlog; wr(24, 1); tick(1500);
      check(nlog = n0 + 6, "5: nested, writes at " & integer'image(i)); expect(n0, x"A600", "5: nested, ACC");
      rd(24); check(cpu_do = x"00", "5: nested, stopped"); rd(25); check(cpu_do = x"00", "5: nested, no error");
    end loop;

    report "6. CKILL of another thread doesn't lose a WAIT or a STOP";
    for p in 0 to 1 loop
      for i in 0 to 150 loop
        stopall; host(21, 1); n0 := nlog;
        host(29, 16#40#); host(22, 0); host(23, 16#17# + p); wr(24, 1); tick(i); wr(25, 16#80#); tick(600);
        check(nlog = n0 + 1, "6: program " & integer'image(p) & ", CKILL at clock " & integer'image(i));
      end loop;
    end loop;

    report "7. random starts";
    stopall; host(21, 1); slow <= true; line_clks <= 300; host(27, 1); host(28, 0);
    n0 := nlog;
    for i in 0 to 1499 loop                              -- thread t: base 16 t (not POKEY 1), parameters i, i / 256, t, a check
      uniform(s1, s2, x);
      k := 1 + integer(floor(x * 6.0));
      latch_free(clks); check(clks < 200000, "7: latch stuck");
      wr(30, i mod 256); tick(3); wr(30, i / 256); tick(3); wr(30, k); tick(3); wr(30, (i + i / 256 + k) mod 256); tick(3);
      uniform(s1, s2, x);
      if x < 0.5 then wr(22, 0); else wr(22, 128); end if; tick(3);
      wr(23, 16#1A#); tick(3); wr(29, 16 * k); tick(3); wr(24, k);
      uniform(s1, s2, x);
      if x < 0.3 then tick(integer(x * 10000.0)); else tick(3); end if;
    end loop;
    idle;
    slow <= false;
    -- every start's record is whole, and a thread's numbers rise; each number is seen once
    seen := (others => 0); last := (others => -1); stage := (others => 0);
    for i in n0 to nlog - 1 loop
      k := to_integer(unsigned(log(i)(15 downto 12))); v := to_integer(unsigned(log(i)(7 downto 0)));
      case to_integer(unsigned(log(i)(11 downto 8))) is
        when 7 =>
          if v = 16#55# then
            check(stage(k) = 0, "7: a program was cut short"); stage(k) := 1;
          elsif v = 16#44# then
            check(stage(k) = 5, "7: a record isn't whole"); stage(k) := 0;
            check(num(k) > last(k), "7: order"); last(k) := num(k); seen(num(k)) := seen(num(k)) + 1;
          end if;
        when 1 => check(stage(k) = 1, "7: R0"); num(k) := v; stage(k) := 2;
        when 2 => check(stage(k) = 2, "7: R1"); num(k) := num(k) + 256 * v; stage(k) := 3;
        when 3 => check(stage(k) = 3 and v = k, "7: R2"); stage(k) := 4;
        when others => check(stage(k) = 4 and v = (num(k) + num(k) / 256 + k) mod 256, "7: R3"); stage(k) := 5;
      end case;
    end loop;
    for i in 0 to 1499 loop check(seen(i) = 1, "7: start " & integer'image(i) & " ran " & integer'image(seen(i)) & " times"); end loop;
    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
