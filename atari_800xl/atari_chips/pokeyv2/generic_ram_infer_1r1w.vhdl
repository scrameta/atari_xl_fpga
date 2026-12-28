---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------
-- RAM with one read and one write port (simple dual port).
-- q holds its value while read_enable is low.
-- A read of the address being written gives the old data.
---------------------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

ENTITY generic_ram_infer_1r1w IS
	GENERIC
	(
		ADDRESS_WIDTH : natural := 10;
		DATA_WIDTH    : natural := 9
	);
	PORT
	(
		clock         : IN  std_logic;

		write_address : IN  std_logic_vector(ADDRESS_WIDTH-1 DOWNTO 0);
		data          : IN  std_logic_vector(DATA_WIDTH-1 DOWNTO 0);
		we            : IN  std_logic;

		read_address  : IN  std_logic_vector(ADDRESS_WIDTH-1 DOWNTO 0);
		read_enable   : IN  std_logic;
		q             : OUT std_logic_vector(DATA_WIDTH-1 DOWNTO 0)
	);
END generic_ram_infer_1r1w;

ARCHITECTURE rtl OF generic_ram_infer_1r1w IS
	TYPE mem IS ARRAY(0 TO 2**ADDRESS_WIDTH-1) OF std_logic_vector(DATA_WIDTH-1 DOWNTO 0);
	SIGNAL ram_block : mem;
BEGIN
	PROCESS(clock)
	BEGIN
		IF rising_edge(clock) THEN
			IF we = '1' THEN
				ram_block(to_integer(to_01(unsigned(write_address), '0'))) <= data;
			END IF;
			IF read_enable = '1' THEN
				q <= ram_block(to_integer(to_01(unsigned(read_address), '0')));
			END IF;
		END IF;
	END PROCESS;
END rtl;
