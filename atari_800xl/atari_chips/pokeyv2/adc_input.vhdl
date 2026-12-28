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

-- Sigma delta ADC on an LVDS input pair, with its volume and (optionally) signal detection.
-- PokeyMAX: SIO/PBI audio in. SIDMAX: EXT IN.
ENTITY adc_input IS
GENERIC
(
	audio_detect : integer := 0 -- Detect 0 crossing/amplitude etc, otherwise silence
);
PORT
(
	CLK : IN STD_LOGIC; -- the ADC's clock: 1024 clocks per sample
	RESET_N : IN STD_LOGIC;

	ADC_TX_P : OUT STD_LOGIC;
	ADC_RX_P : IN STD_LOGIC;

	VOLUME : IN STD_LOGIC_VECTOR(1 downto 0); -- 0=silent,1=1x,2=2x,3=4x

	AUDIO_OUT : OUT SIGNED(15 downto 0);
	AUDIO_VALID : OUT STD_LOGIC; -- one clock, a new sample
	AUDIO_DETECTED : OUT STD_LOGIC
);
END adc_input;

ARCHITECTURE vhdl OF adc_input IS
	component sigma_delta_adc is
	port (
		clk : in std_logic;
		rst : in std_logic;
		adc_lvds_pin : in std_logic;
		adc_fb_pin : out std_logic;
		adc_output : out std_logic_vector(19 downto 0);
		adc_valid : out std_logic
	);
	end component;

	component lvds_tx is
	port (
		tx_in  : in  std_logic_vector(0 downto 0) := (others => 'X');
		tx_out : out std_logic_vector(0 downto 0)
	);
	end component;

	component lvds_rx is
	port (
		data  : in  std_logic_vector(0 downto 0) := (others => 'X');
		clock : in  std_logic                    := 'X';
		q     : out std_logic_vector(0 downto 0)
	);
	end component;

	signal adc_reg : signed(15 downto 0);
	signal adc_next : signed(15 downto 0);

	signal adc_output : std_logic_vector(19 downto 0);
	signal adc_valid : std_logic;
	signal adc_lvds_pin : std_logic;
	signal adc_fb_pin : std_logic;
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			adc_reg <= (others=>'0');
		elsif (clk'event and clk='1') then
			adc_reg <= adc_next;
		end if;
	end process;

	-- next state
	process(adc_reg,adc_output,adc_valid,VOLUME)
		variable adc_shrunk : signed(19 downto 0);
	begin
		adc_next <= adc_reg;

		if (adc_valid='1') then
			adc_shrunk := signed(not(adc_output(19)) & adc_output(18 downto 0));
			case VOLUME is
				when "01" =>
					adc_next <= adc_shrunk(19 downto 4); --*1
				when "10" =>
					adc_next <= adc_shrunk(18 downto 3); --*2
				when "11" =>
					adc_next <= adc_shrunk(17 downto 2); --*4
				when others =>
					adc_next <= (others=>'0');
			end case;
		end if;
	end process;

	sdelta : sigma_delta_adc
	port map
	(
		clk => CLK,
		rst => not(RESET_N),

		adc_lvds_pin => adc_lvds_pin,
		adc_fb_pin => adc_fb_pin,

		adc_output => adc_output,
		adc_valid => adc_valid
	);

	lvds_tx0 : lvds_tx
	port map
	(
		tx_in(0) => adc_fb_pin,
		tx_out(0) => ADC_TX_P
	);

	lvds_rx0 : lvds_rx
	port map
	(
		data(0) => ADC_RX_P,
		clock => CLK,
		q(0) => adc_lvds_pin
	);

	audio_detect_on : if audio_detect=1 generate
		audio_signal_detector1 : entity work.audio_signal_detector
		PORT MAP
		(
			clk => CLK,
			reset_n => RESET_N,
			audio => adc_reg,
			sample => adc_valid,
			volume => VOLUME,
			detect_out => AUDIO_DETECTED
		);
	end generate audio_detect_on;

	audio_detect_off : if audio_detect=0 generate
		AUDIO_DETECTED <= '1';
	end generate audio_detect_off;

	-- output
	AUDIO_OUT <= adc_reg;
	AUDIO_VALID <= adc_valid;

END vhdl;
