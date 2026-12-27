---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- The wave generators of the three voices, taking turns: see voices.vhdl.
-- The inputs are those of the voice at the head, but for the vectors with a bit per voice (a is bit 0).
--
-- See: https://sourceforge.net/p/sidplay-residfp/wiki/SID%20internals/
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use IEEE.STD_LOGIC_MISC.all;

ENTITY SID_wavegen IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	VOICE : IN STD_LOGIC_VECTOR(1 downto 0);           -- the voice at the head
	STEP : IN STD_LOGIC;                               -- on to the next voice, in any pass
	STEP_OSC : IN STD_LOGIC;                           -- ... in the pass that steps the oscillators
	STEP_WAVE : IN STD_LOGIC;                          -- ... in the pass after it, that makes the waves

	DELAYSAWTOOTH : IN STD_LOGIC;
	RINGMOD : IN STD_LOGIC;
	RINGMOD_OSC_MSB : IN STD_LOGIC;
	TEST : IN STD_LOGIC;
	LFSR_ENABLE : IN STD_LOGIC;
	OSC_IN : IN STD_LOGIC_VECTOR(11 downto 0);
	PULSE_WIDTH_IN : IN STD_LOGIC_VECTOR(11 downto 0);
	WAVESELECT_IN : IN STD_LOGIC_VECTOR(3 downto 0);

	-- the noise also steps when TEST is written, so has these for each voice
	WAVESELECT_A, WAVESELECT_B, WAVESELECT_C : IN STD_LOGIC_VECTOR(3 downto 0);
	TEST_NEXT : IN STD_LOGIC_VECTOR(2 downto 0);
	TEST_CHANGING : IN STD_LOGIC_VECTOR(2 downto 0);

	-- combined waves
	WAVE_DATA_NEEDED : OUT STD_LOGIC_VECTOR(2 downto 0);
	WAVE_DATA_VOICE : IN STD_LOGIC_VECTOR(1 downto 0); -- whose data it is
	WAVE_DATA_PULSE : IN STD_LOGIC;                    -- the combination has the pulse wave
	WAVE_DATA_READY : IN STD_LOGIC;
	WAVE_DATA : IN STD_LOGIC_VECTOR(11 downto 0);

	WAVE_OUT_A, WAVE_OUT_B, WAVE_OUT_C : OUT STD_LOGIC_VECTOR(11 downto 0)
);
END SID_wavegen;

ARCHITECTURE vhdl OF SID_wavegen IS
	-- the oscillator before its step, and whether that was over the pulse width: 3 slots later, in the wave pass
	type bits13_ring is array(0 to 2) of std_logic_vector(12 downto 0);
	signal osc_old_reg : bits13_ring;
	signal osc_old_next : bits13_ring;
	signal osc_old : std_logic_vector(11 downto 0);
	signal osc_over_pw : std_logic;

	-- waves
	type lfsr_type is array(0 to 2) of std_logic_vector(22 downto 0);
	signal lfsr_reg : lfsr_type;
	signal lfsr_next : lfsr_type;
	type bits3_type is array(0 to 2) of std_logic_vector(3 downto 0);
	signal selects : bits3_type;
	signal lfsr_head : std_logic_vector(7 downto 0);
	type wave_type is array(0 to 2) of std_logic_vector(11 downto 0);
	signal wave_reg : wave_type;
	signal wave_head : std_logic_vector(11 downto 0);
	signal wave_next : wave_type;
	signal wave_new : std_logic_vector(11 downto 0);
	type count10_ring is array(0 to 2) of unsigned(9 downto 0);
	signal fade_reg : count10_ring;                    -- no wave selected: fades to zero over 2 seconds
	signal fade_next : count10_ring;
	signal pulse_reg : std_logic_vector(2 downto 0);
	signal pulse_next : std_logic_vector(2 downto 0);
	signal pulse_head : std_logic;
	signal combined : std_logic;
	signal no_wave : std_logic;
	signal changed : std_logic;
	signal needed_reg : std_logic_vector(2 downto 0);
	signal needed_next : std_logic_vector(2 downto 0);
	signal rom_pulse : std_logic;
	signal rom_write : std_logic;
