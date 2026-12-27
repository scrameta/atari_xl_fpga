---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- The three voices of a SID (oscillator, wave generator, envelope), with one copy of the logic.
-- It replaces three each of SID_oscillator, SID_wavegen and SID_envelope, and gives the same
-- waves and envelopes after each ENABLE.
--
-- Each ENABLE starts 9 slots of 2 clocks: 3 passes over the voices a, b, c.
--   pass 0: note which oscillators are about to wrap (hard sync needs that of the voice before)
--   pass 1: step the oscillators and the envelopes
--   pass 2: work out the waves
-- The state is in rings: the logic is at the head, and a ring moves on by a voice at the end of a
-- slot. After whole passes voice a is at the head again. So the state of the other two voices is
-- plain registers. In the first clock of a slot the parameters of the voice are registered, in the
-- second they are used.
-- Outputs are in registers of their own, as the mixing runs all the time.
--
-- A parameter written between two ENABLEs works from the next one. (The wave of the three
-- separate generators followed e.g. the pulse width at once.) The noise shift registers aren't in
-- the ring: they step when TEST is written too.
--
-- There must be over 25 clocks between ENABLEs.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use IEEE.STD_LOGIC_MISC.all;

ENTITY SID_voices IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;
	ENABLE : IN STD_LOGIC;

	DELAYSAWTOOTH : IN STD_LOGIC;

	FREQ_A, FREQ_B, FREQ_C : IN STD_LOGIC_VECTOR(15 downto 0);
	PULSE_WIDTH_A, PULSE_WIDTH_B, PULSE_WIDTH_C : IN STD_LOGIC_VECTOR(11 downto 0);
	WAVESELECT_A, WAVESELECT_B, WAVESELECT_C : IN STD_LOGIC_VECTOR(3 downto 0);
	CONTROL_A, CONTROL_B, CONTROL_C : IN STD_LOGIC_VECTOR(3 downto 0); -- test, ring mod, sync, gate
	TEST_NEXT : IN STD_LOGIC_VECTOR(2 downto 0);       -- the test bits of c,b,a, a clock early
	ADSR_A, ADSR_B, ADSR_C : IN STD_LOGIC_VECTOR(15 downto 0); -- attack, decay, sustain, release

	-- combined waves, from flash. The address is stable from WAVE_DATA_NEEDED to WAVE_DATA_READY.
	WAVE_DATA_START : IN STD_LOGIC;                    -- takes the request, if WAVE_DATA_NEEDED
	WAVE_DATA_NEEDED : OUT STD_LOGIC;
	WAVE_DATA_OSC : OUT STD_LOGIC_VECTOR(11 downto 0);
	WAVE_DATA_SELECT : OUT STD_LOGIC_VECTOR(2 downto 0);
	WAVE_DATA_READY : IN STD_LOGIC;
	WAVE_DATA : IN STD_LOGIC_VECTOR(11 downto 0);

	WAVE_OUT_A, WAVE_OUT_B, WAVE_OUT_C : OUT STD_LOGIC_VECTOR(11 downto 0);
	ENVELOPE_A, ENVELOPE_B, ENVELOPE_C : OUT STD_LOGIC_VECTOR(7 downto 0)
);
END SID_voices;

