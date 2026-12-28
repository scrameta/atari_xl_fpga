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

-- The configuration registers: loaded from flash at power up, then read and written by the CPU
-- through the config window. ADDR_DECODED has one bit per register offset.
-- PAGE2 selects the second 16 bytes (CAPABILITY2, RESTRICT2).
--
-- sidmax=1 has the same settings, but another layout for the SIDs':
--                 pokeymax                        sidmax
-- offset 6        type and ext, both SIDs         types
-- offset 8        audio routing (MIX_SEL)         exts and auto
-- flash word 1    likewise                        likewise
-- version         8 characters                    8 characters, then the board
ENTITY config_regs IS
GENERIC
(
	sidmax : integer := 0;
	version : string := "DEVELOPR";                       -- 8 char string atascii
	board : integer := 0;                                 -- sidmax only: $MAJOR$MINOR

	page2_wired : integer := 1;                           -- 1: the board has the address lines for PAGE2

	pokeys : integer := 1;
	enable_sid : integer := 0;
	enable_psg : integer := 0;
	enable_covox : integer := 0;
	enable_sample : integer := 0;
	enable_flash : integer := 0;
	enable_adc : integer := 0;
	enable_routing : integer := 0;
	enable_amy : integer := 0;
	enable_copper : integer := 0;
	enable_sio_fifo : integer := 0;
	sample_ram_size : integer := 43008;

	detect_right_on_by_default : integer := 1;
	saturate_on_by_default : integer := 1
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- CPU
	ADDR_DECODED : IN STD_LOGIC_VECTOR(15 downto 0);
	PAGE2 : IN STD_LOGIC;
	WRITE_ENABLE : IN STD_LOGIC;
	WRITE_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	DATA_OUT : OUT STD_LOGIC_VECTOR(7 downto 0);

	-- registers kept elsewhere
	FLASH_REGS_DO : IN STD_LOGIC_VECTOR(7 downto 0);      -- B, D-F: config_flash
	SIO_EXT_DO : IN STD_LOGIC_VECTOR(7 downto 0);         -- SIOBORDER, SIOCTL, SIODIV, SIOTHR: POKEY 1

	-- saved settings from flash, two words
	LOAD_ENABLE : IN STD_LOGIC;
	LOAD_ADDR : IN STD_LOGIC_VECTOR(0 downto 0);
	LOAD_DATA : IN STD_LOGIC_VECTOR(31 downto 0);

	-- settings
	CONFIG_ENABLE : OUT STD_LOGIC;                        -- the config window is open
	SATURATE : OUT STD_LOGIC;
	CHANNEL_MODE : OUT STD_LOGIC;
	IRQ_EN : OUT STD_LOGIC;
	DETECT_RIGHT : OUT STD_LOGIC;
	PAL : OUT STD_LOGIC;
	PAL_STABLE : OUT STD_LOGIC;                           -- 0: PAL is about to change
	SIO_FIFO_OFF : OUT STD_LOGIC;                         -- 0 = the FIFO's border starts at $10, 1 = at 0 (never in use)
	POST_DIVIDE : OUT STD_LOGIC_VECTOR(7 downto 0);
	GTIA_ENABLE : OUT STD_LOGIC_VECTOR(3 downto 0);
	ADC_VOLUME : OUT STD_LOGIC_VECTOR(1 downto 0);
	SIO_DATA_VOLUME : OUT STD_LOGIC_VECTOR(1 downto 0);
	PSG_FREQ : OUT STD_LOGIC_VECTOR(1 downto 0);
	PSG_STEREOMODE : OUT STD_LOGIC_VECTOR(1 downto 0);
	PSG_PROFILESEL : OUT STD_LOGIC_VECTOR(1 downto 0);
	PSG_ENVELOPE16 : OUT STD_LOGIC;
	SID_TYPE : OUT STD_LOGIC_VECTOR(1 downto 0);          -- per SID: 0=8580,1=6581
	SID_AUTO : OUT STD_LOGIC;                             -- sidmax only: 0=explicit,1=auto detect voltage
	SID_EXT1 : OUT STD_LOGIC_VECTOR(1 downto 0);          -- 00=GND,01=digifix,10=ADC
	SID_EXT2 : OUT STD_LOGIC_VECTOR(1 downto 0);
	MIX_SEL1 : OUT STD_LOGIC_VECTOR(2 downto 0);
	MIX_SEL2 : OUT STD_LOGIC_VECTOR(2 downto 0);
	RESTRICT_CAPABILITY : OUT STD_LOGIC_VECTOR(5 downto 0);
	-- 0=stereo off
	-- 1=quad off
	-- 2=sid off
	-- 3=psg off
	-- 4=sample off
	-- 5=amy off
	RESTRICT2 : OUT STD_LOGIC;                            -- the copper's registers visible
	CHANNEL_EN : OUT STD_LOGIC_VECTOR(4 downto 0)         -- output channel on/off
	-- 0=0 (37)
	-- 1=1
	-- 2=2 L ext
	-- 3=3 R ext
	-- 4=spdif
);
END config_regs;

