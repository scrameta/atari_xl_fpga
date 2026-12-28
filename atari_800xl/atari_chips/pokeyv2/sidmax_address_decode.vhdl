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

-- SIDMAX's memory map: which device an access is for, its strobes and its read data.
-- (address_decode.vhdl has PokeyMAX's.)
--
-- 00 - sid1
-- 20 - sid2
-- 40 - pokey0
-- 50 - pokey1
-- 60 - pokey2
-- 70 - pokey3
-- 80 - covox/sample
-- a0 - ym1 (mapped as 0-f, rather than convoluted 0/1)
-- b0 - ym2
-- c0 - amy
-- e0 - config, second page: capability2 at e0, restrict2 at e1
-- f0 - config (write 0x3f to fc to map it in f0)
ENTITY sidmax_address_decode IS
GENERIC
(
	pokeys : integer := 1;
	enable_psg : integer := 0;
	enable_covox : integer := 0;
	enable_sample : integer := 0;
	enable_amy : integer := 0
);
PORT
(
	-- device bus
	REQUEST : IN STD_LOGIC;
	ADDR : IN STD_LOGIC_VECTOR(7 downto 0);
	WRITE_N : IN STD_LOGIC;
	COPPER_CYCLE : IN STD_LOGIC;                          -- the copper's access, not the 6510's

	-- settings
	FANCY_ENABLE : IN STD_LOGIC;                          -- 0: just SID 1, everywhere (mono)
	CONFIG_ENABLE : IN STD_LOGIC;                         -- the config window is open
	RESTRICT_CAPABILITY : IN STD_LOGIC_VECTOR(5 downto 0);
	COPPER_AREA_EN : OUT STD_LOGIC_VECTOR(8 downto 0);    -- areas the copper may reach

	-- strobes
	POKEY_WRITE_ENABLE : OUT STD_LOGIC_VECTOR(3 downto 0);
	SID_WRITE_ENABLE : OUT STD_LOGIC_VECTOR(1 downto 0);
	SID_READ_ENABLE : OUT STD_LOGIC_VECTOR(1 downto 0);
	PSG_WRITE_ENABLE : OUT STD_LOGIC_VECTOR(1 downto 0);
	SAMPLE_WRITE_ENABLE : OUT STD_LOGIC;
	SAMPLE_READ_ENABLE : OUT STD_LOGIC;                   -- a 6510 read
	AMY_WRITE_ENABLE : OUT STD_LOGIC;
	CONFIG_WRITE_ENABLE : OUT STD_LOGIC;

	CONFIG_ADDR_DECODED : OUT STD_LOGIC_VECTOR(15 downto 0);
	CONFIG_PAGE2 : OUT STD_LOGIC;                         -- $E0-$EF, just before the config at $F0 (CAPABILITY2, RESTRICT2)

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
END sidmax_address_decode;

ARCHITECTURE vhdl OF sidmax_address_decode IS
	signal device : std_logic_vector(3 downto 0);
	signal device_enabled : std_logic;                    -- 0: the access falls back to SID 1

	signal writereq : std_logic;
	signal readreq : std_logic;
	signal device_write : std_logic;
	signal device_read : std_logic;

	signal config_addr : std_logic_vector(15 downto 0);
BEGIN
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

		if (addr_bits=x"f" and CONFIG_ENABLE='0' and config_addr(12)='0') then -- TODO: tweak...
			addr_bits := x"0"; --disable config access here
		end if;

		if (addr_bits=x"e" and CONFIG_ENABLE='1') then
			addr_bits := x"f"; -- second page
		end if;

		-- The copper always sees the full map: no mono folding, never the config. It uses the
		-- PokeyMAX addresses, where POKEY and SID are the other way round.
		if (COPPER_CYCLE='1') then
			addr_bits := ADDR(7 downto 4);
			addr_bits(2) := ADDR(6) xor not(ADDR(7));
		end if;

		device <= addr_bits;
	end process;

	-- which areas are visible
	process(device,RESTRICT_CAPABILITY)
	begin
		device_enabled <= '0';

		case device is
			when "0010"|"0011" =>
				device_enabled <= RESTRICT_CAPABILITY(2);
			when "0100" =>
				device_enabled <= '1';
			when "0101" =>
				device_enabled <= RESTRICT_CAPABILITY(0) or RESTRICT_CAPABILITY(1);
			when "0110"|"0111" =>
				device_enabled <= RESTRICT_CAPABILITY(1);
			when "1000"|"1001" =>
				device_enabled <= RESTRICT_CAPABILITY(4);
			when "1010"|"1011" =>
				device_enabled <= RESTRICT_CAPABILITY(3);
			when "1100" =>
				device_enabled <= RESTRICT_CAPABILITY(5) and to_sl(enable_amy=1); -- without amy: a mirror of SID 1
			when "1111" =>
				device_enabled <= '1';
			when others =>
		end case;
	end process;

	device_write <= writereq and device_enabled;
	device_read <= readreq and device_enabled;

	-- What the copper may reach: present in this build and not restricted. These must match the
	-- areas above. The copper keeps the PokeyMAX addresses, so the same copper programs run on
	-- both: POKEY at $00-$3F and SID at $40-$7F, which the 6510 sees the other way round.
	COPPER_AREA_EN(0) <= to_sl(pokeys>=2) and (RESTRICT_CAPABILITY(0) or RESTRICT_CAPABILITY(1)); -- POKEY 2  copper $10, 6510 $50
	COPPER_AREA_EN(1) <= to_sl(pokeys=4) and RESTRICT_CAPABILITY(1);                          -- POKEY 3  copper $20, 6510 $60
	COPPER_AREA_EN(2) <= to_sl(pokeys=4) and RESTRICT_CAPABILITY(1);                          -- POKEY 4  copper $30, 6510 $70
	COPPER_AREA_EN(3) <= '1';                                                                 -- SID 1    copper $40, 6510 $00
	COPPER_AREA_EN(4) <= RESTRICT_CAPABILITY(2);                                              -- SID 2    copper $60, 6510 $20
	COPPER_AREA_EN(5) <= to_sl(enable_sample=1 or enable_covox=1) and RESTRICT_CAPABILITY(4); -- COVOX/sample $80
	COPPER_AREA_EN(6) <= to_sl(enable_psg=1) and RESTRICT_CAPABILITY(3);                      -- PSG 1    $A0
	COPPER_AREA_EN(7) <= to_sl(enable_psg=1) and RESTRICT_CAPABILITY(3);                      -- PSG 2    $B0
	COPPER_AREA_EN(8) <= to_sl(enable_amy=1) and RESTRICT_CAPABILITY(5);                      -- AMY      $C0

	-- strobes and read data
	process(
		device,device_enabled,device_write,device_read,
		readreq,writereq,
		COPPER_CYCLE,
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
		CONFIG_WRITE_ENABLE <= '0';

		DATA_OUT <= (others=>'0');
		DRIVE_DATA_OUT <= '1';

		case device is
			when "0010"|"0011" =>
				DATA_OUT <= SID_DO(1);
				DRIVE_DATA_OUT <= SID_DRIVE_DO(1);
				SID_WRITE_ENABLE(1) <= device_write;
				SID_READ_ENABLE(1) <= device_read;
			when "0100" =>
				DATA_OUT <= POKEY_DO(0);
				POKEY_WRITE_ENABLE(0) <= device_write;
			when "0101" =>
				DATA_OUT <= POKEY_DO(1);
				POKEY_WRITE_ENABLE(1) <= device_write;
			when "0110" =>
				DATA_OUT <= POKEY_DO(2);
				POKEY_WRITE_ENABLE(2) <= device_write;
			when "0111" =>
				DATA_OUT <= POKEY_DO(3);
				POKEY_WRITE_ENABLE(3) <= device_write;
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
				CONFIG_WRITE_ENABLE <= device_write;
			when others =>
		end case;

		if (device_enabled='0') then
			DATA_OUT <= SID_DO(0);
			DRIVE_DATA_OUT <= SID_DRIVE_DO(0);
			-- a restricted area falls back to SID 1 for the 6510; the copper's accesses are
			-- dropped instead (COPPER_AREA_EN normally stops them before they get here)
			if (COPPER_CYCLE='0' or device(3 downto 1)="000") then
				SID_WRITE_ENABLE(0) <= writereq;
				SID_READ_ENABLE(0) <= readreq;
			end if;
		end if;
	end process;

	-- output
	CONFIG_ADDR_DECODED <= config_addr;
	CONFIG_PAGE2 <= '1' when ADDR(7 downto 4)=x"e" else '0';

END vhdl;
