---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- The three voices of a SID, which take turns to use one SID_oscillator, SID_wavegen and
-- SID_envelope. This has the sequence, the parameters of the voice whose turn it is, and the
-- requests for combined waves.
--
-- Each ENABLE starts 9 slots of 2 clocks: 3 passes over the voices a, b, c.
--   pass 0: note which oscillators are about to wrap (hard sync needs that of the voice before)
--   pass 1: step the oscillators and the envelopes
--   pass 2: work out the waves
-- The state of the voices is in rings, in those entities: the logic is at the head, and a ring
-- moves on by a voice at the end of a slot. After whole passes voice a is at the head again. So the
-- state of the other two voices is plain registers. In the first clock of a slot the parameters of
-- the voice are registered, in the second they are used.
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

	-- oscillators
	signal osc_head : std_logic_vector(11 downto 0);
	signal osc_after : std_logic_vector(11 downto 0);
	signal osc_before : std_logic_vector(11 downto 0);
	signal osc_lfsr_enable : std_logic;

	-- noise
	signal test_changing : std_logic_vector(2 downto 0);

	-- combined wave requests
	signal needed : std_logic_vector(2 downto 0);
	signal rom_voice : std_logic_vector(1 downto 0);
	signal rom_voice_reg : std_logic_vector(1 downto 0);
	signal rom_osc_reg : std_logic_vector(11 downto 0);
	signal rom_select_reg : std_logic_vector(2 downto 0);

	-- envelopes
	signal envelope_next : std_logic_vector(7 downto 0);
	signal delay_lfsr : std_logic_vector(14 downto 0);
	signal tapkey : std_logic_vector(3 downto 0);
	signal tapmatch : std_logic;
	type env_type is array(0 to 2) of std_logic_vector(7 downto 0);
	signal env_out_reg : env_type;
BEGIN
	---------------------------------------------------------------------
	-- sequence
	-- a step waits for a clock when combined wave data comes in: both write the wave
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
	-- oscillator (passes 0 and 1)
	osc : entity work.SID_oscillator
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		STEP => step,
		STEP_SYNC => step_sync,
		STEP_OSC => step_osc,

		ADJ => freq_reg,
		TEST => control_reg(3),
		SYNC => control_reg(1),

		BITS_OUT => osc_head,
		BITS_OUT_NEXT => osc_after,
		BITS_OUT_PREV => osc_before,
		LFSR_ENABLE => osc_lfsr_enable
	);

	---------------------------------------------------------------------
	-- envelope (pass 1)
	envelope : entity work.SID_envelope
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		STEP => step_osc,

		TAPMATCH => tapmatch,

		ATTACK => adsr_reg(15 downto 12),
		DECAY => adsr_reg(11 downto 8),
		SUSTAIN => adsr_reg(7 downto 4),
		RELEASE_IN => adsr_reg(3 downto 0),

		GATE => control_reg(0),

		ENVELOPE_NEXT => envelope_next,
		DELAY_LFSR => delay_lfsr,
		TAPKEY => tapkey
	);

	envelope_tapmatcher : entity work.SID_envelope_tapmatch
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		DELAY_LFSR => delay_lfsr,
		TAPKEY => tapkey,

		TAPMATCH => tapmatch
	);

	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			env_out_reg <= (others=>(others=>'0'));
		elsif (CLK'event and CLK='1') then
			if (step_osc='1') then
				case voice_reg is
				when "00" =>
					env_out_reg(0) <= envelope_next;
				when "01" =>
					env_out_reg(1) <= envelope_next;
				when others =>
					env_out_reg(2) <= envelope_next;
				end case;
			end if;
		end if;
	end process;

	---------------------------------------------------------------------
	-- wave generator (pass 2, when the oscillators have stepped)
	test_changing <= TEST_NEXT xor (CONTROL_C(3) & CONTROL_B(3) & CONTROL_A(3));

	wavegen : entity work.SID_wavegen
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		VOICE => voice_reg,
		STEP => step,
		STEP_OSC => step_osc,
		STEP_WAVE => step_wave,

		DELAYSAWTOOTH => DELAYSAWTOOTH,
		RINGMOD => control_reg(2),
		RINGMOD_OSC_MSB => osc_before(11),
		TEST => control_reg(3),
		LFSR_ENABLE => osc_lfsr_enable,
		OSC_IN => osc_head,
		PULSE_WIDTH_IN => pw_reg,
		WAVESELECT_IN => select_reg,

		WAVESELECT_A => WAVESELECT_A,
		WAVESELECT_B => WAVESELECT_B,
		WAVESELECT_C => WAVESELECT_C,
		TEST_NEXT => TEST_NEXT,
		TEST_CHANGING => test_changing,

		WAVE_DATA_NEEDED => needed,
		WAVE_DATA_VOICE => rom_voice_reg,
		WAVE_DATA_PULSE => rom_select_reg(2),
		WAVE_DATA_READY => WAVE_DATA_READY,
		WAVE_DATA => WAVE_DATA,

		WAVE_OUT_A => WAVE_OUT_A,
		WAVE_OUT_B => WAVE_OUT_B,
		WAVE_OUT_C => WAVE_OUT_C
	);

	---------------------------------------------------------------------
	-- combined waves: one request at a time, taken when the rings are at rest
	rom_voice <= "10" when needed(2)='1' else "01" when needed(1)='1' else "00";
	WAVE_DATA_NEEDED <= or_reduce(needed) and not(busy_reg);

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
					rom_osc_reg <= osc_head;
					rom_select_reg <= WAVESELECT_A(2 downto 0);
				when "01" =>
					rom_osc_reg <= osc_after;
					rom_select_reg <= WAVESELECT_B(2 downto 0);
				when others =>
					rom_osc_reg <= osc_before;
					rom_select_reg <= WAVESELECT_C(2 downto 0);
				end case;
			end if;
		end if;
	end process;
	WAVE_DATA_OSC <= rom_osc_reg;
	WAVE_DATA_SELECT <= rom_select_reg;

	-- output
	ENVELOPE_A <= env_out_reg(0);
	ENVELOPE_B <= env_out_reg(1);
	ENVELOPE_C <= env_out_reg(2);

END vhdl;
