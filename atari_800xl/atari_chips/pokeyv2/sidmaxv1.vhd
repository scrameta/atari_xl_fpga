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

		enable_config : integer := 1;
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
			tx_in  : in  std_logic_vector(0 downto 0) := (others => 'X'); -- tx_in
			tx_out : out std_logic_vector(0 downto 0)                     -- tx_out
		);
	end component lvds_tx;

	component lvds_rx is
		port (
			data  : in  std_logic_vector(0 downto 0) := (others => 'X'); -- data
			clock : in  std_logic                    := 'X';             -- clock
			q     : out std_logic_vector(0 downto 0)                     -- q
		);
	end component lvds_rx;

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

	signal OSC_CLK : std_logic; -- about 82MHz! Always?? Massive range on data sheet

	signal CLK : std_logic;
	signal CLK116 : std_logic;
	signal CLK106 : std_logic;
	signal pll_locked : std_logic;
	signal RESET_N : std_logic;

	signal ENABLE_CYCLE : std_logic;
	signal ENABLE_DOUBLE_CYCLE : std_logic;

	-- WRITE ENABLES
	SIGNAL POKEY_WRITE_ENABLE : STD_LOGIC_VECTOR(3 downto 0);		
	
	SIGNAL AMY_WRITE_ENABLE : STD_LOGIC_VECTOR(1 downto 0);	
	
	SIGNAL SID_READ_ENABLE : STD_LOGIC_VECTOR(1 downto 0);	
	SIGNAL SID_WRITE_ENABLE : STD_LOGIC_VECTOR(1 downto 0);	

	SIGNAL PSG_WRITE_ENABLE : STD_LOGIC_VECTOR(1 downto 0);	

	SIGNAL SAMPLE_WRITE_ENABLE : STD_LOGIC;	
	SIGNAL SAMPLE_READ_ENABLE : STD_LOGIC;     -- a 6510 read
	SIGNAL SAMPLE_READ_STEPPED : STD_LOGIC;    -- a read of RAMDATAINC made the last step of its address
	SIGNAL SAMPLE_STEP_BACK : STD_LOGIC;       -- undo that step, before a 6510 write to RAMDATAINC
	SIGNAL CONFIG_WRITE_ENABLE : STD_LOGIC;	
	
	-- DATA OUTS
	type DO_TYPE is array (NATURAL range <>) of std_logic_vector(7 downto 0);
	
	SIGNAL POKEY_DO : DO_TYPE(3 downto 0);	
	
	SIGNAL AMY_DO : DO_TYPE(1 downto 0);
	
	SIGNAL SID_DO : DO_TYPE(1 downto 0);
	SIGNAL SID_DRIVE_DO : std_logic_vector(1 downto 0);
	
	SIGNAL PSG_DO : DO_TYPE(1 DOWNTO 0);	
	
	SIGNAL SAMPLE_DO : STD_LOGIC_VECTOR(7 DOWNTO 0);	
	SIGNAL CONFIG_DO : STD_LOGIC_VECTOR(7 DOWNTO 0);	
	
	-- POKEY	
	signal POKEY_CHANNEL0 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL1 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL2 : POKEY_AUDIO(3 downto 0);
	signal POKEY_CHANNEL3 : POKEY_AUDIO(3 downto 0);

	signal CHANNEL0SUM_NEXT : unsigned(5 downto 0);	
	signal CHANNEL1SUM_NEXT : unsigned(5 downto 0);
	signal CHANNEL2SUM_NEXT : unsigned(5 downto 0);
	signal CHANNEL3SUM_NEXT : unsigned(5 downto 0);
	signal CHANNEL0SUM_REG : unsigned(5 downto 0);	
	signal CHANNEL1SUM_REG : unsigned(5 downto 0);
	signal CHANNEL2SUM_REG : unsigned(5 downto 0);
	signal CHANNEL3SUM_REG : unsigned(5 downto 0);	
	
	signal POKEY_IRQ : std_logic_vector(3 downto 0);

	signal DEVICE_ADDR : std_logic_vector(3 downto 0);

	signal POKEY_AUDIO_UNSIGNED : UNSIGNED_AUDIO_TYPE(3 downto 0);	
	
	signal AUDIO_MIXED_SIGNED : SIGNED_AUDIO_TYPE(3 downto 0);
	
	signal AUDIO_0_SIGMADELTA : std_logic;
	signal AUDIO_1_SIGMADELTA : std_logic;
	signal AUDIO_2_SIGMADELTA : std_logic;
	signal AUDIO_3_SIGMADELTA : std_logic;

	signal SIGMADELTA_DITHER1 : std_logic_vector(15 downto 0);
	signal SIGMADELTA_DITHER2 : std_logic_vector(15 downto 0);
	signal SIGMADELTA_DITHER3 : std_logic_vector(15 downto 0);
	signal SIGMADELTA_DITHER4 : std_logic_vector(15 downto 0);

	signal POKEY_PROFILE_ADDR : std_logic_vector(5 downto 0);
	signal POKEY_PROFILE_REQUEST : std_logic;
	signal POKEY_PROFILE_READY : std_logic;

	-- AMY
	signal AMY_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal AMY_FLASH_ADDR : std_logic_vector(16 downto 0);   -- the image is 2K words: bits 10..0 used
	signal AMY_FLASH_ROMREQUEST : std_logic;
	signal AMY_FLASH_ROMREADY : std_logic;

	-- SID
	signal SID_CLK_ENABLE : std_logic;
	signal SID_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);
	signal SID_FLASH1_ADDR : std_logic_vector(16 downto 0);
        signal SID_FLASH1_ROMREQUEST : std_logic;
        signal SID_FLASH1_ROMREADY : std_logic;
	signal SID_FLASH2_ADDR : std_logic_vector(16 downto 0);
        signal SID_FLASH2_ROMREQUEST : std_logic;
        signal SID_FLASH2_ROMREADY : std_logic;
	signal SID_TYPE1 : std_logic;
	signal SID_TYPE2 : std_logic;
	signal SID_FILTER1_REG : std_logic_vector(0 downto 0);
	signal SID_FILTER1_NEXT : std_logic_vector(0 downto 0);
	signal SID_FILTER2_REG : std_logic_vector(0 downto 0);
	signal SID_FILTER2_NEXT : std_logic_vector(0 downto 0);
	signal SID_AUTO_REG : std_logic;
	signal SID_AUTO_NEXT : std_logic;
	signal SID_EXT1_REG : std_logic_vector(1 downto 0);
	signal SID_EXT1_NEXT : std_logic_vector(1 downto 0);
	signal SID_EXT2_REG : std_logic_vector(1 downto 0);
	signal SID_EXT2_NEXT : std_logic_vector(1 downto 0);
	signal SID1_FILTER_BP : signed(17 downto 8);
	signal SID1_FILTER_HP : signed(17 downto 8);
	signal SID1_F_RAW : std_logic_vector(12 downto 0);
	signal SID1_F_BP : unsigned(12 downto 0);
	signal SID1_F_HP : unsigned(12 downto 0);
	signal SID2_FILTER_BP : signed(17 downto 8);
	signal SID2_FILTER_HP : signed(17 downto 8);
	signal SID2_F_RAW : std_logic_vector(12 downto 0);
	signal SID2_F_BP : unsigned(12 downto 0);
	signal SID2_F_HP : unsigned(12 downto 0);
	signal SID_POT_RESET : std_logic;
	
	-- PSG
	signal PSG_ENABLE_2Mhz : std_logic;
	signal PSG_ENABLE_1Mhz : std_logic;
	signal PSG_ENABLE : std_logic;
	signal PSG_AUDIO_UNSIGNED : UNSIGNED_AUDIO_TYPE(1 downto 0);	

	signal PSG_CHANNEL : PSG_CHANNEL_TYPE(5 downto 0);	
	signal PSG_CHANGED : std_logic_vector(1 downto 0);

	signal PSG_FREQ_REG : std_logic_vector(1 downto 0);
	signal PSG_FREQ_NEXT : std_logic_vector(1 downto 0);

	signal PSG_STEREOMODE_REG : std_logic_vector(1 downto 0);
	signal PSG_STEREOMODE_NEXT : std_logic_vector(1 downto 0);

	signal PSG_PROFILESEL_REG : std_logic_vector(1 downto 0);
	signal PSG_PROFILESEL_NEXT : std_logic_vector(1 downto 0);
	signal PSG_PROFILE_ADDR : std_logic_vector(4 downto 0);
	signal PSG_PROFILE_REQUEST : std_logic;
	signal PSG_PROFILE_READY : std_logic;

	signal PSG_ENVELOPE16_REG : std_logic;
	signal PSG_ENVELOPE16_NEXT : std_logic;

	signal PSG_MIX1 : std_logic_vector(5 downto 0);
	signal PSG_MIX2 : std_logic_vector(5 downto 0);
	
	-- SUPPORT	
	signal BUS_DATA : std_logic_vector(7 downto 0);
	signal BUS_OE : std_logic;

	signal CPU_REQUEST : std_logic;
	signal CPU_BUS_REQUEST : std_logic;   -- the 6510's request, from the bus
	signal CPU_PENDING_REG : std_logic;   -- ... waiting for the sample RAM
	signal CPU_WAIT : std_logic;
	signal CPU_ADDR_IN : std_logic_vector(7 downto 0);
	signal CPU_WRITE_DATA : std_logic_vector(7 downto 0);
	signal CPU_WRITE_N : std_logic;

	signal DO_MUX : std_logic_vector(7 downto 0);
	signal DRIVE_DO_MUX : std_logic;

	signal i2c0_ena : std_logic;
	signal i2c0_addr : std_logic_vector(7 downto 1);
	signal i2c0_rw : std_logic;
	signal i2c0_write_data : std_logic_vector(7 downto 0);
	signal i2c0_busy : std_logic;
	signal i2c0_read_data : std_logic_vector(7 downto 0);
	signal i2c0_error : std_logic;

	signal AIN : std_logic_vector(7 downto 0);

	signal FANCY_ENABLE : std_logic;
	signal FANCY_SWITCH : std_logic;
	signal A5_DETECTED : std_logic;
	signal GTIA_AUDIO : std_logic;

	signal EXT_INT : std_logic_vector(20 downto 0);

	-- config
		--config regs
	signal DETECT_RIGHT_REG : std_logic;
	signal IRQ_EN_REG : std_logic;
	signal CHANNEL_MODE_REG : std_logic;
	signal SATURATE_REG : std_logic;
	signal POST_DIVIDE_REG : std_logic_vector(7 downto 0);	
	signal GTIA_ENABLE_REG : std_logic_vector(3 downto 0);
	signal ADC_VOLUME_REG : std_logic_vector(1 downto 0);
	signal SIO_DATA_VOLUME_REG : std_logic_vector(1 downto 0);
	signal VERSION_LOC_REG : std_logic_vector(3 downto 0);
	signal PAL_REG : std_logic;
	
	signal DETECT_RIGHT_NEXT : std_logic;
	signal IRQ_EN_NEXT : std_logic;
	signal CHANNEL_MODE_NEXT : std_logic;
	signal SATURATE_NEXT : std_logic;
	signal POST_DIVIDE_NEXT : std_logic_vector(7 downto 0);
	signal GTIA_ENABLE_NEXT : std_logic_vector(3 downto 0);
	signal ADC_VOLUME_NEXT : std_logic_vector(1 downto 0);
	signal SIO_DATA_VOLUME_NEXT : std_logic_vector(1 downto 0);
	signal VERSION_LOC_NEXT : std_logic_vector(3 downto 0);
	signal PAL_NEXT : std_logic;
	
		--config infra
	signal addr_decoded4 : std_logic_vector(15 downto 0);	
	signal CONFIG_ENABLE_REG : std_logic;
	signal CONFIG_ENABLE_NEXT: std_logic;
	signal CONFIG_PAGE2 : std_logic;      -- $E0-$EF, just before the config at $F0 (CAPABILITY2, RESTRICT2)
	signal RESTRICT2_REG : std_logic;     -- RESTRICT2 bit 0: the copper's registers visible
	signal RESTRICT2_NEXT : std_logic;
	
	-- SAMPLE/COVOX
	signal SAMPLE_AUDIO_SIGNED : SIGNED_AUDIO_TYPE(1 downto 0);	
	signal SAMPLE_IRQ : std_logic;
	signal SAMPLE_RAM_ADDRESS : std_logic_vector(15 downto 0);
	signal SAMPLE_RAM_WRITE_ENABLE : std_logic;
	signal SAMPLE_RAM_READ_DATA : std_logic_vector(7 downto 0);
	signal SAMPLE_RAM_BUSY : std_logic;
	signal SAMPLE_RAM_WRITE_DATA : std_logic_vector(7 downto 0);

	signal ADPCM_STEP_ADDR : std_logic_vector(6 downto 0);
	signal ADPCM_STEP_REQUEST : std_logic;
	signal ADPCM_STEP_READY : std_logic;

	-- FLASH
	signal flash_do_slow : std_logic_vector(31 downto 0); --58Mhz

	signal CPU_FLASH_REQUEST_NEXT : std_logic;
	signal CPU_FLASH_REQUEST_REG : std_logic;
	signal CPU_FLASH_WRITE_N_NEXT : std_logic;
	signal CPU_FLASH_WRITE_N_REG : std_logic;
	signal CPU_FLASH_CFG_NEXT : std_logic;
	signal CPU_FLASH_CFG_REG : std_logic;
	signal CPU_FLASH_ADDR_NEXT : std_logic_vector(flash_addr_bits+1 downto 0);
	signal CPU_FLASH_ADDR_REG : std_logic_vector(flash_addr_bits+1 downto 0);
	signal CPU_FLASH_DATA_NEXT : std_logic_vector(31 downto 0);
	signal CPU_FLASH_DATA_REG : std_logic_vector(31 downto 0);
	signal CPU_FLASH_COMPLETE : std_logic;

	signal CONFIG_FLASH_STATE_REG : std_logic_vector(1 downto 0);
	signal CONFIG_FLASH_STATE_NEXT : std_logic_vector(1 downto 0);
	constant CONFIG_FLASH_STATE_ADDR1 : std_logic_vector(1 downto 0) := "00";
	constant CONFIG_FLASH_STATE_ADDR2 : std_logic_vector(1 downto 0) := "01";
	constant CONFIG_FLASH_STATE_DONE : std_logic_vector(1 downto 0) := "10";
	signal CONFIG_FLASH_REQUEST : std_logic;
	signal CONFIG_FLASH_COMPLETE : std_logic;
	signal CONFIG_FLASH_ADDR : std_logic_vector(0 downto 0);

	-- capability restriction
	signal RESTRICT_CAPABILITY_REG : std_logic_vector(5 downto 0);
	signal RESTRICT_CAPABILITY_NEXT : std_logic_vector(5 downto 0);
	signal readreq_s : std_logic;
	signal writereq_s : std_logic;
	-- 0=stereo off
	-- 1=quad off
	-- 2=sid off
	-- 3=psg off
	-- 4=sample off

	-- output channel on/off
	signal CHANNEL_EN_REG : std_logic_vector(4 downto 0);
	signal CHANNEL_EN_NEXT : std_logic_vector(4 downto 0);
	-- 0=0 (37)
	-- 1=1
	-- 2=2 L ext 
	-- 3=3 R ext
	-- 4=spdif

	signal PSG_ENABLE_NEXT : std_logic;
	signal PSG_ENABLE_REG : std_logic;

	-- clock gen
	signal MHZ179_ENABLE : std_logic;
	signal MHZ358_ENABLE : std_logic;

	-- spdif
	signal spdif_out : std_logic;
	signal CLK6144 : std_logic; --spdif
	signal AUDIO_2_FILTERED : unsigned(15 downto 0);
	signal AUDIO_3_FILTERED : unsigned(15 downto 0);	

	-- irq - SID does not have one!
	signal IRQ : std_logic; -- expose via EXT? TODO

	-- adc
	signal adc_reg : signed(15 downto 0);
	signal adc_next : signed(15 downto 0);

	signal adc_use_reg : signed(15 downto 0);
	signal adc_use_next : signed(15 downto 0);

	signal adc_in_signed : signed(15 downto 0);
	
	signal adc_enabled : std_logic;

	signal adc_valid : std_logic;
	signal adc_output : std_logic_vector(19 downto 0);

	signal adc_sample_reg : std_logic_vector(15 downto 0);
	signal adc_sample_next : std_logic_vector(15 downto 0);

    	signal adc_lvds_pin : std_logic;
    	signal adc_fb_pin : std_logic;

	-- copper
	signal ENABLE_SCANLINE : std_logic_vector(3 downto 0);   -- of each pokey, the first one's is used
	signal COPPER_AREA_EN : std_logic_vector(8 downto 0);
	signal COPPER_ACK : std_logic;
	signal COPPER_REQUEST : std_logic;
	signal COPPER_ADDR : std_logic_vector(7 downto 0);
	signal COPPER_WRITE_ENABLE : std_logic;
	signal COPPER_DO : std_logic_vector(7 downto 0);

	-- arbitrate copper and 6510
	signal COPPER_CYCLE : std_logic;      -- the copper has the device bus this cycle

	signal AMY_FULL : std_logic;          -- AMY's write FIFO is full: a copper write to it waits
	signal CPU_AFTER_REG : std_logic;     -- the cycle after a 6510 access: its read data is taken then
	signal REQUEST : std_logic;
	signal ADDR_IN : std_logic_vector(7 downto 0);
	signal WRITE_DATA : std_logic_vector(7 downto 0);
	signal WRITE_N : std_logic;

	-- paddles
	signal PADDLE_ADJ : std_logic_vector(7 downto 0);

	function getByte(a : string; x : integer) return std_logic_vector is
   		 variable ret : std_logic_vector(7 downto 0);
	begin
	        ret := std_logic_vector(to_unsigned(character'pos(a(x)), 8));
	    return ret;
	end function getByte;

	function to_sl(b : boolean) return std_logic is
	begin
		if b then return '1';
		else return '0';
		end if;
	end function to_sl;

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

	function MIN(LEFT, RIGHT: INTEGER) return INTEGER is
	begin
	  if LEFT < RIGHT then return LEFT;
	  else return RIGHT;
	  end if;
	end function min;

	function unsigned_to_signed(audio_in : unsigned(15 downto 0)) return signed is
   		 variable ret : std_logic_vector(15 downto 0);
	begin
	        ret(15) := not(audio_in(15));
	        ret(14 downto 0) := std_logic_vector(audio_in(14 downto 0));
	    return signed(ret);
	end function unsigned_to_signed;

	function signed_to_unsigned(audio_in : signed(15 downto 0)) return unsigned is
   		 variable ret : std_logic_vector(15 downto 0);
	begin
	        ret(15) := not(audio_in(15));
	        ret(14 downto 0) := std_logic_vector(audio_in(14 downto 0));
	    return unsigned(ret);
	end function signed_to_unsigned;

	-- adc
	signal ADC_FILTERED1 : unsigned(15 downto 0);	
	signal ADC_FILTERED2 : unsigned(15 downto 0);	
	
BEGIN
	EXT <= (others=>'Z');

	oscillator : int_osc
	port map 
	(
		clkout => OSC_CLK, 
		oscena => '1'
	);

flash_on : if enable_flash=1 generate 

	process(CLK,RESET_N)
	begin
		if (RESET_N='0') then
			CPU_FLASH_REQUEST_REG <= '0';
			CPU_FLASH_WRITE_N_REG <= '1';
			CPU_FLASH_CFG_REG <= '0';
			CPU_FLASH_ADDR_REG <= (others=>'0');
			CPU_FLASH_DATA_REG <= (others=>'0');
			CONFIG_FLASH_STATE_REG <= CONFIG_FLASH_STATE_ADDR1;
		elsif (CLK'event and CLK='1') then
			CPU_FLASH_REQUEST_REG <= CPU_FLASH_REQUEST_NEXT;
			CPU_FLASH_WRITE_N_REG <= CPU_FLASH_WRITE_N_NEXT;
			CPU_FLASH_CFG_REG <= CPU_FLASH_CFG_NEXT;
			CPU_FLASH_ADDR_REG <= CPU_FLASH_ADDR_NEXT;
			CPU_FLASH_DATA_REG <= CPU_FLASH_DATA_NEXT;
			CONFIG_FLASH_STATE_REG <= CONFIG_FLASH_STATE_NEXT;
		end if;
	end process;

	-- TODO:req2 initially reads some data for the config regs
	-- then the state machine fills the entirely of block ram
	-- say it takes 10 cycles for 32-bits, this will take... 0.7ms, should be ok... 44MB/s!
	flash_controller_inst : entity work.flash_controller
	generic map
	(
		addr_bits =>flash_addr_bits,
		req_enable => flash_req_enable
	)
	port map
	(
		CLK => CLK116,
		CLK_SLOW => CLK,
		RESET_N => RESET_N,

		-- Request from device 1 (cpu)
		flash_req1_addr_config => CPU_FLASH_CFG_REG,
		flash_req1_addr => CPU_FLASH_ADDR_REG(flash_addr_bits+1 downto 2),
		flash_req1_data_in => CPU_FLASH_DATA_REG,
		flash_req1_write_n => CPU_FLASH_WRITE_N_REG,

		flash_req2_addr(12 downto 1) => (others=>'0'),   -- first 2 32-bit words are config!
		flash_req2_addr(0 downto 0) => CONFIG_FLASH_ADDR(0 downto 0),

		flash_req3_addr(12 downto 8) => (others=>'0'),
		flash_req3_addr(7 downto 0) => "1"&ADPCM_STEP_ADDR(6 downto 0),

		flash_req4_addr(flash_addr_bits-1 downto 17) => (others=>'0'),
		flash_req4_addr(min(flash_addr_bits-1,16) downto 0) => SID_FLASH1_ADDR(min(flash_addr_bits-1,16) downto 0), --8KB per type: 6581, 8580 takes 16KB. Can use space after core for more?

		flash_req5_addr(flash_addr_bits-1 downto 17) => (others=>'0'),
		flash_req5_addr(min(flash_addr_bits-1,16) downto 0) => SID_FLASH2_ADDR(min(flash_addr_bits-1,16) downto 0), 

		flash_req6_addr(12 downto 9) => (others=>'0'),
		flash_req6_addr(8 downto 0) => "10"&PSG_PROFILESEL_REG&PSG_PROFILE_ADDR,  --TODO + init.bin

		flash_req7_addr(12 downto 9) => (others=>'0'),
		flash_req7_addr(8 downto 0) => "11"&SATURATE_REG&POKEY_PROFILE_ADDR,  --TODO + init.bin

		flash_req8_addr(12 downto 0) => (others=>'0'),

		flash_req9_addr(12 downto 11) => "10",
		flash_req9_addr(10 downto 0) => AMY_FLASH_ADDR(10 downto 0),

		flash_req_request(0) => CPU_FLASH_REQUEST_REG,
		flash_req_request(1) => CONFIG_FLASH_REQUEST,
		flash_req_request(2) => ADPCM_STEP_REQUEST,
		flash_req_request(3) => SID_FLASH1_ROMREQUEST,
		flash_req_request(4) => SID_FLASH2_ROMREQUEST,
		flash_req_request(5) => PSG_PROFILE_REQUEST,
		flash_req_request(6) => POKEY_PROFILE_REQUEST,
		flash_req_request(7) => '0',
		flash_req_request(8) => AMY_FLASH_ROMREQUEST,
		flash_req_complete(8 downto 0) => open,

		flash_req_complete_slow(0) => CPU_FLASH_COMPLETE,
		flash_req_complete_slow(1) => CONFIG_FLASH_COMPLETE,
		flash_req_complete_slow(2) => ADPCM_STEP_READY,
		flash_req_complete_slow(3) => SID_FLASH1_ROMREADY,
		flash_req_complete_slow(4) => SID_FLASH2_ROMREADY,
		flash_req_complete_slow(5) => PSG_PROFILE_READY,
		flash_req_complete_slow(6) => POKEY_PROFILE_READY,
		flash_req_complete_slow(7) => open,
		flash_req_complete_slow(8) => AMY_FLASH_ROMREADY,

		flash_data_out_slow => flash_do_slow
	);

	-- initialize the registers from flash

	-- flash memory map
	-- 32KB
	-- 0x0000-0x07ff - 2k configuration (regs, psg vol curve, pokey mixing curve, sid filter piecewise linear?)
	-- 	first 64 bits - config regs 
	-- 0x0800-0x3fff - 14k sid tables
	-- 0x4000-0x7fff - 16k fixed samples?

	-- reg init
	process(CONFIG_FLASH_STATE_REG, CONFIG_FLASH_COMPLETE)
	begin
		CONFIG_FLASH_REQUEST <= '0';
		CONFIG_FLASH_STATE_NEXT <= CONFIG_FLASH_STATE_REG;
		CONFIG_FLASH_ADDR <= "0";

		case CONFIG_FLASH_STATE_REG is
			when CONFIG_FLASH_STATE_ADDR1 =>
				CONFIG_FLASH_REQUEST <= '1';
				CONFIG_FLASH_ADDR <= "0";
				if (CONFIG_FLASH_COMPLETE='1') then
					CONFIG_FLASH_STATE_NEXT <= CONFIG_FLASH_STATE_ADDR2;
				end if;
			when CONFIG_FLASH_STATE_ADDR2 =>
				CONFIG_FLASH_REQUEST <= '1';
				CONFIG_FLASH_ADDR <= "1";
				if (CONFIG_FLASH_COMPLETE='1') then
					CONFIG_FLASH_STATE_NEXT <= CONFIG_FLASH_STATE_DONE;
				end if;
			when others=>
		end case;
	end process;
end generate;

	EXT_INT(0) <= '0';  --force to 0
	EXT_INT(17 downto ext_bits+1) <= (others=>'1');
	EXT_INT(20) <= '1';
	EXT_INT(ext_bits downto 1) <= EXT;

        synchronizer_fancy_enable : entity work.synchronizer
		port map (clk=>clk, raw=>EXT_INT(fancy_switch_bit), sync=>FANCY_SWITCH);

	--assert address_bits<7 report "EXT3 already used for A6";

	CLK_OUT <= OSC_CLK;


	pll_inst : pll
	PORT MAP(inclk0 => CLK_SLOW,
			 c0 => CLK, --56 ish
			 c1 => CLK116,  --113ish
			 c2 => CLK106,  --106ish
			 locked => pll_locked);

	reset_n <= pll_locked and rst_n;

	AIN(4 downto 0) <= A;
	AIN(7) <= EXT_INT(a7_bit);
	AIN(6) <= EXT_INT(a6_bit);
	AIN(5) <= EXT_INT(a5_bit);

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
		bus_cs => not(CS_N),
		bus_rw_n => W_N,

		-- request for a memory bus cycle (read or write)
		BUS_REQUEST => CPU_BUS_REQUEST,
		ADDR_IN => CPU_ADDR_IN,
		DATA_IN => CPU_WRITE_DATA,
		RW_N => CPU_WRITE_N,

		-- end of cycle
		ENABLE_CYCLE => ENABLE_CYCLE,
		ENABLE_DOUBLE_CYCLE => ENABLE_DOUBLE_CYCLE,

		DATA_OUT => DO_MUX,
		DRIVE_DATA_OUT => DRIVE_DO_MUX,
		BUS_ACK => CPU_AFTER_REG
	);
	
-------------------------------------------------------
-- Arbitrate the 6510 and the copper for the device bus (ADDR_IN, WRITE_DATA, WRITE_N, REQUEST).
-- The 6510 always wins and owns the bus for its request cycle and the one after, where
-- slave_timing_6502 takes its read data (BUS_ACK): by then a RAMDATA read's byte has come
-- from the sample RAM. The copper gets any other cycle. A copper access is one cycle, acked at
-- once: device read data (DO_MUX) is combinational from ADDR_IN, so it is valid with the ack.
-- A copper write to AMY's command registers ($C0-$C3) waits while AMY's FIFO is full,
-- so it is never dropped (the copper holds its request until the ack).
-- The sample RAM takes no access while it finishes a write (SAMPLE_RAM_BUSY), and a copper write can
-- start in the clock before a 6510 access. So a 6510 access to RAMDATA or RAMDATAINC ($86/$87)
-- waits until it is done: 1 clock, or up to 8 for a page in the RAMs' ninth bits.
-- A 6510 write to RAMDATAINC after a read of it waits 1 clock too, while the read's step of the
-- address is undone (sample/top.vhdl).
CPU_WAIT <= (SAMPLE_RAM_BUSY or (SAMPLE_READ_STEPPED and CPU_ADDR_IN(0) and not(CPU_WRITE_N))) and RESTRICT_CAPABILITY_REG(4)
	when enable_sample=1 and CPU_ADDR_IN(7 downto 1)="1000011" else '0';
SAMPLE_STEP_BACK <= (CPU_BUS_REQUEST or CPU_PENDING_REG) and SAMPLE_READ_STEPPED and not(CPU_WRITE_N) and RESTRICT_CAPABILITY_REG(4)
	when enable_sample=1 and CPU_ADDR_IN(7 downto 0)="10000111" else '0';
CPU_REQUEST <= (CPU_BUS_REQUEST or CPU_PENDING_REG) and not(CPU_WAIT);

COPPER_CYCLE <= COPPER_REQUEST and not(CPU_REQUEST) and not(CPU_AFTER_REG) and
	not(AMY_FULL and COPPER_WRITE_ENABLE and to_sl(COPPER_ADDR(7 downto 2) = "110000"));
COPPER_ACK <= COPPER_CYCLE;

REQUEST <= CPU_REQUEST or COPPER_CYCLE;
ADDR_IN <= CPU_ADDR_IN when (CPU_REQUEST='1' or CPU_AFTER_REG='1') else COPPER_ADDR;
WRITE_DATA <= CPU_WRITE_DATA when (CPU_REQUEST='1' or CPU_AFTER_REG='1') else COPPER_DO;
WRITE_N <= CPU_WRITE_N when (CPU_REQUEST='1' or CPU_AFTER_REG='1') else not(COPPER_WRITE_ENABLE);

process(clk,reset_n)
begin
	if (reset_n='0') then
		CPU_AFTER_REG <= '0';
		CPU_PENDING_REG <= '0';
	elsif (clk'event and clk='1') then
		CPU_AFTER_REG <= CPU_REQUEST;
		CPU_PENDING_REG <= (CPU_BUS_REQUEST or CPU_PENDING_REG) and CPU_WAIT;
	end if;
end process;

-- What the copper may reach: present in this build and not restricted. These must match the
-- enable_region decode below. The copper keeps the PokeyMAX addresses, so the same copper
-- programs run on both: POKEY at $00-$3F and SID at $40-$7F, which the 6510 sees the other way
-- round. The decode below swaps them for a copper cycle.
COPPER_AREA_EN(0) <= to_sl(pokeys>=2) and (RESTRICT_CAPABILITY_REG(0) or RESTRICT_CAPABILITY_REG(1)); -- POKEY 2  copper $10, 6510 $50
COPPER_AREA_EN(1) <= to_sl(pokeys=4) and RESTRICT_CAPABILITY_REG(1);                              -- POKEY 3  copper $20, 6510 $60
COPPER_AREA_EN(2) <= to_sl(pokeys=4) and RESTRICT_CAPABILITY_REG(1);                              -- POKEY 4  copper $30, 6510 $70
COPPER_AREA_EN(3) <= '1';                                                                         -- SID 1    copper $40, 6510 $00
COPPER_AREA_EN(4) <= RESTRICT_CAPABILITY_REG(2);                                                  -- SID 2    copper $60, 6510 $20
COPPER_AREA_EN(5) <= to_sl(enable_sample=1 or enable_covox=1) and RESTRICT_CAPABILITY_REG(4);     -- COVOX/sample $80
COPPER_AREA_EN(6) <= to_sl(enable_psg=1) and RESTRICT_CAPABILITY_REG(3);                          -- PSG 1    $A0
COPPER_AREA_EN(7) <= to_sl(enable_psg=1) and RESTRICT_CAPABILITY_REG(3);                          -- PSG 2    $B0
COPPER_AREA_EN(8) <= to_sl(enable_amy=1) and RESTRICT_CAPABILITY_REG(5);                          -- AMY      $C0
	
auto_stereo : if enable_auto_stereo=1 generate -- auto detect
	a4 : ENTITY work.stereo_detect
	PORT MAP
	( 
		CLK => clk,
		RESET_N => reset_n,
	
		A => AIN(5), -- raw...
		DETECT => A5_DETECTED
	);
end generate;

auto_stereo_off : if enable_auto_stereo=0 generate -- manual switch
	A5_DETECTED <= '1';
end generate;

FANCY_ENABLE <= FANCY_SWITCH and A5_DETECTED;
	
-- TODO: into another entity
process(clk)
begin
	if (clk'event and clk='1') then
		CHANNEL0SUM_REG <= CHANNEL0SUM_NEXT;
		CHANNEL1SUM_REG <= CHANNEL1SUM_NEXT;
		CHANNEL2SUM_REG <= CHANNEL2SUM_NEXT;
		CHANNEL3SUM_REG <= CHANNEL3SUM_NEXT;
	end if;
end process;

	
process(
	POKEY_CHANNEL0,POKEY_CHANNEL1,POKEY_CHANNEL2,POKEY_CHANNEL3,
	CHANNEL_MODE_REG -- 0=pokeys have a channel each,1=ch 0 summed, ch 1 summed, ch 2 summed etc
	)
variable p0 : unsigned(5 downto 0);	
variable p1 : unsigned(5 downto 0);
variable p2 : unsigned(5 downto 0);
variable p3 : unsigned(5 downto 0);

variable c0 : unsigned(5 downto 0);	
variable c1 : unsigned(5 downto 0);
variable c2 : unsigned(5 downto 0);
variable c3 : unsigned(5 downto 0);	
	
variable sum0 : unsigned(5 downto 0);	
variable sum1 : unsigned(5 downto 0);
variable sum2 : unsigned(5 downto 0);
variable sum3 : unsigned(5 downto 0);

begin
	p0 := resize(unsigned(POKEY_CHANNEL0(0)),6) + resize(unsigned(POKEY_CHANNEL1(0)),6) + resize(unsigned(POKEY_CHANNEL2(0)),6) + resize(unsigned(POKEY_CHANNEL3(0)),6);
	p1 := resize(unsigned(POKEY_CHANNEL0(1)),6) + resize(unsigned(POKEY_CHANNEL1(1)),6) + resize(unsigned(POKEY_CHANNEL2(1)),6) + resize(unsigned(POKEY_CHANNEL3(1)),6);
	p2 := resize(unsigned(POKEY_CHANNEL0(2)),6) + resize(unsigned(POKEY_CHANNEL1(2)),6) + resize(unsigned(POKEY_CHANNEL2(2)),6) + resize(unsigned(POKEY_CHANNEL3(2)),6);
	p3 := resize(unsigned(POKEY_CHANNEL0(3)),6) + resize(unsigned(POKEY_CHANNEL1(3)),6) + resize(unsigned(POKEY_CHANNEL2(3)),6) + resize(unsigned(POKEY_CHANNEL3(3)),6);
	
	c0 := resize(unsigned(POKEY_CHANNEL0(0)),6) + resize(unsigned(POKEY_CHANNEL0(1)),6) + resize(unsigned(POKEY_CHANNEL0(2)),6) + resize(unsigned(POKEY_CHANNEL0(3)),6);
	c1 := resize(unsigned(POKEY_CHANNEL1(0)),6) + resize(unsigned(POKEY_CHANNEL1(1)),6) + resize(unsigned(POKEY_CHANNEL1(2)),6) + resize(unsigned(POKEY_CHANNEL1(3)),6);
	c2 := resize(unsigned(POKEY_CHANNEL2(0)),6) + resize(unsigned(POKEY_CHANNEL2(1)),6) + resize(unsigned(POKEY_CHANNEL2(2)),6) + resize(unsigned(POKEY_CHANNEL2(3)),6);
	c3 := resize(unsigned(POKEY_CHANNEL3(0)),6) + resize(unsigned(POKEY_CHANNEL3(1)),6) + resize(unsigned(POKEY_CHANNEL3(2)),6) + resize(unsigned(POKEY_CHANNEL3(3)),6);	
	
	if CHANNEL_MODE_REG ='1' then
		sum0 := c0;
		sum1 := c1;
		sum2 := c2;
		sum3 := c3;	
	else
		sum0 := p0;
		sum1 := p1;
		sum2 := p2;
		sum3 := p3;	
	end if;
	
	CHANNEL0SUM_NEXT <= sum0;
	CHANNEL1SUM_NEXT <= sum1;
	CHANNEL2SUM_NEXT <= sum2;
	CHANNEL3SUM_NEXT <= sum3;
end process;
	
pokey_mixer_both : entity work.pokey_mixer_mux
PORT MAP(CLK => CLK,
		RESET_N => RESET_N,
		 CHANNEL_0 => CHANNEL0SUM_REG,
		 CHANNEL_1 => CHANNEL1SUM_REG,
		 CHANNEL_2 => CHANNEL2SUM_REG,
		 CHANNEL_3 => CHANNEL3SUM_REG,
		 VOLUME_OUT_0 => POKEY_AUDIO_UNSIGNED(0),
		 VOLUME_OUT_1 => POKEY_AUDIO_UNSIGNED(1),
		 VOLUME_OUT_2 => POKEY_AUDIO_UNSIGNED(2),
		 VOLUME_OUT_3 => POKEY_AUDIO_UNSIGNED(3),
		 PROFILE_ADDR => POKEY_PROFILE_ADDR,
		 PROFILE_REQUEST => POKEY_PROFILE_REQUEST,
		 PROFILE_READY => POKEY_PROFILE_READY,
		 PROFILE_DATA => flash_do_slow(15 downto 0)
		 );

flash_off : if enable_flash=0 generate 
	shared_pokey_mixer : entity work.pokey_mixer
	port map
	(
		sum => unsigned(pokey_profile_addr),

		saturate => saturate_reg,

		VOLUME_OUT_NEXT => flash_do_slow(15 downto 0)
	);
	POKEY_PROFILE_READY <= '1';
end generate;

--------------------------------------------------------
-- POKEY 1-4	 
--------------------------------------------------------		
   POKEY_OFF: 
   for I in pokeys to 3 generate
      POKEY_CHANNEL0(I) <= (others=>'0');
		POKEY_CHANNEL1(I) <= (others=>'0');
		POKEY_CHANNEL2(I) <= (others=>'0');
		POKEY_CHANNEL3(I) <= (others=>'0');
		POKEY_IRQ(I) <= '1';
		POKEY_DO(I) <= (others=>'0');
		ENABLE_SCANLINE(I) <= '0';
   end generate POKEY_OFF;		

   POKEY_ON: 
   for I in 0 to pokeys-1 generate
		pokeyx : entity work.pokey
		GENERIC MAP
		(
			custom_keyboard_scan => 2,
			SIO_RECEIVE => 0
		)
		PORT MAP(CLK => CLK,
				 ENABLE_179 => MHZ179_ENABLE,
				 ENABLE_SCANLINE => ENABLE_SCANLINE(I),
				 WR_EN => POKEY_WRITE_ENABLE(I),
				 RESET_N => RESET_N,
				 ADDR => ADDR_IN(3 DOWNTO 0),
				 DATA_IN => WRITE_DATA(7 DOWNTO 0),
				 CHANNEL_0_OUT => POKEY_CHANNEL0(I),
				 CHANNEL_1_OUT => POKEY_CHANNEL1(I),
				 CHANNEL_2_OUT => POKEY_CHANNEL2(I),
				 CHANNEL_3_OUT => POKEY_CHANNEL3(I),
				 DATA_OUT => POKEY_DO(I),
				 SIO_IN1 => '1',
				 IRQ_N_OUT => POKEY_IRQ(I),
				 keyboard_response => "00",
				 pot_in=>"00000000");
   end generate POKEY_ON;

--------------
-- POKEY or PSG!
--------------
clockgen1 : entity work.clockgensid
PORT MAP
(
	CLK => CLK,
	RESET_N => (RESET_N and (PAL_REG xnor PAL_NEXT)),

	PAL => pal_reg,
	PHI2 => ENABLE_CYCLE, -- 1MHz, sid style...

	MHZ179 => MHZ179_ENABLE,
	MHZ358 => MHZ358_ENABLE
);

--------------------------------------------------------
-- AMY
--------------------------------------------------------
amy_off : if enable_amy=0 generate 
	AMY_AUDIO_SIGNED(0) <= to_signed(0,16);
	AMY_AUDIO_SIGNED(1) <= to_signed(0,16);
	AMY_DO(0) <= (others=>'0');
	AMY_DO(1) <= (others=>'0');
	AMY_FULL <= '0';
end generate amy_off;

amy_on : if enable_amy=1 generate 

amy1 : entity work.amy1_top
GENERIC MAP(
	USE_TICK => false,
	STEP_NUM => 3,
	STEP_DEN => 7
)
PORT MAP(
	CLK => CLK,
	RESET_N => RESET_N,

	WRITE_ENABLE => AMY_WRITE_ENABLE(0),
	ADDR => ADDR_IN(3 downto 0),
	DI => WRITE_DATA(7 downto 0),
	DO => AMY_DO(0),
	FIFO_FULL => AMY_FULL,

	rom_addr => amy_flash_addr,
	rom_data => flash_do_slow,
       	rom_request => amy_flash_romrequest,
	rom_ready => amy_flash_romready,

	AUDIO_L => AMY_AUDIO_SIGNED(0),
	AUDIO_R => AMY_AUDIO_SIGNED(1)
);
end generate amy_on;		

--------------------------------------------------------
-- SID
--------------------------------------------------------
SID_CLK_ENABLE <= ENABLE_CYCLE;

process(VDDREDUCED_P,SID_AUTO_REG,SID_FILTER1_REG,SID_FILTER2_REG)
begin
	if (SID_AUTO_REG='1') then
		SID_TYPE1 <= VDDREDUCED_P;
		SID_TYPE2 <= VDDREDUCED_P;
	else
		SID_TYPE1 <= SID_FILTER1_REG(0);
		SID_TYPE2 <= SID_FILTER2_REG(0);
	end if;
end process;

f_distortion_mux : entity work.SID_f_distortion_mux
port map
(
	clk=>clk,
	reset_n=>reset_n,
	state1=>SID1_FILTER_BP(17 downto 8),
	state2=>SID1_FILTER_HP(17 downto 8),
	state3=>SID2_FILTER_BP(17 downto 8),
	state4=>SID2_FILTER_HP(17 downto 8),
	SIDTYPE12 => SID_TYPE1,
	SIDTYPE34 => SID_TYPE2,
	f_raw12=>unsigned(SID1_F_RAW),
	f_raw34=>unsigned(SID2_F_RAW),
	f_distorted1=>SID1_F_BP,
	f_distorted2=>SID1_F_HP,
	f_distorted3=>SID2_F_BP,
	f_distorted4=>SID2_F_HP
);

sid1 : entity work.SID_top
GENERIC MAP
(
	wave_base => std_logic_vector(to_unsigned(sid_wave_base,17))
)
PORT MAP(
	CLK => CLK,
	RESET_N => RESET_N,
	ENABLE => SID_CLK_ENABLE, --1MHz

	WRITE_ENABLE => SID_WRITE_ENABLE(0),
	READ_ENABLE => SID_READ_ENABLE(0),
	ADDR => ADDR_IN(4 downto 0),
	DI => WRITE_DATA(7 downto 0),
	DO => SID_DO(0),
	DRIVE_DO => SID_DRIVE_DO(0),
	POT_X => POTX_P,
	POT_Y => POTY_P,
	POT_RESET => SID_POT_RESET,
	--EXTFILTER_EN => '0',
	AUDIO => SID_AUDIO_SIGNED(0), 

	SIDTYPE => SID_TYPE1,
	EXT => SID_EXT1_REG,
	EXT_ADC => ADC_FILTERED2,

	rom_addr => sid_flash1_addr,
	rom_data => flash_do_slow,
       	rom_request => sid_flash1_romrequest,
	rom_ready => sid_flash1_romready,

	FILTER_BP_OUT => SID1_FILTER_BP,
	FILTER_HP_OUT => SID1_FILTER_HP,
	FILTER_F_OUT => SID1_F_RAW,
	FILTER_F_BP => std_logic_vector(SID1_F_BP),
	FILTER_F_HP => std_logic_vector(SID1_F_HP)
);

sid2 : entity work.SID_top
GENERIC MAP
(
	wave_base => std_logic_vector(to_unsigned(sid_wave_base,17))
)
PORT MAP(
	CLK => CLK,
	RESET_N => RESET_N,
	ENABLE => SID_CLK_ENABLE, --1MHz

	WRITE_ENABLE => SID_WRITE_ENABLE(1),
	READ_ENABLE => SID_READ_ENABLE(1),
	ADDR => ADDR_IN(4 downto 0),
	DI => WRITE_DATA(7 downto 0),
	DO => SID_DO(1),
	DRIVE_DO => SID_DRIVE_DO(1),
	POT_X => POTX_P,
	POT_Y => POTY_P,
	POT_RESET => open,
	--EXTFILTER_EN => '0',
	AUDIO => SID_AUDIO_SIGNED(1),

	SIDTYPE => SID_TYPE2,
	EXT => SID_EXT2_REG,
	EXT_ADC => ADC_FILTERED2,

	rom_addr => sid_flash2_addr,
	rom_data => flash_do_slow,
       	rom_request => sid_flash2_romrequest,
	rom_ready => sid_flash2_romready,

	FILTER_BP_OUT => SID2_FILTER_BP,
	FILTER_HP_OUT => SID2_FILTER_HP,
	FILTER_F_OUT => SID2_F_RAW,
	FILTER_F_BP => std_logic_vector(SID2_F_BP),
	FILTER_F_HP => std_logic_vector(SID2_F_HP)
);
--------------------------------------------------------
-- PSG
--------------------------------------------------------
psg_off : if enable_psg=0 generate 
	PSG_AUDIO_UNSIGNED(0) <= to_unsigned(0,16);
	PSG_AUDIO_UNSIGNED(1) <= to_unsigned(0,16);
	PSG_DO(0) <= (others=>'0');
	PSG_DO(1) <= (others=>'0');
end generate psg_off;

-- VERY approx (for now) PSG master clock!
psg_on : if enable_psg=1 generate 
	PSG_ENABLE_2MHz <= ENABLE_DOUBLE_CYCLE;
	PSG_ENABLE_1MHz <= ENABLE_CYCLE;

process(PSG_FREQ_REG,PSG_ENABLE_2MHz,PSG_ENABLE_1MHz,ENABLE_CYCLE)
begin
	PSG_ENABLE <= '0';

	case PSG_FREQ_REG is
		when "00"=>
			PSG_ENABLE <= PSG_ENABLE_2MHz;
		when "01"=>
			PSG_ENABLE <= PSG_ENABLE_1MHz;
		when others=>
			PSG_ENABLE <= ENABLE_CYCLE;
	end case;
end process;

process(PSG_STEREOMODE_REG)
begin
	PSG_MIX1 <= (others=>'0');
	PSG_MIX2 <= (others=>'0');

	case PSG_STEREOMODE_REG is
		when "00"=>
			PSG_MIX1 <= "111111";
			PSG_MIX2 <= "111111";
		when "01"=>
			PSG_MIX1 <= "110110";
			PSG_MIX2 <= "011011";
		when "10"=>
			PSG_MIX1 <= "101101";
			PSG_MIX2 <= "011011";
		when others=>
			PSG_MIX1 <= "111000";
			PSG_MIX2 <= "000111";
	end case;
end process;

PSG_1 : entity work.PSG_top
  port map(
	clk=>clk,
	reset_n=>reset_n,
	enable=>psg_enable,
	addr=>addr_in(3 downto 0),
	write_enable=>PSG_WRITE_ENABLE(0),
	ENVELOPE32=>not(PSG_ENVELOPE16_REG),
	di=>write_data,
	do=>PSG_DO(0),
	channel_a_vol => PSG_CHANNEL(0),
	channel_b_vol => PSG_CHANNEL(1),
	channel_c_vol => PSG_CHANNEL(2),
	channel_changed => PSG_CHANGED(0)
	);
	
PSG_2 : entity work.PSG_top
  port map(
	clk=>clk,
	reset_n=>reset_n,
	enable=>psg_enable, 
	addr=>addr_in(3 downto 0),
	write_enable=>PSG_WRITE_ENABLE(1),
	ENVELOPE32=>not(PSG_ENVELOPE16_REG),
	di=>write_data,
	do=>PSG_DO(1),
	channel_a_vol => PSG_CHANNEL(3),
	channel_b_vol => PSG_CHANNEL(4),
	channel_c_vol => PSG_CHANNEL(5),
	channel_changed => PSG_CHANGED(1)
	);

	vol_profile1 : entity work.PSG_volume_profile
	PORT MAP
	( 
		CLK => clk,
		RESET_N => reset_n,		
		
		CHANNEL_1A => PSG_CHANNEL(0),
		CHANNEL_1B => PSG_CHANNEL(1),
		CHANNEL_1C => PSG_CHANNEL(2),
		CHANNEL_1_CHANGED => PSG_CHANGED(0),
		CHANNEL_2A => PSG_CHANNEL(3),
		CHANNEL_2B => PSG_CHANNEL(4),
		CHANNEL_2C => PSG_CHANNEL(5),
		CHANNEL_2_CHANGED => PSG_CHANGED(1),

		CHANNEL_MASK_1=>PSG_MIX1, --LABC:RABC
		CHANNEL_MASK_2=>PSG_MIX2,

		AUDIO_OUT_1 => PSG_AUDIO_UNSIGNED(0),
		AUDIO_OUT_2 => PSG_AUDIO_UNSIGNED(1),

		--PROFILE_SELECT=>PSG_PROFILESEL_REG,
		PROFILE_ADDR => PSG_PROFILE_ADDR,
		PROFILE_REQUEST => PSG_PROFILE_REQUEST,
		PROFILE_READY => PSG_PROFILE_READY,
		PROFILE_DATA => flash_do_slow(15 downto 0)
	);	

end generate psg_on;		
	
--------------------------------------------------------
-- COVOX
--------------------------------------------------------
covox_off : if enable_covox=0 generate 
	SAMPLE_IRQ <= '0';
	SAMPLE_DO <= (others=>'0');
	SAMPLE_AUDIO_SIGNED(0) <= to_signed(0,16);
	SAMPLE_AUDIO_SIGNED(1) <= to_signed(0,16);
	ADPCM_STEP_REQUEST <= '0';
end generate covox_off;

-- no sample engine, no copper: keep the shared register-bus arbiter's copper input defined
copper_bus_off : if enable_sample=0 generate
	SAMPLE_READ_STEPPED <= '0';
	COPPER_REQUEST <= '0';
	COPPER_ADDR <= (others=>'0');
	COPPER_WRITE_ENABLE <= '0';
	COPPER_DO <= (others=>'0');
end generate copper_bus_off;

covox_on : if enable_covox=1 and enable_sample=0 generate 
	SAMPLE_IRQ <= '0';
	ADPCM_STEP_REQUEST <= '0';

	covox1 : entity work.covox_top
	PORT MAP(
		CLK => CLK,
		RESET_N => RESET_N,
	
		WRITE_ENABLE => SAMPLE_WRITE_ENABLE,
		ADDR => ADDR_IN(1 downto 0),
		DI => WRITE_DATA(7 downto 0),
		DO => SAMPLE_DO,
		AUDIO0 => SAMPLE_AUDIO_SIGNED(0),
		AUDIO1 => SAMPLE_AUDIO_SIGNED(1) 
	);
end generate covox_on;

----------------------------------------

sample_on : if enable_sample=1 generate 

	sample1 : entity work.sample_top
	GENERIC MAP(
		enable_copper => enable_copper
	)
	PORT MAP(
		CLK => CLK,
		RESET_N => RESET_N,

		ENABLE => MHZ358_ENABLE, 
		ENABLE_SCANLINE => ENABLE_SCANLINE(0), 
		REQUEST => REQUEST,
	
		WRITE_ENABLE => SAMPLE_WRITE_ENABLE,
		READ_ENABLE => SAMPLE_READ_ENABLE,
		ADDR => ADDR_IN(4 downto 0),
		DI => WRITE_DATA(7 downto 0),
		DO => SAMPLE_DO,
		AUDIO0 => SAMPLE_AUDIO_SIGNED(0),
		AUDIO1 => SAMPLE_AUDIO_SIGNED(1),
		AUDIO_IN0 => to_signed(0,16),
		AUDIO_IN1 => to_signed(0,16),
		IRQ => SAMPLE_IRQ,
		
		RAM_ADDR => SAMPLE_RAM_ADDRESS,
		RAM_WRITE_ENABLE => SAMPLE_RAM_WRITE_ENABLE,
		RAM_DATA => SAMPLE_RAM_READ_DATA,
		RAM_BUSY => SAMPLE_RAM_BUSY,
		RAM_WRITE_DATA => SAMPLE_RAM_WRITE_DATA,
		RAM_READ_STEPPED => SAMPLE_READ_STEPPED,
		RAM_STEP_BACK => SAMPLE_STEP_BACK,

		COPPER_AREA_EN =>  COPPER_AREA_EN, -- chips present and not restricted
		COPPER_VISIBLE => RESTRICT2_REG,   -- RESTRICT2 bit 0: the copper's registers
		INTBUS_REQUEST => COPPER_REQUEST,              -- held until INTBUS_ACK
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

-- 42K in 41 M9Ks
packed_ram42 : if sample_ram_size=43008 generate 
	sample_ram_inst : entity work.sample_ram_42k
	PORT MAP
	(
	        clock => clk,
		reset_n => reset_n,
		data => sample_ram_write_data,
		address => sample_ram_address,
		we => sample_ram_write_enable,
		q => sample_ram_read_data,
		busy => sample_ram_busy
	);
end generate;

packed_ram64 : if sample_ram_size=65536 generate 
	sample_ram_inst : entity work.m9k_grouped
	--GENERIC MAP
	--(
	--	DATA_WIDTH => 8
	--)
	PORT MAP
	(
	        clock => clk,
		reset_n => reset_n,
		data => sample_ram_write_data,
		address => sample_ram_address,
		we => sample_ram_write_enable,
		q => sample_ram_read_data,
		busy => sample_ram_busy
	);
end generate;

normal_ram : if not(sample_ram_size=65536 or sample_ram_size=43008) generate 
	sample_ram_inst : entity work.generic_ram_infer
	GENERIC MAP
	(
		ADDRESS_WIDTH => 16,
		SPACE => SAMPLE_RAM_SIZE,
		DATA_WIDTH => 8
	)
	PORT MAP
	(
	        clock => clk,
		reset_n => reset_n,
		data => sample_ram_write_data,
		address => sample_ram_address,
		we => sample_ram_write_enable,
		q => sample_ram_read_data
	);
	sample_ram_busy <= '0';
end generate;

end generate sample_on;
		
-------------------------------------------------------
-- COMMON, data bus
--
-- memory map
-- d200 - sid1
-- d220 - sid2
-- d240 - pokey0
-- d250 - pokey1
-- d260 - pokey2
-- d270 - pokey3
-- d280 - covox/sample
-- d2a0 - ym1 (mapped as 0-f, rather than convoluted 0/1)
-- d2b0 - ym2
-- d2c0 - amy
-- d2e0 - config, second page: capability2 at d2e0, restrict2 at d2e1
-- d2f0 - config (write 0x3f to d2fc to map it in d2f0)

process(CONFIG_ENABLE_REG,ADDR_IN,addr_decoded4,FANCY_ENABLE,COPPER_CYCLE)
	variable addr_bits : std_logic_vector(3 downto 0);
begin
	-- choose which bank
	addr_bits := (others=>'0');
	addr_bits(3 downto 0) := ADDR_IN(7 downto 4);
	
	if (fancy_enable='0') then
		addr_bits := (others=>'0');
	end if;

	if (addr_bits=x"f") then -- TODO: tweak...
		addr_bits := x"0"; --disable config access here
		if ((config_enable_reg='1' or (config_enable_reg='0' and addr_decoded4(12)='1'))) then
			addr_bits := x"f";
		end if;
	end if;

	if (addr_bits=x"e" and config_enable_reg='1') then
		addr_bits := x"f"; -- second page
	end if;

	-- The copper always sees the full map: no mono folding, never the config. It uses the
	-- PokeyMAX addresses, where POKEY and SID are the other way round.
	if (COPPER_CYCLE='1') then
		addr_bits := ADDR_IN(7 downto 4);
		addr_bits(2) := ADDR_IN(6) xor not(ADDR_IN(7));
	end if;
	
	DEVICE_ADDR <= addr_bits;
end process;			

CONFIG_PAGE2 <= '1' when ADDR_IN(7 downto 4)=x"e" else '0';

process(
	DEVICE_ADDR,
	POKEY_DO,
	AMY_DO,
	SID_DO,SID_DRIVE_DO,
	PSG_DO,
	SAMPLE_DO,
	CONFIG_DO,
	write_n,
	request,
	RESTRICT_CAPABILITY_REG, readreq_s, writereq_s,
	COPPER_CYCLE
	)
	variable writereq : std_logic;
	variable readreq : std_logic;
	variable enable_region : std_logic;
begin
	writereq := not(write_n) and request;
	readreq := write_n and request;
	
	POKEY_WRITE_ENABLE <= (others=>'0');
	AMY_WRITE_ENABLE <= (others=>'0');
	SID_WRITE_ENABLE <= (others=>'0');
	SID_READ_ENABLE <= (others=>'0');
	PSG_WRITE_ENABLE <= (others=>'0');
	SAMPLE_WRITE_ENABLE <= '0';
	SAMPLE_READ_ENABLE <= '0';
	CONFIG_WRITE_ENABLE <= '0';
	enable_region :='0';
	
	DO_MUX <= (others =>'0');
	DRIVE_DO_MUX <= '1';
	
	case DEVICE_ADDR is
		when "0100" =>
			enable_region := '1';
			DO_MUX <= POKEY_DO(0);
			POKEY_WRITE_ENABLE(0) <= writereq_s;
		when "0101" =>
			enable_region := RESTRICT_CAPABILITY_REG(0) or RESTRICT_CAPABILITY_REG(1);
			DO_MUX <= POKEY_DO(1);
			POKEY_WRITE_ENABLE(1) <= writereq_s;
		when "0110" =>
			enable_region := RESTRICT_CAPABILITY_REG(1);
			DO_MUX <= POKEY_DO(2);
			POKEY_WRITE_ENABLE(2) <= writereq_s;
		when "0111" =>
			enable_region := RESTRICT_CAPABILITY_REG(1);
			DO_MUX <= POKEY_DO(3);
			POKEY_WRITE_ENABLE(3) <= writereq_s;
		when "0010"|"0011" =>
			enable_region := RESTRICT_CAPABILITY_REG(2);
			DO_MUX <= SID_DO(1);
			DRIVE_DO_MUX <= SID_DRIVE_DO(1);
			SID_WRITE_ENABLE(1) <= writereq_s;
			SID_READ_ENABLE(1) <= readreq_s;
		when "1000"|"1001" =>
			enable_region := RESTRICT_CAPABILITY_REG(4);
			DO_MUX <= SAMPLE_DO;								
			SAMPLE_WRITE_ENABLE <= writereq_s;			
			SAMPLE_READ_ENABLE <= readreq_s and not(COPPER_CYCLE);
		when "1010" =>
			enable_region := RESTRICT_CAPABILITY_REG(3);
			DO_MUX <= PSG_DO(0);
			PSG_WRITE_ENABLE(0) <= writereq_s;
		when "1011" =>
			enable_region := RESTRICT_CAPABILITY_REG(3);
			DO_MUX <= PSG_DO(1);			
			PSG_WRITE_ENABLE(1) <= writereq_s;
		when "1100" =>
			enable_region := RESTRICT_CAPABILITY_REG(5) and to_sl(enable_amy=1); -- without amy: a mirror of SID 1
			DO_MUX <= AMY_DO(0);			
			AMY_WRITE_ENABLE(0) <= writereq_s;
		when "1111" =>
			enable_region := '1';
			DO_MUX <= CONFIG_DO;
			CONFIG_WRITE_ENABLE <= writereq_s;
		when others =>
	end case;

	readreq_s <= readreq and enable_region;
	writereq_s <= writereq and enable_region;

	if enable_region='0' then
		DO_MUX <= SID_DO(0);
		DRIVE_DO_MUX <= SID_DRIVE_DO(0);
		-- a restricted area falls back to SID 1 for the 6510; the copper's accesses are
		-- dropped instead (COPPER_AREA_EN normally stops them before they get here)
		if (COPPER_CYCLE='0' or DEVICE_ADDR(3 downto 1)="000") then
			SID_WRITE_ENABLE(0) <= writereq;
			SID_READ_ENABLE(0) <= readreq;
		end if;
	end if;
end process;

-------------------------------------------------------
-- Configuration

process(clk,reset_n)
begin
	if (reset_n='0') then
		if detect_right_on_by_default=1 then
			DETECT_RIGHT_REG <= '1';
		else
			DETECT_RIGHT_REG <= '0';
		end if;
		IRQ_EN_REG <= '0';
		CHANNEL_MODE_REG <= '0';
		if saturate_on_by_default=1 then
			SATURATE_REG <= '1';
		else
			SATURATE_REG <= '0';
		end if;
		POST_DIVIDE_REG <= "10100000"; -- 1/2 5v, 3/4 1v
		GTIA_ENABLE_REG <= "1100"; -- external only
		ADC_VOLUME_REG <= "11"; -- 0=silent,1=1x,2=2x,3=4x
		SIO_DATA_VOLUME_REG <= "10"; -- 0=silent,1=quieter,2=normal,3=louder
		CONFIG_ENABLE_REG <= '0';
		VERSION_LOC_REG <= (others=>'0');
		PAL_REG <= '1';
		PSG_FREQ_REG <= "00"; --2MHz
		PSG_STEREOMODE_REG <= "01"; --Polish
		PSG_PROFILESEL_REG <= "00"; --Simple log
		PSG_ENVELOPE16_REG <= '0'; --32 step
		SID_FILTER1_REG <= "1"; -- 0=8580,1=6581
		SID_FILTER2_REG <= "1"; -- 0=8580,1=6581
		SID_AUTO_REG <= '1'; -- 0=explicit,1=auto detect voltage
		SID_EXT1_REG <= "10"; -- 00=GND,01=digifix,10=ADC
		SID_EXT2_REG <= "10"; -- 00=GND,01=digifix,10=ADC
		RESTRICT_CAPABILITY_REG <= (others=>'1');
		CHANNEL_EN_REG <= (others=>'1');
		RESTRICT2_REG <= '1';
	elsif (clk'event and clk='1') then
		DETECT_RIGHT_REG <= DETECT_RIGHT_NEXT;
		IRQ_EN_REG <= IRQ_EN_NEXT;
		CHANNEL_MODE_REG <= CHANNEL_MODE_NEXT;
		SATURATE_REG <= SATURATE_NEXT;
		POST_DIVIDE_REG <= POST_DIVIDE_NEXT;
		GTIA_ENABLE_REG <= GTIA_ENABLE_NEXT;
		ADC_VOLUME_REG <= ADC_VOLUME_NEXT;
		SIO_DATA_VOLUME_REG <= SIO_DATA_VOLUME_NEXT;
		CONFIG_ENABLE_REG <= CONFIG_ENABLE_NEXT;
		VERSION_LOC_REG <= VERSION_LOC_NEXT;
		PAL_REG <= PAL_NEXT;
		PSG_FREQ_REG <= PSG_FREQ_NEXT;
		PSG_STEREOMODE_REG <= PSG_STEREOMODE_NEXT;
		PSG_PROFILESEL_REG <= PSG_PROFILESEL_NEXT;
		PSG_ENVELOPE16_REG <= PSG_ENVELOPE16_NEXT;
		SID_FILTER1_REG <= SID_FILTER1_NEXT;
		SID_FILTER2_REG <= SID_FILTER2_NEXT;
		SID_AUTO_REG <= SID_AUTO_NEXT;
		SID_EXT1_REG <= SID_EXT1_NEXT;
		SID_EXT2_REG <= SID_EXT2_NEXT;
		RESTRICT_CAPABILITY_REG <= RESTRICT_CAPABILITY_NEXT;
		CHANNEL_EN_REG <= CHANNEL_EN_NEXT;
		RESTRICT2_REG <= RESTRICT2_NEXT;
	end if;
end process;

-- default config

gen_config : if enable_config=1 generate

decode_addr1 : entity work.complete_address_decoder
	generic map(width=>4)
	port map (addr_in=>ADDR_IN(3 downto 0), addr_decoded=>addr_decoded4);

process(CONFIG_WRITE_ENABLE, WRITE_DATA, addr_decoded4,
	SATURATE_REG,CHANNEL_MODE_REG,IRQ_EN_REG,DETECT_RIGHT_REG,
	CONFIG_ENABLE_REG,
	POST_DIVIDE_REG,
	GTIA_ENABLE_REG,
	ADC_VOLUME_REG,
	SIO_DATA_VOLUME_REG,
	VERSION_LOC_REG,
	PSG_FREQ_REG,
	PSG_STEREOMODE_REG,
	PSG_PROFILESEL_REG,
	PSG_ENVELOPE16_REG,
	SID_FILTER1_REG, SID_FILTER2_REG, SID_AUTO_REG,
	CPU_FLASH_REQUEST_REG,CPU_FLASH_WRITE_N_REG,CPU_FLASH_CFG_REG,CPU_FLASH_ADDR_REG,CPU_FLASH_DATA_REG,
	CPU_FLASH_COMPLETE,CONFIG_FLASH_COMPLETE,CONFIG_FLASH_ADDR,flash_do_slow,
	RESTRICT_CAPABILITY_REG,
	CHANNEL_EN_REG,
	PAL_REG,
	SID_EXT1_REG,SID_EXT2_REG,
	CONFIG_PAGE2, RESTRICT2_REG
)
begin
	SATURATE_NEXT <= SATURATE_REG;
	CHANNEL_MODE_NEXT <= CHANNEL_MODE_REG;
	IRQ_EN_NEXT <= IRQ_EN_REG;
	DETECT_RIGHT_NEXT <= DETECT_RIGHT_REG;

	POST_DIVIDE_NEXT <= POST_DIVIDE_REG;
	
	GTIA_ENABLE_NEXT <= GTIA_ENABLE_REG;

	ADC_VOLUME_NEXT <= ADC_VOLUME_REG;
	SIO_DATA_VOLUME_NEXT <= SIO_DATA_VOLUME_REG;
	
	CONFIG_ENABLE_NEXT <= CONFIG_ENABLE_REG;
	
	VERSION_LOC_NEXT <= VERSION_LOC_REG;

	PSG_FREQ_NEXT <= PSG_FREQ_REG;
	PSG_STEREOMODE_NEXT <= PSG_STEREOMODE_REG;
	PSG_PROFILESEL_NEXT <= PSG_PROFILESEL_REG;
	PSG_ENVELOPE16_NEXT <= PSG_ENVELOPE16_REG;

	SID_FILTER1_NEXT <= SID_FILTER1_REG;
	SID_FILTER2_NEXT <= SID_FILTER2_REG;
	SID_EXT1_NEXT <= SID_EXT1_REG;
	SID_EXT2_NEXT <= SID_EXT2_REG;
	SID_AUTO_NEXT <= SID_AUTO_REG;

	CPU_FLASH_REQUEST_NEXT <= CPU_FLASH_REQUEST_REG;
	CPU_FLASH_WRITE_N_NEXT <= CPU_FLASH_WRITE_N_REG;
	CPU_FLASH_CFG_NEXT <= CPU_FLASH_CFG_REG;
	CPU_FLASH_ADDR_NEXT <= CPU_FLASH_ADDR_REG;
	CPU_FLASH_DATA_NEXT <= CPU_FLASH_DATA_REG;

	RESTRICT_CAPABILITY_NEXT <= RESTRICT_CAPABILITY_REG;
	CHANNEL_EN_NEXT <= CHANNEL_EN_REG;
	RESTRICT2_NEXT <= RESTRICT2_REG;

	PAL_NEXT <= PAL_REG;

	if (CPU_FLASH_COMPLETE='1') then
		CPU_FLASH_DATA_NEXT <= flash_do_slow;
		CPU_FLASH_REQUEST_NEXT <= '0';
	end if;

	if (enable_flash=1 and CONFIG_FLASH_COMPLETE='1') then
		case CONFIG_FLASH_ADDR is
			when "0"=>
				SATURATE_NEXT <= flash_do_slow(0);
					-- 1 reserved...
				CHANNEL_MODE_NEXT <= flash_do_slow(2);
				IRQ_EN_NEXT <= flash_do_slow(3);
				DETECT_RIGHT_NEXT <= flash_do_slow(4);
				PAL_NEXT <= flash_do_slow(5);
					-- 6-7 reserved
				POST_DIVIDE_NEXT <= flash_do_slow(15 downto 8);
				GTIA_ENABLE_NEXT <= flash_do_slow(19 downto 16);
				ADC_VOLUME_NEXT <= flash_do_slow(21 downto 20);
				SIO_DATA_VOLUME_NEXT <= flash_do_slow(23 downto 22);
				PSG_FREQ_NEXT <= flash_do_slow(25 downto 24);
				PSG_STEREOMODE_NEXT <= flash_do_slow(27 downto 26);
				PSG_ENVELOPE16_NEXT <= flash_do_slow(28);
				PSG_PROFILESEL_NEXT <= flash_do_slow(30 downto 29);
					-- 31 reserved
			when "1" =>
				SID_FILTER1_NEXT <= flash_do_slow(0 downto 0);
				-- 2-3 reserved
				SID_FILTER2_NEXT <= flash_do_slow(4 downto 4);
				-- 6-7 reserved
				RESTRICT_CAPABILITY_NEXT <= flash_do_slow(13 downto 8);
				-- 14-15 reserved
				SID_EXT1_NEXT <= flash_do_slow(17 downto 16);
				SID_EXT2_NEXT <= flash_do_slow(19 downto 18);
				SID_AUTO_NEXT <= flash_do_slow(20);
				CHANNEL_EN_NEXT <= flash_do_slow(28 downto 24);
			when others =>
		end case;
	elsif (CONFIG_WRITE_ENABLE='1' and CONFIG_PAGE2='1') then
		if (addr_decoded4(1)='1') then
			RESTRICT2_NEXT <= WRITE_DATA(0);
		end if;
	elsif (CONFIG_WRITE_ENABLE='1') then
		if (addr_decoded4(0)='1') then
			SATURATE_NEXT <= WRITE_DATA(0);
			CHANNEL_MODE_NEXT <= WRITE_DATA(2);
			IRQ_EN_NEXT <= WRITE_DATA(3);
			DETECT_RIGHT_NEXT <= WRITE_DATA(4);
			PAL_NEXT <= WRITE_DATA(5);
		end if;

		if (addr_decoded4(2)='1') then
			POST_DIVIDE_NEXT <= WRITE_DATA;
		end if;
				
		if (addr_decoded4(3)='1') then			
			GTIA_ENABLE_NEXT <= WRITE_DATA(3 downto 0);
			ADC_VOLUME_NEXT <= WRITE_DATA(5 downto 4);
			SIO_DATA_VOLUME_NEXT <= WRITE_DATA(7 downto 6);
		end if;		

		if (addr_decoded4(4)='1') then
			VERSION_LOC_NEXT <= WRITE_DATA(3 downto 0);
		end if;
		
		if (addr_decoded4(5)='1') then
			PSG_FREQ_NEXT <= WRITE_DATA(1 downto 0);
			PSG_STEREOMODE_NEXT <= WRITE_DATA(3 downto 2);
			PSG_ENVELOPE16_NEXT <= WRITE_DATA(4);
			PSG_PROFILESEL_NEXT <= WRITE_DATA(6 downto 5);
		end if;

		if (addr_decoded4(6)='1') then
			SID_FILTER1_NEXT <= WRITE_DATA(0 downto 0);
			SID_FILTER2_NEXT <= WRITE_DATA(4 downto 4);
		end if;

		if (addr_decoded4(7)='1') then
			RESTRICT_CAPABILITY_NEXT(5 downto 0) <= WRITE_DATA(5 downto 0);
		end if;

		if (addr_decoded4(8)='1') then
			SID_EXT1_NEXT <= WRITE_DATA(1 downto 0);
			SID_EXT2_NEXT <= WRITE_DATA(3 downto 2);
			SID_AUTO_NEXT <= WRITE_DATA(4);
		end if;

		if (addr_decoded4(9)='1') then
			CHANNEL_EN_NEXT(4 downto 0) <= WRITE_DATA(4 downto 0);
		end if;

		if (addr_decoded4(12)='1') then
			if (WRITE_DATA=x"3F") then
				CONFIG_ENABLE_NEXT <= '1';
			else
				CONFIG_ENABLE_NEXT <= '0';
			end if;
		end if;		

		if enable_flash=1 then 
			if (addr_decoded4(11)='1') then
				CPU_FLASH_ADDR_NEXT(flash_addr_bits+1 downto 16) <= WRITE_DATA((flash_addr_bits-16)+4 downto 3);

				CPU_FLASH_CFG_NEXT <= WRITE_DATA(2);
				CPU_FLASH_REQUEST_NEXT <= WRITE_DATA(1);
				CPU_FLASH_WRITE_N_NEXT <= WRITE_DATA(0);
			end if;

			if (addr_decoded4(13)='1') then
				CPU_FLASH_ADDR_NEXT(7 downto 0) <= WRITE_DATA;
			end if;

			if (addr_decoded4(14)='1') then
				CPU_FLASH_ADDR_NEXT(15 downto 8) <= WRITE_DATA;
			end if;

			if (addr_decoded4(15)='1') then
				case CPU_FLASH_ADDR_REG(1 downto 0) is
				when "00" =>
					CPU_FLASH_DATA_NEXT(7 downto 0) <= WRITE_DATA;
				when "01" =>
					CPU_FLASH_DATA_NEXT(15 downto 8) <= WRITE_DATA;
				when "10" =>
					CPU_FLASH_DATA_NEXT(23 downto 16) <= WRITE_DATA;
				when others =>
					CPU_FLASH_DATA_NEXT(31 downto 24) <= WRITE_DATA;
				end case;
			end if;
		end if;
	end if;	
end process;

process(addr_decoded4,VERSION_LOC_REG,
SATURATE_REG,CHANNEL_MODE_REG,IRQ_EN_REG,DETECT_RIGHT_REG,
POST_DIVIDE_REG, GTIA_ENABLE_REG,
PSG_FREQ_REG, PSG_STEREOMODE_REG, PSG_PROFILESEL_REG, PSG_ENVELOPE16_REG,
SID_FILTER1_REG, SID_FILTER2_REG,
CPU_FLASH_CFG_REG,CPU_FLASH_ADDR_REG,CPU_FLASH_DATA_REG,
CPU_FLASH_REQUEST_REG, CPU_FLASH_WRITE_N_REG,
RESTRICT_CAPABILITY_REG,
CHANNEL_EN_REG,
PAL_REG,
SID_EXT1_REG,SID_EXT2_REG,SID_AUTO_REG,
CONFIG_PAGE2, RESTRICT2_REG
)
	variable ACTUAL_CAPABILITY : std_logic_vector(7 downto 0);
	variable CAPABILITY2 : std_logic_vector(7 downto 0);
begin
	CONFIG_DO <= (others=>'1');
	
	if (addr_decoded4(0)='1') then
			CONFIG_DO <= (others=>'0');
			CONFIG_DO(0) <= SATURATE_REG;
			CONFIG_DO(2) <= CHANNEL_MODE_REG;
			CONFIG_DO(3) <= IRQ_EN_REG;
			CONFIG_DO(4) <= DETECT_RIGHT_REG;
			CONFIG_DO(5) <= PAL_REG;
	end if;	

	ACTUAL_CAPABILITY := (others=>'0');

	if (pokeys=1) then
		ACTUAL_CAPABILITY(1 downto 0) := "00";
	elsif (pokeys=2) then
		ACTUAL_CAPABILITY(1 downto 0) := "01"; --bit0=stereo
	elsif (pokeys=4) then
		ACTUAL_CAPABILITY(1 downto 0) := "11"; --bit1=quad
	end if;
	ACTUAL_CAPABILITY(2) := '1';
	if (enable_psg=1) then
		ACTUAL_CAPABILITY(3) := '1';
	else
		ACTUAL_CAPABILITY(3) := '0';
	end if;		
	if (enable_covox=1) then
		ACTUAL_CAPABILITY(4) := '1';
	else
		ACTUAL_CAPABILITY(4) := '0';
	end if;			
	if (enable_sample=1) then
		ACTUAL_CAPABILITY(5) := '1';
		if sample_ram_size=65536 then
			ACTUAL_CAPABILITY(7) := '1';
		end if;
	else
		ACTUAL_CAPABILITY(5) := '0';
	end if;					
	if (enable_flash=1) then
		ACTUAL_CAPABILITY(6) := '1';
	else
		ACTUAL_CAPABILITY(6) := '0';
	end if;					
	
	if (addr_decoded4(1)='1') then
		CONFIG_DO <= ACTUAL_CAPABILITY and "11"&RESTRICT_CAPABILITY_REG(4)&RESTRICT_CAPABILITY_REG(4 downto 0);
	end if;
	
	if (addr_decoded4(2)='1') then
		CONFIG_DO <= POST_DIVIDE_REG;
	end if;	
	
	if (addr_decoded4(3)='1') then
		CONFIG_DO <= (others=>'0');
		CONFIG_DO(3 downto 0) <= GTIA_ENABLE_REG;
		if (enable_adc=1) then -- Should allow optimiser to remove since nothing else reads it
			CONFIG_DO(5 downto 4) <= ADC_VOLUME_REG;
		end if;
		CONFIG_DO(7 downto 6) <= SIO_DATA_VOLUME_REG;
	end if;
	
	if (addr_decoded4(4)='1') then
		-- version
		case VERSION_LOC_REG(3 downto 0) is			
			when "0000" => 
				CONFIG_DO <= getByte(version,1);
			when "0001" =>
				CONFIG_DO <= getByte(version,2);
			when "0010" =>
				CONFIG_DO <= getByte(version,3);
			when "0011" =>
				CONFIG_DO <= getByte(version,4);
			when "0100" => 
				CONFIG_DO <= getByte(version,5);
			when "0101" =>
				CONFIG_DO <= getByte(version,6);
			when "0110" =>
				CONFIG_DO <= getByte(version,7);
			when "0111" =>
				CONFIG_DO <= getByte(version,8);
			when "1000" =>
				CONFIG_DO <= std_logic_vector(to_unsigned(board/10,4))&std_logic_vector(to_unsigned(board mod 10,4));
			when others =>
		end case;		
	end if;

	if (addr_decoded4(5)='1') then
		CONFIG_DO <= (others=>'0');
		CONFIG_DO(1 downto 0) <= PSG_FREQ_REG;
		CONFIG_DO(3 downto 2) <= PSG_STEREOMODE_REG;
		CONFIG_DO(4) <= PSG_ENVELOPE16_REG;
		CONFIG_DO(6 downto 5) <= PSG_PROFILESEL_REG;
	end if;

	if (addr_decoded4(6)='1') then
		CONFIG_DO <= (others=>'0');
		CONFIG_DO(0 downto 0) <= SID_FILTER1_REG;
		-- (3 downto 2) reserved in case we want more filter options
		CONFIG_DO(4 downto 4) <= SID_FILTER2_REG;
		-- (7 downto 6) reserved in case we want more filter options
	end if;

	if (addr_decoded4(7)='1') then
		CONFIG_DO(5 downto 0) <= RESTRICT_CAPABILITY_REG(5 downto 0);
		CONFIG_DO(7) <= to_sl(a5_bit=0 or a6_bit=0 or a7_bit=0);   -- 0: CAPABILITY2 is at $E0 (1: older cores, and boards without A5-A7)
	end if;

	if (addr_decoded4(8)='1') then
		CONFIG_DO(1 downto 0) <= SID_EXT1_REG;
		CONFIG_DO(3 downto 2) <= SID_EXT2_REG;
		CONFIG_DO(4) <= SID_AUTO_REG;
	end if;

	if (addr_decoded4(9)='1') then
		CONFIG_DO(4 downto 0) <= CHANNEL_EN_REG(4 downto 0);
	end if;

	if (addr_decoded4(12)='1') then
		CONFIG_DO <= x"01";
	end if;		

	if enable_flash=1 then 
		if (addr_decoded4(11)='1') then
			CONFIG_DO((flash_addr_bits-16)+4 downto 3) <= CPU_FLASH_ADDR_REG(flash_addr_bits+1 downto 16);
			CONFIG_DO(2) <= CPU_FLASH_CFG_REG;
			CONFIG_DO(1) <= CPU_FLASH_REQUEST_REG;
			CONFIG_DO(0) <= CPU_FLASH_WRITE_N_REG;
		end if;
	
		if (addr_decoded4(13)='1') then
			CONFIG_DO <= CPU_FLASH_ADDR_REG(7 downto 0);
		end if;
	
		if (addr_decoded4(14)='1') then
			CONFIG_DO <= CPU_FLASH_ADDR_REG(15 downto 8);
		end if;
	
		if (addr_decoded4(15)='1') then
			case CPU_FLASH_ADDR_REG(1 downto 0) is
			when "00" =>
				CONFIG_DO <= CPU_FLASH_DATA_REG(7 downto 0);
			when "01" =>
				CONFIG_DO <= CPU_FLASH_DATA_REG(15 downto 8);
			when "10" =>
				CONFIG_DO <= CPU_FLASH_DATA_REG(23 downto 16);
			when others =>
				CONFIG_DO <= CPU_FLASH_DATA_REG(31 downto 24);
			end case;
		end if;
	end if;
	
	-- $E0-$EF
	if (CONFIG_PAGE2='1') then
		CAPABILITY2 := (others=>'0');
		CAPABILITY2(0) := to_sl(enable_amy=1) and RESTRICT_CAPABILITY_REG(5);
		CAPABILITY2(1) := to_sl(enable_copper=1 and enable_sample=1) and RESTRICT_CAPABILITY_REG(4) and RESTRICT2_REG;
		CAPABILITY2(2) := to_sl(enable_sample=1 and sample_ram_size=65536);
		CONFIG_DO <= (others=>'1');
		if (addr_decoded4(0)='1') then
			CONFIG_DO <= CAPABILITY2;           -- bit 0 AMY, bit 1 copper, bit 2 64 KiB sample RAM
		end if;
		if (addr_decoded4(1)='1') then
			CONFIG_DO <= "0000000" & RESTRICT2_REG;
		end if;
	end if;
end process;

end generate;

-------------------------------------------------------
-- AUDIO mixing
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

	POST_DIVIDE => POST_DIVIDE_REG,
	DETECT_RIGHT => DETECT_RIGHT_REG,	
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
	AUDIO_1_SIGNED => open,
	AUDIO_2_SIGNED => AUDIO_MIXED_SIGNED(2),
	AUDIO_3_SIGNED => AUDIO_MIXED_SIGNED(3)
);

dac_dithergen : entity work.sigmadelta_dither 
port map
(
  reset_n => reset_n,
  clk => clk,
  ENABLE => ENABLE_CYCLE,
  DITHER_OUT1 => SIGMADELTA_DITHER1,
  DITHER_OUT2 => SIGMADELTA_DITHER2,
  DITHER_OUT3 => SIGMADELTA_DITHER3,
  DITHER_OUT4 => SIGMADELTA_DITHER4
);

--approx line level by using 5V/4 -> ok 1.25V, should be ok approx
dac_0 : entity work.filtered_sigmadelta  --pin37
GENERIC MAP
(
	IMPLEMENTATION => sigmadelta_implementation,
	LOWPASS => lowpass
)
port map
(
  reset_n => reset_n,
  clk => clk,
  clk2 => CLK116,
  ENABLE_179 => ENABLE_CYCLE,
  DITHER_IN => SIGMADELTA_DITHER1,
  audin => signed_to_unsigned(AUDIO_MIXED_SIGNED(0)),
  AUDOUT => AUDIO_0_SIGMADELTA
);

dac_2 : entity work.filtered_sigmadelta
GENERIC MAP
(
	IMPLEMENTATION => sigmadelta_implementation,
	LOWPASS => lowpass
)
port map
(
  reset_n => reset_n,
  clk => clk,
  clk2 => CLK116,
  ENABLE_179 => ENABLE_CYCLE,
  DITHER_IN => SIGMADELTA_DITHER3,
  audin => signed_to_unsigned(AUDIO_MIXED_SIGNED(2)),
  AUDOUT => AUDIO_2_SIGMADELTA
);

dac_3 : entity work.filtered_sigmadelta
GENERIC MAP
(
	IMPLEMENTATION => sigmadelta_implementation,
	LOWPASS => lowpass
)
port map
(
  reset_n => reset_n,
  clk => clk,
  clk2 => CLK106,
  ENABLE_179 => ENABLE_CYCLE,
  DITHER_IN => SIGMADELTA_DITHER4,
  audin => signed_to_unsigned(AUDIO_MIXED_SIGNED(3)),
  AUDOUT => AUDIO_3_SIGMADELTA
);

-- Digital audio output
spdif_on : if enable_spdif=1 generate 

filter_left : entity work.simple_low_pass_filter
PORT MAP 
( 
	CLK => clk,
	AUDIO_IN => signed_to_unsigned(AUDIO_MIXED_SIGNED(2)),
	SAMPLE_IN => enable_cycle,
	AUDIO_OUT => audio_2_filtered
);

filter_right : entity work.simple_low_pass_filter
PORT MAP 
( 
	CLK => clk,
	AUDIO_IN => signed_to_unsigned(AUDIO_MIXED_SIGNED(3)),
	SAMPLE_IN => enable_cycle,
	AUDIO_OUT => audio_3_filtered
);

---- todo: clock domain crossing!
spdif : entity work.spdif_transmitter
 port map(
  bit_clock => CLK6144, -- 128x Fsample (6.144MHz for 48K samplerate)
  left_in(23) => not(audio_2_filtered(15)),
  left_in(22 downto 8) => std_logic_vector(audio_2_filtered(14 downto 0)),
  left_in(7 downto 0) => (others=>'0'),
  right_in(23) => not(audio_3_filtered(15)),
  right_in(22 downto 8) => std_logic_vector(audio_3_filtered(14 downto 0)),
  right_in(7 downto 0) => (others=>'0'),
  spdif_out => spdif_out
 );

 EXT(SPDIF_BIT) <= spdif_out when CHANNEL_EN_REG(4)='1' else 'Z';
end generate spdif_on;

--1->pin37
AUDIO_INT <= AUDIO_0_SIGMADELTA when CHANNEL_EN_REG(0)='1' else '0'; --L (internal)

-- ext AUD pins:
AUDIO_LEFT <= AUDIO_2_SIGMADELTA when CHANNEL_EN_REG(2)='1' else '0'; --L
AUDIO_RIGHT <= AUDIO_3_SIGMADELTA when CHANNEL_EN_REG(3)='1' else '0'; --R

IRQ <= '0' when (IRQ_EN_REG='1' and (and_reduce(POKEY_IRQ)='0')) or (IRQ_EN_REG='0' and POKEY_IRQ(0)='0') or (SAMPLE_IRQ='1')  else 'Z';

D <= BUS_DATA when BUS_OE='1' else (others=>'Z');

--paddles TODO
--POTX : IN STD_LOGIC;
--POTY : IN STD_LOGIC;
POTX_RESET <= 'Z' when SID_POT_RESET='0' else '0';
POTY_RESET <= 'Z' when SID_POT_RESET='0' else '0';

adc_on : if enable_adc=1 generate 

 -- Sigma delta ADC for EXT_IN. The pokeymax boards with an ADC clock it at 49.152MHz. There is no
 -- such clock here, so it runs on CLK, for 57K samples a second.
	sdelta : sigma_delta_adc
	port map(
		clk=>CLK,
		rst=>not(reset_n),

		adc_lvds_pin => adc_lvds_pin,
		adc_fb_pin => adc_fb_pin,
		
    		adc_output => adc_output,
    		adc_valid => adc_valid
	);

	 process(CLK,reset_n)
	 begin
	   if (reset_n='0') then
			adc_reg <= (others=>'0');
			adc_use_reg <= (others=>'0');
		elsif (CLK'event and CLK='1') then
			adc_reg <= adc_next;
			adc_use_reg <= adc_use_next;
		end if;
	 end process;	
	 
	 lvds_tx0: lvds_tx
	 port map(
	 	tx_in(0) => adc_fb_pin,
	 	tx_out(0) => ADC_TX_P
	 );
	
	 lvds_rx0: lvds_rx
	 port map(
	 	data(0) => EXT_IN_P,
	 	clock => CLK,
	 	q(0) => adc_lvds_pin
	 );

	adc_in_signed <= adc_reg;

process(adc_reg,adc_output,adc_valid,ADC_VOLUME_REG)
	variable adc_shrunk : signed(19 downto 0);
begin
	adc_next <= adc_reg;

	if (adc_valid='1') then
		adc_shrunk := (signed(not(adc_output(19)) & adc_output(18 downto 0)));
		case ADC_VOLUME_REG is
			when "01" =>
				adc_next <= adc_shrunk(19 downto (19-16+1)); --*1
			when "10" =>
				adc_next <= adc_shrunk(18 downto (18-16+1)); --*2
			when "11" =>
				adc_next <= adc_shrunk(17 downto (17-16+1)); --*4
			when others =>
				adc_next <= (others=>'0');
		end case;
	end if;	
end process;

audio_detect_on : if adc_audio_detect=1 generate 
audio_signal_detector1 : work.audio_signal_detector
	port map(clk=>CLK,reset_n=>reset_n,audio=>adc_in_signed,sample=>adc_valid,volume=>adc_volume_reg,detect_out=>adc_enabled);
end generate audio_detect_on;

audio_detect_off : if adc_audio_detect=0 generate 
	adc_enabled <= '1';
end generate audio_detect_off;

process(adc_use_reg,adc_enabled,adc_in_signed)
begin
	adc_use_next <= adc_use_reg;	
		
	if (adc_enabled='1') then
		adc_use_next <= adc_in_signed;
	end if;		
	
end process;
	 
adcfilter : entity work.simple_low_pass_filter
PORT  MAP
( 
	CLK => CLK,
	AUDIO_IN => signed_to_unsigned(adc_use_reg),
	SAMPLE_IN => MHZ179_ENABLE,
	AUDIO_OUT => ADC_FILTERED1
);

adcfilter2 : entity work.simple_low_pass_filter
PORT  MAP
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

irq_on : if irq_bit>0 generate 
	EXT(irq_bit) <= IRQ;
end generate irq_on;

END vhdl;
