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
USE IEEE.STD_LOGIC_UNSIGNED.ALL;
use IEEE.STD_LOGIC_MISC.all;
use work.AudioTypes.all;
use work.CommonFunctions.all;

LIBRARY work;

ENTITY sidmax IS 
	GENERIC
	(
		pokeys : integer := 1; -- 1-4
		lowpass : integer := 0; -- 0=lowpass off, 1=lowpass on (only needed for hdmi/spdif and we already have a local filter there)
		enable_auto_stereo : integer := 0;   -- 1=auto detect a4 => not toggling => mono

		fancy_switch_bit : integer := 20; -- 0=ext is low => mono
		detect_right_on_by_default : integer := 1; 
		saturate_on_by_default : integer := 1; 
		a5_bit : integer := 0;
		a6_bit : integer := 0;
		a7_bit : integer := 0;
		spdif_bit : integer := 0;
		irq_bit : integer := 0;

		adc_audio_detect : integer := 0;  -- Detect 0 crossing/amplitude etc, otherwise silence
		sigmadelta_implementation : integer := 4; -- 4 is dithered 2nd order (recommended if it fits), 2 is 2nd order without dithering

		ext_bits : integer := 3; 

		enable_amy : integer := 0;
		enable_psg : integer := 0;
		enable_covox : integer := 0;
		enable_sample : integer := 0;
		enable_flash : integer := 0;
		enable_spdif: integer := 0;
		enable_adc: integer := 1;
		enable_copper: integer := 0;
	
		sid_wave_base : integer := 42496; --to_integer(unsigned(x"a600"));

		sample_ram_size : integer := 43008; -- 42K or 64K (65536): CAPABILITY2 has no others

		flash_addr_bits : integer := 16;

   		version : STRING  := "DEVELOPR"; -- 8 char string atascii
   		board : integer  := 00 -- $MAJOR$MINOR
	);
	PORT
	(
		PHI2 : IN STD_LOGIC;
		RST_N : IN STD_LOGIC;
		
		CLK_OUT : OUT STD_LOGIC; -- Use PHI2 and internal oscillator to create a clock, feed out here
		CLK_SLOW : IN STD_LOGIC; -- ... and back in here, then to pll!		

		D :  INOUT  STD_LOGIC_VECTOR(7 DOWNTO 0);
		A :  IN  STD_LOGIC_VECTOR(4 DOWNTO 0);
		W_N : IN STD_LOGIC;
		CS_N : IN STD_LOGIC;

		AUDIO_INT : OUT STD_LOGIC;
		AUDIO_LEFT : OUT STD_LOGIC;
		AUDIO_RIGHT : OUT STD_LOGIC;

		EXT : INOUT STD_LOGIC_VECTOR(EXT_BITS DOWNTO 1);

		POTX_P : IN STD_LOGIC;
		--POTX_N : IN STD_LOGIC;
		POTY_P : IN STD_LOGIC;
		--POTY_N : IN STD_LOGIC;
		POTX_RESET : INOUT STD_LOGIC;
		POTY_RESET : INOUT STD_LOGIC;

		VDDREDUCED_P : IN STD_LOGIC;
		--VDDREDUCED_N : IN STD_LOGIC;

		-- ADC... 
		ADC_TX_P : OUT STD_LOGIC;
		--ADC_TX_N : OUT STD_LOGIC;
		EXT_IN_P : IN STD_LOGIC
		--EXT_IN_N : IN STD_LOGIC
	);
END sidmax;

