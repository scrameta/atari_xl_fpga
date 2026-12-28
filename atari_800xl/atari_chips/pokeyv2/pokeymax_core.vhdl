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

-- The PokeyMAX, without its board: the register bus with the 6502 and copper arbiter, the
-- config registers, the sound chips and the mixer. pokeymax.vhd connects it to the pins, the
-- PLLs, the internal flash, the sample RAM and the DACs. Other systems (Tonnere, MiSTer) need
-- to provide their own versions of these.
ENTITY pokeymax_core IS
GENERIC
(
	pokeys : integer := 1; -- 1-4
	enable_amy : integer := 0;
	enable_sid : integer := 0;
	enable_psg : integer := 0;
	enable_covox : integer := 0;
	enable_sample : integer := 0;
	enable_flash : integer := 0;
	enable_adc : integer := 0;
	enable_routing : integer := 0;
	enable_copper : integer := 0;
	enable_sio_fifo : integer := 0;
	enable_iox : integer := 1;       -- pokey's keyboard scan is for the i2c io expander
	ext_clk_enable : integer := 0;   -- Use POT_IN(6) for sid clk enable, POT_IN(7) for psg

	detect_right_on_by_default : integer := 1;
	saturate_on_by_default : integer := 1;
	page2_wired : integer := 1;      -- A5 is connected, so the config page at $20 can be reached

	sid_wave_base : integer := 42496; --to_integer(unsigned(x"a600"));
	sample_ram_size : integer := 43008; -- 42K or 64K (65536): CAPABILITY2 has no others
	flash_addr_bits : integer := 16;

	version : STRING := "DEVELOPR" -- 8 char string atascii
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	ENABLE_CYCLE : IN STD_LOGIC;                             -- once per 6502 cycle
	ENABLE_DOUBLE_CYCLE : IN STD_LOGIC;                      -- twice per 6502 cycle

	FANCY_ENABLE : IN STD_LOGIC;                             -- 0=only the first 16 registers => mono

	-- 6502 access: request for one clock, the read data is taken with the ack
	CPU_REQUEST : IN STD_LOGIC;
	CPU_ADDR : IN STD_LOGIC_VECTOR(7 downto 0);
	CPU_WRITE_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	CPU_WRITE_N : IN STD_LOGIC;
	CPU_ACK : OUT STD_LOGIC;
	DATA_OUT : OUT STD_LOGIC_VECTOR(7 downto 0);
	DRIVE_DATA_OUT : OUT STD_LOGIC;

	IRQ_N : OUT STD_LOGIC;

	-- pokey 1: sio, keyboard and paddles
	SIO_RXD : IN STD_LOGIC;
	SIO_TXD : OUT STD_LOGIC;
	SIO_CLOCKIN_IN : IN STD_LOGIC;
	SIO_CLOCKIN_OUT : OUT STD_LOGIC;
	SIO_CLOCKIN_OE : OUT STD_LOGIC;
	SIO_CLOCKOUT : OUT STD_LOGIC;

	KEYBOARD_SCAN : OUT STD_LOGIC_VECTOR(5 downto 0);
	KEYBOARD_SCAN_UPDATE : OUT STD_LOGIC;
	KEYBOARD_SCAN_ENABLE : IN STD_LOGIC;
	KEYBOARD_RESPONSE : IN STD_LOGIC_VECTOR(1 downto 0);

	POT_IN : IN STD_LOGIC_VECTOR(7 downto 0);
	POT_RESET : OUT STD_LOGIC;

	-- other sound sources
	GTIA_AUDIO : IN STD_LOGIC;
	SIO_AUDIO : IN UNSIGNED(15 downto 0);
	ADC_VOLUME : OUT STD_LOGIC_VECTOR(1 downto 0);           -- 0=silent,1=1x,2=2x,3=4x
	SIO_DATA_VOLUME : OUT STD_LOGIC_VECTOR(1 downto 0);      -- 0=silent,1=quieter,2=normal,3=louder

	AUDIO_OUT : OUT SIGNED_AUDIO_TYPE(3 downto 0);
	CHANNEL_EN : OUT STD_LOGIC_VECTOR(4 downto 0);           -- outputs switched on: 0-3=AUDIO_OUT, 4=spdif

	-- sample ram
	SAMPLE_RAM_ADDRESS : OUT STD_LOGIC_VECTOR(15 downto 0);
	SAMPLE_RAM_WRITE_ENABLE : OUT STD_LOGIC;
	SAMPLE_RAM_WRITE_DATA : OUT STD_LOGIC_VECTOR(7 downto 0);
	SAMPLE_RAM_READ_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	SAMPLE_RAM_BUSY : IN STD_LOGIC;

	-- flash, for the 6502's updates and for the settings at power on
	CPU_FLASH_REQUEST : OUT STD_LOGIC;
	CPU_FLASH_COMPLETE : IN STD_LOGIC;
	CPU_FLASH_ADDR : OUT STD_LOGIC_VECTOR(flash_addr_bits-1 downto 0);
	CPU_FLASH_CFG : OUT STD_LOGIC;
	CPU_FLASH_DATA : OUT STD_LOGIC_VECTOR(31 downto 0);
	CPU_FLASH_WRITE_N : OUT STD_LOGIC;

	CONFIG_FLASH_REQUEST : OUT STD_LOGIC;
	CONFIG_FLASH_COMPLETE : IN STD_LOGIC;
	CONFIG_FLASH_ADDR : OUT STD_LOGIC_VECTOR(0 downto 0);

	-- tables, also in the flash
	ADPCM_STEP_REQUEST : OUT STD_LOGIC;
	ADPCM_STEP_READY : IN STD_LOGIC;
	ADPCM_STEP_ADDR : OUT STD_LOGIC_VECTOR(6 downto 0);

	SID_ROM_REQUEST : OUT STD_LOGIC_VECTOR(1 downto 0);
	SID_ROM_READY : IN STD_LOGIC_VECTOR(1 downto 0);
	SID_ROM_ADDR1 : OUT STD_LOGIC_VECTOR(16 downto 0);
	SID_ROM_ADDR2 : OUT STD_LOGIC_VECTOR(16 downto 0);

	PSG_PROFILE_REQUEST : OUT STD_LOGIC;
	PSG_PROFILE_READY : IN STD_LOGIC;
	PSG_PROFILE_ADDR : OUT STD_LOGIC_VECTOR(6 downto 0);     -- profile(1:0), volume(4:0)

	POKEY_PROFILE_REQUEST : OUT STD_LOGIC;
	POKEY_PROFILE_READY : IN STD_LOGIC;
	POKEY_PROFILE_ADDR : OUT STD_LOGIC_VECTOR(6 downto 0);   -- saturate, volume(5:0)

	AMY_ROM_REQUEST : OUT STD_LOGIC;
	AMY_ROM_READY : IN STD_LOGIC;
	AMY_ROM_ADDR : OUT STD_LOGIC_VECTOR(16 downto 0);        -- the image is 2K words: bits 10..0 used

	FLASH_DO : IN STD_LOGIC_VECTOR(31 downto 0)              -- for the request that is complete/ready
);
END pokeymax_core;