ARCHITECTURE vhdl OF SID_voices IS
	-- sequence
	signal busy_reg : std_logic;
	signal phase_reg : std_logic;                      -- clock of the slot
	signal pass_reg : std_logic_vector(1 downto 0);
	signal voice_reg : std_logic_vector(1 downto 0);
	signal step : std_logic;                           -- last clock of a slot
	signal step_sync, step_osc, step_wave : std_logic; -- ... of pass 0, 1, 2

	-- parameters of the voice at the head
	signal freq_reg : std_logic_vector(15 downto 0);
	signal pw_reg : std_logic_vector(11 downto 0);
	signal select_reg : std_logic_vector(3 downto 0);
	signal control_reg : std_logic_vector(3 downto 0);
	signal adsr_reg : std_logic_vector(15 downto 0);

	-- oscillators: 0 is the head
	type osc_ring is array(0 to 2) of unsigned(23 downto 0);
	signal osc_reg : osc_ring;
	signal osc_sum : unsigned(23 downto 0);
	signal osc_clear : std_logic;
	signal wrap_reg : std_logic_vector(2 downto 0);
	type bits2_ring is array(0 to 2) of std_logic_vector(1 downto 0);
	signal noise_shift_reg : bits2_ring;

	-- the oscillator before its step, and whether that was over the pulse width: 3 slots later, in pass 2
	type bits13_ring is array(0 to 2) of std_logic_vector(12 downto 0);
	signal osc_old_reg : bits13_ring;
	signal osc_old : std_logic_vector(11 downto 0);
	signal osc_over_pw : std_logic;

	-- waves
	type lfsr_type is array(0 to 2) of std_logic_vector(22 downto 0);
	signal lfsr_reg : lfsr_type;
	signal lfsr_enable : std_logic_vector(2 downto 0);
	signal test_now : std_logic_vector(2 downto 0);
	type bits3_type is array(0 to 2) of std_logic_vector(3 downto 0);
	signal selects : bits3_type;
	signal lfsr_head : std_logic_vector(7 downto 0);
	type wave_type is array(0 to 2) of std_logic_vector(11 downto 0);
	signal wave_reg : wave_type;
	signal wave_head : std_logic_vector(11 downto 0);
	signal wave_next : std_logic_vector(11 downto 0);
	signal wave_write : std_logic_vector(2 downto 0);
	type count10_ring is array(0 to 2) of unsigned(9 downto 0);
	signal fade_reg : count10_ring;                    -- no wave selected: fades to zero over 2 seconds
	signal fade_next : unsigned(9 downto 0);
	signal pulse_reg : std_logic_vector(2 downto 0);
	signal pulse_head : std_logic;
	signal combined : std_logic;
	signal no_wave : std_logic;
	signal changed : std_logic;

	-- combined wave requests
	signal needed_reg : std_logic_vector(2 downto 0);
	signal rom_voice : std_logic_vector(1 downto 0);
	signal rom_voice_reg : std_logic_vector(1 downto 0);
	signal rom_osc_reg : std_logic_vector(11 downto 0);
	signal rom_select_reg : std_logic_vector(2 downto 0);
	signal rom_pulse : std_logic;
	signal rom_write : std_logic;

	-- envelopes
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
	signal tapmatch_next : std_logic;
	signal tapmatch_reg : std_logic;
	type env_type is array(0 to 2) of std_logic_vector(7 downto 0);
	signal env_out_reg : env_type;
	-- attack, decay and release work 3 ENABLEs late, sustain 2: 3 voices of each
	type delay9 is array(0 to 8) of std_logic_vector(3 downto 0);
	type delay6 is array(0 to 5) of std_logic_vector(3 downto 0);
	signal attack_reg : delay9;
	signal decay_reg : delay9;
	signal release_reg : delay9;
	signal sustain_reg : delay6;
