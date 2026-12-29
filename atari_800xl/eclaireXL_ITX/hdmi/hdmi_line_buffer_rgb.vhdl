---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- 4 lines of 1024 pixels, 7 bits for each colour. Written on one clock and read on another. 11 M10K.
ENTITY hdmi_line_buffer_rgb IS
PORT
(
	write_clk : IN STD_LOGIC;
	write_enable : IN STD_LOGIC;
	write_address : IN STD_LOGIC_VECTOR(11 downto 0);
	write_data : IN STD_LOGIC_VECTOR(20 downto 0);

	read_clk : IN STD_LOGIC;
	read_address : IN STD_LOGIC_VECTOR(11 downto 0);
	read_data : OUT STD_LOGIC_VECTOR(20 downto 0)
);
END hdmi_line_buffer_rgb;

ARCHITECTURE vhdl OF hdmi_line_buffer_rgb IS
	type mem_t is array(0 to 4095) of std_logic_vector(20 downto 0);
	signal mem : mem_t := (others=>(others=>'0')); -- black
BEGIN
	process(write_clk)
	begin
		if (write_clk'event and write_clk='1') then
			if (write_enable='1') then
				mem(to_integer(unsigned(write_address))) <= write_data;
			end if;
		end if;
	end process;

	process(read_clk)
	begin
		if (read_clk'event and read_clk='1') then
			read_data <= mem(to_integer(unsigned(read_address)));
		end if;
	end process;
END vhdl;