ARCHITECTURE vhdl OF pokeymax_core IS

	signal MHZ1_ENABLE : std_logic;
	signal MHZ2_ENABLE : std_logic;

	-- copper
	signal ENABLE_SCANLINE : std_logic;
	signal COPPER_AREA_EN : std_logic_vector(8 downto 0);
	signal COPPER_ACK : std_logic;      -- the copper has the device bus this cycle
	signal COPPER_REQUEST : std_logic;
	signal COPPER_ADDR : std_logic_vector(7 downto 0);
	signal COPPER_WRITE_ENABLE : std_logic;
	signal COPPER_DO : std_logic_vector(7 downto 0);

	-- device bus, shared by the 6502 and the copper
	signal REQUEST : std_logic;
	signal ADDR_IN : std_logic_vector(7 downto 0);
	signal WRITE_DATA : std_logic_vector(7 downto 0);
	signal WRITE_N : std_logic;
	signal DO_MUX : std_logic_vector(7 downto 0);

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
	signal CONFIG_LOAD_ADDR : std_logic_vector(0 downto 0);

	signal SATURATE : std_logic;
	signal CHANNEL_MODE : std_logic;
	signal IRQ_EN : std_logic;
	signal DETECT_RIGHT : std_logic;
	signal PAL : std_logic;
	signal PAL_STABLE : std_logic;
	signal SIO_FIFO_OFF : std_logic;
	signal POST_DIVIDE : std_logic_vector(7 downto 0);
	signal GTIA_ENABLE : std_logic_vector(3 downto 0);
	signal PSG_FREQ : std_logic_vector(1 downto 0);
	signal PSG_STEREOMODE : std_logic_vector(1 downto 0);
	signal PSG_PROFILESEL : std_logic_vector(1 downto 0);
	signal PSG_ENVELOPE16 : std_logic;
	signal SID_TYPE : std_logic_vector(1 downto 0);
	signal SID_EXT1 : std_logic_vector(1 downto 0);
	signal SID_EXT2 : std_logic_vector(1 downto 0);
	signal MIX_SEL1 : std_logic_vector(2 downto 0);
	signal MIX_SEL2 : std_logic_vector(2 downto 0);
	signal RESTRICT_CAPABILITY : std_logic_vector(5 downto 0);
	signal RESTRICT2 : std_logic;

	-- pokey
	signal POKEY_CHANNEL0 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL1 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL2 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL3 : POKEY_AUDIO(3 downto 0);
	signal POKEY_IRQ : std_logic_vector(3 downto 0);
	signal POKEY_AUDIO_UNSIGNED : UNSIGNED_AUDIO_TYPE(3 downto 0);
	signal POKEY_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(3 downto 0);

	signal SERIN_POP : std_logic;
	signal SIO_EXT_WRITE_ENABLE : std_logic;
	signal SIO_EXT_ADDR : std_logic_vector(2 downto 0);
	signal SIO_EXT_DO : std_logic_vector(7 downto 0);

	-- sid
	signal SID_CLK_ENABLE : std_logic;
	signal SID_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal SID_EXT_ADC : UNSIGNED_AUDIO_TYPE(1 downto 0);

	-- psg
	signal PSG_AUDIO_UNSIGNED : UNSIGNED_AUDIO_TYPE(1 downto 0);
	signal PSG_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);

	-- sample/covox
	signal SAMPLE_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal SAMPLE_IRQ : std_logic;
	signal SAMPLE_READ_STEPPED : std_logic;
	signal SAMPLE_STEP_BACK : std_logic;

	-- amy
	signal AMY_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal AMY_FULL : std_logic;        -- AMY's write FIFO is full: a copper write to it waits

	-- gtia and sio audio
	signal GTIA_AUDIO_SIGNED : signed(15 downto 0);
	signal SIO_AUDIO_SIGNED : signed(15 downto 0);

	-- mixer
	signal MIXER_AUDIO : signed(15 downto 0);
	signal MIXER_LEFT : std_logic;
	signal MIXER_RIGHT : std_logic;
	signal MIXER_CHANNEL : unsigned(2 downto 0);
	signal MIXER_MUTE : std_logic;
	signal CAPTURE_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(3 downto 0);   -- routed back to the sample engine and the sids

	-- mixer L/R channel pairs that exist in this build
	constant mixer_ch_enable : std_logic_vector(5 downto 0) :=
	(
		0 => '1',                                              -- pokey 0/1
		1 => '1',                                              -- pokey 2/3
		2 => to_sl(enable_covox=1 or enable_sample=1),         -- covox/sample
		3 => to_sl(enable_sid=1),                              -- sid
		4 => to_sl(enable_psg=1),                              -- psg
		5 => to_sl(enable_amy=1)                               -- amy
	);

	-- shared dc blocker channel layout: pokey mixer outputs, then psg, then sio audio
	constant dcb_psg_base : integer := pokeys;
	constant dcb_sio_base : integer := dcb_psg_base + 2*to_int(enable_psg=1);
	constant dcb_channels : integer := dcb_sio_base + 1;
	signal DCB_IN  : UNSIGNED_AUDIO_TYPE(dcb_channels-1 downto 0);
	signal DCB_OUT : SIGNED_AUDIO_TYPE(dcb_channels-1 downto 0);
