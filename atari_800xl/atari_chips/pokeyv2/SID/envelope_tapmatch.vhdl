---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- Has the rate counter of the voice at the head got to the end? A clock after its inputs.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use IEEE.STD_LOGIC_MISC.all;

ENTITY SID_envelope_tapmatch IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	DELAY_LFSR : IN STD_LOGIC_VECTOR(14 downto 0);
	TAPKEY : IN STD_LOGIC_VECTOR(3 downto 0);

	TAPMATCH : OUT STD_LOGIC
);
END SID_envelope_tapmatch;

ARCHITECTURE vhdl OF SID_envelope_tapmatch IS
	signal tapmatch_reg : std_logic;
	signal tapmatch_next : std_logic;
BEGIN
	-- register
	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			tapmatch_reg <= '0';
		elsif (CLK'event and CLK='1') then
			tapmatch_reg <= tapmatch_next;
		end if;
	end process;

	-- next state
	process(TAPKEY, DELAY_LFSR)
		variable tomatch : std_logic_Vector(14 downto 0);
	begin
		case TAPKEY is
		when "0000" =>
			tomatch := "111111100000000"; --8
		when "0001" =>
			tomatch := "000000000000110"; --31
		when "0010" =>
			tomatch := "000000000111100"; --62
		when "0011" =>
			tomatch := "000001100110000"; --94
		when "0100" =>
			tomatch := "010000011000000"; --148
		when "0101" =>
			tomatch := "110011101010101"; --219
		when "0110" =>
			tomatch := "011100000000000"; --266
		when "0111" =>
			tomatch := "101000000001110"; --312
		when "1000" =>
			tomatch := "001001000010010"; --391
		when "1001" =>
			tomatch := "000001000100010"; --976
		when "1010" =>
			tomatch := "001100001001000"; --1953
		when "1011" =>
			tomatch := "101100110111000"; --3125
		when "1100" =>
			tomatch := "011100001000000"; --3906
		when "1101" =>
			tomatch := "111011111100010"; --11719
		when "1110" =>
			tomatch := "111011000100101"; --19531
		when others =>
			tomatch := "000101010010011"; --31250
		end case;

		tapmatch_next <= '0';
		if (tomatch = DELAY_LFSR) then
			tapmatch_next <= '1';
		end if;
	end process;

	-- output
	TAPMATCH <= tapmatch_reg;

END vhdl;