ARCHITECTURE vhdl OF sidmax IS
	component int_osc is
	port (
		clkout : out std_logic;        -- clkout.clk
		oscena : in  std_logic := '0'  -- oscena.oscena
	);
	end component;

	component pll
		port (
			inclk0   : in  std_logic := '0';
			c0 : out std_logic;
			c1 : out std_logic;
			c2 : out std_logic;
			locked   : out std_logic
		);
	end component;

	-- clocks and reset
	signal OSC_CLK : std_logic; -- about 82MHz! Always?? Massive range on data sheet
	signal CLK : std_logic;
	signal CLK116 : std_logic;
	signal CLK106 : std_logic;
	signal CLK6144 : std_logic; --spdif
	signal RESET_N : std_logic;
	signal PLL_LOCKED : std_logic;

	signal ENABLE_CYCLE : std_logic;
	signal ENABLE_DOUBLE_CYCLE : std_logic;
	signal MHZ179_ENABLE : std_logic; -- pokey clock, as phi2 is 1MHz here
	signal MHZ358_ENABLE : std_logic;

	-- pins
	signal EXT_INT : std_logic_vector(20 downto 0);
	signal AIN : std_logic_vector(7 downto 0);
	signal CS_COMB : std_logic;
	signal BUS_DATA : std_logic_vector(7 downto 0);
	signal BUS_OE : std_logic;

	signal FANCY_ENABLE : std_logic;
	signal FANCY_SWITCH : std_logic;
	signal A5_DETECTED : std_logic;
	signal IRQ : std_logic; -- SID does not have one! expose via EXT
	signal SPDIF_OUT : std_logic;

	-- 6510
	signal CPU_REQUEST : std_logic;
	signal CPU_ACK : std_logic;
	signal CPU_ADDR : std_logic_vector(7 downto 0);
	signal CPU_WRITE_DATA : std_logic_vector(7 downto 0);
	signal CPU_WRITE_N : std_logic;
	signal DO_MUX : std_logic_vector(7 downto 0);
	signal DRIVE_DO_MUX : std_logic;

	-- sample ram
	signal SAMPLE_RAM_ADDRESS : std_logic_vector(15 downto 0);
	signal SAMPLE_RAM_WRITE_ENABLE : std_logic;
	signal SAMPLE_RAM_READ_DATA : std_logic_vector(7 downto 0);
	signal SAMPLE_RAM_WRITE_DATA : std_logic_vector(7 downto 0);
	signal SAMPLE_RAM_BUSY : std_logic;

	-- outputs
	signal AUDIO_MIXED_SIGNED : SIGNED_AUDIO_TYPE(3 downto 0);
	signal AUDIO_SIGMADELTA : std_logic_vector(3 downto 0);

	-- flash
	signal FLASH_DO_SLOW : std_logic_vector(31 downto 0); --58Mhz

	signal CPU_FLASH_REQUEST : std_logic;
	signal CPU_FLASH_COMPLETE : std_logic;
	signal CPU_FLASH_ADDR : std_logic_vector(flash_addr_bits-1 downto 0);
	signal CPU_FLASH_CFG : std_logic;
	signal CPU_FLASH_DATA : std_logic_vector(31 downto 0);
	signal CPU_FLASH_WRITE_N : std_logic;

	signal CONFIG_FLASH_REQUEST : std_logic;
	signal CONFIG_FLASH_COMPLETE : std_logic;
	signal CONFIG_FLASH_ADDR : std_logic_vector(0 downto 0);

	signal ADPCM_STEP_REQUEST : std_logic;
	signal ADPCM_STEP_READY : std_logic;
	signal ADPCM_STEP_ADDR : std_logic_vector(6 downto 0);

	signal SID_FLASH_ROMREQUEST : std_logic_vector(1 downto 0);
	signal SID_FLASH_ROMREADY : std_logic_vector(1 downto 0);
	signal SID_FLASH1_ADDR : std_logic_vector(16 downto 0);
	signal SID_FLASH2_ADDR : std_logic_vector(16 downto 0);

	signal PSG_PROFILE_REQUEST : std_logic;
	signal PSG_PROFILE_READY : std_logic;
	signal PSG_PROFILE_ADDR : std_logic_vector(6 downto 0);

	signal POKEY_PROFILE_REQUEST : std_logic;
	signal POKEY_PROFILE_READY : std_logic;
	signal POKEY_PROFILE_ADDR : std_logic_vector(6 downto 0);

	signal AMY_FLASH_ROMREQUEST : std_logic;
	signal AMY_FLASH_ROMREADY : std_logic;
	signal AMY_FLASH_ADDR : std_logic_vector(16 downto 0);   -- the image is 2K words: bits 10..0 used

	-- copper
	signal ENABLE_SCANLINE : std_logic_vector(3 downto 0);   -- of each pokey, the first one's is used
	signal COPPER_AREA_EN : std_logic_vector(8 downto 0);
	signal COPPER_ACK : std_logic;      -- the copper has the device bus this cycle
	signal COPPER_REQUEST : std_logic;
	signal COPPER_ADDR : std_logic_vector(7 downto 0);
	signal COPPER_WRITE_ENABLE : std_logic;
	signal COPPER_DO : std_logic_vector(7 downto 0);

	-- device bus, shared by the 6510 and the copper
	signal REQUEST : std_logic;
	signal ADDR_IN : std_logic_vector(7 downto 0);
	signal WRITE_DATA : std_logic_vector(7 downto 0);
	signal WRITE_N : std_logic;

	signal POKEY_WRITE_ENABLE : std_logic_vector(3 downto 0);
	signal SID_WRITE_ENABLE : std_logic_vector(1 downto 0);
	signal SID_READ_ENABLE : std_logic_vector(1 downto 0);
	signal PSG_WRITE_ENABLE : std_logic_vector(1 downto 0);
	signal SAMPLE_WRITE_ENABLE : std_logic;
	signal SAMPLE_READ_ENABLE : std_logic;
	signal AMY_WRITE_ENABLE : std_logic;
	signal CONFIG_WRITE_ENABLE : std_logic;

	signal POKEY_DO : DO_TYPE(3 downto 0);
	signal SID_DO : DO_TYPE(1 downto 0);
	signal SID_DRIVE_DO : std_logic_vector(1 downto 0);
	signal PSG_DO : DO_TYPE(1 downto 0);
	signal SAMPLE_DO : std_logic_vector(7 downto 0);
	signal AMY_DO : std_logic_vector(7 downto 0);
	signal CONFIG_DO : std_logic_vector(7 downto 0);

	-- config
	signal CONFIG_ADDR_DECODED : std_logic_vector(15 downto 0);
	signal CONFIG_PAGE2 : std_logic;
	signal CONFIG_ENABLE : std_logic;
	signal FLASH_REGS_DO : std_logic_vector(7 downto 0);

	signal SATURATE : std_logic;
	signal CHANNEL_MODE : std_logic;
	signal IRQ_EN : std_logic;
	signal DETECT_RIGHT : std_logic;
	signal PAL : std_logic;
	signal PAL_STABLE : std_logic;
	signal POST_DIVIDE : std_logic_vector(7 downto 0);
	signal PSG_FREQ : std_logic_vector(1 downto 0);
	signal PSG_STEREOMODE : std_logic_vector(1 downto 0);
	signal PSG_PROFILESEL : std_logic_vector(1 downto 0);
	signal PSG_ENVELOPE16 : std_logic;
	signal SID_TYPE : std_logic_vector(1 downto 0);          -- chosen in the config
	signal SID_AUTO : std_logic;                             -- detect from the voltage instead
	signal SID_EXT1 : std_logic_vector(1 downto 0);
	signal SID_EXT2 : std_logic_vector(1 downto 0);
	signal RESTRICT_CAPABILITY : std_logic_vector(5 downto 0);
	signal RESTRICT2 : std_logic;
	signal ADC_VOLUME : std_logic_vector(1 downto 0);
	signal CHANNEL_EN : std_logic_vector(4 downto 0);

	-- pokey
	signal POKEY_CHANNEL0 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL1 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL2 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL3 : POKEY_AUDIO(3 downto 0);
	signal POKEY_IRQ : std_logic_vector(3 downto 0);
	signal POKEY_AUDIO_UNSIGNED : UNSIGNED_AUDIO_TYPE(3 downto 0);

	-- sid
	signal SID_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal SID_TYPE_USED : std_logic_vector(1 downto 0);
	signal SID_POT_RESET : std_logic;
	signal SID_EXT_ADC : UNSIGNED_AUDIO_TYPE(1 downto 0);

	-- psg
	signal PSG_AUDIO_UNSIGNED : UNSIGNED_AUDIO_TYPE(1 downto 0);

	-- sample/covox
	signal SAMPLE_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal SAMPLE_IRQ : std_logic;
	signal SAMPLE_READ_STEPPED : std_logic;
	signal SAMPLE_STEP_BACK : std_logic;

	-- amy
	signal AMY_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal AMY_FULL : std_logic;        -- AMY's write FIFO is full: a copper write to it waits

	-- adc, for EXT_IN
	signal ADC_AUDIO : signed(15 downto 0);
	signal ADC_DETECTED : std_logic;
	signal ADC_HOLD_REG : signed(15 downto 0);
	signal ADC_HOLD_NEXT : signed(15 downto 0);
	signal ADC_FILTERED1 : unsigned(15 downto 0);
	signal ADC_FILTERED2 : unsigned(15 downto 0);

	-- flash requesters that exist in this build (bit n = flash_req(n+1))
	constant flash_req_enable : std_logic_vector(8 downto 0) :=
	(
		0 => '1',                                              -- cpu
		1 => '1',                                              -- config regs
		2 => to_sl(enable_sample=1),                           -- adpcm step table
		3 => '1',                                              -- sid 1 tables
		4 => '1',                                              -- sid 2 tables
		5 => to_sl(enable_psg=1),                              -- psg volume profile
		6 => '1',                                              -- pokey mixing profile
		7 => '0',                                              -- (adc fir coefficients on pokeymax)
		8 => to_sl(enable_amy=1)                               -- amy rom tables
	);

	-- mixer L/R channel pairs that exist in this build
	constant mixer_ch_enable : std_logic_vector(5 downto 0) :=
	(
		0 => '1',                                              -- pokey 0/1
		1 => '1',                                              -- pokey 2/3
		2 => to_sl(enable_covox=1 or enable_sample=1),         -- covox/sample
		3 => '1',                                              -- sid
		4 => to_sl(enable_psg=1),                              -- psg
		5 => to_sl(enable_amy=1)                               -- amy
	);
