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

-- Changes the frequency of a Cyclone V fractional PLL. A small stand-in for altera_pll_reconfig, about a tenth of its size.
-- It has the same registers, but just the ones that pll.c of the firmware uses:
-- 2:start 4:M 5:C(0 to 3) 7:fraction(K) 8:bandwidth 9:charge pump
-- Differences:
-- * A start writes all of them to the PLL, so set them all before the first start
-- * No wait request, no reads and no phase shift. A start takes 2us: do not write any registers in that time
-- * It does not look if the PLL is locked
-- tb_pll_reconfig compares it with altera_pll_reconfig
ENTITY pll_reconfig_small IS
PORT
(
	CLK : IN STD_LOGIC;

	WRITE_ENABLE : IN STD_LOGIC;
	ADDR : IN STD_LOGIC_VECTOR(3 downto 0);
	DATA : IN STD_LOGIC_VECTOR(31 downto 0);

	RECONFIG_TO_PLL : OUT STD_LOGIC_VECTOR(63 downto 0);
	RECONFIG_FROM_PLL : IN STD_LOGIC_VECTOR(63 downto 0)
);
END pll_reconfig_small;

ARCHITECTURE vhdl OF pll_reconfig_small IS
	component pll_reconfig_luts
	port
	(
		cnt_logical : in std_logic_vector(4 downto 0);
		cnt_physical : out std_logic_vector(4 downto 0);
		fpll_1 : out std_logic;
		read_in : in std_logic;
		read_out : out std_logic
	);
	end component;

	constant ADDR_START : std_logic_vector(3 downto 0) := "0010";
	constant ADDR_C : std_logic_vector(3 downto 0) := "0101";

	-- Items: the address of the register, or 0 to 3 for the C counters
	constant ITEM_C0 : std_logic_vector(3 downto 0) := "0000";
	constant ITEM_C3 : std_logic_vector(3 downto 0) := "0011";
	constant ITEM_M : std_logic_vector(3 downto 0) := "0100";
	constant ITEM_K : std_logic_vector(3 downto 0) := "0111";
	constant ITEM_BANDWIDTH : std_logic_vector(3 downto 0) := "1000";
	constant ITEM_CHARGE_PUMP : std_logic_vector(3 downto 0) := "1001";

	-- Steps. The bandwidth and the charge pump have just the first
	constant STEP_FIRST : std_logic_vector(1 downto 0) := "00";

	-- of M and C
	constant STEP_DIVIDE : std_logic_vector(1 downto 0) := "00";
	constant STEP_BYPASS : std_logic_vector(1 downto 0) := "01";
	constant STEP_ODD : std_logic_vector(1 downto 0) := "10";

	-- of K
	constant STEP_NOT_READY : std_logic_vector(1 downto 0) := "00";
	constant STEP_LOW : std_logic_vector(1 downto 0) := "01";
	constant STEP_HIGH : std_logic_vector(1 downto 0) := "10";
	constant STEP_READY : std_logic_vector(1 downto 0) := "11";

	-- Each step changes some bits of one 16-bit word of the PLL
	constant STATE_IDLE : std_logic_vector(2 downto 0) := "000";
	constant STATE_READ : std_logic_vector(2 downto 0) := "001";
	constant STATE_WAIT : std_logic_vector(2 downto 0) := "010";
	constant STATE_CAPTURE : std_logic_vector(2 downto 0) := "011";
	constant STATE_WRITE : std_logic_vector(2 downto 0) := "100";

	-- power up
	constant INIT_FIRST : std_logic_vector(9 downto 0) := std_logic_vector(to_unsigned(169,10));
	constant INIT_RELEASE : std_logic_vector(9 downto 0) := std_logic_vector(to_unsigned(509,10)); -- reset over, 341 clocks after power up
	constant INIT_LAST : std_logic_vector(9 downto 0) := std_logic_vector(to_unsigned(512+68,10));

	signal init_count_reg : std_logic_vector(9 downto 0) := INIT_FIRST;
	signal init_count_next : std_logic_vector(9 downto 0);
	signal pll_reset_n_reg : std_logic := '0';
	signal pll_reset_n_next : std_logic;
	signal mdio_dis_reg : std_logic := '1';
	signal mdio_dis_next : std_logic;
	signal ser_shift_load_reg : std_logic := '1';
	signal ser_shift_load_next : std_logic;
	signal init_done_reg : std_logic := '0';
	signal init_done_next : std_logic;
	signal init_addr : std_logic_vector(5 downto 0);
	signal init_write : std_logic;

	-- settings
	type settings_type is array(0 to 15) of std_logic_vector(31 downto 0);
	signal settings : settings_type;
	attribute ramstyle : string;
	attribute ramstyle of settings : signal is "MLAB, no_rw_check";
	signal settings_write : std_logic;
	signal settings_write_item : std_logic_vector(3 downto 0);
	signal setting : std_logic_vector(31 downto 0);

	-- sequence
	signal state_reg : std_logic_vector(2 downto 0) := STATE_IDLE;
	signal state_next : std_logic_vector(2 downto 0);
	signal item_reg : std_logic_vector(3 downto 0) := ITEM_M;
	signal item_next : std_logic_vector(3 downto 0);
	signal step_reg : std_logic_vector(1 downto 0) := STEP_FIRST;
	signal step_next : std_logic_vector(1 downto 0);
	signal start : std_logic;
	signal step_done : std_logic;
	signal item_done : std_logic;
	signal item_after : std_logic_vector(3 downto 0);

	-- output counter
	signal cnt_physical : std_logic_vector(4 downto 0);
	signal cnt_mirror : std_logic_vector(4 downto 0);
	signal fpll_1 : std_logic;
	signal cnt_addr : std_logic_vector(4 downto 0);
	signal cnt_addr_mirror : std_logic_vector(4 downto 0);
	signal cnt_first : std_logic;
	signal cnt_bit : std_logic_vector(3 downto 0);

	-- what the step changes
	signal word_addr : std_logic_vector(5 downto 0);
	signal word_mask : std_logic_vector(15 downto 0);
	signal word_new : std_logic_vector(15 downto 0);
	signal word_whole : std_logic;
	signal flag_addr : std_logic_vector(5 downto 0);
	signal flag_bit : std_logic_vector(3 downto 0);
	signal flag_mask : std_logic_vector(15 downto 0);

	-- to the PLL
	signal read_data_reg : std_logic_vector(15 downto 0) := (others=>'0');
	signal read_data_next : std_logic_vector(15 downto 0);
	signal step_read : std_logic;
	signal step_write : std_logic;
	signal step_data : std_logic_vector(15 downto 0);
	signal pll_read : std_logic;
	signal pll_write : std_logic;
	signal pll_addr : std_logic_vector(5 downto 0);
	signal pll_data : std_logic_vector(15 downto 0);
