-- The Rev C extension state of amy1_mem(packed): every coefficient and phase offset must
-- read as 0 from the clock after ext_reset, and stay 0 once the RAM clear has run, whatever
-- was stored before and whenever the reset came; the harmonic, phase and voice words
-- that share M9K 3 must not change. The core's own traffic runs all the time, against models.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_amy_ext_clear is
  generic (CLKS : natural := 14; ROUNDS : natural := 40);   -- clks per ce (9 or more)
end entity;

architecture sim of tb_amy_ext_clear is
  signal clk, ce, reset, ext_we, ext_ack, step, done : std_logic := '0';
  signal nr : natural := 0;
  signal kind : std_logic_vector(1 downto 0) := "00";
  signal index, slot, haddr : std_logic_vector(5 downto 0) := (others => '0');
  signal value : std_logic_vector(7 downto 0) := (others => '0');
  signal d, s : std_logic_vector(5 downto 0);
  signal pn, inc : std_logic_vector(17 downto 0) := (others => '0');
  signal hbp_q, hbp_w : std_logic_vector(15 downto 0) := (others => '0');
  signal hcv_q, hcv_w : std_logic_vector(12 downto 0) := (others => '0');
  signal lhp_q, lhp_w : std_logic_vector(0 downto 0) := "0";
  signal ph_a : std_logic_vector(2 downto 0) := "000";
  signal ph_q, ph_w : std_logic_vector(19 downto 0) := (others => '0');
  signal v_a : std_logic_vector(3 downto 0) := "0000";
  signal v18_q, v18_w : std_logic_vector(17 downto 0) := (others => '0');
  signal v3_q, v3_w : std_logic_vector(2 downto 0) := "000";
  signal hbp_we, hcv_we, lhp_we, ph_we, v18_we, v3_we : std_logic := '0';
  signal load_we : std_logic := '0';
  signal load_addr : std_logic_vector(10 downto 0) := (others => '0');
  signal loaded : boolean := false;
  signal hold_slot : boolean := false;             -- the stimulus sets slot, not the traffic
  signal slot_h : std_logic_vector(5 downto 0) := (others => '0');
  -- models of the extension state
  type c_t is array (0 to 63) of std_logic_vector(5 downto 0);
  type o_t is array (0 to 63) of unsigned(17 downto 0);
  signal mdet, msto : c_t := (others => (others => '0'));
  signal check_off : boolean := false;             -- the offsets are being stepped
  signal checks, clears : natural := 0;
