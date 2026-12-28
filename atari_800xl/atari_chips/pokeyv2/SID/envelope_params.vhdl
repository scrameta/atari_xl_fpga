---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- The ADSR registers of the three voices. A write to attack, decay or release works 3 ENABLEs
-- late, and one to sustain 2. The writes are delayed, not the values: that takes fewer registers.
--
-- There is room for one write per ENABLE. The 6502 can't write more. If the copper does, the
-- writes before it are pushed on early, so none is lost.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;

ENTITY SID_envelope_params IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	WRITE_AD : IN STD_LOGIC_VECTOR(2 downto 0);        -- write attack and decay of c,b,a
	WRITE_SR : IN STD_LOGIC_VECTOR(2 downto 0);        -- write sustain and release of c,b,a
	DI : IN STD_LOGIC_VECTOR(7 downto 0);

	STEP : IN STD_LOGIC;                               -- once per ENABLE, when the envelopes have stepped

	VOICE : IN STD_LOGIC_VECTOR(1 downto 0);
	ADSR : OUT STD_LOGIC_VECTOR(15 downto 0)           -- of VOICE, a clock later
);
END SID_envelope_params;

ARCHITECTURE vhdl OF SID_envelope_params IS
	-- a write under way. sel: bits 1-0: voice+1, or 0 for no write, bit 2: sustain and release
	type write_type is record
		sel : std_logic_vector(2 downto 0);
		data : std_logic_vector(7 downto 0);
	end record;
	type write_array is array(0 to 2) of write_type;
	signal write_reg : write_array;
	signal write_next : write_array;
	signal write_new : std_logic;
	signal sel_new : std_logic_vector(2 downto 0);
	signal push : std_logic;

	type nibbles is array(0 to 2) of std_logic_vector(3 downto 0);
	signal attack_reg : nibbles;
	signal attack_next : nibbles;
	signal decay_reg : nibbles;
	signal decay_next : nibbles;
	signal sustain_reg : nibbles;
	signal sustain_next : nibbles;
	signal release_reg : nibbles;
	signal release_next : nibbles;
	signal adsr_reg : std_logic_vector(15 downto 0);
	signal adsr_next : std_logic_vector(15 downto 0);
BEGIN
	-- register
	process(CLK, RESET_N)
	begin
		if (RESET_N='0') then
			write_reg <= (others=>(sel=>(others=>'0'), data=>(others=>'0')));
			attack_reg <= (others=>(others=>'0'));
			decay_reg <= (others=>(others=>'0'));
			sustain_reg <= (others=>(others=>'0'));
			release_reg <= (others=>(others=>'0'));
			adsr_reg <= (others=>'0');
		elsif (CLK'event and CLK='1') then
			write_reg <= write_next;
			attack_reg <= attack_next;
			decay_reg <= decay_next;
			sustain_reg <= sustain_next;
			release_reg <= release_next;
			adsr_reg <= adsr_next;
		end if;
	end process;

	write_new <= WRITE_AD(0) or WRITE_AD(1) or WRITE_AD(2) or WRITE_SR(0) or WRITE_SR(1) or WRITE_SR(2);
	sel_new(0) <= WRITE_AD(0) or WRITE_SR(0) or WRITE_AD(2) or WRITE_SR(2);
	sel_new(1) <= WRITE_AD(1) or WRITE_SR(1) or WRITE_AD(2) or WRITE_SR(2);
	sel_new(2) <= WRITE_SR(0) or WRITE_SR(1) or WRITE_SR(2);

	push <= STEP or (write_new and (write_reg(0).sel(1) or write_reg(0).sel(0)));

	-- next state - writes under way
	process(write_reg, write_new, sel_new, push, DI)
	begin
		write_next <= write_reg;

		if (push='1') then
			write_next(0).sel <= "000";
			write_next(1) <= write_reg(0);
			write_next(2) <= write_reg(1);
		end if;

		if (write_new='1') then
			write_next(0).sel <= sel_new;
			write_next(0).data <= DI;
		end if;
	end process;

	-- next state - ADSR registers
	process(attack_reg, decay_reg, sustain_reg, release_reg, write_reg, push)
	begin
		attack_next <= attack_reg;
		decay_next <= decay_reg;
		sustain_next <= sustain_reg;
		release_next <= release_reg;

		if (push='1') then
			for v in 0 to 2 loop
				if (write_reg(2).sel=std_logic_vector(to_unsigned(v+1,3))) then
					attack_next(v) <= write_reg(2).data(7 downto 4);
					decay_next(v) <= write_reg(2).data(3 downto 0);
				end if;
				if (write_reg(2).sel=std_logic_vector(to_unsigned(v+5,3))) then
					release_next(v) <= write_reg(2).data(3 downto 0);
				end if;
				if (write_reg(1).sel=std_logic_vector(to_unsigned(v+5,3))) then
					sustain_next(v) <= write_reg(1).data(7 downto 4);
				end if;
			end loop;
		end if;
	end process;

	-- next state - ADSR of VOICE
	process(VOICE, attack_reg, decay_reg, sustain_reg, release_reg)
	begin
		case VOICE is
		when "00" =>
			adsr_next <= attack_reg(0) & decay_reg(0) & sustain_reg(0) & release_reg(0);
		when "01" =>
			adsr_next <= attack_reg(1) & decay_reg(1) & sustain_reg(1) & release_reg(1);
		when others =>
			adsr_next <= attack_reg(2) & decay_reg(2) & sustain_reg(2) & release_reg(2);
		end case;
	end process;

	-- output
	ADSR <= adsr_reg;

END vhdl;
