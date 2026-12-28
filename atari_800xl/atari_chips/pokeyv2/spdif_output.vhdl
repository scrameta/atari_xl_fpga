---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.CommonFunctions.all;

-- Digital audio output: low pass filter, then S/PDIF
ENTITY spdif_output IS
PORT
(
	CLK : IN STD_LOGIC;
	CLK6144 : IN STD_LOGIC; -- 128x Fsample (6.144MHz for 48K samplerate)
	ENABLE_179 : IN STD_LOGIC;

	AUDIO_LEFT : IN SIGNED(15 downto 0);
	AUDIO_RIGHT : IN SIGNED(15 downto 0);

	SPDIF_OUT : OUT STD_LOGIC
);
END spdif_output;

ARCHITECTURE vhdl OF spdif_output IS
	signal left_filtered : unsigned(15 downto 0);
	signal right_filtered : unsigned(15 downto 0);

	signal left_padded : std_logic_vector(23 downto 0);
	signal right_padded : std_logic_vector(23 downto 0);
BEGIN
	filter_left : entity work.simple_low_pass_filter
	PORT MAP
	(
		CLK => CLK,
		AUDIO_IN => signed_to_unsigned(AUDIO_LEFT),
		SAMPLE_IN => ENABLE_179,
		AUDIO_OUT => left_filtered
	);

	filter_right : entity work.simple_low_pass_filter
	PORT MAP
	(
		CLK => CLK,
		AUDIO_IN => signed_to_unsigned(AUDIO_RIGHT),
		SAMPLE_IN => ENABLE_179,
		AUDIO_OUT => right_filtered
	);

	left_padded <= std_logic_vector(unsigned_to_signed(left_filtered)) & x"00";
	right_padded <= std_logic_vector(unsigned_to_signed(right_filtered)) & x"00";

	---- todo: clock domain crossing!
	spdif : entity work.spdif_transmitter
	PORT MAP
	(
		bit_clock => CLK6144,
		left_in => left_padded,
		right_in => right_padded,
		spdif_out => SPDIF_OUT
	);

END vhdl;
