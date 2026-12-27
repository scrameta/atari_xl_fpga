---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

-- The config registers' two clients of the flash controller:
-- * at power up, read the two words of saved settings for config_regs
-- * let the CPU read and write any word, through config registers B (command) and D-F (address, data)
--
-- flash memory map
-- 32KB
-- 0x0000-0x07ff - 2k configuration (regs, psg vol curve, pokey mixing curve, sid filter piecewise linear?)
-- 	first 64 bits - config regs
-- 0x0800-0x3fff - 14k sid tables
-- 0x4000-0x7fff - 16k fixed samples?
ENTITY config_flash IS
GENERIC
(
	flash_addr_bits : integer := 16
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- CPU registers
	ADDR_DECODED : IN STD_LOGIC_VECTOR(15 downto 0);
	PAGE2 : IN STD_LOGIC;
	WRITE_ENABLE : IN STD_LOGIC;
	WRITE_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	DATA_OUT : OUT STD_LOGIC_VECTOR(7 downto 0);

	-- flash controller
	FLASH_DO : IN STD_LOGIC_VECTOR(31 downto 0);

	CPU_FLASH_REQUEST : OUT STD_LOGIC;
	CPU_FLASH_COMPLETE : IN STD_LOGIC;
	CPU_FLASH_ADDR : OUT STD_LOGIC_VECTOR(flash_addr_bits-1 downto 0);
	CPU_FLASH_CFG : OUT STD_LOGIC;
	CPU_FLASH_DATA : OUT STD_LOGIC_VECTOR(31 downto 0);
	CPU_FLASH_WRITE_N : OUT STD_LOGIC;

	CONFIG_FLASH_REQUEST : OUT STD_LOGIC;
	CONFIG_FLASH_COMPLETE : IN STD_LOGIC;
	CONFIG_FLASH_ADDR : OUT STD_LOGIC_VECTOR(0 downto 0)
);
END config_flash;

ARCHITECTURE vhdl OF config_flash IS
	signal request_reg : std_logic;
	signal request_next : std_logic;
	signal write_n_reg : std_logic;
	signal write_n_next : std_logic;
	signal cfg_reg : std_logic;
	signal cfg_next : std_logic;
	signal addr_reg : std_logic_vector(flash_addr_bits+1 downto 0);   -- in bytes
	signal addr_next : std_logic_vector(flash_addr_bits+1 downto 0);
	signal data_reg : std_logic_vector(31 downto 0);
	signal data_next : std_logic_vector(31 downto 0);

	signal state_reg : std_logic_vector(1 downto 0);
	signal state_next : std_logic_vector(1 downto 0);
	constant state_addr1 : std_logic_vector(1 downto 0) := "00";
	constant state_addr2 : std_logic_vector(1 downto 0) := "01";
	constant state_done : std_logic_vector(1 downto 0) := "10";
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			request_reg <= '0';
			write_n_reg <= '1';
			cfg_reg <= '0';
			addr_reg <= (others=>'0');
			data_reg <= (others=>'0');
			state_reg <= state_addr1;
		elsif (clk'event and clk='1') then
			request_reg <= request_next;
			write_n_reg <= write_n_next;
			cfg_reg <= cfg_next;
			addr_reg <= addr_next;
			data_reg <= data_next;
			state_reg <= state_next;
		end if;
	end process;

	-- next state: saved settings
	-- TODO:req2 initially reads some data for the config regs
	-- then the state machine fills the entirely of block ram
	-- say it takes 10 cycles for 32-bits, this will take... 0.7ms, should be ok... 44MB/s!
	process(state_reg,CONFIG_FLASH_COMPLETE)
	begin
		state_next <= state_reg;

		CONFIG_FLASH_REQUEST <= '0';
		CONFIG_FLASH_ADDR <= "0";

		case state_reg is
			when state_addr1 =>
				CONFIG_FLASH_REQUEST <= '1';
				CONFIG_FLASH_ADDR <= "0";
				if (CONFIG_FLASH_COMPLETE='1') then
					state_next <= state_addr2;
				end if;
			when state_addr2 =>
				CONFIG_FLASH_REQUEST <= '1';
				CONFIG_FLASH_ADDR <= "1";
				if (CONFIG_FLASH_COMPLETE='1') then
					state_next <= state_done;
				end if;
			when others =>
		end case;
	end process;

	-- next state: CPU access
	process(
		request_reg,write_n_reg,cfg_reg,addr_reg,data_reg,
		ADDR_DECODED,PAGE2,WRITE_ENABLE,WRITE_DATA,
		FLASH_DO,CPU_FLASH_COMPLETE,CONFIG_FLASH_COMPLETE
		)
	begin
		request_next <= request_reg;
		write_n_next <= write_n_reg;
		cfg_next <= cfg_reg;
		addr_next <= addr_reg;
		data_next <= data_reg;

		if (CPU_FLASH_COMPLETE='1') then
			data_next <= FLASH_DO;
			request_next <= '0';
		end if;

		if (WRITE_ENABLE='1' and PAGE2='0' and CONFIG_FLASH_COMPLETE='0') then
			if (ADDR_DECODED(11)='1') then
				addr_next(flash_addr_bits+1 downto 16) <= WRITE_DATA((flash_addr_bits-16)+4 downto 3);

				cfg_next <= WRITE_DATA(2);
				request_next <= WRITE_DATA(1);
				write_n_next <= WRITE_DATA(0);
			end if;

			if (ADDR_DECODED(13)='1') then
				addr_next(7 downto 0) <= WRITE_DATA;
			end if;

			if (ADDR_DECODED(14)='1') then
				addr_next(15 downto 8) <= WRITE_DATA;
			end if;

			if (ADDR_DECODED(15)='1') then
				case addr_reg(1 downto 0) is
					when "00" =>
						data_next(7 downto 0) <= WRITE_DATA;
					when "01" =>
						data_next(15 downto 8) <= WRITE_DATA;
					when "10" =>
						data_next(23 downto 16) <= WRITE_DATA;
					when others =>
						data_next(31 downto 24) <= WRITE_DATA;
				end case;
			end if;
		end if;
	end process;

	-- output
	CPU_FLASH_REQUEST <= request_reg;
	CPU_FLASH_ADDR <= addr_reg(flash_addr_bits+1 downto 2);
	CPU_FLASH_CFG <= cfg_reg;
	CPU_FLASH_DATA <= data_reg;
	CPU_FLASH_WRITE_N <= write_n_reg;

	process(ADDR_DECODED,request_reg,write_n_reg,cfg_reg,addr_reg,data_reg)
	begin
		DATA_OUT <= (others=>'1');

		if (ADDR_DECODED(11)='1') then
			DATA_OUT((flash_addr_bits-16)+4 downto 3) <= addr_reg(flash_addr_bits+1 downto 16);
			DATA_OUT(2) <= cfg_reg;
			DATA_OUT(1) <= request_reg;
			DATA_OUT(0) <= write_n_reg;
		end if;

		if (ADDR_DECODED(13)='1') then
			DATA_OUT <= addr_reg(7 downto 0);
		end if;

		if (ADDR_DECODED(14)='1') then
			DATA_OUT <= addr_reg(15 downto 8);
		end if;

		if (ADDR_DECODED(15)='1') then
			case addr_reg(1 downto 0) is
				when "00" =>
					DATA_OUT <= data_reg(7 downto 0);
				when "01" =>
					DATA_OUT <= data_reg(15 downto 8);
				when "10" =>
					DATA_OUT <= data_reg(23 downto 16);
				when others =>
					DATA_OUT <= data_reg(31 downto 24);
			end case;
		end if;
	end process;

END vhdl;
