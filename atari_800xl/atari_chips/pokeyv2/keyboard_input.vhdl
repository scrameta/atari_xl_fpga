---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

-- POKEY 1's keyboard: the Atari's own, through the io expander or straight from the pins, and a PS/2 one
ENTITY keyboard_input IS
GENERIC
(
	enable_iox : integer := 1;
	enable_ps2 : integer := 0
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- POKEY
	KEYBOARD_SCAN : IN STD_LOGIC_VECTOR(5 downto 0);
	KEYBOARD_SCAN_UPDATE : IN STD_LOGIC;
	KEYBOARD_SCAN_ENABLE : OUT STD_LOGIC;
	KEYBOARD_RESPONSE : OUT STD_LOGIC_VECTOR(1 downto 0);
	POT_RESET : IN STD_LOGIC; -- v1 resets the pots through the io expander

	-- pins, enable_iox=0
	K : OUT STD_LOGIC_VECTOR((5-(5*enable_iox)) DOWNTO enable_iox);
	KR1 : IN STD_LOGIC;
	KR2 : IN STD_LOGIC;

	-- io expander, enable_iox=1
	IOX_RST : OUT STD_LOGIC;
	IOX_INT : IN STD_LOGIC;
	IOX_SDA : INOUT STD_LOGIC;
	IOX_SCL : INOUT STD_LOGIC;

	-- PS/2, enable_ps2=1
	PS2_CLK : IN STD_LOGIC;
	PS2_DAT : IN STD_LOGIC
);
END keyboard_input;

ARCHITECTURE vhdl OF keyboard_input IS
	signal iox_response : std_logic_vector(1 downto 0);
	signal ps2_response : std_logic_vector(1 downto 0);
BEGIN
	-- io extension
	-- drive to 0 for pot reset (otherwise high imp)
	-- drive keyboard lines
	iox_on : if enable_iox=1 generate
		signal i2c_ena : std_logic;
		signal i2c_addr : std_logic_vector(7 downto 1);
		signal i2c_rw : std_logic;
		signal i2c_write_data : std_logic_vector(7 downto 0);
		signal i2c_busy : std_logic;
		signal i2c_read_data : std_logic_vector(7 downto 0);
		signal i2c_error : std_logic;
	begin
		i2c_master0 : entity work.i2c_master
		GENERIC MAP
		(
			input_clk => 58_000_000,
			bus_clk => 2_800_000
		)
		PORT MAP
		(
			clk => CLK,
			reset_n => RESET_N,

			ena => i2c_ena,
			addr => i2c_addr,
			rw => i2c_rw,
			data_wr => i2c_write_data,
			busy => i2c_busy,
			data_rd => i2c_read_data,
			ack_error => i2c_error,

			sda => IOX_SDA,
			scl => IOX_SCL
		);

		iox_glue : entity work.iox_glue
		PORT MAP
		(
			clk => CLK,
			reset_n => RESET_N,

			ena => i2c_ena,
			addr => i2c_addr,
			rw => i2c_rw,
			write_data => i2c_write_data,
			busy => i2c_busy,
			read_data => i2c_read_data,
			error => i2c_error,

			int => IOX_INT,

			pot_reset => POT_RESET,

			keyboard_scan => KEYBOARD_SCAN,
			keyboard_scan_update => KEYBOARD_SCAN_UPDATE,
			keyboard_response => iox_response,
			keyboard_scan_enable => KEYBOARD_SCAN_ENABLE
		);

		IOX_RST <= 'Z'; -- TODO weak pull up in pins (see TODO file)
	end generate iox_on;

	iox_off : if enable_iox=0 generate
		iox_response <= KR2&KR1;
		K <= KEYBOARD_SCAN;
		KEYBOARD_SCAN_ENABLE <= '0'; -- not used by POKEY's own scan
	end generate iox_off;

	ps2_on : if enable_ps2=1 generate
		keyboard_map1 : entity work.ps2_to_atari800
		GENERIC MAP
		(
			ps2_enable => 1,
			direct_enable => 0
		)
		PORT MAP
		(
			CLK => CLK,
			RESET_N => RESET_N,
			PS2_CLK => PS2_CLK,
			PS2_DAT => PS2_DAT,

			INPUT => open,

			KEY_TYPE => '0', -- TODO 1 is US key_type - probably add editor to pokeycfg an put in flash?
			ATARI_KEYBOARD_OUT => open,

			KEYBOARD_SCAN => KEYBOARD_SCAN,
			KEYBOARD_RESPONSE => ps2_response,

			CONSOL_START => open,
			CONSOL_SELECT => open,
			CONSOL_OPTION => open,

			FKEYS => open,
			FREEZER_ACTIVATE => open,

			PS2_KEYS_NEXT_OUT => open,
			PS2_KEYS => open
		);
	end generate ps2_on;

	ps2_off : if enable_ps2=0 generate
		ps2_response <= "11";
	end generate ps2_off;

	-- output
	KEYBOARD_RESPONSE <= iox_response and ps2_response;

END vhdl;
