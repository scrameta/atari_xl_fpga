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

-- The two SIDs, and the filter distortion they share
ENTITY SID_pair IS
GENERIC
(
	wave_base : integer := 42496; --to_integer(unsigned(x"a600"));
	paddles : integer := 1        -- 0: no paddles on POT_X/POT_Y
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;
	ENABLE : IN STD_LOGIC; --1MHz

	-- registers
	ADDR : IN STD_LOGIC_VECTOR(4 downto 0);
	WRITE_ENABLE : IN STD_LOGIC_VECTOR(1 downto 0);
	READ_ENABLE : IN STD_LOGIC_VECTOR(1 downto 0);
	DI : IN STD_LOGIC_VECTOR(7 downto 0);
	DO : OUT DO_TYPE(1 downto 0);
	DRIVE_DO : OUT STD_LOGIC_VECTOR(1 downto 0);

	-- paddles, both SIDs read the same ones
	POT_X : IN STD_LOGIC;
	POT_Y : IN STD_LOGIC;
	POT_RESET : OUT STD_LOGIC;

	-- settings
	SIDTYPE : IN STD_LOGIC_VECTOR(1 downto 0);            -- 0=8580 filter, 1=6581 filter
	EXT1 : IN STD_LOGIC_VECTOR(1 downto 0);               -- 00=GND,01=digifix,10=ADC
	EXT2 : IN STD_LOGIC_VECTOR(1 downto 0);
	EXT_ADC : IN UNSIGNED_AUDIO_TYPE(1 downto 0);

	-- wave tables in flash
	ROM_ADDR1 : OUT STD_LOGIC_VECTOR(16 downto 0);
	ROM_ADDR2 : OUT STD_LOGIC_VECTOR(16 downto 0);
	ROM_REQUEST : OUT STD_LOGIC_VECTOR(1 downto 0);
	ROM_READY : IN STD_LOGIC_VECTOR(1 downto 0);
	ROM_DATA : IN STD_LOGIC_VECTOR(31 downto 0);

	AUDIO_OUT : OUT SIGNED_AUDIO_TYPE(1 downto 0)
);
END SID_pair;

ARCHITECTURE vhdl OF SID_pair IS
	type FILTER_STATE_TYPE is array(1 downto 0) of signed(17 downto 8);
	type F_TYPE is array(1 downto 0) of std_logic_vector(12 downto 0);
	type F_DISTORTED_TYPE is array(1 downto 0) of unsigned(12 downto 0);
	type EXT_TYPE is array(1 downto 0) of std_logic_vector(1 downto 0);
	type ROM_ADDR_TYPE is array(1 downto 0) of std_logic_vector(16 downto 0);

	signal filter_bp : FILTER_STATE_TYPE;
	signal filter_hp : FILTER_STATE_TYPE;
	signal f_raw : F_TYPE;
	signal f_bp : F_DISTORTED_TYPE;
	signal f_hp : F_DISTORTED_TYPE;

	signal ext : EXT_TYPE;
	signal rom_addr : ROM_ADDR_TYPE;
	signal pot_resets : std_logic_vector(1 downto 0);
BEGIN
	f_distortion_mux : entity work.SID_f_distortion_mux
	PORT MAP
	(
		clk => CLK,
		reset_n => RESET_N,
		state1 => filter_bp(0),
		state2 => filter_hp(0),
		state3 => filter_bp(1),
		state4 => filter_hp(1),
		SIDTYPE12 => SIDTYPE(0),
		SIDTYPE34 => SIDTYPE(1),
		f_raw12 => unsigned(f_raw(0)),
		f_raw34 => unsigned(f_raw(1)),
		f_distorted1 => f_bp(0),
		f_distorted2 => f_hp(0),
		f_distorted3 => f_bp(1),
		f_distorted4 => f_hp(1)
	);

	ext(0) <= EXT1;
	ext(1) <= EXT2;

	sids : for i in 0 to 1 generate
		sid : entity work.SID_top
		GENERIC MAP
		(
			wave_base => std_logic_vector(to_unsigned(wave_base,17)),
			paddles => paddles
		)
		PORT MAP
		(
			CLK => CLK,
			RESET_N => RESET_N,
			ENABLE => ENABLE,

			ADDR => ADDR,
			WRITE_ENABLE => WRITE_ENABLE(i),
			READ_ENABLE => READ_ENABLE(i),
			DI => DI,
			DO => DO(i),
			DRIVE_DO => DRIVE_DO(i),

			POT_X => POT_X,
			POT_Y => POT_Y,
			POT_RESET => pot_resets(i),

			AUDIO => AUDIO_OUT(i),

			SIDTYPE => SIDTYPE(i),
			EXT => ext(i),
			EXT_ADC => EXT_ADC(i),

			rom_addr => rom_addr(i),
			rom_data => ROM_DATA,
			rom_request => ROM_REQUEST(i),
			rom_ready => ROM_READY(i),

			FILTER_BP_OUT => filter_bp(i),
			FILTER_HP_OUT => filter_hp(i),
			FILTER_F_OUT => f_raw(i),
			FILTER_F_BP => std_logic_vector(f_bp(i)),
			FILTER_F_HP => std_logic_vector(f_hp(i))
		);
	end generate sids;

	-- output
	POT_RESET <= pot_resets(0);
	ROM_ADDR1 <= rom_addr(0);
	ROM_ADDR2 <= rom_addr(1);

END vhdl;