BEGIN

--------------------------------------------------------
-- BUS
--------------------------------------------------------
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

decode : entity work.address_decode
GENERIC MAP
(
	pokeys => pokeys,
	enable_sid => enable_sid,
	enable_psg => enable_psg,
	enable_covox => enable_covox,
	enable_sample => enable_sample,
	enable_amy => enable_amy,
	enable_sio_fifo => enable_sio_fifo
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,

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

	SERIN_POP => SERIN_POP,
	SIO_EXT_WRITE_ENABLE => SIO_EXT_WRITE_ENABLE,
	SIO_EXT_ADDR => SIO_EXT_ADDR,

	POKEY_DO => POKEY_DO,
	SID_DO => SID_DO,
	SID_DRIVE_DO => SID_DRIVE_DO,
	PSG_DO => PSG_DO,
	SAMPLE_DO => SAMPLE_DO,
	AMY_DO => AMY_DO,
	CONFIG_DO => CONFIG_DO,

	DATA_OUT => DO_MUX,
	DRIVE_DATA_OUT => DRIVE_DATA_OUT
);

DATA_OUT <= DO_MUX;

--------------------------------------------------------
-- CONFIG
--------------------------------------------------------
config : entity work.config_regs
GENERIC MAP
(
	version => version,
	page2_wired => page2_wired,

	pokeys => pokeys,
	enable_sid => enable_sid,
	enable_psg => enable_psg,
	enable_covox => enable_covox,
	enable_sample => enable_sample,
	enable_flash => enable_flash,
	enable_adc => enable_adc,
	enable_routing => enable_routing,
	enable_amy => enable_amy,
	enable_copper => enable_copper,
	enable_sio_fifo => enable_sio_fifo,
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
	SIO_EXT_DO => SIO_EXT_DO,

	LOAD_ENABLE => CONFIG_FLASH_COMPLETE,
	LOAD_ADDR => CONFIG_LOAD_ADDR,
	LOAD_DATA => FLASH_DO,

	CONFIG_ENABLE => CONFIG_ENABLE,
	SATURATE => SATURATE,
	CHANNEL_MODE => CHANNEL_MODE,
	IRQ_EN => IRQ_EN,
	DETECT_RIGHT => DETECT_RIGHT,
	PAL => PAL,
	PAL_STABLE => PAL_STABLE,
	SIO_FIFO_OFF => SIO_FIFO_OFF,
	POST_DIVIDE => POST_DIVIDE,
	GTIA_ENABLE => GTIA_ENABLE,
	ADC_VOLUME => ADC_VOLUME,
	SIO_DATA_VOLUME => SIO_DATA_VOLUME,
	PSG_FREQ => PSG_FREQ,
	PSG_STEREOMODE => PSG_STEREOMODE,
	PSG_PROFILESEL => PSG_PROFILESEL,
	PSG_ENVELOPE16 => PSG_ENVELOPE16,
	SID_TYPE => SID_TYPE,
	SID_AUTO => open,
	SID_EXT1 => SID_EXT1,
	SID_EXT2 => SID_EXT2,
	MIX_SEL1 => MIX_SEL1,
	MIX_SEL2 => MIX_SEL2,
	RESTRICT_CAPABILITY => RESTRICT_CAPABILITY,
	RESTRICT2 => RESTRICT2,
	CHANNEL_EN => CHANNEL_EN
);

