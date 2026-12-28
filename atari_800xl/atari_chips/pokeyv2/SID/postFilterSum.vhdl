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

ENTITY SID_postFilterSum IS
PORT 
( 
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;
	
	DIRECT : IN SIGNED(15 downto 0);
	FILTER_LP : IN SIGNED(17 downto 0);
	FILTER_BP : IN SIGNED(17 downto 0);
	FILTER_HP : IN SIGNED(17 downto 0);
	FILTER_SEL : IN STD_LOGIC_VECTOR(2 downto 0);

	VOLUME : IN STD_LOGIC_VECTOR(3 downto 0);

	CHANNEL_OUT : OUT SIGNED(15 downto 0)
);
END SID_postFilterSum;

ARCHITECTURE vhdl OF SID_postFilterSum IS
	signal out_reg: signed(15 downto 0);
	signal out_next: signed(15 downto 0);	

	-- One adder, used in turn: low pass, band pass, high pass and direct, then the volume.
	-- The filter moves very little in the 5 clocks that takes.
	signal acc_reg: signed(17 downto 0);
	signal acc_next: signed(17 downto 0);
	signal phase_reg: unsigned(2 downto 0);
	signal phase_next: unsigned(2 downto 0);
	
	function saturate(input : signed(17 downto 0)) return signed is
   		 variable ret : signed(15 downto 0);
	begin
		if (input(15) = input(16) and input(15) = input(17)) then
			ret := input(15 downto 0);
		else
			ret(15) := input(17);
			ret(14 downto 0) := (others=>not(input(17)));
		end if;
			
		return ret;
	end function saturate;		
BEGIN
	-- register
	process(clk, reset_n)
	begin
		if (reset_n = '0') then
			out_reg <= (others=>'0');
			acc_reg <= (others=>'0');
			phase_reg <= (others=>'0');
		elsif (clk'event and clk='1') then
			out_reg <= out_next;
			acc_reg <= acc_next;
			phase_reg <= phase_next;
		end if;
	end process;
	
	-- next state: sum
	process(direct,filter_lp,filter_bp,filter_hp,filter_sel,acc_reg,phase_reg)
		variable addend : signed(17 downto 0);
		variable use_addend : std_logic;
	begin
		acc_next <= acc_reg;
		phase_next <= phase_reg+1;

		addend := resize(direct,18);
		use_addend := '1';

		case phase_reg(1 downto 0) is
		when "00" =>
			addend := filter_lp;
			use_addend := filter_sel(0);
		when "01" =>
			addend := filter_bp;
			use_addend := filter_sel(1);
		when "10" =>
			addend := filter_hp;
			use_addend := filter_sel(2);
		when others =>
		end case;

		if (phase_reg(2)='1') then -- the sum is taken now
			phase_next <= (others=>'0');
			acc_next <= (others=>'0');
		elsif (use_addend='1') then
			acc_next <= acc_reg + addend;
		end if;
	end process;

	-- next state: volume
	process(out_reg,acc_reg,phase_reg,volume)
		variable volume_adj : signed(7 downto 0);

		variable mult_res : signed(26 downto 0);
	begin
		out_next <= out_reg;

		--sum(filter_lp+filter+bp+filter_hp) -> up to 75%
		--direct -> up to 75%
	        -- not both at once, therefore should scale by 1.333
		volume_adj:= signed("00"&volume&"00") + signed("0000"&volume);

		-- Then apply volume
		mult_res := acc_reg * resize(volume_adj,9);
		if (phase_reg(2)='1') then
			out_next <= saturate(mult_res(23 downto 6));
		end if;
	end process;	

	-- output
	channel_out <= out_reg;
		
END vhdl;
