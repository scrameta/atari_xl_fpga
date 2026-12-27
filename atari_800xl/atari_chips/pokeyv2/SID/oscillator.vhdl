---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- The oscillators of the three voices, taking turns: see voices.vhdl.
-- ADJ, TEST and SYNC are those of the voice at the head.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use IEEE.STD_LOGIC_MISC.all;

ENTITY SID_oscillator IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	STEP : IN STD_LOGIC;                               -- on to the next voice, in any pass
	STEP_SYNC : IN STD_LOGIC;                          -- ... in the pass that looks for wraps
	STEP_OSC : IN STD_LOGIC;                           -- ... in the pass that adds ADJ

	ADJ : IN STD_LOGIC_VECTOR(15 downto 0);
	TEST : IN STD_LOGIC;
	SYNC : IN STD_LOGIC;

	BITS_OUT : OUT STD_LOGIC_VECTOR(11 downto 0);      -- this voice
	BITS_OUT_NEXT : OUT STD_LOGIC_VECTOR(11 downto 0); -- the voice after it: b for a, c for b, a for c
	BITS_OUT_PREV : OUT STD_LOGIC_VECTOR(11 downto 0); -- the voice before it: c for a, a for b, b for c
	LFSR_ENABLE : OUT STD_LOGIC                        -- this voice: step the noise, in the STEP_OSC pass
);
END SID_oscillator;

ARCHITECTURE vhdl OF SID_oscillator IS
	-- 0 is the head
	type osc_ring is array(0 to 2) of unsigned(23 downto 0);
	signal osc_reg : osc_ring;
	signal osc_next : osc_ring;
	signal osc_sum : unsigned(23 downto 0);
	signal osc_clear : std_logic;
	signal wrap_reg : std_logic_vector(2 downto 0);
	signal wrap_next : std_logic_vector(2 downto 0);
	type bits2_ring is array(0 to 2) of std_logic_vector(1 downto 0);
	signal lfsr_enable_shift_reg : bits2_ring;
	signal lfsr_enable_shift_next : bits2_ring;
BEGIN
	-- register
	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			osc_reg <= (others=>(others=>'0'));
			wrap_reg <= (others=>'0');
			lfsr_enable_shift_reg <= (others=>(others=>'0'));
		elsif (CLK'event and CLK='1') then
			osc_reg <= osc_next;
			wrap_reg <= wrap_next;
			lfsr_enable_shift_reg <= lfsr_enable_shift_next;
		end if;
	end process;

	osc_sum <= osc_reg(0) + resize(unsigned(ADJ),24);
	-- hard sync: in the STEP_OSC pass wrap_reg(0) is the voice before
	osc_clear <= TEST or (SYNC and wrap_reg(0));

	-- next state - count
	process(osc_reg, osc_sum, osc_clear, STEP, STEP_OSC)
	begin
		osc_next <= osc_reg;

		if (STEP='1') then
			osc_next(0) <= osc_reg(1);
			osc_next(1) <= osc_reg(2);
			if (STEP_OSC='0') then
				osc_next(2) <= osc_reg(0);
			elsif (osc_clear='1') then
				osc_next(2) <= (others=>'0');
			else
				osc_next(2) <= osc_sum;
			end if;
		end if;
	end process;

	-- next state - hard sync
	process(wrap_reg, osc_reg, osc_sum, STEP_SYNC, STEP_OSC)
	begin
		wrap_next <= wrap_reg;

		if (STEP_SYNC='1') then
			wrap_next <= wrap_reg(1 downto 0) & (osc_sum(23) and not(osc_reg(0)(23)));
		elsif (STEP_OSC='1') then
			-- c, b, a -> a, c, b -> ...
			wrap_next <= wrap_reg(1) & wrap_reg(0) & wrap_reg(2);
		end if;
	end process;

	-- next state - noise
	process(lfsr_enable_shift_reg, osc_reg, osc_sum, STEP_OSC)
	begin
		lfsr_enable_shift_next <= lfsr_enable_shift_reg;

		if (STEP_OSC='1') then
			lfsr_enable_shift_next(0) <= lfsr_enable_shift_reg(1);
			lfsr_enable_shift_next(1) <= lfsr_enable_shift_reg(2);
			lfsr_enable_shift_next(2) <= lfsr_enable_shift_reg(0)(0) & (osc_sum(19) and not(osc_reg(0)(19)));
		end if;
	end process;

	-- output
	BITS_OUT <= std_logic_vector(osc_reg(0)(23 downto 12));
	BITS_OUT_NEXT <= std_logic_vector(osc_reg(1)(23 downto 12));
	BITS_OUT_PREV <= std_logic_vector(osc_reg(2)(23 downto 12));
	LFSR_ENABLE <= lfsr_enable_shift_reg(0)(1);

END vhdl;
