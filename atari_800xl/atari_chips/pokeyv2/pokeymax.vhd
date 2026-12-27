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

-- The PokeyMAX boards: pins, PLLs, 6502 bus, flash, sample RAM, ADC and DACs around
-- pokeymax_core, which has the rest. All board versions use this top level.
ENTITY pokeymax IS 
	GENERIC
	(
		pokeys : integer := 1; -- 1-4
		lowpass : integer := 0; -- 0=lowpass off, 1=lowpass on (only needed for hdmi/spdif and we already have a local filter there)
		enable_auto_stereo : integer := 0;   -- 1=auto detect a4 => not toggling => mono

		fancy_switch_bit : integer := 20; -- 0=ext is low => mono
		gtia_audio_bit : integer := 0;    -- 0=no gtia on l/r,1=gtia mixed on l/r
		detect_right_on_by_default : integer := 1; 
		saturate_on_by_default : integer := 1; 
		a4_bit : integer := 0;
		a5_bit : integer := 0;
		a6_bit : integer := 0;
		a7_bit : integer := 0;
		cs0_bit : integer := 18;
		cs1_bit : integer := 19;
		spdif_bit : integer := 0;
		ps2clk_bit : integer := 0;
		ps2dat_bit : integer := 0;

		adc_audio_detect : integer := 0;  -- Detect 0 crossing/amplitude etc, otherwise silence
		adc_fir_filter_v4 : integer := 0;    -- Filter out interference from keyboard scan etc
		sigmadelta_implementation : integer := 2; -- 4 is dithered 2nd order (recommended if it fits), 2 is 2nd order without dithering

		ext_bits : integer := 3; 
		pll_v2 : integer := 1;

		enable_amy : integer := 0;
		enable_sid : integer := 0;
		enable_psg : integer := 0;
		enable_covox : integer := 0;
		enable_sample : integer := 0;
		enable_flash : integer := 0;
		enable_audout2: integer := 1;
		audout2_on_audout3 : integer := 0;
		enable_spdif: integer := 0;
		enable_ps2: integer := 0;
		enable_adc: integer := 0;
		enable_routing: integer := 0;
		enable_copper: integer := 0;
		enable_sio_fifo: integer := 0;  -- SIO receive FIFO on POKEY 1 (one M9K), see sio_fifo_spec.md
		paddle_lvds: integer := 0;
		paddle_comp: integer := 1;
		enable_iox: integer := 1;
	
		sid_wave_base : integer := 42496; --to_integer(unsigned(x"a600"));

		sample_ram_size : integer := 43008; -- 42K or 64K (65536): CAPABILITY2 has no others

		flash_addr_bits : integer := 16;

		ext_clk_enable : integer := 0; -- Use PADDLE(6) for sid clk enable, PADDLE(7) for psg

   		version : STRING  := "DEVELOPR" -- 8 char string atascii
	);
	PORT
	(
		PHI2 : IN STD_LOGIC;
		
		CLK_OUT : OUT STD_LOGIC; -- Use PHI2 and internal oscillator to create a clock, feed out here
		CLK_SLOW : IN STD_LOGIC; -- ... and back in here, then to pll!		

		CLK0 : IN STD_LOGIC; -- 50MHz on v3 only
		CLK1 : IN STD_LOGIC; -- 50MHz on v3 only
		
		D :  INOUT  STD_LOGIC_VECTOR(7 DOWNTO 0);
		A :  IN  STD_LOGIC_VECTOR(3 DOWNTO 0);
		W_N : IN STD_LOGIC;
		IRQ : INOUT STD_LOGIC;
		SOD : OUT STD_LOGIC;
		ACLK : OUT STD_LOGIC;
		BCLK : INOUT STD_LOGIC;
		SID : IN STD_LOGIC;
		CS0_N : IN STD_LOGIC; -- not on v1 (a virtual pin there, and cs0_bit => 0)
		CS1 : IN STD_LOGIC;

		AUD : OUT STD_LOGIC_VECTOR(4 DOWNTO 1);

		EXT : INOUT STD_LOGIC_VECTOR(EXT_BITS DOWNTO 1);

	        -- V4
		PADDLE_P : INOUT STD_LOGIC_VECTOR((7*paddle_lvds) DOWNTO (1-paddle_lvds));
		PADDLE_N : INOUT STD_LOGIC_VECTOR((7*paddle_lvds) DOWNTO (1-paddle_lvds));
		K : OUT STD_LOGIC_VECTOR((5-(5*enable_iox)) DOWNTO enable_iox);
		KR1 : IN STD_LOGIC;
		KR2 : IN STD_LOGIC;
		ADC_TX_P : OUT STD_LOGIC;
		--ADC_TX_N : OUT STD_LOGIC;
		ADC_RX_P : IN STD_LOGIC;
		--ADC_RX_N : IN STD_LOGIC

	        -- V2-V3
		PADDLE : IN STD_LOGIC_VECTOR((7*paddle_comp) DOWNTO (1-paddle_comp));
		POTRESET_N : OUT STD_LOGIC; -- not on v1 (a virtual pin there)

		IOX_RST : OUT STD_LOGIC;
		IOX_INT : IN STD_LOGIC;
		IOX_SDA : INOUT STD_LOGIC;
		IOX_SCL : INOUT STD_LOGIC
	);