BEGIN

--------------------------------------------------------
-- CLOCKS
--------------------------------------------------------
oscillator : int_osc
PORT MAP
(
	clkout => OSC_CLK,
	oscena => '1'
);

CLK_OUT <= OSC_CLK;

-- The .sdc file names the pll by its path, so it stays in the top level
pll_inst : pll
PORT MAP
(
	inclk0 => CLK_SLOW,
	c0 => CLK, --56 ish
	c1 => CLK116,  --113ish
	c2 => CLK106,  --106ish
	locked => PLL_LOCKED
);
CLK6144 <= '0';

RESET_N <= PLL_LOCKED and RST_N;

clockgen1 : entity work.clockgensid
PORT MAP
(
	CLK => CLK,
	RESET_N => (RESET_N and PAL_STABLE),

	PAL => PAL,
	PHI2 => ENABLE_CYCLE, -- 1MHz, sid style...

	MHZ179 => MHZ179_ENABLE,
	MHZ358 => MHZ358_ENABLE
);

--------------------------------------------------------
-- INPUT PINS
--------------------------------------------------------
-- the *_bit generics pick one of these
EXT_INT(0) <= '0';  --force to 0
EXT_INT(ext_bits downto 1) <= EXT;
EXT_INT(19 downto ext_bits+1) <= (others=>'1');
EXT_INT(20) <= '1';

AIN(4 downto 0) <= A;
AIN(5) <= EXT_INT(a5_bit);
AIN(6) <= EXT_INT(a6_bit);
AIN(7) <= EXT_INT(a7_bit);

CS_COMB <= not(CS_N);

synchronizer_fancy_enable : entity work.synchronizer
	port map (clk=>clk, raw=>EXT_INT(fancy_switch_bit), sync=>FANCY_SWITCH);

auto_stereo : if enable_auto_stereo=1 generate -- auto detect
	a5_detect : entity work.stereo_detect
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		A => AIN(5), -- raw...
		DETECT => A5_DETECTED
	);
end generate;

auto_stereo_off : if enable_auto_stereo=0 generate -- manual switch
	A5_DETECTED <= '1';
end generate;

FANCY_ENABLE <= FANCY_SWITCH and A5_DETECTED;

--------------------------------------------------------
-- BUS
--------------------------------------------------------
bus_adapt : entity work.slave_timing_6502
GENERIC MAP
(
	address_bits => 8
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	-- input from the cart port
	PHI2 => PHI2,
	bus_addr => AIN,
	bus_data => D,

	-- output to the cart port
	bus_data_out => BUS_DATA,
	bus_drive => BUS_OE,
	bus_cs => CS_COMB,
	bus_rw_n => W_N,

	-- request for a memory bus cycle (read or write)
	BUS_REQUEST => CPU_REQUEST,
	ADDR_IN => CPU_ADDR,
	DATA_IN => CPU_WRITE_DATA,
	RW_N => CPU_WRITE_N,

	-- end of cycle
	ENABLE_CYCLE => ENABLE_CYCLE,
	ENABLE_DOUBLE_CYCLE => ENABLE_DOUBLE_CYCLE,

	DATA_OUT => DO_MUX,
	DRIVE_DATA_OUT => DRIVE_DO_MUX,
	BUS_ACK => CPU_ACK
);

