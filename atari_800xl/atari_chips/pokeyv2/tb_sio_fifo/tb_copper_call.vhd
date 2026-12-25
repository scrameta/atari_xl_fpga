-- GHDL testbench for the copper's call (CSTART bit 7, copper_spec.md section 6): the entry runs, and the
-- thread then goes on with the WAIT it was in. The interrupted program (LOOPER) keeps something in all of its
-- state: a counted REF two levels deep, its base, ACC, C and a register. Its writes, and the tick each comes
-- in, must be the same with calls as without, wherever in the tick the call arrives.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_copper_call is
end entity;

architecture sim of tb_copper_call is
  constant TCLK  : time := 17.438 ns;
  constant TICKC : natural := 800;                     -- clocks a tick (CTICK = 1)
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
  signal area_en : std_logic_vector(8 downto 0) := (others => '1');
  signal bus_rdata : std_logic_vector(7 downto 0) := x"00";
  signal done : boolean := false;
  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  shared variable mem : mem_t := (others => (others => '0'));

  -- the writes: address, data and tick number
  type rec_t is record a, d : std_logic_vector(7 downto 0); k : natural; end record;
  type log_t is array (0 to 255) of rec_t;
  shared variable wlog : log_t;
  shared variable nlog : natural := 0;
  signal phase : natural := 0;                         -- clocks since the last tick
  signal ticks : natural := 0;
  signal zero  : std_logic := '0';                     -- restart the tick
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  dut : entity work.copper
    port map (clk => clk, reset_n => reset_n, tick_15k => tick_15k,
              cpu_we => cpu_we, cpu_addr => cpu_addr, cpu_di => cpu_di, cpu_do => cpu_do,
              sig_any => open, sig_clear => '0',
              ram_req => ram_req, ram_we => ram_we, ram_addr => ram_addr, ram_wdata => ram_wdata,
              ram_ack => ram_ack, ram_rdata => ram_rdata,
              area_en => area_en,
              bus_req => bus_req, bus_we => bus_we, bus_addr => bus_addr, bus_wdata => bus_wdata,
              bus_ack => bus_ack, bus_rdata => bus_rdata);

  process (clk)
  begin
    if rising_edge(clk) then
      ram_ack <= '0';
      if ram_req = '1' and ram_ack = '0' then
        ram_ack <= '1';
        if ram_we = '1' then mem(to_integer(unsigned(ram_addr))) := ram_wdata;
        else ram_rdata <= mem(to_integer(unsigned(ram_addr))); end if;
      end if;

      bus_ack <= '0';
      if bus_req = '1' and bus_ack = '0' then
        bus_ack <= '1';
        if bus_we = '1' then
          wlog(nlog) := (bus_addr, bus_wdata, ticks);
          nlog := nlog + 1;
        end if;
      end if;

      tick_15k <= '0';
      if zero = '1' then
        phase <= 0; ticks <= 0;
      elsif phase = TICKC - 1 then
        phase <= 0; ticks <= ticks + 1; tick_15k <= '1';
      else
        phase <= phase + 1;
      end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable ref    : log_t;
    variable nref, n0, k0 : natural;

    procedure clks(n : natural := 1) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then report "FAIL: " & msg severity error; errors := errors + 1; end if;
    end procedure;

    procedure host(r : natural; d : natural) is
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5));
      cpu_di <= std_logic_vector(to_unsigned(d, 8));
      cpu_we <= '1'; clks; cpu_we <= '0'; clks;
    end procedure;

    procedure peek(r : natural; v : out natural) is
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5)); clks;
      v := to_integer(unsigned(cpu_do));
    end procedure;

    procedure poke(ad : natural; bytes : std_logic_vector) is
      variable bb : std_logic_vector(bytes'length - 1 downto 0) := bytes;
    begin
      for i in 0 to bytes'length / 8 - 1 loop
        mem(ad + i) := bb(bb'left - 8 * i downto bb'left - 8 * i - 7);
      end loop;
    end procedure;

    -- CSTART value c, page hi, base b
    procedure start(c : natural; hi : natural; b : natural) is
    begin
      host(22, 0); host(23, hi); host(29, b); host(24, c);
    end procedure;

    procedure fresh is                                  -- everything stopped, then a tick starts
    begin
      host(21, 3); clks(150); host(27, 1); host(28, 0);
      zero <= '1'; clks; zero <= '0'; nlog := 0;
    end procedure;

    -- LOOPER's writes (at $A0-$AF) against the reference run, and the number of others
    procedure compare(others_n : natural; msg : string) is
      variable j, o : natural := 0;
    begin
      for i in 0 to nlog - 1 loop
        if wlog(i).a(7 downto 4) = x"A" then
          if j < nref then
            check(wlog(i) = ref(j), msg & ": write " & integer'image(j) & " in tick " & integer'image(wlog(i).k) &
                  ", not " & integer'image(ref(j).k) & " (or its value)");
          end if;
          j := j + 1;
        else
          o := o + 1;
        end if;
      end loop;
      check(j = nref, msg & ": " & integer'image(j) & " writes, not " & integer'image(nref));
      check(o = others_n, msg & ": the calls made " & integer'image(o) & " writes, not " & integer'image(others_n));
    end procedure;

    variable v : natural;
  begin
    -- LOOPER $1000: LDA #$F0; ADD #$20 (ACC $10, C = 1); REF $1040,3; MOVA 3; JNC bad; MOVE 4,$44; STOP; bad: MOVE 5,$55; STOP
    poke(16#1000#, x"F2F0" & x"F420" & x"824010" & x"F003" & x"FC1010" & x"0444" & x"FF" & x"00" & x"0555" & x"FF");
    --        $1040: MOVA 0; REF $1080,2; MOVE 2,$22
    poke(16#1040#, x"F000" & x"818010" & x"0222");
    --        $1080: WAIT 2; MOVA 1
    poke(16#1080#, x"41" & x"F001");
    -- VIB $1100 (base $C0): JC $1180; LDA R0; MOVA 1; ADD #$FF; SUB #$FF; LDA #0; CALL $1140; REF $1160,17; STOP
    poke(16#1100#, x"FB8011" & x"F300" & x"F001" & x"F4FF" & x"F6FF" & x"F200" & x"C74011" & x"906011" & x"FF");
    --        $1140: MOVE 2,$77; RET      $1160: 17 x MOVE 3,n  (past the budget of 16)
    poke(16#1140#, x"0277" & x"C8");
    for i in 0 to 16 loop mem(16#1160# + 2 * i) := x"03"; mem(16#1161# + 2 * i) := std_logic_vector(to_unsigned(i, 8)); end loop;
    -- BUSY $1200 (base $B0): always ready: MOVE 0,1; JUMP $1200
    poke(16#1200#, x"0001" & x"C60012");
    -- TAKER $1300: MOVE 0,$51; WAIT 2; MOVE 1,$52; STOP
    poke(16#1300#, x"0051" & x"41" & x"0152" & x"FF");
    -- FORKER $1400: FORK 1,$1300 (TAKER)   $1600: FORK 1,$1100 (VIB)      STALLER $1500: MOVE 0,$61; WAITCLR 1,$01; MOVE 2,$63; STOP
    poke(16#1400#, x"E10013");
    poke(16#1600#, x"E10011");
    -- FORK3 $1900: FORK 3,$1300 (TAKER); STOP
    poke(16#1900#, x"E30013" & x"FF");
    poke(16#1500#, x"0061" & x"CB0101" & x"0263" & x"FF");
    -- WAITER $1700: WAIT 64; MOVE 0,$71; STOP
    poke(16#1700#, x"7F" & x"0071" & x"FF");

    clks(10); reset_n <= '1'; clks(10);

    report "1. the reference: no call";
    fresh; host(21, 1); start(1, 16#10#, 16#A0#); clks(3 * TICKC);
    ref := wlog; nref := nlog;
    check(nref = 5, "1: LOOPER makes 5 writes, not " & integer'image(nref));
    check(ref(0).k = 0 and ref(1).k = 2 and ref(4).a = x"A4", "1: LOOPER's waits and carry");

    report "2. a call at each clock around a tick, and one late in the last wait";
    for i in 0 to 120 loop
      fresh; host(21, 1); start(1, 16#10#, 16#A0#);
      wait until rising_edge(clk) and ticks = 0 and phase = TICKC - 80 + (i mod 80);
      if i >= 80 then wait until rising_edge(clk) and ticks = 1 and phase = TICKC - 81 + 2 * (i - 80); end if;
      host(30, i); start(16#81#, 16#11#, 16#C0#);
      clks(3 * TICKC);
      compare(19, "2: " & integer'image(i));
    end loop;

    report "3. two calls in the same wait, with a thread that is always ready";
    fresh; host(21, 1); start(2, 16#12#, 16#B0#); clks(100); start(1, 16#10#, 16#A0#);
    clks(TICKC / 2 + 7);
    for c in 0 to 1 loop
      peek(21, v); while v >= 64 loop peek(21, v); end loop;
      host(30, 16#99#); start(16#81#, 16#11#, 16#C0#);
    end loop;
    clks(TICKC);
    -- the 19 writes of each call are next to each other: one slice
    n0 := 0;
    for i in 0 to nlog - 1 loop
      if wlog(i).a(7 downto 4) = x"C" then
        n0 := n0 + 1;
        if n0 mod 19 /= 1 then check(wlog(i - 1).a(7 downto 4) = x"C", "3: the call was split at its write " & integer'image(n0)); end if;
      end if;
    end loop;
    check(n0 = 38, "3: " & integer'image(n0) & " writes, not 38");

    report "4. frozen: the call stays in the latch, and runs with run = 1";
    fresh; host(21, 1); start(1, 16#10#, 16#A0#); clks(400);
    host(21, 0); start(16#81#, 16#11#, 16#C0#); clks(300);
    peek(21, v); check(v = 16#60#, "4: CCTRL reads " & integer'image(v) & ", not frozen with a start waiting");
    host(21, 1); clks(3 * TICKC);
    compare(19, "4");

    report "4b. frozen reads 0 during a call";
    fresh; host(21, 1); start(1, 16#10#, 16#A0#); clks(400);
    host(30, 1); host(30, 2); host(30, 3); start(16#81#, 16#11#, 16#C0#); host(21, 0);
    loop
      n0 := nlog; peek(21, v);
      exit when v / 32 mod 2 = 1;
    end loop;
    clks(400);
    check(nlog = 20 and n0 = 20, "4b: frozen with " & integer'image(n0) & " of 20 writes made");
    host(21, 1);

    report "5. a call to a stopped thread is an ordinary start";
    fresh; host(21, 1); start(16#83#, 16#13#, 16#C0#); clks(400);
    peek(24, v); check(v = 8 and nlog = 1, "5: thread 3 runs");
    clks(3 * TICKC);
    peek(24, v); check(v = 0 and nlog = 2, "5: thread 3 has stopped");

    report "6. an ordinary start still replaces the program";
    fresh; host(21, 1); start(1, 16#10#, 16#A0#); clks(400); start(1, 16#11#, 16#C0#); clks(3 * TICKC);
    peek(24, v); check(v = 0 and nlog = 20, "6: " & integer'image(nlog) & " writes, not 20");

    report "7. an entry that WAITs or FORKs its own thread takes the thread over";
    for p in 0 to 1 loop
      fresh; host(21, 1); start(1, 16#10#, 16#A0#); clks(400); start(16#81#, 16#13# + p, 16#C0#); clks(3 * TICKC);
      peek(24, v);
      check(v = 0 and nlog = 3, "7: " & integer'image(nlog) & " writes, not 3");
      check(wlog(1).d = x"51" and wlog(2).d = x"52" and wlog(2).k = wlog(1).k + 2, "7: TAKER's writes");
    end loop;

    fresh; host(21, 1); start(1, 16#17#, 16#A0#); clks(400); start(16#81#, 16#16#, 16#C0#); clks(700);
    peek(24, v); check(v = 0 and nlog = 19, "7: FORK 1 to VIB: " & integer'image(nlog) & " writes, not 19, and STOP stops the thread");

    report "7b. ... and so does a WAITCLR that stalls: it keeps polling (p = 1: a restricted chip, turned on later)";
    for p in 0 to 1 loop
      if p = 1 then area_en(8) <= '0'; end if;
      fresh; host(21, 1); start(1, 16#17#, 16#A0#); clks(400); start(16#81#, 16#15#, 16#C0#); clks(400);
      peek(24, v); check(v = 2 and nlog = 1 - p, "7b: stalled after " & integer'image(nlog) & " writes, not " & integer'image(1 - p));
      start(2, 16#13#, 16#A0#); clks(200);
      check(nlog = 2 - p, "7b: another thread runs");
      host(25, 4); bus_rdata <= x"01"; area_en(8) <= '1'; clks(200);
      peek(24, v); check(v = 0 and nlog = 3 - p, "7b: goes on once the bit is set");
      bus_rdata <= x"00";
    end loop;

    report "7c. a call that FORKs another thread, which has run before: it starts at its new address";
    fresh; host(21, 1); start(3, 16#17#, 16#A0#); clks(400); start(1, 16#17#, 16#A0#); clks(400);
    start(16#81#, 16#19#, 16#C0#); clks(3 * TICKC);
    peek(24, v); check(v = 2 and nlog = 2, "7c: TAKER made " & integer'image(nlog) & " writes, not 2");
    if nlog = 2 then check(wlog(0).a = x"C0" and wlog(1).a = x"C1", "7c: at TAKER's registers"); end if;

    report "7d. an ordinary start of another thread at each clock of a call";
    for i in 0 to 60 loop
      fresh; host(21, 1); start(3, 16#17#, 16#A0#); clks(150); start(1, 16#17#, 16#A0#); clks(150);
      start(16#81#, 16#11#, 16#C0#); clks(40 + 5 * i); start(3, 16#13#, 16#B0#); clks(3 * TICKC);
      peek(24, v); check(v = 2 and nlog = 21, "7d: " & integer'image(i) & ": " & integer'image(nlog) & " writes, not 21");
    end loop;

    report "8. CKILL at each clock of a call stops the thread";
    for i in 0 to 100 loop
      fresh; host(21, 1); start(1, 16#17#, 16#A0#); clks(300);
      start(16#81#, 16#11#, 16#C0#); clks(5 * i); host(25, 2); clks(400);
      peek(24, v); check(v = 0, "8: running after CKILL at " & integer'image(5 * i));
      n0 := nlog; clks(200); check(nlog = n0, "8: writes after CKILL");
      start(1, 16#13#, 16#C0#); clks(3 * TICKC);
      check(nlog = n0 + 2, "8: a new start after CKILL at " & integer'image(5 * i));
    end loop;

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