ARCHITECTURE vhdl OF config_regs IS
	signal config_enable_reg : std_logic;
	signal config_enable_next : std_logic;
	signal saturate_reg : std_logic;
	signal saturate_next : std_logic;
	signal channel_mode_reg : std_logic;
	signal channel_mode_next : std_logic;
	signal irq_en_reg : std_logic;
	signal irq_en_next : std_logic;
	signal detect_right_reg : std_logic;
	signal detect_right_next : std_logic;
	signal pal_reg : std_logic;
	signal pal_next : std_logic;
	signal sio_fifo_off_reg : std_logic;
	signal sio_fifo_off_next : std_logic;
	signal post_divide_reg : std_logic_vector(7 downto 0);
	signal post_divide_next : std_logic_vector(7 downto 0);
	signal gtia_enable_reg : std_logic_vector(3 downto 0);
	signal gtia_enable_next : std_logic_vector(3 downto 0);
	signal adc_volume_reg : std_logic_vector(1 downto 0);
	signal adc_volume_next : std_logic_vector(1 downto 0);
	signal sio_data_volume_reg : std_logic_vector(1 downto 0);
	signal sio_data_volume_next : std_logic_vector(1 downto 0);
	signal version_loc_reg : std_logic_vector(3 downto 0);
	signal version_loc_next : std_logic_vector(3 downto 0);
	signal psg_freq_reg : std_logic_vector(1 downto 0);
	signal psg_freq_next : std_logic_vector(1 downto 0);
	signal psg_stereomode_reg : std_logic_vector(1 downto 0);
	signal psg_stereomode_next : std_logic_vector(1 downto 0);
	signal psg_profilesel_reg : std_logic_vector(1 downto 0);
	signal psg_profilesel_next : std_logic_vector(1 downto 0);
	signal psg_envelope16_reg : std_logic;
	signal psg_envelope16_next : std_logic;
	signal sid_type_reg : std_logic_vector(1 downto 0);
	signal sid_type_next : std_logic_vector(1 downto 0);
	signal sid_auto_reg : std_logic;
	signal sid_auto_next : std_logic;
	signal sid_ext1_reg : std_logic_vector(1 downto 0);
	signal sid_ext1_next : std_logic_vector(1 downto 0);
	signal sid_ext2_reg : std_logic_vector(1 downto 0);
	signal sid_ext2_next : std_logic_vector(1 downto 0);
	signal mix_sel1_reg : std_logic_vector(2 downto 0);
	signal mix_sel1_next : std_logic_vector(2 downto 0);
	signal mix_sel2_reg : std_logic_vector(2 downto 0);
	signal mix_sel2_next : std_logic_vector(2 downto 0);
	signal restrict_capability_reg : std_logic_vector(5 downto 0);
	signal restrict_capability_next : std_logic_vector(5 downto 0);
	signal restrict2_reg : std_logic;
	signal restrict2_next : std_logic;
	signal channel_en_reg : std_logic_vector(4 downto 0);
	signal channel_en_next : std_logic_vector(4 downto 0);

	signal capability : std_logic_vector(7 downto 0);
	signal capability_visible : std_logic_vector(7 downto 0);
	signal capability2 : std_logic_vector(7 downto 0);
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			config_enable_reg <= '0';
			saturate_reg <= to_sl(saturate_on_by_default=1);
			channel_mode_reg <= '0';
			irq_en_reg <= '0';
			detect_right_reg <= to_sl(detect_right_on_by_default=1);
			pal_reg <= '1';
			sio_fifo_off_reg <= '0';
			post_divide_reg <= "10100000"; -- 1/2 5v, 3/4 1v
			gtia_enable_reg <= "1100"; -- external only
			adc_volume_reg <= "11"; -- 0=silent,1=1x,2=2x,3=4x
			sio_data_volume_reg <= "10"; -- 0=silent,1=quieter,2=normal,3=louder
			version_loc_reg <= (others=>'0');
			psg_freq_reg <= "00"; --2MHz
			psg_stereomode_reg <= "01"; --Polish
			psg_profilesel_reg <= "00"; --Simple log
			psg_envelope16_reg <= '0'; --32 step
			if (sidmax=1) then
				sid_type_reg <= "11"; --6581
				sid_ext1_reg <= "10"; --ADC
				sid_ext2_reg <= "10";
			else
				sid_type_reg <= "00"; --8580
				sid_ext1_reg <= "01"; --digifix
				sid_ext2_reg <= "01";
			end if;
			sid_auto_reg <= '1';
			mix_sel1_reg <= (others=>'0');
			mix_sel2_reg <= (others=>'0');
			restrict_capability_reg <= (others=>'1');
			restrict2_reg <= '1';
			channel_en_reg <= (others=>'1');
		elsif (clk'event and clk='1') then
			config_enable_reg <= config_enable_next;
			saturate_reg <= saturate_next;
			channel_mode_reg <= channel_mode_next;
			irq_en_reg <= irq_en_next;
			detect_right_reg <= detect_right_next;
			pal_reg <= pal_next;
			sio_fifo_off_reg <= sio_fifo_off_next;
			post_divide_reg <= post_divide_next;
			gtia_enable_reg <= gtia_enable_next;
			adc_volume_reg <= adc_volume_next;
			sio_data_volume_reg <= sio_data_volume_next;
			version_loc_reg <= version_loc_next;
			psg_freq_reg <= psg_freq_next;
			psg_stereomode_reg <= psg_stereomode_next;
			psg_profilesel_reg <= psg_profilesel_next;
			psg_envelope16_reg <= psg_envelope16_next;
			sid_type_reg <= sid_type_next;
			sid_auto_reg <= sid_auto_next;
			sid_ext1_reg <= sid_ext1_next;
			sid_ext2_reg <= sid_ext2_next;
			mix_sel1_reg <= mix_sel1_next;
			mix_sel2_reg <= mix_sel2_next;
			restrict_capability_reg <= restrict_capability_next;
			restrict2_reg <= restrict2_next;
			channel_en_reg <= channel_en_next;
		end if;
	end process;

	-- next state
	process(
		config_enable_reg,saturate_reg,channel_mode_reg,irq_en_reg,detect_right_reg,pal_reg,sio_fifo_off_reg,
		post_divide_reg,gtia_enable_reg,adc_volume_reg,sio_data_volume_reg,version_loc_reg,
		psg_freq_reg,psg_stereomode_reg,psg_profilesel_reg,psg_envelope16_reg,
		sid_type_reg,sid_auto_reg,sid_ext1_reg,sid_ext2_reg,mix_sel1_reg,mix_sel2_reg,
		restrict_capability_reg,restrict2_reg,channel_en_reg,
		LOAD_ENABLE,LOAD_ADDR,LOAD_DATA,
		WRITE_ENABLE,WRITE_DATA,ADDR_DECODED,PAGE2
		)
	begin
		config_enable_next <= config_enable_reg;
		saturate_next <= saturate_reg;
		channel_mode_next <= channel_mode_reg;
		irq_en_next <= irq_en_reg;
		detect_right_next <= detect_right_reg;
		pal_next <= pal_reg;
		sio_fifo_off_next <= sio_fifo_off_reg;
		post_divide_next <= post_divide_reg;
		gtia_enable_next <= gtia_enable_reg;
		adc_volume_next <= adc_volume_reg;
		sio_data_volume_next <= sio_data_volume_reg;
		version_loc_next <= version_loc_reg;
		psg_freq_next <= psg_freq_reg;
		psg_stereomode_next <= psg_stereomode_reg;
		psg_profilesel_next <= psg_profilesel_reg;
		psg_envelope16_next <= psg_envelope16_reg;
		sid_type_next <= sid_type_reg;
		sid_auto_next <= sid_auto_reg;
		sid_ext1_next <= sid_ext1_reg;
		sid_ext2_next <= sid_ext2_reg;
		mix_sel1_next <= mix_sel1_reg;
		mix_sel2_next <= mix_sel2_reg;
		restrict_capability_next <= restrict_capability_reg;
		restrict2_next <= restrict2_reg;
		channel_en_next <= channel_en_reg;

		if (enable_flash=1 and LOAD_ENABLE='1') then
			case LOAD_ADDR is
				when "0" =>
					saturate_next <= LOAD_DATA(0);
					-- 1 reserved...
					channel_mode_next <= LOAD_DATA(2);
					irq_en_next <= LOAD_DATA(3);
					detect_right_next <= LOAD_DATA(4);
					pal_next <= LOAD_DATA(5);
					if (enable_sio_fifo=1) then
						sio_fifo_off_next <= LOAD_DATA(6);
					end if;
					-- 7 reserved
					post_divide_next <= LOAD_DATA(15 downto 8);
					gtia_enable_next <= LOAD_DATA(19 downto 16);
					adc_volume_next <= LOAD_DATA(21 downto 20);
					sio_data_volume_next <= LOAD_DATA(23 downto 22);
					psg_freq_next <= LOAD_DATA(25 downto 24);
					psg_stereomode_next <= LOAD_DATA(27 downto 26);
					psg_envelope16_next <= LOAD_DATA(28);
					psg_profilesel_next <= LOAD_DATA(30 downto 29);
					-- 31 reserved
				when "1" =>
					sid_type_next(0) <= LOAD_DATA(0);
					-- 3 reserved
					sid_type_next(1) <= LOAD_DATA(4);
					-- 7 reserved
					restrict_capability_next <= LOAD_DATA(13 downto 8);
					-- 14-15 reserved
					if (sidmax=1) then
						sid_ext1_next <= LOAD_DATA(17 downto 16);
						sid_ext2_next <= LOAD_DATA(19 downto 18);
						sid_auto_next <= LOAD_DATA(20);
					else
						sid_ext1_next <= LOAD_DATA(2 downto 1);
						sid_ext2_next <= LOAD_DATA(6 downto 5);
						mix_sel1_next <= LOAD_DATA(18 downto 16);
						mix_sel2_next <= LOAD_DATA(22 downto 20);
					end if;
					channel_en_next <= LOAD_DATA(28 downto 24);
					-- 29-31 reserved
				when others =>
			end case;
		elsif (WRITE_ENABLE='1' and PAGE2='1') then
			if (ADDR_DECODED(1)='1') then
				restrict2_next <= WRITE_DATA(0);
			end if;
		elsif (WRITE_ENABLE='1') then
			if (ADDR_DECODED(0)='1') then
				saturate_next <= WRITE_DATA(0);
				channel_mode_next <= WRITE_DATA(2);
				irq_en_next <= WRITE_DATA(3);
				detect_right_next <= WRITE_DATA(4);
				pal_next <= WRITE_DATA(5);
				if (enable_sio_fifo=1) then
					sio_fifo_off_next <= WRITE_DATA(6);
				end if;
			end if;

			if (ADDR_DECODED(2)='1') then
				post_divide_next <= WRITE_DATA;
			end if;

			if (ADDR_DECODED(3)='1') then
				gtia_enable_next <= WRITE_DATA(3 downto 0);
				adc_volume_next <= WRITE_DATA(5 downto 4);
				sio_data_volume_next <= WRITE_DATA(7 downto 6);
			end if;

			if (ADDR_DECODED(4)='1') then
				version_loc_next(2 downto 0) <= WRITE_DATA(2 downto 0);
				if (sidmax=1) then
					version_loc_next(3) <= WRITE_DATA(3);
				end if;
			end if;

			if (ADDR_DECODED(5)='1') then
				psg_freq_next <= WRITE_DATA(1 downto 0);
				psg_stereomode_next <= WRITE_DATA(3 downto 2);
				psg_envelope16_next <= WRITE_DATA(4);
				psg_profilesel_next <= WRITE_DATA(6 downto 5);
			end if;

			if (ADDR_DECODED(6)='1') then
				sid_type_next(0) <= WRITE_DATA(0);
				sid_type_next(1) <= WRITE_DATA(4);
				if (sidmax=0) then
					sid_ext1_next <= WRITE_DATA(2 downto 1);
					sid_ext2_next <= WRITE_DATA(6 downto 5);
				end if;
			end if;

			if (ADDR_DECODED(7)='1') then
				restrict_capability_next <= WRITE_DATA(5 downto 0);
			end if;

			if (ADDR_DECODED(8)='1') then
				if (sidmax=1) then
					sid_ext1_next <= WRITE_DATA(1 downto 0);
					sid_ext2_next <= WRITE_DATA(3 downto 2);
					sid_auto_next <= WRITE_DATA(4);
				elsif (enable_routing=1) then
					mix_sel1_next <= WRITE_DATA(2 downto 0);
					mix_sel2_next <= WRITE_DATA(6 downto 4);
				end if;
			end if;

			if (ADDR_DECODED(9)='1') then
				channel_en_next <= WRITE_DATA(4 downto 0);
			end if;

			if (ADDR_DECODED(12)='1') then
				config_enable_next <= to_sl(WRITE_DATA=x"3F");
			end if;
		end if;
	end process;

	-- what this build has
	capability(0) <= to_sl(pokeys=2 or pokeys=4); --stereo
	capability(1) <= to_sl(pokeys=4); --quad
	capability(2) <= to_sl(enable_sid=1);
	capability(3) <= to_sl(enable_psg=1);
	capability(4) <= to_sl(enable_covox=1);
	capability(5) <= to_sl(enable_sample=1);
	capability(6) <= to_sl(enable_flash=1);
	capability(7) <= to_sl(enable_sample=1 and sample_ram_size=65536) when sidmax=1 else to_sl(enable_routing=1);

	capability_visible <= capability and "11"&restrict_capability_reg(4)&restrict_capability_reg(4 downto 0);

	capability2(0) <= to_sl(enable_amy=1) and restrict_capability_reg(5);
	capability2(1) <= to_sl(enable_copper=1 and enable_sample=1) and restrict_capability_reg(4) and restrict2_reg;
	capability2(2) <= to_sl(enable_sample=1 and sample_ram_size=65536); -- 64 KiB sample RAM
	capability2(3) <= to_sl(enable_sio_fifo=1); -- SIO receive FIFO (not gated by RESTRICT)
	capability2(7 downto 4) <= (others=>'0');

	-- read data
	process(
		ADDR_DECODED,PAGE2,
		saturate_reg,channel_mode_reg,irq_en_reg,detect_right_reg,pal_reg,sio_fifo_off_reg,
		post_divide_reg,gtia_enable_reg,adc_volume_reg,sio_data_volume_reg,version_loc_reg,
		psg_freq_reg,psg_stereomode_reg,psg_profilesel_reg,psg_envelope16_reg,
		sid_type_reg,sid_auto_reg,sid_ext1_reg,sid_ext2_reg,mix_sel1_reg,mix_sel2_reg,
		restrict_capability_reg,restrict2_reg,channel_en_reg,
		capability_visible,capability2,
		FLASH_REGS_DO,SIO_EXT_DO
		)
	begin
		DATA_OUT <= (others=>'1');

		if (ADDR_DECODED(0)='1') then
			DATA_OUT <= (others=>'0');
			DATA_OUT(0) <= saturate_reg;
			DATA_OUT(2) <= channel_mode_reg;
			DATA_OUT(3) <= irq_en_reg;
			DATA_OUT(4) <= detect_right_reg;
			DATA_OUT(5) <= pal_reg;
			DATA_OUT(6) <= sio_fifo_off_reg;
		end if;

		if (ADDR_DECODED(1)='1') then
			DATA_OUT <= capability_visible;
		end if;

		if (ADDR_DECODED(2)='1') then
			DATA_OUT <= post_divide_reg;
		end if;

		if (ADDR_DECODED(3)='1') then
			DATA_OUT(3 downto 0) <= gtia_enable_reg;
			if (enable_adc=1) then -- Should allow optimiser to remove since nothing else reads it
				DATA_OUT(5 downto 4) <= adc_volume_reg;
			else
				DATA_OUT(5 downto 4) <= "00";
			end if;
			DATA_OUT(7 downto 6) <= sio_data_volume_reg;
		end if;

		if (ADDR_DECODED(4)='1') then
			if (version_loc_reg(3)='0') then
				case version_loc_reg(2 downto 0) is
					when "000" =>
						DATA_OUT <= getByte(version,1);
					when "001" =>
						DATA_OUT <= getByte(version,2);
					when "010" =>
						DATA_OUT <= getByte(version,3);
					when "011" =>
						DATA_OUT <= getByte(version,4);
					when "100" =>
						DATA_OUT <= getByte(version,5);
					when "101" =>
						DATA_OUT <= getByte(version,6);
					when "110" =>
						DATA_OUT <= getByte(version,7);
					when others =>
						DATA_OUT <= getByte(version,8);
				end case;
			elsif (version_loc_reg(2 downto 0)="000") then
				DATA_OUT <= std_logic_vector(to_unsigned(board/10,4))&std_logic_vector(to_unsigned(board mod 10,4));
			end if;
		end if;

		if (enable_psg=1 and ADDR_DECODED(5)='1') then
			DATA_OUT <= (others=>'0');
			DATA_OUT(1 downto 0) <= psg_freq_reg;
			DATA_OUT(3 downto 2) <= psg_stereomode_reg;
			DATA_OUT(4) <= psg_envelope16_reg;
			DATA_OUT(6 downto 5) <= psg_profilesel_reg;
		end if;

		if (enable_sid=1 and ADDR_DECODED(6)='1') then
			DATA_OUT <= (others=>'0');
			DATA_OUT(0) <= sid_type_reg(0);
			DATA_OUT(4) <= sid_type_reg(1);
			-- 3 and 7 reserved in case we want more filter options (on sidmax also 1-2 and 5-6)
			if (sidmax=0) then
				DATA_OUT(2 downto 1) <= sid_ext1_reg;
				DATA_OUT(6 downto 5) <= sid_ext2_reg;
			end if;
		end if;

		if (ADDR_DECODED(7)='1') then
			DATA_OUT(5 downto 0) <= restrict_capability_reg;
			DATA_OUT(7) <= to_sl(page2_wired=0); -- 0: CAPABILITY2 is there, on page 2 (1: older cores, and boards without the address lines)
		end if;

		if (ADDR_DECODED(8)='1') then
			if (sidmax=1) then
				DATA_OUT(1 downto 0) <= sid_ext1_reg;
				DATA_OUT(3 downto 2) <= sid_ext2_reg;
				DATA_OUT(4) <= sid_auto_reg;
			elsif (enable_routing=1) then
				DATA_OUT(2 downto 0) <= mix_sel1_reg;
				DATA_OUT(6 downto 4) <= mix_sel2_reg;
			end if;
		end if;

		if (ADDR_DECODED(9)='1') then
			DATA_OUT(4 downto 0) <= channel_en_reg;
		end if;

		if (enable_sio_fifo=1 and ADDR_DECODED(10)='1') then
			DATA_OUT <= SIO_EXT_DO; -- SIOBORDER
		end if;

		if (ADDR_DECODED(12)='1') then
			DATA_OUT <= x"01";
		end if;

		if (ADDR_DECODED(11)='1' or ADDR_DECODED(13)='1' or ADDR_DECODED(14)='1' or ADDR_DECODED(15)='1') then
			DATA_OUT <= FLASH_REGS_DO;
		end if;

		if (PAGE2='1') then
			DATA_OUT <= (others=>'1');
			if (ADDR_DECODED(0)='1') then
				DATA_OUT <= capability2;
			end if;
			if (ADDR_DECODED(1)='1') then
				DATA_OUT <= "0000000" & restrict2_reg;
			end if;
			if (enable_sio_fifo=1 and (ADDR_DECODED(2)='1' or ADDR_DECODED(3)='1' or ADDR_DECODED(4)='1')) then
				DATA_OUT <= SIO_EXT_DO; -- SIOCTL, SIODIV, SIOTHR
			end if;
		end if;
	end process;

	-- output
	CONFIG_ENABLE <= config_enable_reg;
	SATURATE <= saturate_reg;
	CHANNEL_MODE <= channel_mode_reg;
	IRQ_EN <= irq_en_reg;
	DETECT_RIGHT <= detect_right_reg;
	PAL <= pal_reg;
	PAL_STABLE <= pal_reg xnor pal_next;
	SIO_FIFO_OFF <= sio_fifo_off_reg;
	POST_DIVIDE <= post_divide_reg;
	GTIA_ENABLE <= gtia_enable_reg;
	ADC_VOLUME <= adc_volume_reg;
	SIO_DATA_VOLUME <= sio_data_volume_reg;
	PSG_FREQ <= psg_freq_reg;
	PSG_STEREOMODE <= psg_stereomode_reg;
	PSG_PROFILESEL <= psg_profilesel_reg;
	PSG_ENVELOPE16 <= psg_envelope16_reg;
	SID_TYPE <= sid_type_reg;
	SID_AUTO <= sid_auto_reg;
	SID_EXT1 <= sid_ext1_reg;
	SID_EXT2 <= sid_ext2_reg;
	MIX_SEL1 <= mix_sel1_reg;
	MIX_SEL2 <= mix_sel2_reg;
	RESTRICT_CAPABILITY <= restrict_capability_reg;
	RESTRICT2 <= restrict2_reg;
	CHANNEL_EN <= channel_en_reg;

END vhdl;