arbiter : entity work.bus_arbiter
GENERIC MAP
(
	enable_sample => enable_sample,
	enable_copper => enable_copper
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	CPU_REQUEST => CPU_REQUEST,
	CPU_ADDR => CPU_ADDR,
	CPU_WRITE_DATA => CPU_WRITE_DATA,
	CPU_WRITE_N => CPU_WRITE_N,
	CPU_ACK => CPU_ACK,

	COPPER_REQUEST => COPPER_REQUEST,
	COPPER_ADDR => COPPER_ADDR,
	COPPER_WRITE_DATA => COPPER_DO,
	COPPER_WRITE_ENABLE => COPPER_WRITE_ENABLE,
	COPPER_ACK => COPPER_ACK,

	AMY_FULL => AMY_FULL,
	SAMPLE_VISIBLE => RESTRICT_CAPABILITY(4),
	SAMPLE_RAM_BUSY => SAMPLE_RAM_BUSY,
	SAMPLE_READ_STEPPED => SAMPLE_READ_STEPPED,
	SAMPLE_STEP_BACK => SAMPLE_STEP_BACK,

	REQUEST => REQUEST,
	ADDR => ADDR_IN,
	WRITE_DATA => WRITE_DATA,
	WRITE_N => WRITE_N
);

decode : entity work.sidmax_address_decode
GENERIC MAP
(
	pokeys => pokeys,
	enable_psg => enable_psg,
	enable_covox => enable_covox,
	enable_sample => enable_sample,
	enable_amy => enable_amy
)
PORT MAP
(
	REQUEST => REQUEST,
	ADDR => ADDR_IN,
	WRITE_N => WRITE_N,
	COPPER_CYCLE => COPPER_ACK,

	FANCY_ENABLE => FANCY_ENABLE,
	CONFIG_ENABLE => CONFIG_ENABLE,
	RESTRICT_CAPABILITY => RESTRICT_CAPABILITY,
	COPPER_AREA_EN => COPPER_AREA_EN,

	POKEY_WRITE_ENABLE => POKEY_WRITE_ENABLE,
	SID_WRITE_ENABLE => SID_WRITE_ENABLE,
	SID_READ_ENABLE => SID_READ_ENABLE,
	PSG_WRITE_ENABLE => PSG_WRITE_ENABLE,
	SAMPLE_WRITE_ENABLE => SAMPLE_WRITE_ENABLE,
	SAMPLE_READ_ENABLE => SAMPLE_READ_ENABLE,
	AMY_WRITE_ENABLE => AMY_WRITE_ENABLE,
	CONFIG_WRITE_ENABLE => CONFIG_WRITE_ENABLE,

	CONFIG_ADDR_DECODED => CONFIG_ADDR_DECODED,
	CONFIG_PAGE2 => CONFIG_PAGE2,

	POKEY_DO => POKEY_DO,
	SID_DO => SID_DO,
	SID_DRIVE_DO => SID_DRIVE_DO,
	PSG_DO => PSG_DO,
	SAMPLE_DO => SAMPLE_DO,
	AMY_DO => AMY_DO,
	CONFIG_DO => CONFIG_DO,

	DATA_OUT => DO_MUX,
	DRIVE_DATA_OUT => DRIVE_DO_MUX
);

--------------------------------------------------------
-- CONFIG
--------------------------------------------------------
config : entity work.config_regs
GENERIC MAP
(
	sidmax => 1,
	version => version,
	board => board,
	page2_wired => to_int(a5_bit/=0 and a6_bit/=0 and a7_bit/=0),

	pokeys => pokeys,
	enable_sid => 1,
	enable_psg => enable_psg,
	enable_covox => enable_covox,
	enable_sample => enable_sample,
	enable_flash => enable_flash,
	enable_adc => enable_adc,
	enable_amy => enable_amy,
	enable_copper => enable_copper,
	sample_ram_size => sample_ram_size,

	detect_right_on_by_default => detect_right_on_by_default,
	saturate_on_by_default => saturate_on_by_default
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	ADDR_DECODED => CONFIG_ADDR_DECODED,
	PAGE2 => CONFIG_PAGE2,
	WRITE_ENABLE => CONFIG_WRITE_ENABLE,
	WRITE_DATA => WRITE_DATA,
	DATA_OUT => CONFIG_DO,

	FLASH_REGS_DO => FLASH_REGS_DO,
	SIO_EXT_DO => (others=>'1'),

	LOAD_ENABLE => CONFIG_FLASH_COMPLETE,
	LOAD_ADDR => CONFIG_FLASH_ADDR,
	LOAD_DATA => FLASH_DO_SLOW,

	CONFIG_ENABLE => CONFIG_ENABLE,
	SATURATE => SATURATE,
	CHANNEL_MODE => CHANNEL_MODE,
	IRQ_EN => IRQ_EN,
	DETECT_RIGHT => DETECT_RIGHT,
	PAL => PAL,
	PAL_STABLE => PAL_STABLE,
	SIO_FIFO_OFF => open,
	POST_DIVIDE => POST_DIVIDE,
	GTIA_ENABLE => open,
	ADC_VOLUME => ADC_VOLUME,
	SIO_DATA_VOLUME => open,
	PSG_FREQ => PSG_FREQ,
	PSG_STEREOMODE => PSG_STEREOMODE,
	PSG_PROFILESEL => PSG_PROFILESEL,
	PSG_ENVELOPE16 => PSG_ENVELOPE16,
	SID_TYPE => SID_TYPE,
	SID_AUTO => SID_AUTO,
	SID_EXT1 => SID_EXT1,
	SID_EXT2 => SID_EXT2,
	MIX_SEL1 => open,
	MIX_SEL2 => open,
	RESTRICT_CAPABILITY => RESTRICT_CAPABILITY,
	RESTRICT2 => RESTRICT2,
	CHANNEL_EN => CHANNEL_EN
);

--------------------------------------------------------
-- FLASH
--------------------------------------------------------
flash_on : if enable_flash=1 generate
	signal FIR_READY_UNUSED : std_logic;
	signal SID_FLASH1_ADDR_FULL : std_logic_vector(flash_addr_bits-1 downto 0);
	signal SID_FLASH2_ADDR_FULL : std_logic_vector(flash_addr_bits-1 downto 0);