END pokeymax;

ARCHITECTURE vhdl OF pokeymax IS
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

	component pllv3
		port (
			inclk0   : in  std_logic := '0';
			c0 : out std_logic;
			c1 : out std_logic;
			c2 : out std_logic;
			c3 : out std_logic;
			locked   : out std_logic
		);
	end component;

	component paddle_gpio is
        port (
                dout     : out   std_logic_vector(7 downto 0);                    --     dout.export
                din      : in    std_logic_vector(7 downto 0) := (others => '0'); --      din.export
                pad_io   : inout std_logic_vector(7 downto 0) := (others => '0'); --   pad_io.export
                pad_io_b : inout std_logic_vector(7 downto 0) := (others => '0'); -- pad_io_b.export
                oe       : in    std_logic_vector(7 downto 0) := (others => '0')  --       oe.export
        );
	end component paddle_gpio;

	-- clocks and reset
	signal OSC_CLK : std_logic; -- about 82MHz! Always?? Massive range on data sheet
	signal CLK : std_logic;
	signal CLK116 : std_logic;
	signal CLK106 : std_logic;
	signal CLK6144 : std_logic; --spdif
	signal CLK49152 : std_logic; --adc
	signal RESET_N : std_logic;
	signal PLL_LOCKED : std_logic;

	signal ENABLE_CYCLE : std_logic;
	signal ENABLE_DOUBLE_CYCLE : std_logic;

	-- pins
	signal EXT_INT : std_logic_vector(20 downto 0);
	signal AIN : std_logic_vector(7 downto 0);
	signal CS0NMOD : std_logic;
	signal CS1MOD : std_logic;
	signal CS_COMB : std_logic;
	signal BUS_DATA : std_logic_vector(7 downto 0);
	signal BUS_OE : std_logic;
	signal PADDLE_ADJ : std_logic_vector(7 downto 0);
	signal POTRESET : std_logic;
	signal SPDIF_OUT : std_logic;

	signal FANCY_ENABLE : std_logic;
	signal FANCY_SWITCH : std_logic;
	signal A4_DETECTED : std_logic;

	-- 6502
	signal CPU_REQUEST : std_logic;
	signal CPU_ACK : std_logic;
	signal CPU_ADDR : std_logic_vector(7 downto 0);
	signal CPU_WRITE_DATA : std_logic_vector(7 downto 0);
	signal CPU_WRITE_N : std_logic;
	signal DO_MUX : std_logic_vector(7 downto 0);
	signal DRIVE_DO_MUX : std_logic;
	signal IRQ_N : std_logic;

	-- config
	signal ADC_VOLUME : std_logic_vector(1 downto 0);
	signal SIO_DATA_VOLUME : std_logic_vector(1 downto 0);
	signal CHANNEL_EN : std_logic_vector(4 downto 0);

	-- pokey 1
	signal SIO_CLOCKIN_IN : std_logic;
	signal SIO_CLOCKIN_OUT : std_logic;
	signal SIO_CLOCKIN_OE : std_logic;
	signal SIO_CLOCKOUT : std_logic;
	signal SIO_TXD : std_logic;
	signal SIO_RXD : std_logic;

	signal KEYBOARD_SCAN : std_logic_vector(5 downto 0);
	signal KEYBOARD_RESPONSE : std_logic_vector(1 downto 0);
	signal KEYBOARD_SCAN_UPDATE : std_logic;
	signal KEYBOARD_SCAN_ENABLE : std_logic;

	-- sample ram
	signal SAMPLE_RAM_ADDRESS : std_logic_vector(15 downto 0);
	signal SAMPLE_RAM_WRITE_ENABLE : std_logic;
	signal SAMPLE_RAM_READ_DATA : std_logic_vector(7 downto 0);
	signal SAMPLE_RAM_WRITE_DATA : std_logic_vector(7 downto 0);
	signal SAMPLE_RAM_BUSY : std_logic;

	-- gtia and sio audio
	signal GTIA_AUDIO : std_logic;
	signal SIO_AUDIO_UNSIGNED : unsigned(15 downto 0);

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

	signal FIR_DATA_REQUEST : std_logic;
	signal FIR_DATA_READY : std_logic;
	signal FIR_DATA_ADDRESS : std_logic_vector(9 downto 0);

	signal AMY_FLASH_ROMREQUEST : std_logic;
	signal AMY_FLASH_ROMREADY : std_logic;
	signal AMY_FLASH_ADDR : std_logic_vector(16 downto 0);   -- the image is 2K words: bits 10..0 used

	-- flash requesters that exist in this build (bit n = flash_req(n+1))
	constant flash_req_enable : std_logic_vector(8 downto 0) :=
	(
		0 => '1',                                              -- cpu
		1 => '1',                                              -- config regs
		2 => to_sl(enable_sample=1),                           -- adpcm step table
		3 => to_sl(enable_sid=1),                              -- sid 1 tables
		4 => to_sl(enable_sid=1),                              -- sid 2 tables
		5 => to_sl(enable_psg=1),                              -- psg volume profile
		6 => '1',                                              -- pokey mixing profile
		7 => to_sl(enable_adc=1 and adc_fir_filter_v4=1),      -- adc fir coefficients
		8 => to_sl(enable_amy=1)                               -- amy rom tables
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

-- The .sdc files name the plls and the flash controller by their path, so these stay in the top level
pll_v2_inst : if pll_v2=1 generate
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
	CLK49152 <= '0';
end generate;

pll_v3_inst : if pll_v2=0 generate
	pll_inst : pllv3
	PORT MAP
	(
		inclk0 => CLK0, --49.192 (50 on prototype)
		c0 => CLK, --56ish
		c1 => CLK116,  --56ish
		c2 => CLK106,  --106ish
		c3 => CLK6144,  --6.44MHz
		locked => PLL_LOCKED
	);
	CLK49152 <= CLK0;
end generate;

pll_sync : entity work.pll_reset_sync
PORT MAP
(
	CLK => CLK116,
	PLL_LOCKED => PLL_LOCKED,
	RESET_N => RESET_N
);

--------------------------------------------------------
-- INPUT PINS
--------------------------------------------------------
-- the *_bit generics pick one of these
EXT_INT(0) <= '0';  --force to 0
EXT_INT(ext_bits downto 1) <= EXT;
EXT_INT(17 downto ext_bits+1) <= (others=>'1');
EXT_INT(18) <= CS0_N;
EXT_INT(19) <= CS1;
EXT_INT(20) <= '1';

AIN(3 downto 0) <= A;
AIN(4) <= EXT_INT(a4_bit);
AIN(5) <= EXT_INT(a5_bit);
AIN(6) <= EXT_INT(a6_bit);
AIN(7) <= EXT_INT(a7_bit);

CS0NMOD <= EXT_INT(cs0_bit);
CS1MOD <= EXT_INT(cs1_bit);
CS_COMB <= CS1MOD and not(CS0NMOD);

synchronizer_gtia_audio : entity work.synchronizer
	port map (clk=>clk, raw=>EXT_INT(gtia_audio_bit), sync=>GTIA_AUDIO);
synchronizer_fancy_enable : entity work.synchronizer
	port map (clk=>clk, raw=>EXT_INT(fancy_switch_bit), sync=>FANCY_SWITCH);

auto_stereo : if enable_auto_stereo=1 generate -- auto detect
	a4 : entity work.stereo_detect
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		A => AIN(4), -- raw...
		DETECT => A4_DETECTED
	);
