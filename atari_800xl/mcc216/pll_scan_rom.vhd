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

-- The PLL's scan chains for PAL and NTSC: the bits of pal.mif and ntsc.mif, from address 0. In logic, as two
-- block RAMs for 288 bits are too many on the MCC. Q is there one clock after the address, as from a block RAM.
ENTITY pll_scan_rom IS
PORT
(
	CLK : IN STD_LOGIC;

	PAL : IN STD_LOGIC;
	ADDRESS : IN STD_LOGIC_VECTOR(7 downto 0);

	Q : OUT STD_LOGIC
);
END pll_scan_rom;

ARCHITECTURE vhdl OF pll_scan_rom IS
	constant pal_bits : std_logic_vector(0 to 143) :=
		"000001000100000001100000000000000000001110010101110001000010100000010100" &
		"100000000000000000100000000000000000100000000000000000100000000000000000";
	constant ntsc_bits : std_logic_vector(0 to 143) :=
		"000001000000000001100000000000000000000111111000111111000001011000001011" &
		"100000000000000000100000000000000000100000000000000000100000000000000000";

	function scan_bit(bits : std_logic_vector(0 to 143); address : std_logic_vector(7 downto 0)) return std_logic is
	begin
		if (unsigned(address)>143) then
			return '0';
		end if;
		return bits(to_integer(unsigned(address)));
	end function scan_bit;

	signal q_reg : std_logic;
	signal q_next : std_logic;

	attribute romstyle : string;
	attribute romstyle of vhdl : architecture is "logic";
BEGIN
	-- register
	process(clk)
	begin
		if (clk'event and clk='1') then
			q_reg <= q_next;
		end if;
	end process;

	-- next state
	q_next <= scan_bit(pal_bits,ADDRESS) when PAL='1' else scan_bit(ntsc_bits,ADDRESS);

	-- output
	Q <= q_reg;
END vhdl;
