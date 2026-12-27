---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- The envelopes of the three voices, taking turns: see voices.vhdl.
-- The inputs are those of the voice at the head.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use IEEE.STD_LOGIC_MISC.all;

ENTITY SID_envelope IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	STEP : IN STD_LOGIC;                               -- step this voice, and on to the next one

	TAPMATCH : IN STD_LOGIC;

	ATTACK : IN STD_LOGIC_VECTOR(3 downto 0);
	DECAY : IN STD_LOGIC_VECTOR(3 downto 0);
	SUSTAIN : IN STD_LOGIC_VECTOR(3 downto 0);
	RELEASE_IN : IN STD_LOGIC_VECTOR(3 downto 0);

	GATE : IN STD_LOGIC;

	ENVELOPE_NEXT : OUT STD_LOGIC_VECTOR(7 downto 0);  -- as it will be after STEP

	DELAY_LFSR : OUT STD_LOGIC_VECTOR(14 downto 0);
	TAPKEY : OUT STD_LOGIC_VECTOR(3 downto 0)
);
END SID_envelope;

ARCHITECTURE vhdl OF SID_envelope IS
	constant state_attack : std_logic_vector(1 downto 0) := "00";
	constant state_decay : std_logic_vector(1 downto 0) := "10";
	constant state_release : std_logic_vector(1 downto 0) := "11";
	constant count_state_up : std_logic_vector(1 downto 0) := "00";
	constant count_state_down : std_logic_vector(1 downto 0) := "10";
	constant count_state_stopped : std_logic_vector(1 downto 0) := "11";
	type env_state is record
		envelope : unsigned(7 downto 0);
		delay_lfsr : std_logic_vector(14 downto 0);
		expdelay_lfsr : std_logic_vector(4 downto 0);
		exptapmatch : std_logic_vector(2 downto 0);
		state : std_logic_vector(1 downto 0);
		count_state : std_logic_vector(1 downto 0);
		tapkey : std_logic_vector(3 downto 0);
		gate : std_logic_vector(1 downto 0);
		r0 : std_logic;
		adrmux : std_logic_vector(1 downto 0);
	end record;
	constant env_init : env_state := (
		envelope => (others=>'0'),
		delay_lfsr => (others=>'1'),
		expdelay_lfsr => (others=>'1'),
		exptapmatch => (others=>'0'),
		state => state_release,
		count_state => count_state_stopped,
		tapkey => (others=>'0'),
		gate => (others=>'0'),
		r0 => '0',
		adrmux => (others=>'0'));
	type env_ring is array(0 to 2) of env_state;
	signal env_reg : env_ring;
	signal env_next : env_state;
	-- attack, decay and release work 3 ENABLEs late, sustain 2: 3 voices of each
	type delay9 is array(0 to 8) of std_logic_vector(3 downto 0);
	type delay6 is array(0 to 5) of std_logic_vector(3 downto 0);
	signal attack_reg : delay9;
	signal decay_reg : delay9;
	signal release_reg : delay9;
	signal sustain_reg : delay6;