config_flash_on : if enable_flash=1 generate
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

		FLASH_DO => FLASH_DO,

		CPU_FLASH_REQUEST => CPU_FLASH_REQUEST,
		CPU_FLASH_COMPLETE => CPU_FLASH_COMPLETE,
		CPU_FLASH_ADDR => CPU_FLASH_ADDR,
		CPU_FLASH_CFG => CPU_FLASH_CFG,
		CPU_FLASH_DATA => CPU_FLASH_DATA,
		CPU_FLASH_WRITE_N => CPU_FLASH_WRITE_N,

		CONFIG_FLASH_REQUEST => CONFIG_FLASH_REQUEST,
		CONFIG_FLASH_COMPLETE => CONFIG_FLASH_COMPLETE,
		CONFIG_FLASH_ADDR => CONFIG_LOAD_ADDR
	);
end generate config_flash_on;

config_flash_off : if enable_flash=0 generate
	FLASH_REGS_DO <= (others=>'1');
	CPU_FLASH_REQUEST <= '0';
	CPU_FLASH_ADDR <= (others=>'0');
	CPU_FLASH_CFG <= '0';
	CPU_FLASH_DATA <= (others=>'0');
	CPU_FLASH_WRITE_N <= '1';
	CONFIG_FLASH_REQUEST <= '0';
	CONFIG_LOAD_ADDR <= "0";
end generate config_flash_off;

CONFIG_FLASH_ADDR <= CONFIG_LOAD_ADDR;

