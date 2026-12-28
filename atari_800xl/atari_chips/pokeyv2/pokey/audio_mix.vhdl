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

-- The audio of up to four POKEYs: sum the 16 channels into four, then put each sum through POKEY's
-- volume curve. The curve comes from flash, or from pokey_mixer in the builds without flash.
ENTITY pokey_audio_mix IS
GENERIC
(
	enable_flash : integer := 0
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- channels 0-3 of each POKEY
	CHANNEL0 : IN POKEY_AUDIO(3 downto 0);
	CHANNEL1 : IN POKEY_AUDIO(3 downto 0);
	CHANNEL2 : IN POKEY_AUDIO(3 downto 0);
	CHANNEL3 : IN POKEY_AUDIO(3 downto 0);

	CHANNEL_MODE : IN STD_LOGIC; -- 0=pokeys have a channel each,1=ch 0 summed, ch 1 summed, ch 2 summed etc
	SATURATE : IN STD_LOGIC; -- without flash: pokey style curve or linear

	PROFILE_ADDR : OUT STD_LOGIC_VECTOR(5 downto 0);
	PROFILE_REQUEST : OUT STD_LOGIC;
	PROFILE_READY : IN STD_LOGIC;
	PROFILE_DATA : IN STD_LOGIC_VECTOR(15 downto 0);

	AUDIO_OUT : OUT UNSIGNED_AUDIO_TYPE(3 downto 0)
);
END pokey_audio_mix;

ARCHITECTURE vhdl OF pokey_audio_mix IS
	type SUM_TYPE is array(3 downto 0) of unsigned(5 downto 0);
	signal sum_reg : SUM_TYPE;
	signal sum_next : SUM_TYPE;

	signal curve_addr : std_logic_vector(5 downto 0);
	signal curve_ready : std_logic;
	signal curve_data : std_logic_vector(15 downto 0);

	function sum4(a,b,c,d : std_logic_vector(3 downto 0)) return unsigned is
	begin
		return resize(unsigned(a),6) + resize(unsigned(b),6) + resize(unsigned(c),6) + resize(unsigned(d),6);
	end function sum4;
BEGIN
	-- register
	process(clk)
	begin
		if (clk'event and clk='1') then
			sum_reg <= sum_next;
		end if;
	end process;

	-- next state
	process(CHANNEL0,CHANNEL1,CHANNEL2,CHANNEL3,CHANNEL_MODE)
	begin
		if (CHANNEL_MODE='1') then
			sum_next(0) <= sum4(CHANNEL0(0),CHANNEL0(1),CHANNEL0(2),CHANNEL0(3));
			sum_next(1) <= sum4(CHANNEL1(0),CHANNEL1(1),CHANNEL1(2),CHANNEL1(3));
			sum_next(2) <= sum4(CHANNEL2(0),CHANNEL2(1),CHANNEL2(2),CHANNEL2(3));
			sum_next(3) <= sum4(CHANNEL3(0),CHANNEL3(1),CHANNEL3(2),CHANNEL3(3));
		else
			for i in 0 to 3 loop
				sum_next(i) <= sum4(CHANNEL0(i),CHANNEL1(i),CHANNEL2(i),CHANNEL3(i));
			end loop;
		end if;
	end process;

	pokey_mixer_both : entity work.pokey_mixer_mux
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,
		CHANNEL_0 => sum_reg(0),
		CHANNEL_1 => sum_reg(1),
		CHANNEL_2 => sum_reg(2),
		CHANNEL_3 => sum_reg(3),
		VOLUME_OUT_0 => AUDIO_OUT(0),
		VOLUME_OUT_1 => AUDIO_OUT(1),
		VOLUME_OUT_2 => AUDIO_OUT(2),
		VOLUME_OUT_3 => AUDIO_OUT(3),
		PROFILE_ADDR => curve_addr,
		PROFILE_REQUEST => PROFILE_REQUEST,
		PROFILE_READY => curve_ready,
		PROFILE_DATA => curve_data
	);

	PROFILE_ADDR <= curve_addr;

	flash_on : if enable_flash=1 generate
		curve_ready <= PROFILE_READY;
		curve_data <= PROFILE_DATA;
	end generate flash_on;

	flash_off : if enable_flash=0 generate
		shared_pokey_mixer : entity work.pokey_mixer
		PORT MAP
		(
			SUM => unsigned(curve_addr),
			SATURATE => SATURATE,
			VOLUME_OUT_NEXT => curve_data
		);
		curve_ready <= '1';
	end generate flash_off;

END vhdl;
