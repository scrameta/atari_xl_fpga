---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use work.CommonFunctions.all;

-- PokeyMAX's memory map: which device an access is for, its strobes and its read data.
-- (sidmax_address_decode.vhdl has SIDMAX's.)
--
-- d200 - pokey0
-- d210 - pokey1
-- d220 - pokey2
-- d230 - pokey3
-- d240 - sid1
-- d260 - sid2
-- d280 - covox/sample
-- d2a0 - ym1 (mapped as 0-f, rather than convoluted 0/1)
-- d2b0 - ym2
-- d2c0 - amy
-- d2f0 - config (write 0x3f to d21c to map it in d210, for low bit devices)
ENTITY address_decode IS
GENERIC
(
	pokeys : integer := 1;
	enable_sid : integer := 0;
	enable_psg : integer := 0;
	enable_covox : integer := 0;
	enable_sample : integer := 0;
	enable_amy : integer := 0;
	enable_sio_fifo : integer := 0
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- device bus
	REQUEST : IN STD_LOGIC;
	ADDR : IN STD_LOGIC_VECTOR(7 downto 0);
	WRITE_N : IN STD_LOGIC;
	COPPER_CYCLE : IN STD_LOGIC;                          -- the copper's access, not the 6502's

	-- settings
	FANCY_ENABLE : IN STD_LOGIC;                          -- 0: just POKEY 1, everywhere (mono)
	CONFIG_ENABLE : IN STD_LOGIC;                         -- the config window is open
	RESTRICT_CAPABILITY : IN STD_LOGIC_VECTOR(5 downto 0);
	COPPER_AREA_EN : OUT STD_LOGIC_VECTOR(8 downto 0);    -- areas the copper may reach

	-- strobes
	POKEY_WRITE_ENABLE : OUT STD_LOGIC_VECTOR(3 downto 0);
	SID_WRITE_ENABLE : OUT STD_LOGIC_VECTOR(1 downto 0);
	SID_READ_ENABLE : OUT STD_LOGIC_VECTOR(1 downto 0);
	PSG_WRITE_ENABLE : OUT STD_LOGIC_VECTOR(1 downto 0);
	SAMPLE_WRITE_ENABLE : OUT STD_LOGIC;
	SAMPLE_READ_ENABLE : OUT STD_LOGIC;                   -- a 6502 read
	AMY_WRITE_ENABLE : OUT STD_LOGIC;
	CONFIG_WRITE_ENABLE : OUT STD_LOGIC;

	CONFIG_ADDR_DECODED : OUT STD_LOGIC_VECTOR(15 downto 0);
	CONFIG_PAGE2 : OUT STD_LOGIC;                         -- $D220-$D22F of the 32-byte window (CAPABILITY2, RESTRICT2)

	-- SIO FIFO
	SERIN_POP : OUT STD_LOGIC;                            -- a read of POKEY 1's SERIN is done, take the byte
	SIO_EXT_WRITE_ENABLE : OUT STD_LOGIC;
	SIO_EXT_ADDR : OUT STD_LOGIC_VECTOR(2 downto 0);

	-- read data
	POKEY_DO : IN DO_TYPE(3 downto 0);
	SID_DO : IN DO_TYPE(1 downto 0);
	SID_DRIVE_DO : IN STD_LOGIC_VECTOR(1 downto 0);
	PSG_DO : IN DO_TYPE(1 downto 0);
	SAMPLE_DO : IN STD_LOGIC_VECTOR(7 downto 0);
	AMY_DO : IN STD_LOGIC_VECTOR(7 downto 0);
	CONFIG_DO : IN STD_LOGIC_VECTOR(7 downto 0);

	DATA_OUT : OUT STD_LOGIC_VECTOR(7 downto 0);
	DRIVE_DATA_OUT : OUT STD_LOGIC
);
END address_decode;

ARCHITECTURE vhdl OF address_decode IS
	signal device : std_logic_vector(3 downto 0);
	signal device_enabled : std_logic;                    -- 0: the access falls back to POKEY 1

	signal writereq : std_logic;
	signal readreq : std_logic;
	signal device_write : std_logic;
	signal device_read : std_logic;

	signal config_addr : std_logic_vector(15 downto 0);
	signal page2 : std_logic;
	signal config_write : std_logic;
	signal ext_addr : std_logic_vector(2 downto 0);

	signal serin_pop_reg : std_logic;
	signal serin_pop_next : std_logic;
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			serin_pop_reg <= '0';
		elsif (clk'event and clk='1') then
			serin_pop_reg <= serin_pop_next;
		end if;
	end process;

	decode_addr1 : entity work.complete_address_decoder
		generic map(width=>4)
		port map (addr_in=>ADDR(3 downto 0), addr_decoded=>config_addr);

	writereq <= not(WRITE_N) and REQUEST;
	readreq <= WRITE_N and REQUEST;

	-- choose which bank
	process(CONFIG_ENABLE,ADDR,config_addr,FANCY_ENABLE,COPPER_CYCLE)
		variable addr_bits : std_logic_vector(3 downto 0);
	begin
		addr_bits := ADDR(7 downto 4);

		if (FANCY_ENABLE='0') then
			addr_bits := (others=>'0');
		end if;

		if (ADDR(7 downto 4)=x"f") then -- TODO: tweak...
			addr_bits := x"0"; --disable config access here
		end if;

		-- the configuration window is 32 bytes: $D210-$D22F
		if ((CONFIG_ENABLE='1' and (addr_bits="0001" or addr_bits="0010")) or (addr_bits(3 downto 2)="00" and config_addr(12)='1')) then
			addr_bits := x"f";
		end if;

		-- The copper always sees the full map: no mono folding, never the config
		-- (that also keeps it off CONFIG at $D22C/$D23C, which the copper itself doesn't drop)
		if (COPPER_CYCLE='1') then
			addr_bits := ADDR(7 downto 4);
		end if;

		device <= addr_bits;
	end process;

	-- which areas are visible
	process(device,RESTRICT_CAPABILITY)
	begin
		device_enabled <= '0';

		case device is
			when "0001" =>
				device_enabled <= RESTRICT_CAPABILITY(0) or RESTRICT_CAPABILITY(1);
			when "0010"|"0011" =>
				device_enabled <= RESTRICT_CAPABILITY(1);
			when "0100"|"0101"|"0110"|"0111" =>
				device_enabled <= RESTRICT_CAPABILITY(2);
			when "1000"|"1001" =>
				device_enabled <= RESTRICT_CAPABILITY(4);
			when "1010"|"1011" =>
				device_enabled <= RESTRICT_CAPABILITY(3);
			when "1100" =>
				device_enabled <= RESTRICT_CAPABILITY(5);
			when "1111" =>
				device_enabled <= '1';
			when others =>
		end case;
	end process;

	device_write <= writereq and device_enabled;
	device_read <= readreq and device_enabled;

	-- What the copper may reach: present in this build and not restricted. These must match the
	-- areas above, or a restricted area's writes would land on POKEY 1's shadow.
	COPPER_AREA_EN(0) <= to_sl(pokeys>=2) and (RESTRICT_CAPABILITY(0) or RESTRICT_CAPABILITY(1)); -- POKEY 2  $D210
	COPPER_AREA_EN(1) <= to_sl(pokeys=4) and RESTRICT_CAPABILITY(1);                          -- POKEY 3  $D220
	COPPER_AREA_EN(2) <= to_sl(pokeys=4) and RESTRICT_CAPABILITY(1);                          -- POKEY 4  $D230
	COPPER_AREA_EN(3) <= to_sl(enable_sid=1) and RESTRICT_CAPABILITY(2);                      -- SID 1    $D240
	COPPER_AREA_EN(4) <= to_sl(enable_sid=1) and RESTRICT_CAPABILITY(2);                      -- SID 2    $D260
	COPPER_AREA_EN(5) <= to_sl(enable_sample=1 or enable_covox=1) and RESTRICT_CAPABILITY(4); -- COVOX/sample $D280
	COPPER_AREA_EN(6) <= to_sl(enable_psg=1) and RESTRICT_CAPABILITY(3);                      -- PSG 1    $D2A0
	COPPER_AREA_EN(7) <= to_sl(enable_psg=1) and RESTRICT_CAPABILITY(3);                      -- PSG 2    $D2B0
	COPPER_AREA_EN(8) <= to_sl(enable_amy=1) and RESTRICT_CAPABILITY(5);                      -- AMY      $D2C0

	-- strobes and read data
	process(
		device,device_enabled,device_write,device_read,
		readreq,writereq,
		COPPER_CYCLE,ADDR,
		POKEY_DO,SID_DO,SID_DRIVE_DO,PSG_DO,SAMPLE_DO,AMY_DO,CONFIG_DO
		)
	begin
		POKEY_WRITE_ENABLE <= (others=>'0');
		SID_WRITE_ENABLE <= (others=>'0');
		SID_READ_ENABLE <= (others=>'0');
		PSG_WRITE_ENABLE <= (others=>'0');
		SAMPLE_WRITE_ENABLE <= '0';
		SAMPLE_READ_ENABLE <= '0';
		AMY_WRITE_ENABLE <= '0';
		config_write <= '0';
		serin_pop_next <= '0';

		DATA_OUT <= (others=>'0');
		DRIVE_DATA_OUT <= '1';

		case device is
			when "0001" =>
				DATA_OUT <= POKEY_DO(1);
				POKEY_WRITE_ENABLE(1) <= device_write;
			when "0010" =>
				DATA_OUT <= POKEY_DO(2);
				POKEY_WRITE_ENABLE(2) <= device_write;
			when "0011" =>
				DATA_OUT <= POKEY_DO(3);
				POKEY_WRITE_ENABLE(3) <= device_write;
			when "0100"|"0101" =>
				DATA_OUT <= SID_DO(0);
				DRIVE_DATA_OUT <= SID_DRIVE_DO(0);
				SID_WRITE_ENABLE(0) <= device_write;
				SID_READ_ENABLE(0) <= device_read;
			when "0110"|"0111" =>
				DATA_OUT <= SID_DO(1);
				DRIVE_DATA_OUT <= SID_DRIVE_DO(1);
				SID_WRITE_ENABLE(1) <= device_write;
				SID_READ_ENABLE(1) <= device_read;
			when "1000"|"1001" =>
				DATA_OUT <= SAMPLE_DO;
				SAMPLE_WRITE_ENABLE <= device_write;
				SAMPLE_READ_ENABLE <= device_read and not(COPPER_CYCLE);
			when "1010" =>
				DATA_OUT <= PSG_DO(0);
				PSG_WRITE_ENABLE(0) <= device_write;
			when "1011" =>
				DATA_OUT <= PSG_DO(1);
				PSG_WRITE_ENABLE(1) <= device_write;
			when "1100" =>
				DATA_OUT <= AMY_DO;
				AMY_WRITE_ENABLE <= device_write;
			when "1111" =>
				DATA_OUT <= CONFIG_DO;
				config_write <= device_write;
			when others =>
		end case;

		if (device_enabled='0') then
			DATA_OUT <= POKEY_DO(0);
			-- a restricted area falls back to POKEY 1 for the 6502; the copper's writes are
			-- dropped instead (COPPER_AREA_EN normally stops them before they get here)
			if (COPPER_CYCLE='0' or device="0000") then
				POKEY_WRITE_ENABLE(0) <= writereq;
				-- a read of POKEY 1's SERIN. The SIO FIFO pops a clock later: the 6502's data is
				-- taken in the cycle after the access (bus_arbiter's CPU_ACK), the copper's at its ack.
				if (readreq='1' and ADDR(3 downto 0)=x"D") then
					serin_pop_next <= '1';
				end if;
			end if;
		end if;
	end process;

	-- the config window's second half: CAPABILITY2 at $D220, RESTRICT2 at $D221 (offset C stays CONFIG, as everywhere)
	page2 <= '1' when ADDR(7 downto 4)="0010" and config_addr(12)='0' else '0';

	-- SIO FIFO registers in the config space: the $D20C command (offset C everywhere),
	-- SIOBORDER $D21A, SIOCTL/SIODIV/SIOTHR $D222-$D224
	process(config_addr,page2)
	begin
		ext_addr <= "111";
		if (config_addr(12)='1') then
			ext_addr <= "000";
		elsif (page2='0' and config_addr(10)='1') then
			ext_addr <= "001";
		elsif (page2='1' and config_addr(2)='1') then
			ext_addr <= "010";
		elsif (page2='1' and config_addr(3)='1') then
			ext_addr <= "011";
		elsif (page2='1' and config_addr(4)='1') then
			ext_addr <= "100";
		end if;
	end process;

	-- output
	CONFIG_ADDR_DECODED <= config_addr;
	CONFIG_PAGE2 <= page2;
	CONFIG_WRITE_ENABLE <= config_write;
	SIO_EXT_ADDR <= ext_addr;
	SIO_EXT_WRITE_ENABLE <= config_write when ext_addr/="111" and enable_sio_fifo=1 else '0';
	SERIN_POP <= serin_pop_reg;

END vhdl;