--------------------------------------------------------
-- PRIMARY POKEY
--------------------------------------------------------
pokey1 : entity work.pokey
GENERIC MAP
(
	custom_keyboard_scan => enable_iox,
	SIO_FIFO_DEPTH_LOG2 => 10*enable_sio_fifo
)
PORT MAP
(
	CLK => CLK,
	ENABLE_179 => ENABLE_CYCLE,
	WR_EN => POKEY_WRITE_ENABLE(0),
	RESET_N => RESET_N,
	ENABLE_SCANLINE => ENABLE_SCANLINE,
	SIO_IN1 => SIO_RXD,
	SIO_CLOCKIN_IN => SIO_CLOCKIN_IN,
	SIO_CLOCKIN_OUT => SIO_CLOCKIN_OUT,
	SIO_CLOCKIN_OE => SIO_CLOCKIN_OE,
	ADDR => ADDR_IN(3 downto 0),
	DATA_IN => WRITE_DATA,
	keyboard_response => KEYBOARD_RESPONSE,
	POT_IN => POT_IN,
	IRQ_N_OUT => POKEY_IRQ(0),
	SIO_OUT1 => SIO_TXD,
	SIO_OUT2 => open,
	SIO_OUT3 => open,
	SIO_CLOCKOUT => SIO_CLOCKOUT,
	POT_RESET => POT_RESET,
	CHANNEL_0_OUT => POKEY_CHANNEL0(0),
	CHANNEL_1_OUT => POKEY_CHANNEL1(0),
	CHANNEL_2_OUT => POKEY_CHANNEL2(0),
	CHANNEL_3_OUT => POKEY_CHANNEL3(0),
	DATA_OUT => POKEY_DO(0),
	keyboard_scan => KEYBOARD_SCAN,
	keyboard_scan_enable => KEYBOARD_SCAN_ENABLE,
	keyboard_scan_update => KEYBOARD_SCAN_UPDATE,
	SERIN_POP => SERIN_POP,
	SIO_FIFO_OFF => SIO_FIFO_OFF,
	SIO_EXT_WE => SIO_EXT_WRITE_ENABLE,
	SIO_EXT_ADDR => SIO_EXT_ADDR,
	SIO_EXT_DO => SIO_EXT_DO
);

--------------------------------------------------------
-- POKEY 2-4
--------------------------------------------------------
POKEY_ON : for I in 1 to pokeys-1 generate
	pokeyx : entity work.pokey
	GENERIC MAP
	(
		custom_keyboard_scan => 2,
		SIO_RECEIVE => 0
	)
	PORT MAP
	(
		CLK => CLK,
		ENABLE_179 => ENABLE_CYCLE,
		ENABLE_SCANLINE => open,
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
	PROFILE_DATA => FLASH_DO(15 downto 0),

	AUDIO_OUT => POKEY_AUDIO_UNSIGNED
);

--------------------------------------------------------
-- SID and PSG clocks
--------------------------------------------------------
sidpsg_on : if enable_sid=1 or enable_psg=1 generate
	clockgen1 : entity work.clockgen
	PORT MAP
	(
		CLK => CLK,
		RESET_N => (RESET_N and PAL_STABLE),

		PAL => PAL,
		PHI2 => ENABLE_CYCLE,

		MHZ1 => MHZ1_ENABLE,
		MHZ2 => MHZ2_ENABLE
	);
end generate sidpsg_on;

--------------------------------------------------------
-- SID
--------------------------------------------------------
sid_on : if enable_sid=1 generate
	sid_clk_on : if ext_clk_enable=0 generate
		SID_CLK_ENABLE <= MHZ1_ENABLE;
	end generate sid_clk_on;

	sid_clk_off : if ext_clk_enable=1 generate
		ext_clk_edge : entity work.ext_clock_enable
		PORT MAP
		(
			CLK => CLK,
			RESET_N => RESET_N,
			EXT_CLK => POT_IN(6),
			ENABLE => SID_CLK_ENABLE
		);
	end generate sid_clk_off;

	SID_EXT_ADC(0) <= signed_to_unsigned(CAPTURE_AUDIO_SIGNED(0));
	SID_EXT_ADC(1) <= signed_to_unsigned(CAPTURE_AUDIO_SIGNED(1));

	sids : entity work.SID_pair
	GENERIC MAP
	(
		wave_base => sid_wave_base,
		paddles => 0
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,
		ENABLE => SID_CLK_ENABLE,

		ADDR => ADDR_IN(4 downto 0),
		WRITE_ENABLE => SID_WRITE_ENABLE,
		READ_ENABLE => SID_READ_ENABLE,
		DI => WRITE_DATA,
		DO => SID_DO,
		DRIVE_DO => SID_DRIVE_DO,

		POT_X => '0',
		POT_Y => '0',
		POT_RESET => open,

		SIDTYPE => SID_TYPE,
		EXT1 => SID_EXT1,
		EXT2 => SID_EXT2,
		EXT_ADC => SID_EXT_ADC,

		ROM_ADDR1 => SID_ROM_ADDR1,
		ROM_ADDR2 => SID_ROM_ADDR2,
		ROM_REQUEST => SID_ROM_REQUEST,
		ROM_READY => SID_ROM_READY,
		ROM_DATA => FLASH_DO,

		AUDIO_OUT => SID_AUDIO_SIGNED
	);