begin
  clk <= not clk after 5 ns when done = '0' else '0';
  process (clk)
  begin
    if rising_edge(clk) then
      if not loaded then ce <= '0'; nr <= 0;
      elsif nr = CLKS - 1 then nr <= 0; ce <= '1'; else nr <= nr + 1; ce <= '0'; end if;
    end if;
  end process;

  dut: entity work.amy1_mem(packed) port map (
    clk => clk, ce => ce, ext_reset => reset, ext_enable => '1',
    ext_we => ext_we, ext_kind => kind, ext_index => index, ext_value => value,
    ext_ack => ext_ack, phase_slot => slot, offset_step => step, detune_q => d, stoch_q => s,
    offset_old_q => open, offset_new_q => pn, offset_wdata => inc,
    load_we => load_we, load_addr => load_addr, load_data => x"00000000",
    phaseram_addr => ph_a, phaseram_we => ph_we, phaseram_wdata => ph_w, phaseram_q => ph_q,
    noise_addr => "000000", noise_we => '0', noise_wdata => "000", noise_q => open,
    lhpram_addr => haddr, lhpram_we => lhp_we, lhpram_wdata => lhp_w, lhpram_q => lhp_q,
    harmbrkpoint_addr => haddr, harmbrkpoint_we => hbp_we, harmbrkpoint_wdata => hbp_w, harmbrkpoint_q => hbp_q,
    harmcurntval_addr => haddr, harmcurntval_we => hcv_we, harmcurntval_wdata => hcv_w, harmcurntval_q => hcv_q,
    voice18_addr => v_a, voice18_we => v18_we, voice18_wdata => v18_w, voice18_q => v18_q,
    voice3_addr => v_a, voice3_we => v3_we, voice3_wdata => v3_w, voice3_q => v3_q,
    octspl_addr => "00000", octspl_q => open, xrombs_addr => "0000000", xrombs_q => open,
    xromint_addr => "0000000", xromint_q => open, srombs_addr => x"00", srombs_q => open,
    sromint_addr => "000000000", sromint_q => open);

  -- the core's traffic: random addresses and writes, new ones just after each ce
  traffic: process (clk)
    type h_t is array (0 to 63) of std_logic_vector(29 downto 0);
    type p_t is array (0 to 7) of std_logic_vector(19 downto 0);
    type v_t is array (0 to 15) of std_logic_vector(20 downto 0);
    variable h : h_t := (others => (others => '0'));
    variable p : p_t := (others => (others => '0'));
    variable v : v_t := (others => (others => '0'));
    variable off : o_t := (others => (others => '0'));
    variable s1, s2 : positive := 7;
    variable r : real;
    variable n : natural;
    impure function rnd(bits : natural) return std_logic_vector is
      variable x : std_logic_vector(bits - 1 downto 0);
    begin
      for i in x'range loop
        uniform(s1, s2, r);
        if r < 0.5 then x(i) := '0'; else x(i) := '1'; end if;
      end loop;
      return x;
    end function;
    impure function rb return std_logic is
      variable x : std_logic_vector(0 downto 0);
    begin
      x := rnd(1); return x(0);
    end function;
    variable live : boolean := false;
  begin
    if rising_edge(clk) then
      if reset = '1' then off := (others => (others => '0')); end if;
      if ce = '1' then
        if live then
          n := to_integer(unsigned(haddr));
          assert lhp_q & hcv_q & hbp_q = h(n) report "harmonic word" severity failure;
          assert ph_q = p(to_integer(unsigned(ph_a))) report "phase word" severity failure;
          assert v3_q & v18_q = v(to_integer(unsigned(v_a))) report "voice word" severity failure;
          assert reset = '1' or d = mdet(to_integer(unsigned(slot))) report "detune" severity failure;
          assert reset = '1' or s = msto(to_integer(unsigned(slot))) report "stochasticity" severity failure;
          if step = '1' and reset = '0' then
            n := to_integer(unsigned(slot));
            off(n) := off(n) + unsigned(inc);
            assert unsigned(pn) = off(n) report "phase offset" severity failure;
          end if;
          checks <= checks + 1;
          n := to_integer(unsigned(haddr));
          if hbp_we = '1' then h(n)(15 downto 0) := hbp_w; end if;
          if hcv_we = '1' then h(n)(28 downto 16) := hcv_w; end if;
          if lhp_we = '1' then h(n)(29) := lhp_w(0); end if;
          if ph_we = '1' then p(to_integer(unsigned(ph_a))) := ph_w; end if;
          if v18_we = '1' then v(to_integer(unsigned(v_a)))(17 downto 0) := v18_w; end if;
          if v3_we = '1' then v(to_integer(unsigned(v_a)))(20 downto 18) := v3_w; end if;
        end if;
        live := true;
        haddr <= rnd(6); ph_a <= rnd(3); v_a <= rnd(4);
        hbp_we <= rb; hcv_we <= rb; lhp_we <= rb; ph_we <= rb; v18_we <= rb; v3_we <= rb;
        hbp_w <= rnd(16); hcv_w <= rnd(13); lhp_w <= rnd(1); ph_w <= rnd(20);
        v18_w <= rnd(18); v3_w <= rnd(3); inc <= rnd(18);
        slot <= rnd(6);
        if check_off then step <= rb; else step <= '0'; end if;
      end if;
    end if;
  end process;

  stim: process
    variable s1, s2 : positive := 99;
    variable r : real;
    variable val, waited : natural;
    impure function ri(n : natural) return natural is
    begin
      uniform(s1, s2, r); return integer(floor(r * real(n)));
    end function;
    procedure ces(n : natural) is
    begin
      for i in 1 to n loop wait until rising_edge(clk) and ce = '1'; end loop;
    end procedure;
    procedure cmd(k : std_logic_vector(1 downto 0); i, v : natural) is
    begin
      wait until falling_edge(clk);
      kind <= k; index <= std_logic_vector(to_unsigned(i, 6));
      value <= std_logic_vector(to_unsigned(v, 8)); ext_we <= '1';
      wait until falling_edge(clk);
      ext_we <= '0';
      waited := 0;
      while ext_ack = '0' loop
        wait until falling_edge(clk);
        waited := waited + 1;
        assert waited < 130 * CLKS report "no ack" severity failure;
      end loop;
      -- acknowledged at e8, after this chip clock's coefficient reads: new from the next one
      wait until rising_edge(clk) and ce = '1';
      if k = "01" then mdet(i) <= std_logic_vector(to_unsigned(v mod 64, 6));
      else msto(i) <= std_logic_vector(to_unsigned(v mod 64, 6)); end if;
    end procedure;
    procedure clear is
    begin
      -- at any clk of the chip clock
      for i in 0 to ri(CLKS) loop wait until falling_edge(clk); end loop;
      reset <= '1';
      mdet <= (others => (others => '0')); msto <= (others => (others => '0'));
      wait until falling_edge(clk);
      reset <= '0';
      clears <= clears + 1;
    end procedure;
  begin
    for i in 0 to 2047 loop                        -- the image (all 0)
      wait until falling_edge(clk);
      load_we <= '1'; load_addr <= std_logic_vector(to_unsigned(i, 11));
    end loop;
    wait until falling_edge(clk);
    load_we <= '0'; loaded <= true;
    for n in 1 to ROUNDS loop
      if n mod 3 /= 0 then
        for i in 0 to 63 loop
          cmd("01", i, 1 + ri(63)); cmd("10", i, 1 + ri(63));
        end loop;
      else
        cmd("01", ri(64), 1 + ri(63));             -- straight after the clear: waits for it
      end if;
      ces(130);                                    -- any clear is over: step the offsets
      check_off <= true;
      ces(300);
      check_off <= false;
      ces(3);
      clear;
      if n mod 4 = 0 then ces(ri(119)); clear; end if;   -- and again half way
      if n mod 5 = 0 then ces(300); end if;
    end loop;
    ces(300);
    report "tb_amy_ext_clear passed: " & integer'image(checks) & " chip clocks, " & integer'image(clears) & " clears";
    done <= '1';
    wait;
  end process;
end architecture;
