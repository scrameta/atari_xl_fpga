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

-- The two PSGs with what they share: the clock, the volume curve and the stereo mixing
ENTITY PSG_pair IS
GENERIC
(
	ext_clk_enable : integer := 0 -- 1: clocked by EXT_CLK instead of the enables
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- VERY approx (for now) PSG master clock!
	ENABLE_2MHZ : IN STD_LOGIC;
	ENABLE_1MHZ : IN STD_LOGIC;
	ENABLE_PHI2 : IN STD_LOGIC;
	EXT_CLK : IN STD_LOGIC;

	-- registers
	ADDR : IN STD_LOGIC_VECTOR(3 downto 0);
	WRITE_ENABLE : IN STD_LOGIC_VECTOR(1 downto 0);
	DI : IN STD_LOGIC_VECTOR(7 downto 0);
	DO : OUT DO_TYPE(1 downto 0);

	-- settings
	FREQ : IN STD_LOGIC_VECTOR(1 downto 0);               -- 0=2MHz,1=1MHz,2-3=PHI2
	STEREOMODE : IN STD_LOGIC_VECTOR(1 downto 0);         -- 0=mono,1=Polish,2=Czech,3=one PSG each side
	ENVELOPE16 : IN STD_LOGIC;                            -- 0=32 step,1=16 step

	-- volume curve in flash
	PROFILE_ADDR : OUT STD_LOGIC_VECTOR(4 downto 0);
	PROFILE_REQUEST : OUT STD_LOGIC;
	PROFILE_READY : IN STD_LOGIC;
	PROFILE_DATA : IN STD_LOGIC_VECTOR(15 downto 0);

	AUDIO_OUT : OUT UNSIGNED_AUDIO_TYPE(1 downto 0)
);
END PSG_pair;

ARCHITECTURE vhdl OF PSG_pair IS
	signal enable : std_logic;
	signal envelope32 : std_logic;

	signal channel : PSG_CHANNEL_TYPE(5 downto 0);
	signal changed : std_logic_vector(1 downto 0);

	signal mix1 : std_logic_vector(5 downto 0);
	signal mix2 : std_logic_vector(5 downto 0);
BEGIN
	clk_on : if ext_clk_enable=0 generate
		process(FREQ,ENABLE_2MHZ,ENABLE_1MHZ,ENABLE_PHI2)
		begin
			case FREQ is
				when "00" =>
					enable <= ENABLE_2MHZ;
				when "01" =>
					enable <= ENABLE_1MHZ;
				when others =>
					enable <= ENABLE_PHI2;
			end case;
		end process;
	end generate clk_on;

	clk_off : if ext_clk_enable=1 generate
		ext_clk_edge : entity work.ext_clock_enable
		PORT MAP
		(
			CLK => CLK,
			RESET_N => RESET_N,
			EXT_CLK => EXT_CLK,
			ENABLE => enable
		);
	end generate clk_off;

	envelope32 <= not(ENVELOPE16);

	psgs : for i in 0 to 1 generate
		psg : entity work.PSG_top
		PORT MAP
		(
			clk => CLK,
			reset_n => RESET_N,
			enable => enable,
			addr => ADDR,
			write_enable => WRITE_ENABLE(i),
			ENVELOPE32 => envelope32,
			di => DI,
			do => DO(i),
			channel_a_vol => channel(3*i),
			channel_b_vol => channel(3*i+1),
			channel_c_vol => channel(3*i+2),
			channel_changed => changed(i)
		);
	end generate psgs;

	-- which channels go left and right: LABC:RABC
	process(STEREOMODE)
	begin
		case STEREOMODE is
			when "00" =>
				mix1 <= "111111";
				mix2 <= "111111";
			when "01" =>
				mix1 <= "110110";
				mix2 <= "011011";
			when "10" =>
				mix1 <= "101101";
				mix2 <= "011011";
			when others =>
				mix1 <= "111000";
				mix2 <= "000111";
		end case;
	end process;

	vol_profile1 : entity work.PSG_volume_profile
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		CHANNEL_1A => channel(0),
		CHANNEL_1B => channel(1),
		CHANNEL_1C => channel(2),
		CHANNEL_1_CHANGED => changed(0),
		CHANNEL_2A => channel(3),
		CHANNEL_2B => channel(4),
		CHANNEL_2C => channel(5),
		CHANNEL_2_CHANGED => changed(1),

		CHANNEL_MASK_1 => mix1,
		CHANNEL_MASK_2 => mix2,

		AUDIO_OUT_1 => AUDIO_OUT(0),
		AUDIO_OUT_2 => AUDIO_OUT(1),

		PROFILE_ADDR => PROFILE_ADDR,
		PROFILE_REQUEST => PROFILE_REQUEST,
		PROFILE_READY => PROFILE_READY,
		PROFILE_DATA => PROFILE_DATA
	);

END vhdl;