end generate sid_on;

sid_off : if enable_sid=0 generate
	SID_AUDIO_SIGNED <= (others=>to_signed(0,16));
	SID_DO <= (others=>(others=>'0'));
	SID_DRIVE_DO <= (others=>'0');
	SID_ROM_REQUEST <= (others=>'0');
	SID_ROM_ADDR1 <= (others=>'0');
	SID_ROM_ADDR2 <= (others=>'0');
end generate sid_off;

--------------------------------------------------------
-- PSG
--------------------------------------------------------
PSG_PROFILE_ADDR(6 downto 5) <= PSG_PROFILESEL;

psg_on : if enable_psg=1 generate
	psgs : entity work.PSG_pair
	GENERIC MAP
	(
		ext_clk_enable => ext_clk_enable
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ENABLE_2MHZ => MHZ2_ENABLE,
		ENABLE_1MHZ => MHZ1_ENABLE,
		ENABLE_PHI2 => ENABLE_CYCLE,
		EXT_CLK => POT_IN(7),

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
		PROFILE_DATA => FLASH_DO(15 downto 0),

		AUDIO_OUT => PSG_AUDIO_UNSIGNED
	);
end generate psg_on;

psg_off : if enable_psg=0 generate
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
		enable_record => enable_routing,
		enable_copper => enable_copper
	)
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		ENABLE => ENABLE_DOUBLE_CYCLE,
		ENABLE_SCANLINE => ENABLE_SCANLINE,
		REQUEST => REQUEST,

		WRITE_ENABLE => SAMPLE_WRITE_ENABLE,
		READ_ENABLE => SAMPLE_READ_ENABLE,
		ADDR => ADDR_IN(4 downto 0),
		DI => WRITE_DATA,
		DO => SAMPLE_DO,
		AUDIO0 => SAMPLE_AUDIO_SIGNED(0),
		AUDIO1 => SAMPLE_AUDIO_SIGNED(1),
		IRQ => SAMPLE_IRQ,

		AUDIO_IN0 => CAPTURE_AUDIO_SIGNED(0),
		AUDIO_IN1 => CAPTURE_AUDIO_SIGNED(1),
		AUDIO_IN2 => CAPTURE_AUDIO_SIGNED(2),
		AUDIO_IN3 => CAPTURE_AUDIO_SIGNED(3),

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
		ADPCM_STEP_VALUE => FLASH_DO(14 downto 0)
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

		rom_addr => AMY_ROM_ADDR,
		rom_data => FLASH_DO,
		rom_request => AMY_ROM_REQUEST,
		rom_ready => AMY_ROM_READY,

		AUDIO_L => AMY_AUDIO_SIGNED(0),
		AUDIO_R => AMY_AUDIO_SIGNED(1)
	);
end generate amy_on;

amy_off : if enable_amy=0 generate
	AMY_AUDIO_SIGNED <= (others=>to_signed(0,16));
	AMY_DO <= (others=>'0');
	AMY_FULL <= '0';
	AMY_ROM_REQUEST <= '0';
	AMY_ROM_ADDR <= (others=>'0');
end generate amy_off;

--------------------------------------------------------
-- AUDIO mixing
--------------------------------------------------------
-- One dc blocker datapath shared by all channels (pokey, psg, sio)
shared_dc_blocker : entity work.dc_blocker_shared
GENERIC MAP
(
	CHANNELS => dcb_channels
)
PORT MAP
(
	CLK => CLK,
	RESET_N => RESET_N,
	ENABLE_CYCLE => ENABLE_CYCLE,

	AUDIO_IN => DCB_IN,
	AUDIO_OUT => DCB_OUT
);