end generate;

auto_stereo_off : if enable_auto_stereo=0 generate -- manual switch
	A4_DETECTED <= '1';
end generate;

FANCY_ENABLE <= FANCY_SWITCH and A4_DETECTED;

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

--------------------------------------------------------
-- POKEYMAX: bus, config, sound chips and mixer
--------------------------------------------------------
core : entity work.pokeymax_core
GENERIC MAP
(
	pokeys => pokeys,
	enable_amy => enable_amy,
	enable_sid => enable_sid,
	enable_psg => enable_psg,
	enable_covox => enable_covox,
	enable_sample => enable_sample,
	enable_flash => enable_flash,
	enable_adc => enable_adc,
	enable_routing => enable_routing,
	enable_copper => enable_copper,
	enable_sio_fifo => enable_sio_fifo,
	enable_iox => enable_iox,
	ext_clk_enable => ext_clk_enable,

	detect_right_on_by_default => detect_right_on_by_default,
	saturate_on_by_default => saturate_on_by_default,
	page2_wired => to_int(a5_bit/=0),

	sid_wave_base => sid_wave_base,
	sample_ram_size => sample_ram_size,
	flash_addr_bits => flash_addr_bits,

	version => version
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	ENABLE_CYCLE => ENABLE_CYCLE,
	ENABLE_DOUBLE_CYCLE => ENABLE_DOUBLE_CYCLE,

	FANCY_ENABLE => FANCY_ENABLE,

	CPU_REQUEST => CPU_REQUEST,
	CPU_ADDR => CPU_ADDR,
	CPU_WRITE_DATA => CPU_WRITE_DATA,
	CPU_WRITE_N => CPU_WRITE_N,
	CPU_ACK => CPU_ACK,
	DATA_OUT => DO_MUX,
	DRIVE_DATA_OUT => DRIVE_DO_MUX,

	IRQ_N => IRQ_N,

	SIO_RXD => SIO_RXD,
	SIO_TXD => SIO_TXD,
	SIO_CLOCKIN_IN => SIO_CLOCKIN_IN,
	SIO_CLOCKIN_OUT => SIO_CLOCKIN_OUT,
	SIO_CLOCKIN_OE => SIO_CLOCKIN_OE,
	SIO_CLOCKOUT => SIO_CLOCKOUT,

	KEYBOARD_SCAN => KEYBOARD_SCAN,
	KEYBOARD_SCAN_UPDATE => KEYBOARD_SCAN_UPDATE,
	KEYBOARD_SCAN_ENABLE => KEYBOARD_SCAN_ENABLE,
	KEYBOARD_RESPONSE => KEYBOARD_RESPONSE,

	POT_IN => PADDLE_ADJ,
	POT_RESET => POTRESET,

	GTIA_AUDIO => GTIA_AUDIO,
	SIO_AUDIO => SIO_AUDIO_UNSIGNED,
	ADC_VOLUME => ADC_VOLUME,
	SIO_DATA_VOLUME => SIO_DATA_VOLUME,

	AUDIO_OUT => AUDIO_MIXED_SIGNED,
	CHANNEL_EN => CHANNEL_EN,

	SAMPLE_RAM_ADDRESS => SAMPLE_RAM_ADDRESS,
	SAMPLE_RAM_WRITE_ENABLE => SAMPLE_RAM_WRITE_ENABLE,
	SAMPLE_RAM_WRITE_DATA => SAMPLE_RAM_WRITE_DATA,
	SAMPLE_RAM_READ_DATA => SAMPLE_RAM_READ_DATA,
	SAMPLE_RAM_BUSY => SAMPLE_RAM_BUSY,

	CPU_FLASH_REQUEST => CPU_FLASH_REQUEST,
	CPU_FLASH_COMPLETE => CPU_FLASH_COMPLETE,
	CPU_FLASH_ADDR => CPU_FLASH_ADDR,
	CPU_FLASH_CFG => CPU_FLASH_CFG,
	CPU_FLASH_DATA => CPU_FLASH_DATA,
	CPU_FLASH_WRITE_N => CPU_FLASH_WRITE_N,

	CONFIG_FLASH_REQUEST => CONFIG_FLASH_REQUEST,
	CONFIG_FLASH_COMPLETE => CONFIG_FLASH_COMPLETE,
	CONFIG_FLASH_ADDR => CONFIG_FLASH_ADDR,

	ADPCM_STEP_REQUEST => ADPCM_STEP_REQUEST,
	ADPCM_STEP_READY => ADPCM_STEP_READY,
	ADPCM_STEP_ADDR => ADPCM_STEP_ADDR,

	SID_ROM_REQUEST => SID_FLASH_ROMREQUEST,
	SID_ROM_READY => SID_FLASH_ROMREADY,
	SID_ROM_ADDR1 => SID_FLASH1_ADDR,
	SID_ROM_ADDR2 => SID_FLASH2_ADDR,

	PSG_PROFILE_REQUEST => PSG_PROFILE_REQUEST,
	PSG_PROFILE_READY => PSG_PROFILE_READY,
	PSG_PROFILE_ADDR => PSG_PROFILE_ADDR,

	POKEY_PROFILE_REQUEST => POKEY_PROFILE_REQUEST,
	POKEY_PROFILE_READY => POKEY_PROFILE_READY,
	POKEY_PROFILE_ADDR => POKEY_PROFILE_ADDR,

	AMY_ROM_REQUEST => AMY_FLASH_ROMREQUEST,
	AMY_ROM_READY => AMY_FLASH_ROMREADY,
	AMY_ROM_ADDR => AMY_FLASH_ADDR,

	FLASH_DO => FLASH_DO_SLOW
);

