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
use work.AudioTypes.all;
use work.CommonFunctions.all;

-- The sigma delta DACs of the four audio outputs.
-- They deliberately run from two unsynchronised clocks: on the same clock neighbours beat against
-- each other, which gave a whistle.
ENTITY audio_dacs IS
GENERIC
(
	IMPLEMENTATION : integer := 2; -- 4 is dithered 2nd order (recommended if it fits), 2 is 2nd order without dithering
	LOWPASS : integer := 0;
	enable_audout2 : integer := 1; -- 0: no output 1
	audout2_on_audout3 : integer := 0 -- 1: output 2 plays channel 1
);
PORT
(
	CLK : IN STD_LOGIC;
	CLK116 : IN STD_LOGIC;
	CLK106 : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;
	ENABLE_179 : IN STD_LOGIC;

	AUDIO_IN : IN SIGNED_AUDIO_TYPE(3 downto 0);
	CHANNEL_EN : IN STD_LOGIC_VECTOR(3 downto 0);

	AUDIO_OUT : OUT STD_LOGIC_VECTOR(3 downto 0)
);
END audio_dacs;

ARCHITECTURE vhdl OF audio_dacs IS
	type DITHER_TYPE is array(3 downto 0) of std_logic_vector(15 downto 0);
	signal dither : DITHER_TYPE;

	signal dac_in : UNSIGNED_AUDIO_TYPE(3 downto 0);
	signal dac_out : std_logic_vector(3 downto 0);
BEGIN
	-- sigma delta dither shared component (used in impl 4)
	dac_dithergen : entity work.sigmadelta_dither
	PORT MAP
	(
		RESET_N => RESET_N,
		CLK => CLK,
		ENABLE => ENABLE_179,
		DITHER_OUT1 => dither(0),
		DITHER_OUT2 => dither(1),
		DITHER_OUT3 => dither(2),
		DITHER_OUT4 => dither(3)
	);

	--approx line level by using 5V/4 -> ok 1.25V, should be ok approx
	dac_in(0) <= signed_to_unsigned(AUDIO_IN(0));
	dac_in(1) <= signed_to_unsigned(AUDIO_IN(1));
	dac_in(2) <= signed_to_unsigned(AUDIO_IN(2-audout2_on_audout3));
	dac_in(3) <= signed_to_unsigned(AUDIO_IN(3));

	dacs_116 : for i in 0 to 1 generate
		dac : entity work.filtered_sigmadelta
		GENERIC MAP
		(
			IMPLEMENTATION => IMPLEMENTATION,
			LOWPASS => LOWPASS
		)
		PORT MAP
		(
			RESET_N => RESET_N,
			CLK => CLK,
			CLK2 => CLK116,
			ENABLE_179 => ENABLE_179,
			DITHER_IN => dither(2*i),
			AUDIN => dac_in(2*i),
			AUDOUT => dac_out(2*i)
		);
	end generate dacs_116;

	dacs_106 : for i in 0 to 1 generate
		dac_on : if i=1 or enable_audout2=1 generate
			dac : entity work.filtered_sigmadelta
			GENERIC MAP
			(
				IMPLEMENTATION => IMPLEMENTATION,
				LOWPASS => LOWPASS
			)
			PORT MAP
			(
				RESET_N => RESET_N,
				CLK => CLK,
				CLK2 => CLK106,
				ENABLE_179 => ENABLE_179,
				DITHER_IN => dither(2*i+1),
				AUDIN => dac_in(2*i+1),
				AUDOUT => dac_out(2*i+1)
			);
		end generate dac_on;

		dac_off : if i=0 and enable_audout2=0 generate
			dac_out(2*i+1) <= '0';
		end generate dac_off;
	end generate dacs_106;

	-- output
	AUDIO_OUT <= dac_out and CHANNEL_EN;

END vhdl;
