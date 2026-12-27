---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

-- One enable per rising edge of an external clock (ext_clk_enable=1: SID and PSG clocks on the paddle pins)
ENTITY ext_clock_enable IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	EXT_CLK : IN STD_LOGIC;
	ENABLE : OUT STD_LOGIC
);
END ext_clock_enable;

ARCHITECTURE vhdl OF ext_clock_enable IS
	signal ext_clk_reg : std_logic;
	signal ext_clk_next : std_logic;
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			ext_clk_reg <= '0';
		elsif (clk'event and clk='1') then
			ext_clk_reg <= ext_clk_next;
		end if;
	end process;

	-- next state
	synchronizer_ext_clk : entity work.synchronizer
		port map (clk=>clk, raw=>EXT_CLK, sync=>ext_clk_next);

	-- output
	ENABLE <= ext_clk_next and not(ext_clk_reg);

END vhdl;