--------------------------------------------------------
-- FLASH
--------------------------------------------------------
flash_on : if enable_flash=1 generate
	signal SID_FLASH1_ADDR_FULL : std_logic_vector(flash_addr_bits-1 downto 0);
	signal SID_FLASH2_ADDR_FULL : std_logic_vector(flash_addr_bits-1 downto 0);
begin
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

		flash_req8_addr(12 downto 12) => (others=>'0'),
		flash_req8_addr(11 downto 0) => "11"&FIR_DATA_ADDRESS, -- Clash??

		flash_req9_addr(12 downto 11) => "10",
		flash_req9_addr(10 downto 0) => AMY_FLASH_ADDR(10 downto 0),

		flash_req_request(0) => CPU_FLASH_REQUEST,
		flash_req_request(1) => CONFIG_FLASH_REQUEST,
		flash_req_request(2) => ADPCM_STEP_REQUEST,
		flash_req_request(3) => SID_FLASH_ROMREQUEST(0),
		flash_req_request(4) => SID_FLASH_ROMREQUEST(1),
		flash_req_request(5) => PSG_PROFILE_REQUEST,
		flash_req_request(6) => POKEY_PROFILE_REQUEST,
		flash_req_request(7) => FIR_DATA_REQUEST,
		flash_req_request(8) => AMY_FLASH_ROMREQUEST,
		flash_req_complete => open,

		flash_req_complete_slow(0) => CPU_FLASH_COMPLETE,
		flash_req_complete_slow(1) => CONFIG_FLASH_COMPLETE,
		flash_req_complete_slow(2) => ADPCM_STEP_READY,
		flash_req_complete_slow(3) => SID_FLASH_ROMREADY(0),
		flash_req_complete_slow(4) => SID_FLASH_ROMREADY(1),
		flash_req_complete_slow(5) => PSG_PROFILE_READY,
		flash_req_complete_slow(6) => POKEY_PROFILE_READY,
		flash_req_complete_slow(7) => FIR_DATA_READY,
		flash_req_complete_slow(8) => AMY_FLASH_ROMREADY,

		flash_data_out_slow => FLASH_DO_SLOW
	);
