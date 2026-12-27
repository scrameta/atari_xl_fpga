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

-- The audio of the SIO port: the SIO/PBI audio in, on boards with an ADC for it, plus the noise of
-- the data line (which the Atari's own POKEY would add).
ENTITY sio_audio IS
GENERIC
(
	enable_adc : integer := 0;
	audio_detect : integer := 0;      -- Detect 0 crossing/amplitude etc, otherwise silence
	enable_fir_filter : integer := 0  -- Filter out interference from keyboard scan etc
);
PORT
(
	CLK : IN STD_LOGIC;
	CLK49152 : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	SIO_RXD : IN STD_LOGIC;
	ADC_TX_P : OUT STD_LOGIC;
	ADC_RX_P : IN STD_LOGIC;

	ADC_VOLUME : IN STD_LOGIC_VECTOR(1 downto 0);         -- 0=silent,1=1x,2=2x,3=4x
	SIO_DATA_VOLUME : IN STD_LOGIC_VECTOR(1 downto 0);    -- 0=silent,1=quieter,2=normal,3=louder

	-- filter coefficients in flash
	FIR_REQUEST : OUT STD_LOGIC;
	FIR_ADDR : OUT STD_LOGIC_VECTOR(9 downto 0);
	FIR_DATA : IN STD_LOGIC_VECTOR(31 downto 0);
	FIR_READY : IN STD_LOGIC;

	AUDIO_OUT : OUT UNSIGNED(15 downto 0)
);
END sio_audio;

ARCHITECTURE vhdl OF sio_audio IS
	signal rxd_sync : std_logic;

	-- the data line at the volume selected
	function data_noise(rxd : std_logic; volume : std_logic_vector(1 downto 0)) return std_logic_vector is
		variable ret : std_logic_vector(15 downto 0);
	begin
		ret := (others=>'0');
		case volume is
			when "01" =>
				ret(10) := rxd;
			when "10" =>
				ret(11) := rxd;
			when "11" =>
				ret(12) := rxd;
			when others =>
		end case;
		return ret;
	end function data_noise;
BEGIN
	synchronizer_SIO : entity work.synchronizer
		port map (clk=>CLK49152, raw=>SIO_RXD, sync=>rxd_sync);

	adc_on : if enable_adc=1 generate
		signal adc_audio : signed(15 downto 0);
		signal adc_valid : std_logic;
		signal adc_detected : std_logic;
		signal adc_filtered : signed(15 downto 0);

		signal frozen_reg : signed(15 downto 0);          -- the last audio while there is none
		signal frozen_next : signed(15 downto 0);
		signal audio_reg : signed(15 downto 0);
		signal audio_next : signed(15 downto 0);
	begin
		-- register
		process(CLK49152,reset_n)
		begin
			if (reset_n='0') then
				frozen_reg <= (others=>'0');
				audio_reg <= (others=>'0');
			elsif (CLK49152'event and CLK49152='1') then
				frozen_reg <= frozen_next;
				audio_reg <= audio_next;
			end if;
		end process;

		-- next state
		frozen_next <= adc_filtered when adc_detected='1' else frozen_reg;
		audio_next <= frozen_reg xor signed(data_noise(not(rxd_sync),SIO_DATA_VOLUME));

		adc : entity work.adc_input
		GENERIC MAP
		(
			audio_detect => audio_detect
		)
		PORT MAP
		(
			CLK => CLK49152,
			RESET_N => RESET_N,
			ADC_TX_P => ADC_TX_P,
			ADC_RX_P => ADC_RX_P,
			VOLUME => ADC_VOLUME,
			AUDIO_OUT => adc_audio,
			AUDIO_VALID => adc_valid,
			AUDIO_DETECTED => adc_detected
		);

		fir_on : if enable_fir_filter=1 generate
			adcfirfilter : entity work.fir_filter
			GENERIC MAP
			(
				filter_len => 2032
			)
			PORT MAP
			(
				FILTER_CLK => CLK49152,
				RESET_N => RESET_N,
				SAMPLE_ENABLE => adc_valid,
				SAMPLE_DATA => adc_audio,
				SAMPLE_OUT => adc_filtered,

				FLASH_CLK => CLK,
				FLASH_REQUEST => FIR_REQUEST,
				FLASH_ADDRESS => FIR_ADDR,
				FLASH_DATA => FIR_DATA,
				FLASH_READY => FIR_READY
			);
		end generate fir_on;

		fir_off : if enable_fir_filter=0 generate
			adc_filtered <= adc_audio;
			FIR_REQUEST <= '0';
			FIR_ADDR <= (others=>'0');
		end generate fir_off;

		-- output
		AUDIO_OUT <= signed_to_unsigned(audio_reg);
	end generate adc_on;

	adc_off : if enable_adc=0 generate
		ADC_TX_P <= '0';
		FIR_REQUEST <= '0';
		FIR_ADDR <= (others=>'0');

		AUDIO_OUT <= unsigned(data_noise(rxd_sync,SIO_DATA_VOLUME));
	end generate adc_off;

END vhdl;