BEGIN
	-- register
	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			osc_old_reg <= (others=>(others=>'0'));
			lfsr_reg <= (others=>(others=>'1'));
			wave_reg <= (others=>(others=>'0'));
			fade_reg <= (others=>(others=>'0'));
			pulse_reg <= (others=>'0');
			needed_reg <= (others=>'0');
		elsif (CLK'event and CLK='1') then
			osc_old_reg <= osc_old_next;
			lfsr_reg <= lfsr_next;
			wave_reg <= wave_next;
			fade_reg <= fade_next;
			pulse_reg <= pulse_next;
			needed_reg <= needed_next;
		end if;
	end process;

	selects(0) <= WAVESELECT_A;
	selects(1) <= WAVESELECT_B;
	selects(2) <= WAVESELECT_C;

	---------------------------------------------------------------------
	-- pulse comparator
	osc_over_pw <= '1' when unsigned(OSC_IN) > unsigned(PULSE_WIDTH_IN) else '0';

	process(osc_old_reg, osc_over_pw, OSC_IN, STEP)
	begin
		osc_old_next <= osc_old_reg;

		if (STEP='1') then
			osc_old_next(0) <= osc_over_pw & OSC_IN;
			osc_old_next(1) <= osc_old_reg(0);
			osc_old_next(2) <= osc_old_reg(1);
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
	process(lfsr_reg, selects, TEST_CHANGING, TEST_NEXT, STEP_OSC, LFSR_ENABLE, TEST, VOICE)
		variable lfsr_step : std_logic;
		variable noise_and_others : std_logic;
	begin
		lfsr_next <= lfsr_reg;

		for v in 0 to 2 loop
			lfsr_step := TEST_CHANGING(v);
			if (unsigned(VOICE)=v) then
				lfsr_step := TEST_CHANGING(v) or (STEP_OSC and (LFSR_ENABLE or TEST));
			end if;

			if (lfsr_step='1') then
				noise_and_others := or_reduce(selects(v)(2 downto 0)) and selects(v)(3);

				lfsr_next(v)(0) <= (TEST_NEXT(v) or (lfsr_reg(v)(22) xor lfsr_reg(v)(17))) and not(noise_and_others);
				lfsr_next(v)(22 downto 1) <= lfsr_reg(v)(21 downto 0);
			end if;
		end loop;
	end process;

	process(VOICE, lfsr_reg, wave_reg)
		variable l : std_logic_vector(22 downto 0);
	begin
		case VOICE is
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
		not(WAVESELECT_IN(3)) and
		((WAVESELECT_IN(0) and WAVESELECT_IN(1)) or (WAVESELECT_IN(2) and (WAVESELECT_IN(0) or WAVESELECT_IN(1))));
	no_wave <= not(or_reduce(WAVESELECT_IN));
	changed <= '1' when osc_old /= OSC_IN else '0';
	-- rises with the oscillator, falls a cycle later
	pulse_head <= osc_over_pw or osc_old_reg(2)(12) or TEST;

	process(no_wave, wave_head, WAVESELECT_IN, TEST, RINGMOD, RINGMOD_OSC_MSB, OSC_IN, osc_old, lfsr_head, pulse_head, DELAYSAWTOOTH,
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
			osc_sawtooth := OSC_IN;
		end if;

		-- ringmod takes the voice before: c for a, a for b, b for c
		triangle_xor := not(WAVESELECT_IN(1)) and                      -- sawtooth on->disable invert
			((not(RINGMOD) and osc_sawtooth(11)) or              -- not ringmod ->msb makes it invert
			(RINGMOD and (osc_sawtooth(11) xnor RINGMOD_OSC_MSB))); -- ringmod -> both 0 or 1 -> invert
		for i in 0 to 10 loop
			osc_xored(i) := osc_sawtooth(i) xor triangle_xor;
		end loop;

		w := (others=>'0');
		if (WAVESELECT_IN(3)='1') then
			w(11 downto 4) := lfsr_head;
		end if;
		if (WAVESELECT_IN(2)='1' and pulse_head='1') then
			w := (others=>'1');
		end if;
		if (WAVESELECT_IN(1)='1') then
			w := w or (osc_sawtooth(11) & osc_xored);
		end if;
		if (WAVESELECT_IN(0)='1') then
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

		wave_new <= w;
	end process;

	process(fade_reg, no_wave, STEP_WAVE)
		variable inc : unsigned(9 downto 0);
	begin
		fade_next <= fade_reg;

		inc := (others=>'0');
		inc(0) := no_wave;

		if (STEP_WAVE='1') then
			fade_next(0) <= fade_reg(1);
			fade_next(1) <= fade_reg(2);
			fade_next(2) <= ((fade_reg(0)(9) and not(no_wave)) & fade_reg(0)(8 downto 0)) + inc;
		end if;
	end process;

	process(wave_reg, wave_new, combined, no_wave, fade_reg, rom_write, STEP_WAVE, VOICE, WAVE_DATA_READY, WAVE_DATA_VOICE)
	begin
		wave_next <= wave_reg;

		for v in 0 to 2 loop
			if (WAVE_DATA_READY='1') then
				if (unsigned(WAVE_DATA_VOICE)=v and rom_write='1') then
					wave_next(v) <= wave_new;
				end if;
			elsif (unsigned(VOICE)=v) then
				if (STEP_WAVE='1' and combined='0' and (no_wave='0' or fade_reg(0)(9)='1')) then
					wave_next(v) <= wave_new;
				end if;
			end if;
		end loop;
	end process;

	process(pulse_reg, needed_reg, pulse_head, combined, changed, STEP_WAVE, VOICE, WAVE_DATA_READY, WAVE_DATA_VOICE)
	begin
		pulse_next <= pulse_reg;
		needed_next <= needed_reg;

		for v in 0 to 2 loop
			if (STEP_WAVE='1' and unsigned(VOICE)=v) then
				pulse_next(v) <= pulse_head;
				needed_next(v) <= combined and (needed_reg(v) or changed);
			elsif (WAVE_DATA_READY='1' and unsigned(WAVE_DATA_VOICE)=v) then
				needed_next(v) <= '0';
			end if;
		end loop;
	end process;

	-- the voice that combined wave data is for
	process(WAVE_DATA_VOICE, pulse_reg, needed_reg, WAVE_DATA_PULSE)
	begin
		-- needed_reg is 0 if the wave was changed to a plain one since
		case WAVE_DATA_VOICE is
		when "00" =>
			rom_pulse <= pulse_reg(0) or not(WAVE_DATA_PULSE);
			rom_write <= needed_reg(0);
		when "01" =>
			rom_pulse <= pulse_reg(1) or not(WAVE_DATA_PULSE);
			rom_write <= needed_reg(1);
		when others =>
			rom_pulse <= pulse_reg(2) or not(WAVE_DATA_PULSE);
			rom_write <= needed_reg(2);
		end case;
	end process;

	-- output
	WAVE_DATA_NEEDED <= needed_reg;
	WAVE_OUT_A <= wave_reg(0);
	WAVE_OUT_B <= wave_reg(1);
	WAVE_OUT_C <= wave_reg(2);

END vhdl;