begin
	config_flash1 : entity work.config_flash
	GENERIC MAP
	(
		flash_addr_bits => flash_addr_bits
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ADDR_DECODED => CONFIG_ADDR_DECODED,
		PAGE2 => CONFIG_PAGE2,
		WRITE_ENABLE => CONFIG_WRITE_ENABLE,
		WRITE_DATA => WRITE_DATA,
		DATA_OUT => FLASH_REGS_DO,

		FLASH_DO => FLASH_DO_SLOW,

		CPU_FLASH_REQUEST => CPU_FLASH_REQUEST,
		CPU_FLASH_COMPLETE => CPU_FLASH_COMPLETE,
		CPU_FLASH_ADDR => CPU_FLASH_ADDR,
		CPU_FLASH_CFG => CPU_FLASH_CFG,
		CPU_FLASH_DATA => CPU_FLASH_DATA,
		CPU_FLASH_WRITE_N => CPU_FLASH_WRITE_N,

		CONFIG_FLASH_REQUEST => CONFIG_FLASH_REQUEST,
		CONFIG_FLASH_COMPLETE => CONFIG_FLASH_COMPLETE,
		CONFIG_FLASH_ADDR => CONFIG_FLASH_ADDR
	);

	SID_FLASH1_ADDR_FULL <= std_logic_vector(resize(unsigned(SID_FLASH1_ADDR),flash_addr_bits));
	SID_FLASH2_ADDR_FULL <= std_logic_vector(resize(unsigned(SID_FLASH2_ADDR),flash_addr_bits));

	flash_controller_inst : entity work.flash_controller
	GENERIC MAP
	(
		addr_bits => flash_addr_bits,
		req_enable => flash_req_enable
	)
	PORT MAP
	(
		CLK => CLK116,
		CLK_SLOW => CLK,
		RESET_N => RESET_N,

		-- Request from device 1 (cpu)
		flash_req1_addr_config => CPU_FLASH_CFG,
		flash_req1_addr => CPU_FLASH_ADDR,
		flash_req1_data_in => CPU_FLASH_DATA,
		flash_req1_write_n => CPU_FLASH_WRITE_N,

		flash_req2_addr(12 downto 1) => (others=>'0'),   -- first 2 32-bit words are config!
		flash_req2_addr(0 downto 0) => CONFIG_FLASH_ADDR,

		flash_req3_addr(12 downto 8) => (others=>'0'),
		flash_req3_addr(7 downto 0) => "1"&ADPCM_STEP_ADDR,

		flash_req4_addr => SID_FLASH1_ADDR_FULL, --8KB per type: 6581, 8580 takes 16KB. Can use space after core for more?
		flash_req5_addr => SID_FLASH2_ADDR_FULL,

		flash_req6_addr(12 downto 9) => (others=>'0'),
		flash_req6_addr(8 downto 0) => "10"&PSG_PROFILE_ADDR,  --TODO + init.bin

		flash_req7_addr(12 downto 9) => (others=>'0'),
		flash_req7_addr(8 downto 0) => "11"&POKEY_PROFILE_ADDR,  --TODO + init.bin

		flash_req8_addr => (others=>'0'),

		flash_req9_addr(12 downto 11) => "10",
		flash_req9_addr(10 downto 0) => AMY_FLASH_ADDR(10 downto 0),

		flash_req_request(0) => CPU_FLASH_REQUEST,
		flash_req_request(1) => CONFIG_FLASH_REQUEST,
		flash_req_request(2) => ADPCM_STEP_REQUEST,
		flash_req_request(3) => SID_FLASH_ROMREQUEST(0),
		flash_req_request(4) => SID_FLASH_ROMREQUEST(1),
		flash_req_request(5) => PSG_PROFILE_REQUEST,
		flash_req_request(6) => POKEY_PROFILE_REQUEST,
		flash_req_request(7) => '0',
		flash_req_request(8) => AMY_FLASH_ROMREQUEST,
		flash_req_complete => open,

		flash_req_complete_slow(0) => CPU_FLASH_COMPLETE,
		flash_req_complete_slow(1) => CONFIG_FLASH_COMPLETE,
		flash_req_complete_slow(2) => ADPCM_STEP_READY,
		flash_req_complete_slow(3) => SID_FLASH_ROMREADY(0),
		flash_req_complete_slow(4) => SID_FLASH_ROMREADY(1),
		flash_req_complete_slow(5) => PSG_PROFILE_READY,
		flash_req_complete_slow(6) => POKEY_PROFILE_READY,
		flash_req_complete_slow(7) => FIR_READY_UNUSED,
		flash_req_complete_slow(8) => AMY_FLASH_ROMREADY,

		flash_data_out_slow => FLASH_DO_SLOW
	);
end generate;

flash_off : if enable_flash=0 generate
	FLASH_REGS_DO <= (others=>'1');
	CPU_FLASH_REQUEST <= '0';
	CPU_FLASH_ADDR <= (others=>'0');
	CPU_FLASH_CFG <= '0';
	CPU_FLASH_DATA <= (others=>'0');
	CPU_FLASH_WRITE_N <= '1';
	CONFIG_FLASH_REQUEST <= '0';
	CONFIG_FLASH_ADDR <= "0";
	FLASH_DO_SLOW <= (others=>'0');
	CPU_FLASH_COMPLETE <= '0';
	CONFIG_FLASH_COMPLETE <= '0';
	ADPCM_STEP_READY <= '0';
	SID_FLASH_ROMREADY <= "00";
	PSG_PROFILE_READY <= '0';
	POKEY_PROFILE_READY <= '0';
	AMY_FLASH_ROMREADY <= '0';
end generate;