BEGIN
	-- register
	-- There is no reset, since this has to work before any PLL does. All start from their value at power up
	process(CLK)
	begin
		if (CLK'event and CLK='1') then
			init_count_reg <= init_count_next;
			pll_reset_n_reg <= pll_reset_n_next;
			mdio_dis_reg <= mdio_dis_next;
			ser_shift_load_reg <= ser_shift_load_next;
			init_done_reg <= init_done_next;
			state_reg <= state_next;
			item_reg <= item_next;
			step_reg <= step_next;
			read_data_reg <= read_data_next;
		end if;
	end process;

	-- Power up: hold the PLL's reconfiguration port in reset, write 0 to each address, then have it load the settings of
	-- the bitstream (ser_shift_load) and hand it over to us (mdio_dis). Clock for clock the same as fpll_dprio_init.
	-- From 512 the count is the address, then from 576 the last few steps
	init_done_next <= '1' when init_count_reg=INIT_LAST else '0';
	init_count_next <= init_count_reg when init_count_reg=INIT_LAST else std_logic_vector(unsigned(init_count_reg)+1);
	pll_reset_n_next <= '1' when init_count_reg=INIT_RELEASE else pll_reset_n_reg;
	ser_shift_load_next <= not(init_count_reg(9) and init_count_reg(6)) or init_count_reg(2) or init_count_reg(1);
	mdio_dis_next <= not(init_count_reg(9) and init_count_reg(6) and init_count_reg(2));

	init_addr <= init_count_reg(5 downto 0) when (init_count_reg(9) and not(init_count_reg(6)))='1' else (others=>'0');
	init_write <= pll_reset_n_reg and not(init_count_reg(9) and init_count_reg(6));

	-- Settings from the firmware
	start <= '1' when (WRITE_ENABLE='1' and ADDR=ADDR_START) else '0';
	settings_write <= WRITE_ENABLE and (ADDR(3) or ADDR(2));
	settings_write_item <= "00"&DATA(19 downto 18) when ADDR=ADDR_C else ADDR;

	process(CLK)
	begin
		if (CLK'event and CLK='1') then
			if (settings_write='1') then
				settings(to_integer(unsigned(settings_write_item))) <= DATA;
			end if;
		end if;
	end process;
	setting <= settings(to_integer(to_01(unsigned(item_reg))));

	-- Sequence: M, C0 to C3, K, bandwidth, charge pump
	process(state_reg, start, init_done_reg, word_whole, item_done, item_reg)
	begin
		state_next <= state_reg;
		step_read <= '0';
		step_write <= '0';
		step_done <= '0';

		case state_reg is
			when STATE_IDLE =>
				if ((start and init_done_reg)='1') then
					state_next <= STATE_READ;
				end if;
			when STATE_READ =>
				if (word_whole='1') then
					state_next <= STATE_WRITE;
				else
					step_read <= '1';
					state_next <= STATE_WAIT;
				end if;
			when STATE_WAIT =>
				state_next <= STATE_CAPTURE;
			when STATE_CAPTURE =>
				state_next <= STATE_WRITE;
			when STATE_WRITE =>
				step_write <= '1';
				step_done <= '1';
				if (item_done='1' and item_reg=ITEM_CHARGE_PUMP) then
					state_next <= STATE_IDLE;
				else
					state_next <= STATE_READ;
				end if;
			when others =>
				state_next <= STATE_IDLE;
		end case;
	end process;

	process(item_reg, step_reg)
	begin
		item_done <= '1';
		item_after <= std_logic_vector(unsigned(item_reg)+1); -- C0 to C2, K, bandwidth

		case item_reg is
			when ITEM_M =>
				item_after <= ITEM_C0;
			when ITEM_C3 =>
				item_after <= ITEM_K;
			when ITEM_CHARGE_PUMP =>
				item_after <= ITEM_M;
			when others =>
				null;
		end case;

		if (item_reg=ITEM_K and step_reg/=STEP_READY) then
			item_done <= '0';
		end if;
		if ((item_reg(3 downto 2)="00" or item_reg=ITEM_M) and step_reg/=STEP_ODD) then
			item_done <= '0';
		end if;
	end process;

	item_next <= item_after when (step_done and item_done)='1' else item_reg;
	step_next <=
		STEP_FIRST when (step_done and item_done)='1' else
		std_logic_vector(unsigned(step_reg)+1) when step_done='1' else
		step_reg;

	-- Output counter: which one is behind C0 to C3, then where its settings are
	luts : pll_reconfig_luts
	port map
	(
		cnt_logical => setting(22 downto 18), -- as written by the firmware. For the other items it does nothing
		cnt_physical => cnt_physical,
		fpll_1 => fpll_1,
		read_in => pll_read,
		read_out => RECONFIG_TO_PLL(3)
	);

	cnt_mirror <= std_logic_vector(to_unsigned(17,5)-unsigned(cnt_physical));
	cnt_addr <= cnt_mirror when fpll_1='1' else cnt_physical;
	cnt_addr_mirror <= cnt_physical when fpll_1='1' else cnt_mirror;

	-- Flags of the counters: 0 to 3 are bits 3 to 0 of one word, 4 to 17 are bits 13 to 0 of the other
	cnt_first <= '1' when cnt_addr(4 downto 2)="000" else '0';
	cnt_bit <= "00"&not(cnt_addr(1 downto 0)) when cnt_first='1' else cnt_addr_mirror(3 downto 0);

	-- What this step changes
	flag_bit <=
		x"b" when item_reg=ITEM_K else
		x"4" when item_reg=ITEM_M else
		cnt_bit;
	flag_mask <= std_logic_vector(shift_left(to_unsigned(1,16),to_integer(to_01(unsigned(flag_bit)))));
	flag_addr <= "0101"&(step_reg(1) or not(step_reg(0)))&(item_reg(2) or cnt_first); -- 0x14 to 0x17. K uses 0x17

	process(item_reg, step_reg, setting, cnt_addr, flag_addr, flag_mask)
	begin
		word_addr <= flag_addr;
		word_mask <= flag_mask;
		word_new <= setting(15 downto 0);
		word_whole <= '0';

		case item_reg is
			when ITEM_BANDWIDTH =>
				word_addr <= "11"&x"0";
				word_mask <= x"000f";
			when ITEM_CHARGE_PUMP =>
				word_addr <= "11"&x"1";
				word_mask <= x"0007";
			when ITEM_K =>
				case step_reg is
					when STEP_NOT_READY =>
						word_new <= (others=>'0');
					when STEP_LOW =>
						word_addr <= "01"&x"8";
						word_whole <= '1';
					when STEP_HIGH =>
						word_addr <= "01"&x"9";
						word_new <= setting(31 downto 16);
						word_whole <= '1';
					when others =>
						word_new <= (others=>'1');
				end case;
			when others => -- M and C
				case step_reg is
					when STEP_BYPASS =>
						word_new <= (others=>setting(16));
					when STEP_ODD =>
						word_new <= (others=>setting(17));
					when others =>
						word_addr <= '0'&cnt_addr;
						if (item_reg=ITEM_M) then
							word_addr <= "01"&x"2";
						end if;
						word_whole <= '1';
				end case;
		end case;
	end process;

	read_data_next <= RECONFIG_FROM_PLL(15 downto 0) when state_reg=STATE_CAPTURE else read_data_reg;

	step_data <=
		word_new when word_whole='1' else
		(word_new and word_mask) or (read_data_reg and not(word_mask));

	-- To the PLL
	pll_read <= step_read;
	pll_write <= step_write when init_done_reg='1' else init_write;
	pll_addr <= word_addr when init_done_reg='1' else init_addr;
	pll_data <= step_data when init_done_reg='1' else (others=>'0');

	-- bit 3, read, comes from pll_reconfig_luts
	RECONFIG_TO_PLL(0) <= CLK;
	RECONFIG_TO_PLL(1) <= pll_reset_n_reg;
	RECONFIG_TO_PLL(2) <= pll_write;
	RECONFIG_TO_PLL(9 downto 4) <= pll_addr;
	RECONFIG_TO_PLL(25 downto 10) <= pll_data;
	RECONFIG_TO_PLL(27 downto 26) <= "11"; -- byte enables
	RECONFIG_TO_PLL(28) <= ser_shift_load_reg;
	RECONFIG_TO_PLL(29) <= mdio_dis_reg;
	RECONFIG_TO_PLL(31 downto 30) <= "00"; -- phase shift: none
	RECONFIG_TO_PLL(36 downto 32) <= cnt_physical; -- counter to phase shift. Here so that the Fitter finds the LUTs
	RECONFIG_TO_PLL(63 downto 37) <= (others=>'0');
END vhdl;