BEGIN
	selects(0) <= WAVESELECT_A;
	selects(1) <= WAVESELECT_B;
	selects(2) <= WAVESELECT_C;
	test_now <= CONTROL_C(3) & CONTROL_B(3) & CONTROL_A(3);

	---------------------------------------------------------------------
	-- sequence
	-- a step waits for a clock when combined wave data comes in: both write wave_reg
	step <= busy_reg and phase_reg and not(WAVE_DATA_READY);
	step_sync <= step and not(pass_reg(1)) and not(pass_reg(0));
	step_osc <= step and pass_reg(0);
	step_wave <= step and pass_reg(1);

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			busy_reg <= '0';
			phase_reg <= '0';
			pass_reg <= "00";
			voice_reg <= "00";
		elsif (CLK'event and CLK='1') then
			if (busy_reg='0') then
				busy_reg <= ENABLE;
				phase_reg <= '0';
			elsif (phase_reg='0') then
				phase_reg <= '1';
			elsif (step='1') then
				phase_reg <= '0';
				if (voice_reg="10") then
					voice_reg <= "00";
					pass_reg <= pass_reg(0) & not(or_reduce(pass_reg)); -- 00, 01, 10
					busy_reg <= not(pass_reg(1));
				else
					voice_reg <= voice_reg(0) & not(voice_reg(0));      -- 00, 01, 10
				end if;
			end if;
		end if;
	end process;

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			freq_reg <= (others=>'0');
			pw_reg <= (others=>'0');
			select_reg <= (others=>'0');
			control_reg <= (others=>'0');
			adsr_reg <= (others=>'0');
		elsif (CLK'event and CLK='1') then
			case voice_reg is
			when "00" =>
				freq_reg <= FREQ_A;
				pw_reg <= PULSE_WIDTH_A;
				select_reg <= WAVESELECT_A;
				control_reg <= CONTROL_A;
				adsr_reg <= ADSR_A;
			when "01" =>
				freq_reg <= FREQ_B;
				pw_reg <= PULSE_WIDTH_B;
				select_reg <= WAVESELECT_B;
				control_reg <= CONTROL_B;
				adsr_reg <= ADSR_B;
			when others =>
				freq_reg <= FREQ_C;
				pw_reg <= PULSE_WIDTH_C;
				select_reg <= WAVESELECT_C;
				control_reg <= CONTROL_C;
				adsr_reg <= ADSR_C;
			end case;
		end if;
	end process;

	---------------------------------------------------------------------
	-- oscillators
	osc_sum <= osc_reg(0) + resize(unsigned(freq_reg),24);
	-- wrap_reg(0) is the voice before in pass 1: c for a, a for b, b for c
	osc_clear <= control_reg(3) or (control_reg(1) and wrap_reg(0));
	osc_over_pw <= '1' when osc_reg(0)(23 downto 12) > unsigned(pw_reg) else '0';

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			osc_reg <= (others=>(others=>'0'));
			wrap_reg <= (others=>'0');
			noise_shift_reg <= (others=>(others=>'0'));
			osc_old_reg <= (others=>(others=>'0'));
		elsif (CLK'event and CLK='1') then
			if (step='1') then
				osc_reg(0) <= osc_reg(1);
				osc_reg(1) <= osc_reg(2);
				if (step_osc='0') then
					osc_reg(2) <= osc_reg(0);
				elsif (osc_clear='1') then
					osc_reg(2) <= (others=>'0');
				else
					osc_reg(2) <= osc_sum;
				end if;

				osc_old_reg(0) <= osc_over_pw & std_logic_vector(osc_reg(0)(23 downto 12));
				osc_old_reg(1) <= osc_old_reg(0);
				osc_old_reg(2) <= osc_old_reg(1);
			end if;

			if (step_sync='1') then
				wrap_reg <= wrap_reg(1 downto 0) & (osc_sum(23) and not(osc_reg(0)(23)));
			elsif (step_osc='1') then
				-- c, b, a -> a, c, b -> ...
				wrap_reg <= wrap_reg(1) & wrap_reg(0) & wrap_reg(2);
			end if;

			if (step_osc='1') then
				noise_shift_reg(0) <= noise_shift_reg(1);
				noise_shift_reg(1) <= noise_shift_reg(2);
				noise_shift_reg(2) <= noise_shift_reg(0)(0) & (osc_sum(19) and not(osc_reg(0)(19)));
			end if;
		end if;
	end process;
	osc_old <= osc_old_reg(2)(11 downto 0);

	---------------------------------------------------------------------
	-- noise
	--23 bit lfsr, bit0=bit22 xor bit17
	-- if noise and anything else then lfsr feedback is 0, test bit can refill it
	--outputs:  20, 18, 14, 11, 9, 5, 2 and 0
	--updated on bit 19 0->1 transition, two ENABLEs later
	--ref(decap):https://sourceforge.net/p/sidplay-residfp/wiki/SID%20internals%20-%20Noise%20Generator/
	noise : for v in 0 to 2 generate
		lfsr_enable(v) <= (test_now(v) xor TEST_NEXT(v)) or
			(step_osc and (noise_shift_reg(0)(1) or control_reg(3))) when unsigned(voice_reg)=v else
			(test_now(v) xor TEST_NEXT(v));

		process(CLK, RESET_N)
		begin
			if (RESET_N='0') then
				lfsr_reg(v) <= (others=>'1');
			elsif (CLK'event and CLK='1') then
				if (lfsr_enable(v)='1') then
					lfsr_reg(v) <= lfsr_reg(v)(21 downto 0) &
						((TEST_NEXT(v) or (lfsr_reg(v)(22) xor lfsr_reg(v)(17))) and
						 not(or_reduce(selects(v)(2 downto 0)) and selects(v)(3)));
				end if;
			end if;
		end process;
	end generate;

	process(voice_reg, lfsr_reg, wave_reg)
		variable l : std_logic_vector(22 downto 0);
	begin
		case voice_reg is
		when "00" =>
			l := lfsr_reg(0);
			wave_head <= wave_reg(0);
		when "01" =>
			l := lfsr_reg(1);
			wave_head <= wave_reg(1);
		when others =>
			l := lfsr_reg(2);
			wave_head <= wave_reg(2);
		end case;
		lfsr_head <= l(20)&l(18)&l(14)&l(11)&l(9)&l(5)&l(2)&l(0);
	end process;

	---------------------------------------------------------------------
	-- waves (pass 2: the oscillators have stepped)
	combined <=  --NPST   (?ST) or PS or PT
		not(select_reg(3)) and
		((select_reg(0) and select_reg(1)) or (select_reg(2) and (select_reg(0) or select_reg(1))));
	no_wave <= not(or_reduce(select_reg));
	changed <= '1' when osc_old /= std_logic_vector(osc_reg(0)(23 downto 12)) else '0';
	-- rises with the oscillator, falls a cycle later
	pulse_head <= osc_over_pw or osc_old_reg(2)(12) or control_reg(3);

	process(no_wave, wave_head, fade_reg, select_reg, control_reg, osc_reg, osc_old, lfsr_head, pulse_head, DELAYSAWTOOTH,
		WAVE_DATA_READY, WAVE_DATA, rom_pulse)
		variable osc_sawtooth : std_logic_vector(11 downto 0);
		variable triangle_xor : std_logic;
		variable osc_xored : std_logic_vector(10 downto 0);
		variable w : std_logic_vector(11 downto 0);
	begin
		--ref: https://sourceforge.net/p/sidplay-residfp/wiki/SID%20internals%20-%20Triangle%20Waveform/
		if (DELAYSAWTOOTH='1') then
			osc_sawtooth := osc_old;
		else
			osc_sawtooth := std_logic_vector(osc_reg(0)(23 downto 12));
		end if;

		-- osc_reg(2) is the voice before: c for a, a for b, b for c
		triangle_xor := not(select_reg(1)) and                      -- sawtooth on->disable invert
			((not(control_reg(2)) and osc_sawtooth(11)) or              -- not ringmod ->msb makes it invert
			(control_reg(2) and (osc_sawtooth(11) xnor osc_reg(2)(23)))); -- ringmod -> both 0 or 1 -> invert
		for i in 0 to 10 loop
			osc_xored(i) := osc_sawtooth(i) xor triangle_xor;
		end loop;

		w := (others=>'0');
		if (select_reg(3)='1') then
			w(11 downto 4) := lfsr_head;
		end if;
		if (select_reg(2)='1' and pulse_head='1') then
			w := (others=>'1');
		end if;
		if (select_reg(1)='1') then
			w := w or (osc_sawtooth(11) & osc_xored);
		end if;
		if (select_reg(0)='1') then
			w := w or (osc_xored & '0');
		end if;

		if (no_wave='1') then
			-- only written when it fades a step
			w := (others=>'0');
			if (or_reduce(wave_head)='1') then
				w := std_logic_vector(unsigned(wave_head)-1);
			end if;
		end if;

		-- a combined wave: transistors drive against each other with different resistances, which
		-- gives a corrupt wave. It is in flash; the pulse wave gates it.
		if (WAVE_DATA_READY='1') then
			for i in 0 to 11 loop
				w(i) := WAVE_DATA(i) and rom_pulse;
			end loop;
		end if;

		wave_next <= w;
	end process;

	process(fade_reg, no_wave)
		variable inc : unsigned(9 downto 0);
	begin
		inc := (others=>'0');
		inc(0) := no_wave;
		fade_next <= ((fade_reg(0)(9) and not(no_wave)) & fade_reg(0)(8 downto 0)) + inc;
	end process;

	wavewrite : for v in 0 to 2 generate
		wave_write(v) <= rom_write when (WAVE_DATA_READY='1' and unsigned(rom_voice_reg)=v) else
			step_wave and not(combined) and (not(no_wave) or fade_reg(0)(9)) when (WAVE_DATA_READY='0' and unsigned(voice_reg)=v) else
			'0';

		process(CLK, RESET_N)
		begin
			if (RESET_N='0') then
				wave_reg(v) <= (others=>'0');
				pulse_reg(v) <= '0';
				needed_reg(v) <= '0';
			elsif (CLK'event and CLK='1') then
				if (wave_write(v)='1') then
					wave_reg(v) <= wave_next;
				end if;
				if (step_wave='1' and unsigned(voice_reg)=v) then
					pulse_reg(v) <= pulse_head;
					needed_reg(v) <= combined and (needed_reg(v) or changed);
				elsif (WAVE_DATA_READY='1' and unsigned(rom_voice_reg)=v) then
					needed_reg(v) <= '0';
				end if;
			end if;
		end process;
	end generate;

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			fade_reg <= (others=>(others=>'0'));
		elsif (CLK'event and CLK='1') then
			if (step_wave='1') then
				fade_reg(0) <= fade_reg(1);
				fade_reg(1) <= fade_reg(2);
				fade_reg(2) <= fade_next;
			end if;
		end if;
	end process;

	---------------------------------------------------------------------
	-- combined waves: one request at a time, taken when the rings are at rest
	rom_voice <= "10" when needed_reg(2)='1' else "01" when needed_reg(1)='1' else "00";
	WAVE_DATA_NEEDED <= or_reduce(needed_reg) and not(busy_reg);

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			rom_voice_reg <= "00";
			rom_osc_reg <= (others=>'0');
			rom_select_reg <= (others=>'0');
		elsif (CLK'event and CLK='1') then
			if (WAVE_DATA_START='1') then
				rom_voice_reg <= rom_voice;
				case rom_voice is
				when "00" =>
					rom_osc_reg <= std_logic_vector(osc_reg(0)(23 downto 12));
					rom_select_reg <= WAVESELECT_A(2 downto 0);
				when "01" =>
					rom_osc_reg <= std_logic_vector(osc_reg(1)(23 downto 12));
					rom_select_reg <= WAVESELECT_B(2 downto 0);
				when others =>
					rom_osc_reg <= std_logic_vector(osc_reg(2)(23 downto 12));
					rom_select_reg <= WAVESELECT_C(2 downto 0);
				end case;
			end if;
		end if;
	end process;
	WAVE_DATA_OSC <= rom_osc_reg;
	WAVE_DATA_SELECT <= rom_select_reg;

	process(rom_voice_reg, pulse_reg, needed_reg, rom_select_reg)
	begin
		-- needed_reg is 0 if the wave was changed to a plain one since
		case rom_voice_reg is
		when "00" =>
			rom_pulse <= pulse_reg(0) or not(rom_select_reg(2));
			rom_write <= needed_reg(0);
		when "01" =>
			rom_pulse <= pulse_reg(1) or not(rom_select_reg(2));
			rom_write <= needed_reg(1);
		when others =>
			rom_pulse <= pulse_reg(2) or not(rom_select_reg(2));
			rom_write <= needed_reg(2);
		end case;
	end process;

	---------------------------------------------------------------------
	-- envelopes (pass 1)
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
	process(env_reg)
		variable tomatch : std_logic_Vector(14 downto 0);
	begin
		case env_reg(0).tapkey is
		when "0000" =>
			tomatch := "111111100000000"; --8
		when "0001" =>
			tomatch := "000000000000110"; --31
		when "0010" =>
			tomatch := "000000000111100"; --62
		when "0011" =>
			tomatch := "000001100110000"; --94
		when "0100" =>
			tomatch := "010000011000000"; --148
		when "0101" =>
			tomatch := "110011101010101"; --219
		when "0110" =>
			tomatch := "011100000000000"; --266
		when "0111" =>
			tomatch := "101000000001110"; --312
		when "1000" =>
			tomatch := "001001000010010"; --391
		when "1001" =>
			tomatch := "000001000100010"; --976
		when "1010" =>
			tomatch := "001100001001000"; --1953
		when "1011" =>
			tomatch := "101100110111000"; --3125
		when "1100" =>
			tomatch := "011100001000000"; --3906
		when "1101" =>
			tomatch := "111011111100010"; --11719
		when "1110" =>
			tomatch := "111011000100101"; --19531
		when others =>
			tomatch := "000101010010011"; --31250
		end case;

		tapmatch_next <= '0';
		if (tomatch = env_reg(0).delay_lfsr) then
			tapmatch_next <= '1';
		end if;
	end process;

	process(env_reg, tapmatch_reg, control_reg, attack_reg, decay_reg, release_reg, sustain_reg)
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

		n.gate := control_reg(0) & e.gate(1);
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
		if (tapmatch_reg='1') then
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
		exptapmatching := tapmatch_reg and (no_delay or e.r0);
		if (e.exptapmatch = exptap and no_delay='0') then
			exptapmatching := '1';
		end if;

		if (exptapmatching='1') then
			n.expdelay_lfsr := (others=>'1');
		elsif (tapmatch_reg='1') then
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
			env_out_reg <= (others=>(others=>'0'));
			tapmatch_reg <= '0';
			attack_reg <= (others=>(others=>'0'));
			decay_reg <= (others=>(others=>'0'));
			release_reg <= (others=>(others=>'0'));
			sustain_reg <= (others=>(others=>'0'));
		elsif (CLK'event and CLK='1') then
			tapmatch_reg <= tapmatch_next;
			if (step_osc='1') then
				env_reg(0) <= env_reg(1);
				env_reg(1) <= env_reg(2);
				env_reg(2) <= env_next;

				attack_reg(0) <= adsr_reg(15 downto 12);
				attack_reg(1 to 8) <= attack_reg(0 to 7);
				decay_reg(0) <= adsr_reg(11 downto 8);
				decay_reg(1 to 8) <= decay_reg(0 to 7);
				sustain_reg(0) <= adsr_reg(7 downto 4);
				sustain_reg(1 to 5) <= sustain_reg(0 to 4);
				release_reg(0) <= adsr_reg(3 downto 0);
				release_reg(1 to 8) <= release_reg(0 to 7);

				case voice_reg is
				when "00" =>
					env_out_reg(0) <= std_logic_vector(env_next.envelope);
				when "01" =>
					env_out_reg(1) <= std_logic_vector(env_next.envelope);
				when others =>
					env_out_reg(2) <= std_logic_vector(env_next.envelope);
				end case;
			end if;
		end if;
	end process;

	-- output
	WAVE_OUT_A <= wave_reg(0);
	WAVE_OUT_B <= wave_reg(1);
	WAVE_OUT_C <= wave_reg(2);
	ENVELOPE_A <= env_out_reg(0);
	ENVELOPE_B <= env_out_reg(1);
	ENVELOPE_C <= env_out_reg(2);

END vhdl;