--------------------------------------------------------
-- POKEY 1-4
--------------------------------------------------------
POKEY_ON : for I in 0 to pokeys-1 generate
	pokeyx : entity work.pokey
	GENERIC MAP
	(
		custom_keyboard_scan => 2,
		SIO_RECEIVE => 0
	)
	PORT MAP
	(
		CLK => CLK,
		ENABLE_179 => MHZ179_ENABLE,
		ENABLE_SCANLINE => ENABLE_SCANLINE(I),
		WR_EN => POKEY_WRITE_ENABLE(I),
		RESET_N => RESET_N,
		ADDR => ADDR_IN(3 downto 0),
		DATA_IN => WRITE_DATA,
		CHANNEL_0_OUT => POKEY_CHANNEL0(I),
		CHANNEL_1_OUT => POKEY_CHANNEL1(I),
		CHANNEL_2_OUT => POKEY_CHANNEL2(I),
		CHANNEL_3_OUT => POKEY_CHANNEL3(I),
		DATA_OUT => POKEY_DO(I),
		SIO_IN1 => '1',
		IRQ_N_OUT => POKEY_IRQ(I),
		keyboard_response => "00",
		pot_in => "00000000"
	);
end generate POKEY_ON;

POKEY_OFF : for I in pokeys to 3 generate
	POKEY_CHANNEL0(I) <= (others=>'0');
	POKEY_CHANNEL1(I) <= (others=>'0');
	POKEY_CHANNEL2(I) <= (others=>'0');
	POKEY_CHANNEL3(I) <= (others=>'0');
	POKEY_IRQ(I) <= '1';
	ENABLE_SCANLINE(I) <= '0';
	POKEY_DO(I) <= (others=>'0');
end generate POKEY_OFF;

POKEY_PROFILE_ADDR(6) <= SATURATE;

pokey_mix : entity work.pokey_audio_mix
GENERIC MAP
(
	enable_flash => enable_flash
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	CHANNEL0 => POKEY_CHANNEL0,
	CHANNEL1 => POKEY_CHANNEL1,
	CHANNEL2 => POKEY_CHANNEL2,
	CHANNEL3 => POKEY_CHANNEL3,

	CHANNEL_MODE => CHANNEL_MODE,
	SATURATE => SATURATE,

	PROFILE_ADDR => POKEY_PROFILE_ADDR(5 downto 0),
	PROFILE_REQUEST => POKEY_PROFILE_REQUEST,
	PROFILE_READY => POKEY_PROFILE_READY,
	PROFILE_DATA => FLASH_DO_SLOW(15 downto 0),

	AUDIO_OUT => POKEY_AUDIO_UNSIGNED
);

--------------------------------------------------------
-- SID
--------------------------------------------------------
-- 6581 or 8580: from the config, or from the supply voltage the C64 gives it
SID_TYPE_USED <= SID_TYPE when SID_AUTO='0' else (others=>VDDREDUCED_P);

sids : entity work.SID_pair
GENERIC MAP
(
	wave_base => sid_wave_base,
	paddles => 1
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,
	ENABLE => ENABLE_CYCLE,

	ADDR => ADDR_IN(4 downto 0),
	WRITE_ENABLE => SID_WRITE_ENABLE,
	READ_ENABLE => SID_READ_ENABLE,
	DI => WRITE_DATA,
	DO => SID_DO,
	DRIVE_DO => SID_DRIVE_DO,

	POT_X => POTX_P,
	POT_Y => POTY_P,
	POT_RESET => SID_POT_RESET,

	SIDTYPE => SID_TYPE_USED,
	EXT1 => SID_EXT1,
	EXT2 => SID_EXT2,
	EXT_ADC => SID_EXT_ADC,

	ROM_ADDR1 => SID_FLASH1_ADDR,
	ROM_ADDR2 => SID_FLASH2_ADDR,
	ROM_REQUEST => SID_FLASH_ROMREQUEST,
	ROM_READY => SID_FLASH_ROMREADY,
	ROM_DATA => FLASH_DO_SLOW,

	AUDIO_OUT => SID_AUDIO_SIGNED
);

SID_EXT_ADC <= (others=>ADC_FILTERED2);

POTX_RESET <= 'Z' when SID_POT_RESET='0' else '0';
POTY_RESET <= 'Z' when SID_POT_RESET='0' else '0';