BEGIN
	--VALUE  	ATTACK RATE	DECAY/RELEASE RATE
	--	Time/Cycle	Time/Cycle
	--- ------------------------------------------
	-- 0	  2 ms		  6 ms
	-- 1	  8 ms		 24 ms
	-- 2	 16 ms		 48 ms
	-- 3	 24 ms		 72 ms
	-- 4	 38 ms		114 ms
	-- 5	 56 ms		168 ms
	-- 6	 68 ms		204 ms
	-- 7	 80 ms		240 ms
	-- 8	100 ms		300 ms
	-- 9	240 ms		750 ms
	--10	500 ms		1.5 s
	--11	800 ms		2.4 s
	--12	  1 s		  3 s
	--13	  3 s		  9 s
	--14	  5 s		 15 s
	--15	  8 s		 24 s
	--
	--ref1: https://www.codebase64.org/doku.php?id=base:classic_hard-restart_and_about_adsr_in_generally
	--ref2: https://sourceforge.net/p/sidplay-residfp/wiki/SID%20internals%20-%20Envelope%20Overview/
	-- up:linear, down: exponential approx
	process(env_reg, TAPMATCH, GATE, attack_reg, decay_reg, release_reg, sustain_reg)
		variable e : env_state;
		variable n : env_state;
		variable exptap : std_logic_vector(2 downto 0);
		variable no_delay : std_logic;
		variable exptapmatching : std_logic;
		variable gatedel : std_logic;
		variable gate_changed : std_logic;
		variable hold_counter : std_logic;
	begin
		e := env_reg(0);
		n := e;

		n.gate := GATE & e.gate(1);
		gatedel := e.gate(0);

		-- state
		gate_changed := '0';
		hold_counter := '0';
		case e.state is
		when state_attack =>
			n.adrmux := "00";
			if (and_reduce(std_logic_vector(e.envelope))='1') then
				n.state := state_decay;
			end if;
			if (gatedel='0') then
				n.state := state_release;
				gate_changed := '1';
			end if;
		when state_decay =>
			n.adrmux := "01";
			if (e.envelope <= unsigned(std_logic_vector'(sustain_reg(5)&sustain_reg(5)))) then
				hold_counter := '1';
			end if;
			if (gatedel='0') then
				n.state := state_release;
				gate_changed := '1';
			end if;
		when state_release =>
			n.adrmux := "10";
			if (gatedel='1') then
				n.adrmux := "01";
				n.state := state_attack;
				gate_changed := '1';
			end if;
		when others =>
			n.state := state_release;
		end case;

		-- which rate
		case e.adrmux is
		when "00" =>
			n.tapkey := attack_reg(8);
		when "01" =>
			n.tapkey := decay_reg(8);
		when "10" =>
			n.tapkey := release_reg(8);
		when others =>
			n.tapkey := (others=>'0');
		end case;

		-- rate counter
		if (TAPMATCH='1') then
			n.delay_lfsr := (others=>'1');
		else
			n.delay_lfsr := e.delay_lfsr(13 downto 0) & (e.delay_lfsr(14) xor e.delay_lfsr(13));
		end if;

		-- exponential counter
		case e.expdelay_lfsr is
		when "11100" => --2
			exptap := "001";
		when "10001" => --4
			exptap := "010";
		when "11011" => --8
			exptap := "011";
		when "01000" => --16
			exptap := "100";
		when "01111" =>  --30
			exptap := "101";
		when others=>
			exptap := "000";
		end case;

		no_delay := nor_reduce(e.exptapmatch);
		exptapmatching := TAPMATCH and (no_delay or e.r0);
		if (e.exptapmatch = exptap and no_delay='0') then
			exptapmatching := '1';
		end if;

		if (exptapmatching='1') then
			n.expdelay_lfsr := (others=>'1');
		elsif (TAPMATCH='1') then
			n.expdelay_lfsr := e.expdelay_lfsr(3 downto 0) & (e.expdelay_lfsr(4) xor e.expdelay_lfsr(2));
		end if;

		case e.envelope is
		when x"00" =>
			n.exptapmatch := "000";
		when x"06" =>
			n.exptapmatch := "101";
		when x"0e" =>
			n.exptapmatch := "100";
		when x"1a" =>
			n.exptapmatch := "011";
		when x"36" =>
			n.exptapmatch := "010";
		when x"5d" =>
			n.exptapmatch := "001";
		when x"ff" =>
			n.exptapmatch := "000";
		when others =>
		end case;

		-- envelope
		case e.count_state is
		when count_state_up =>
			n.r0 := '1';
			if (exptapmatching='1') then
				n.envelope := e.envelope+1;
				if (e.envelope=x"fe") then
					n.count_state := count_state_down;
				end if;
			end if;
		when count_state_down =>
			n.r0 := '0';
			if (exptapmatching='1' and hold_counter='0') then
				n.envelope := e.envelope-1;
				if (e.envelope=x"01") then
					n.count_state := count_state_stopped;
				end if;
			end if;
		when others =>
		end case;

		if (gate_changed='1') then
			if (gatedel='1') then
				n.count_state := count_state_up;
			else
				n.count_state := count_state_down;
			end if;
		end if;

		env_next <= n;
	end process;

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			env_reg <= (others=>env_init);
			attack_reg <= (others=>(others=>'0'));
			decay_reg <= (others=>(others=>'0'));
			release_reg <= (others=>(others=>'0'));
			sustain_reg <= (others=>(others=>'0'));
		elsif (CLK'event and CLK='1') then
			if (STEP='1') then
				env_reg(0) <= env_reg(1);
				env_reg(1) <= env_reg(2);
				env_reg(2) <= env_next;

				attack_reg(0) <= ATTACK;
				attack_reg(1 to 8) <= attack_reg(0 to 7);
				decay_reg(0) <= DECAY;
				decay_reg(1 to 8) <= decay_reg(0 to 7);
				sustain_reg(0) <= SUSTAIN;
				sustain_reg(1 to 5) <= sustain_reg(0 to 4);
				release_reg(0) <= RELEASE_IN;
				release_reg(1 to 8) <= release_reg(0 to 7);
			end if;
		end if;
	end process;

	-- output
	ENVELOPE_NEXT <= std_logic_vector(env_next.envelope);
	DELAY_LFSR <= env_reg(0).delay_lfsr;
	TAPKEY <= env_reg(0).tapkey;

END vhdl;