end generate;

flash_off : if enable_flash=0 generate
	FLASH_DO_SLOW <= (others=>'0');
	CPU_FLASH_COMPLETE <= '0';
	CONFIG_FLASH_COMPLETE <= '0';
	ADPCM_STEP_READY <= '0';
	SID_FLASH_ROMREADY <= "00";
	PSG_PROFILE_READY <= '0';
	POKEY_PROFILE_READY <= '0';
	FIR_DATA_READY <= '0';
	AMY_FLASH_ROMREADY <= '0';
end generate;

--------------------------------------------------------
-- SAMPLE RAM
--------------------------------------------------------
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
-- KEYBOARD and PADDLES
--------------------------------------------------------
keyboard : entity work.keyboard_input
GENERIC MAP
(
	enable_iox => enable_iox,
	enable_ps2 => enable_ps2
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

	KEYBOARD_SCAN => KEYBOARD_SCAN,
	KEYBOARD_SCAN_UPDATE => KEYBOARD_SCAN_UPDATE,
	KEYBOARD_SCAN_ENABLE => KEYBOARD_SCAN_ENABLE,
	KEYBOARD_RESPONSE => KEYBOARD_RESPONSE,
	POT_RESET => POTRESET,

	K => K,
	KR1 => KR1,
	KR2 => KR2,

	IOX_RST => IOX_RST,
	IOX_INT => IOX_INT,
	IOX_SDA => IOX_SDA,
	IOX_SCL => IOX_SCL,

	PS2_CLK => EXT_INT(ps2clk_bit),
	PS2_DAT => EXT_INT(ps2dat_bit)
);