--------------------------------------------------------
-- ADC, for the EXT_IN of the SIDs
--------------------------------------------------------
adc_on : if enable_adc=1 generate
	-- The pokeymax boards with an ADC clock it at 49.152MHz. There is no such clock here, so it
	-- runs on CLK, for 57K samples a second.
	adc : entity work.adc_input
	GENERIC MAP
	(
		audio_detect => adc_audio_detect
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ADC_TX_P => ADC_TX_P,
		ADC_RX_P => EXT_IN_P,

		VOLUME => ADC_VOLUME,

		AUDIO_OUT => ADC_AUDIO,
		AUDIO_VALID => open,
		AUDIO_DETECTED => ADC_DETECTED
	);

	-- hold the last sample while there is no audio
	process(CLK,RESET_N)
	begin
		if (RESET_N='0') then
			ADC_HOLD_REG <= (others=>'0');
		elsif (CLK'event and CLK='1') then
			ADC_HOLD_REG <= ADC_HOLD_NEXT;
		end if;
	end process;

	ADC_HOLD_NEXT <= ADC_AUDIO when ADC_DETECTED='1' else ADC_HOLD_REG;

	adcfilter1 : entity work.simple_low_pass_filter
	PORT MAP
	(
		CLK => CLK,
		AUDIO_IN => signed_to_unsigned(ADC_HOLD_REG),
		SAMPLE_IN => MHZ179_ENABLE,
		AUDIO_OUT => ADC_FILTERED1
	);

	adcfilter2 : entity work.simple_low_pass_filter
	PORT MAP
	(
		CLK => CLK,
		AUDIO_IN => ADC_FILTERED1,
		SAMPLE_IN => MHZ179_ENABLE,
		AUDIO_OUT => ADC_FILTERED2
	);
end generate adc_on;

adc_off : if enable_adc=0 generate
	ADC_TX_P <= '0';
	ADC_FILTERED2 <= to_unsigned(32768,16); -- silence
end generate adc_off;

--------------------------------------------------------
-- PSG
--------------------------------------------------------
PSG_PROFILE_ADDR(6 downto 5) <= PSG_PROFILESEL;

psg_on : if enable_psg=1 generate
	psgs : entity work.PSG_pair
	GENERIC MAP
	(
		ext_clk_enable => 0
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ENABLE_2MHZ => ENABLE_DOUBLE_CYCLE,
		ENABLE_1MHZ => ENABLE_CYCLE,
		ENABLE_PHI2 => ENABLE_CYCLE,
		EXT_CLK => '0',

		ADDR => ADDR_IN(3 downto 0),
		WRITE_ENABLE => PSG_WRITE_ENABLE,
		DI => WRITE_DATA,
		DO => PSG_DO,

		FREQ => PSG_FREQ,
		STEREOMODE => PSG_STEREOMODE,
		ENVELOPE16 => PSG_ENVELOPE16,

		PROFILE_ADDR => PSG_PROFILE_ADDR(4 downto 0),
		PROFILE_REQUEST => PSG_PROFILE_REQUEST,
		PROFILE_READY => PSG_PROFILE_READY,
		PROFILE_DATA => FLASH_DO_SLOW(15 downto 0),

		AUDIO_OUT => PSG_AUDIO_UNSIGNED
	);
end generate psg_on;

psg_off : if enable_psg=0 generate
	PSG_AUDIO_UNSIGNED <= (others=>to_unsigned(0,16));
	PSG_DO <= (others=>(others=>'0'));
	PSG_PROFILE_REQUEST <= '0';
	PSG_PROFILE_ADDR(4 downto 0) <= (others=>'0');
end generate psg_off;

--------------------------------------------------------
-- COVOX or SAMPLE
--------------------------------------------------------
covox_on : if enable_covox=1 and enable_sample=0 generate
	covox1 : entity work.covox_top
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		WRITE_ENABLE => SAMPLE_WRITE_ENABLE,
		ADDR => ADDR_IN(1 downto 0),
		DI => WRITE_DATA,
		DO => SAMPLE_DO,
		AUDIO0 => SAMPLE_AUDIO_SIGNED(0),
		AUDIO1 => SAMPLE_AUDIO_SIGNED(1)
	);
end generate covox_on;

covox_off : if enable_covox=0 and enable_sample=0 generate
	SAMPLE_DO <= (others=>'0');
	SAMPLE_AUDIO_SIGNED <= (others=>to_signed(0,16));
end generate covox_off;

sample_on : if enable_sample=1 generate
	sample1 : entity work.sample_top
	GENERIC MAP
	(
		enable_record => 0,
		enable_copper => enable_copper
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ENABLE => MHZ358_ENABLE,
		ENABLE_SCANLINE => ENABLE_SCANLINE(0),
		REQUEST => REQUEST,

		WRITE_ENABLE => SAMPLE_WRITE_ENABLE,
		READ_ENABLE => SAMPLE_READ_ENABLE,
		ADDR => ADDR_IN(4 downto 0),
		DI => WRITE_DATA,
		DO => SAMPLE_DO,
		AUDIO0 => SAMPLE_AUDIO_SIGNED(0),
		AUDIO1 => SAMPLE_AUDIO_SIGNED(1),
		IRQ => SAMPLE_IRQ,

		AUDIO_IN0 => to_signed(0,16),
		AUDIO_IN1 => to_signed(0,16),
		AUDIO_IN2 => to_signed(0,16),
		AUDIO_IN3 => to_signed(0,16),

		RAM_ADDR => SAMPLE_RAM_ADDRESS,
		RAM_WRITE_ENABLE => SAMPLE_RAM_WRITE_ENABLE,
		RAM_DATA => SAMPLE_RAM_READ_DATA,
		RAM_BUSY => SAMPLE_RAM_BUSY,
		RAM_WRITE_DATA => SAMPLE_RAM_WRITE_DATA,
		RAM_READ_STEPPED => SAMPLE_READ_STEPPED,
		RAM_STEP_BACK => SAMPLE_STEP_BACK,

		COPPER_AREA_EN => COPPER_AREA_EN, -- chips present and not restricted
		COPPER_VISIBLE => RESTRICT2,      -- the copper's registers
		INTBUS_REQUEST => COPPER_REQUEST, -- held until INTBUS_ACK
		INTBUS_ACK => COPPER_ACK,
		INTBUS_ADDR => COPPER_ADDR,
		INTBUS_WRITE_ENABLE => COPPER_WRITE_ENABLE,
		INTBUS_DI => DO_MUX,
		INTBUS_WRITE_DATA => COPPER_DO,

		ADPCM_STEP_ADDR => ADPCM_STEP_ADDR,
		ADPCM_STEP_REQUEST => ADPCM_STEP_REQUEST,
		ADPCM_STEP_READY => ADPCM_STEP_READY,
		ADPCM_STEP_VALUE => FLASH_DO_SLOW(14 downto 0)
	);
end generate sample_on;

-- no sample engine, no copper: keep the bus arbiter's inputs defined
sample_off : if enable_sample=0 generate
	SAMPLE_IRQ <= '0';
	SAMPLE_READ_STEPPED <= '0';
	SAMPLE_RAM_ADDRESS <= (others=>'0');
	SAMPLE_RAM_WRITE_ENABLE <= '0';
	SAMPLE_RAM_WRITE_DATA <= (others=>'0');
	ADPCM_STEP_REQUEST <= '0';
	ADPCM_STEP_ADDR <= (others=>'0');
	COPPER_REQUEST <= '0';
	COPPER_ADDR <= (others=>'0');
	COPPER_WRITE_ENABLE <= '0';
	COPPER_DO <= (others=>'0');
end generate sample_off;

sample_ram_on : if enable_sample=1 generate
	sample_ram1 : entity work.sample_ram
	GENERIC MAP
	(
		SPACE => sample_ram_size
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ADDRESS => SAMPLE_RAM_ADDRESS,
		WRITE_ENABLE => SAMPLE_RAM_WRITE_ENABLE,
		WRITE_DATA => SAMPLE_RAM_WRITE_DATA,
		READ_DATA => SAMPLE_RAM_READ_DATA,
		BUSY => SAMPLE_RAM_BUSY
	);
