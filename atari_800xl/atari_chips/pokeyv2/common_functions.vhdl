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

-- Types and functions shared by the top levels (pokeymax, sidmax) and the entities they are made of
package CommonFunctions is

type DO_TYPE is array (NATURAL range <>) of std_logic_vector(7 downto 0);

function to_sl(b : boolean) return std_logic;
function to_int(b : boolean) return integer;

-- character x of a string
function getByte(a : string; x : integer) return std_logic_vector;

-- audio between offset binary (2**15 = zero) and two's complement
function unsigned_to_signed(audio_in : unsigned(15 downto 0)) return signed;
function signed_to_unsigned(audio_in : signed(15 downto 0)) return unsigned;

end package CommonFunctions;

package body CommonFunctions is

function to_sl(b : boolean) return std_logic is
begin
	if b then
		return '1';
	else
		return '0';
	end if;
end function to_sl;

function to_int(b : boolean) return integer is
begin
	if b then
		return 1;
	else
		return 0;
	end if;
end function to_int;

function getByte(a : string; x : integer) return std_logic_vector is
begin
	return std_logic_vector(to_unsigned(character'pos(a(x)), 8));
end function getByte;

function unsigned_to_signed(audio_in : unsigned(15 downto 0)) return signed is
begin
	return signed(std_logic_vector(not(audio_in(15)) & audio_in(14 downto 0)));
end function unsigned_to_signed;

function signed_to_unsigned(audio_in : signed(15 downto 0)) return unsigned is
begin
	return unsigned(std_logic_vector(not(audio_in(15)) & audio_in(14 downto 0)));
end function signed_to_unsigned;

end package body CommonFunctions;
