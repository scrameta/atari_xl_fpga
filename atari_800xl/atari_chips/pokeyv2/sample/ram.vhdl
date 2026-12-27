---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

-- The sample RAM in as few M9Ks as its size allows
ENTITY sample_ram IS
GENERIC
(
	SPACE : integer := 43008
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	ADDRESS : IN STD_LOGIC_VECTOR(15 downto 0);
	WRITE_ENABLE : IN STD_LOGIC;
	WRITE_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	READ_DATA : OUT STD_LOGIC_VECTOR(7 downto 0);
	BUSY : OUT STD_LOGIC -- finishing a write, takes no access
);
END sample_ram;

ARCHITECTURE vhdl OF sample_ram IS
BEGIN
	-- 42K in 41 M9Ks
	packed_ram42 : if SPACE=43008 generate
		sample_ram_inst : entity work.sample_ram_42k
		PORT MAP
		(
			clock => CLK,
			reset_n => RESET_N,
			data => WRITE_DATA,
			address => ADDRESS,
			we => WRITE_ENABLE,
			q => READ_DATA,
			busy => BUSY
		);
	end generate packed_ram42;

	packed_ram64 : if SPACE=65536 generate
		sample_ram_inst : entity work.m9k_grouped
		PORT MAP
		(
			clock => CLK,
			reset_n => RESET_N,
			data => WRITE_DATA,
			address => ADDRESS,
			we => WRITE_ENABLE,
			q => READ_DATA,
			busy => BUSY
		);
	end generate packed_ram64;

	normal_ram : if not(SPACE=65536 or SPACE=43008) generate
		sample_ram_inst : entity work.generic_ram_infer
		GENERIC MAP
		(
			ADDRESS_WIDTH => 16,
			SPACE => SPACE,
			DATA_WIDTH => 8
		)
		PORT MAP
		(
			clock => CLK,
			reset_n => RESET_N,
			data => WRITE_DATA,
			address => ADDRESS,
			we => WRITE_ENABLE,
			q => READ_DATA
		);
		BUSY <= '0';
	end generate normal_ram;

END vhdl;