end generate sample_ram_on;

sample_ram_off : if enable_sample=0 generate
	SAMPLE_RAM_READ_DATA <= (others=>'0');
	SAMPLE_RAM_BUSY <= '0';
end generate sample_ram_off;

--------------------------------------------------------
-- AMY
--------------------------------------------------------
amy_on : if enable_amy=1 generate
	amy1 : entity work.amy1_top
	GENERIC MAP
	(
		USE_TICK => false,
		STEP_NUM => 3,
		STEP_DEN => 7
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		WRITE_ENABLE => AMY_WRITE_ENABLE,
		ADDR => ADDR_IN(3 downto 0),
		DI => WRITE_DATA,
		DO => AMY_DO,
		FIFO_FULL => AMY_FULL,

		rom_addr => AMY_FLASH_ADDR,
		rom_data => FLASH_DO_SLOW,
		rom_request => AMY_FLASH_ROMREQUEST,
		rom_ready => AMY_FLASH_ROMREADY,

		AUDIO_L => AMY_AUDIO_SIGNED(0),
		AUDIO_R => AMY_AUDIO_SIGNED(1)
	);
end generate amy_on;

amy_off : if enable_amy=0 generate
	AMY_AUDIO_SIGNED <= (others=>to_signed(0,16));
	AMY_DO <= (others=>'0');
	AMY_FULL <= '0';
	AMY_FLASH_ROMREQUEST <= '0';
	AMY_FLASH_ADDR <= (others=>'0');
end generate amy_off;

--------------------------------------------------------
-- AUDIO mixing
--------------------------------------------------------
mixer1 : entity work.mixer
GENERIC MAP
(
	ch_enable => mixer_ch_enable
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	ENABLE_CYCLE => ENABLE_CYCLE,

	POST_DIVIDE => POST_DIVIDE,
	DETECT_RIGHT => DETECT_RIGHT,
	FANCY_ENABLE => FANCY_ENABLE,
	B_CH0_EN => "0000",
	B_CH1_EN => "0000",

	L_CH0 => unsigned_to_signed(POKEY_AUDIO_UNSIGNED(0)),
	R_CH0 => unsigned_to_signed(POKEY_AUDIO_UNSIGNED(1)),
	L_CH1 => unsigned_to_signed(POKEY_AUDIO_UNSIGNED(2)),
	R_CH1 => unsigned_to_signed(POKEY_AUDIO_UNSIGNED(3)),
	L_CH2 => SAMPLE_AUDIO_SIGNED(0),
	R_CH2 => SAMPLE_AUDIO_SIGNED(1),
	L_CH3 => SID_AUDIO_SIGNED(0),
	R_CH3 => SID_AUDIO_SIGNED(1),
	L_CH4 => unsigned_to_signed(PSG_AUDIO_UNSIGNED(0)),
	R_CH4 => unsigned_to_signed(PSG_AUDIO_UNSIGNED(1)),
	L_CH5 => AMY_AUDIO_SIGNED(0),
	R_CH5 => AMY_AUDIO_SIGNED(1),
	B_CH0 => (others=>'0'),
	B_CH1 => (others=>'0'),

	MUTE_CHANNEL => '0',

	AUDIO_0_SIGNED => AUDIO_MIXED_SIGNED(0),
	AUDIO_1_SIGNED => AUDIO_MIXED_SIGNED(1),
	AUDIO_2_SIGNED => AUDIO_MIXED_SIGNED(2),
	AUDIO_3_SIGNED => AUDIO_MIXED_SIGNED(3)
);

--------------------------------------------------------
-- AUDIO output
--------------------------------------------------------
dacs : entity work.audio_dacs
GENERIC MAP
(
	IMPLEMENTATION => sigmadelta_implementation,
	LOWPASS => lowpass,
	enable_audout2 => 0,
	audout2_on_audout3 => 0
)
PORT MAP
(
	CLK => CLK,
	CLK116 => CLK116,
	CLK106 => CLK106,
	RESET_N => RESET_N,
	ENABLE_179 => ENABLE_CYCLE,

	AUDIO_IN => AUDIO_MIXED_SIGNED,
	CHANNEL_EN => CHANNEL_EN(3 downto 0),

	AUDIO_OUT => AUDIO_SIGMADELTA
);

spdif_on : if enable_spdif=1 generate
	spdif : entity work.spdif_output
	PORT MAP
	(
		CLK => CLK,
		CLK6144 => CLK6144,
		ENABLE_179 => ENABLE_CYCLE,

		AUDIO_LEFT => AUDIO_MIXED_SIGNED(2),
		AUDIO_RIGHT => AUDIO_MIXED_SIGNED(3),

		SPDIF_OUT => SPDIF_OUT
	);

	EXT(spdif_bit) <= SPDIF_OUT when CHANNEL_EN(4)='1' else 'Z'; -- TODO wrong clock domain
end generate spdif_on;

--------------------------------------------------------
-- OUTPUT PINS
--------------------------------------------------------
EXT <= (others=>'Z');

AUDIO_INT <= AUDIO_SIGMADELTA(0); --L (internal)
-- ext AUD pins:
AUDIO_LEFT <= AUDIO_SIGMADELTA(2);
AUDIO_RIGHT <= AUDIO_SIGMADELTA(3);

IRQ <= '0' when (IRQ_EN='1' and (and_reduce(POKEY_IRQ)='0')) or (IRQ_EN='0' and POKEY_IRQ(0)='0') or (SAMPLE_IRQ='1') else 'Z';

irq_on : if irq_bit>0 generate
	EXT(irq_bit) <= IRQ;
end generate irq_on;

D <= BUS_DATA when BUS_OE='1' else (others=>'Z');

END vhdl;