dcb_pokey_on : for I in 0 to pokeys-1 generate
	DCB_IN(I) <= POKEY_AUDIO_UNSIGNED(I);
	POKEY_AUDIO_SIGNED(I) <= DCB_OUT(I);
end generate dcb_pokey_on;

dcb_pokey_off : for I in pokeys to 3 generate
	POKEY_AUDIO_SIGNED(I) <= to_signed(0,16);
end generate dcb_pokey_off;

dcb_psg_on : if enable_psg=1 generate
	DCB_IN(dcb_psg_base) <= PSG_AUDIO_UNSIGNED(0);
	DCB_IN(dcb_psg_base+1) <= PSG_AUDIO_UNSIGNED(1);
	PSG_AUDIO_SIGNED(0) <= DCB_OUT(dcb_psg_base);
	PSG_AUDIO_SIGNED(1) <= DCB_OUT(dcb_psg_base+1);
end generate dcb_psg_on;

dcb_psg_off : if enable_psg=0 generate
	PSG_AUDIO_SIGNED <= (others=>to_signed(0,16));
end generate dcb_psg_off;

DCB_IN(dcb_sio_base) <= SIO_AUDIO;
SIO_AUDIO_SIGNED <= DCB_OUT(dcb_sio_base);

GTIA_AUDIO_SIGNED <= to_signed(5120,16) when GTIA_AUDIO='1' else to_signed(-5120,16);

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
	B_CH0_EN => GTIA_ENABLE,
	B_CH1_EN => "1100",

	L_CH0 => POKEY_AUDIO_SIGNED(0),
	R_CH0 => POKEY_AUDIO_SIGNED(1),
	L_CH1 => POKEY_AUDIO_SIGNED(2),
	R_CH1 => POKEY_AUDIO_SIGNED(3),
	L_CH2 => SAMPLE_AUDIO_SIGNED(0),
	R_CH2 => SAMPLE_AUDIO_SIGNED(1),
	L_CH3 => SID_AUDIO_SIGNED(0),
	R_CH3 => SID_AUDIO_SIGNED(1),
	L_CH4 => PSG_AUDIO_SIGNED(0),
	R_CH4 => PSG_AUDIO_SIGNED(1),
	L_CH5 => AMY_AUDIO_SIGNED(0),
	R_CH5 => AMY_AUDIO_SIGNED(1),
	B_CH0 => GTIA_AUDIO_SIGNED,
	B_CH1 => SIO_AUDIO_SIGNED,

	MUTE_CHANNEL => MIXER_MUTE,

	S_AUDIO => MIXER_AUDIO,
	S_LEFT => MIXER_LEFT,
	S_RIGHT => MIXER_RIGHT,
	S_CHANNEL => MIXER_CHANNEL,

	AUDIO_0_SIGNED => AUDIO_OUT(0),
	AUDIO_1_SIGNED => AUDIO_OUT(1),
	AUDIO_2_SIGNED => AUDIO_OUT(2),
	AUDIO_3_SIGNED => AUDIO_OUT(3)
);

routing_on : if enable_routing=1 generate
	capture : entity work.audio_capture
	PORT MAP
	(
		CLK => CLK,
		RESET_N => RESET_N,

		MIXER_AUDIO => MIXER_AUDIO,
		MIXER_LEFT => MIXER_LEFT,
		MIXER_RIGHT => MIXER_RIGHT,
		MIXER_CHANNEL => MIXER_CHANNEL,
		MIXER_MUTE => MIXER_MUTE,

		MIX_SEL1 => MIX_SEL1,
		MIX_SEL2 => MIX_SEL2,
		SID_USES_LEFT => SID_EXT1(1),
		SID_USES_RIGHT => SID_EXT2(1),

		AUDIO_OUT => CAPTURE_AUDIO_SIGNED
	);
end generate routing_on;

routing_off : if enable_routing=0 generate
	MIXER_MUTE <= '0';
	CAPTURE_AUDIO_SIGNED <= (others=>to_signed(0,16));
end generate routing_off;

--------------------------------------------------------
-- IRQ
--------------------------------------------------------
IRQ_N <= not((IRQ_EN and not(and_reduce(POKEY_IRQ))) or (not(IRQ_EN) and not(POKEY_IRQ(0))) or SAMPLE_IRQ);

END vhdl;