paddle_lvds_on : if paddle_lvds=1 generate
	paddle_lvds_rx0 : paddle_gpio
	PORT MAP
	(
		dout => PADDLE_ADJ,
		din => (others=>'0'),
		pad_io => PADDLE_P,
		pad_io_b => PADDLE_N,
		oe => (others=>POTRESET)
	);
end generate paddle_lvds_on;

paddle_comp_on : if paddle_comp=1 generate
	POTRESET_N <= not(POTRESET) when ext_clk_enable=0 else '1';
	PADDLE_ADJ <= PADDLE;
end generate paddle_comp_on;

--------------------------------------------------------
-- SIO audio
--------------------------------------------------------
sio_audio1 : entity work.sio_audio
GENERIC MAP
(
	enable_adc => enable_adc,
	audio_detect => adc_audio_detect,
	enable_fir_filter => adc_fir_filter_v4
)
PORT MAP
(
	CLK => CLK,
	CLK49152 => CLK49152,
	RESET_N => RESET_N,

	SIO_RXD => SID,
	ADC_TX_P => ADC_TX_P,
	ADC_RX_P => ADC_RX_P,

	ADC_VOLUME => ADC_VOLUME,
	SIO_DATA_VOLUME => SIO_DATA_VOLUME,

	FIR_REQUEST => FIR_DATA_REQUEST,
	FIR_ADDR => FIR_DATA_ADDRESS,
	FIR_DATA => FLASH_DO_SLOW,
	FIR_READY => FIR_DATA_READY,

	AUDIO_OUT => SIO_AUDIO_UNSIGNED
);

--------------------------------------------------------
-- AUDIO output
--------------------------------------------------------
dacs : entity work.audio_dacs
GENERIC MAP
(
	IMPLEMENTATION => sigmadelta_implementation,
	LOWPASS => lowpass,
	enable_audout2 => enable_audout2,
	audout2_on_audout3 => audout2_on_audout3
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

ACLK <= SIO_CLOCKOUT;
BCLK <= '0' when (SIO_CLOCKIN_OE='1' and SIO_CLOCKIN_OUT='0') else 'Z';
SIO_CLOCKIN_IN <= BCLK;

SOD <= '0' when SIO_TXD='0' else 'Z';
SIO_RXD <= SID;

AUD(1) <= AUDIO_SIGMADELTA(0); --L (internal), pin37
-- ext AUD pins:
AUD(2) <= AUDIO_SIGMADELTA(1); --R (external version of internal, if present on board)
AUD(3) <= AUDIO_SIGMADELTA(2); --L
AUD(4) <= AUDIO_SIGMADELTA(3); --R

IRQ <= '0' when IRQ_N='0' else 'Z';

D <= BUS_DATA when BUS_OE='1' else (others=>'Z');

END vhdl;
