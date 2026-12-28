---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------
-- 42K of sample RAM in 41 M9Ks, which leaves one of the 10M08's 42 for the
-- SIO FIFO. 1K pages:
--   0..31  : 32 M9Ks, plain
--   32..39 : 8 M9Ks (the group), bits 7..0
--   40     : bit 8 of the same 8 M9Ks, one bit of the byte in each
--   41     : 1 M9K, plain
--   42..63 : not there. Writes do nothing, reads give another page's data
--
-- Same timing as a plain synchronous RAM, except after a write to the group.
-- That has to keep the 9-bit word's other bits, so the word is read in the
-- cycle of the write and written back with BUSY high:
--   pages 32..39 : 1 cycle, bit 8 kept
--   page 40      : 8 cycles, one M9K per cycle, bits 7..0 kept
-- While BUSY no reads are served and writes are ignored (as m9k_grouped).
---------------------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

ENTITY sample_ram_42k IS
	PORT
	(
		clock   : IN  std_logic;
		reset_n : IN  std_logic;
		data    : IN  std_logic_vector(7 DOWNTO 0);
		address : IN  std_logic_vector(15 DOWNTO 0);
		we      : IN  std_logic;
		q       : OUT std_logic_vector(7 DOWNTO 0);
		busy    : OUT std_logic
	);
END sample_ram_42k;

ARCHITECTURE rtl OF sample_ram_42k IS
	TYPE group_t IS ARRAY(0 TO 7) OF std_logic_vector(8 DOWNTO 0);
	SIGNAL group_q       : group_t;
	SIGNAL group_word    : std_logic_vector(8 DOWNTO 0);  -- the M9K read by the shared mux
	SIGNAL group_ram     : unsigned(2 DOWNTO 0);          -- which one
	SIGNAL group_we      : std_logic_vector(7 DOWNTO 0);
	SIGNAL group_data    : std_logic_vector(8 DOWNTO 0);  -- the same for all 8

	SIGNAL plain_q       : std_logic_vector(7 DOWNTO 0);
	SIGNAL plain_we      : std_logic;
	SIGNAL last_q        : std_logic_vector(7 DOWNTO 0);
	SIGNAL last_we       : std_logic;

	TYPE state_t IS (state_idle, state_write, state_write_wide);
	SIGNAL state_next    : state_t;
	SIGNAL state_reg     : state_t;
	SIGNAL idle          : std_logic;

	-- The address of the previous cycle: what the RAM outputs belong to.
	-- Held while writing, so then it is the write address.
	SIGNAL address_next  : std_logic_vector(15 DOWNTO 0);
	SIGNAL address_reg   : std_logic_vector(15 DOWNTO 0);
	SIGNAL data_next     : std_logic_vector(7 DOWNTO 0);
	SIGNAL data_reg      : std_logic_vector(7 DOWNTO 0);

	SIGNAL bit_next      : unsigned(2 DOWNTO 0);          -- page 40 write: which M9K
	SIGNAL bit_reg       : unsigned(2 DOWNTO 0);
BEGIN
	PROCESS(clock, reset_n)
	BEGIN
		IF reset_n = '0' THEN
			state_reg   <= state_idle;
			bit_reg     <= (others => '0');
			address_reg <= (others => '0');
			data_reg    <= (others => '0');
		ELSIF rising_edge(clock) THEN
			state_reg <= state_next;
			bit_reg   <= bit_next;
			IF idle = '1' THEN
				address_reg <= address_next;
				data_reg    <= data_next;
			END IF;
		END IF;
	END PROCESS;

	address_next <= address;
	data_next    <= data;

	idle <= '1' WHEN state_reg = state_idle ELSE '0';
	busy <= not(idle);

	-- The state machine for the group, and the plain RAMs' write enables
	PROCESS(state_reg, bit_reg, we, address)
	BEGIN
		state_next <= state_reg;
		bit_next   <= (others => '0');
		plain_we   <= '0';
		last_we    <= '0';

		CASE state_reg IS
			WHEN state_idle =>
				IF address(15) = '0' THEN
					plain_we <= we;
				ELSIF address(14 DOWNTO 13) = "00" THEN
					IF we = '1' THEN
						state_next <= state_write;
					END IF;
				ELSIF address(14 DOWNTO 11) = "0100" THEN
					last_we <= we and address(10);
					IF (we and not(address(10))) = '1' THEN
						state_next <= state_write_wide;
					END IF;
				END IF;

			WHEN state_write =>
				state_next <= state_idle;

			WHEN state_write_wide =>
				bit_next <= bit_reg + 1;
				IF bit_reg = 7 THEN
					state_next <= state_idle;
				END IF;
		END CASE;
	END PROCESS;

	-- The write back. The outputs still have the word read in the cycle of the write.
	PROCESS(state_reg, bit_reg, address_reg, data_reg, group_ram, group_word)
	BEGIN
		group_ram  <= unsigned(address_reg(12 DOWNTO 10));
		group_data <= group_word(8) & data_reg;
		group_we   <= (others => '0');

		IF state_reg = state_write_wide THEN
			group_ram  <= bit_reg;
			group_data <= data_reg(to_integer(bit_reg)) & group_word(7 DOWNTO 0);
		END IF;

		IF state_reg /= state_idle THEN
			group_we(to_integer(group_ram)) <= '1';
		END IF;
	END PROCESS;

	group_word <= group_q(to_integer(group_ram));

	-- Read data
	PROCESS(address_reg, plain_q, group_word, group_q, last_q)
	BEGIN
		IF address_reg(15) = '0' THEN
			q <= plain_q;
		ELSIF address_reg(13) = '0' THEN
			q <= group_word(7 DOWNTO 0);
		ELSIF address_reg(10) = '1' THEN
			q <= last_q;
		ELSE
			FOR i IN 0 TO 7 LOOP
				q(i) <= group_q(i)(8);
			END LOOP;
		END IF;
	END PROCESS;

	plain_ram : ENTITY work.generic_ram_infer
	GENERIC MAP
	(
		ADDRESS_WIDTH => 15,
		SPACE         => 32768,
		DATA_WIDTH    => 8
	)
	PORT MAP
	(
		clock   => clock,
		reset_n => reset_n,
		data    => data,
		address => address(14 DOWNTO 0),
		we      => plain_we,
		q       => plain_q
	);

	group_loop : FOR i IN 0 TO 7 GENERATE
		group_ram_inst : ENTITY work.generic_ram_infer_1r1w
		GENERIC MAP
		(
			ADDRESS_WIDTH => 10,
			DATA_WIDTH    => 9
		)
		PORT MAP
		(
			clock         => clock,
			write_address => address_reg(9 DOWNTO 0),
			data          => group_data,
			we            => group_we(i),
			read_address  => address(9 DOWNTO 0),
			read_enable   => idle,
			q             => group_q(i)
		);
	END GENERATE group_loop;

	last_ram : ENTITY work.generic_ram_infer
	GENERIC MAP
	(
		ADDRESS_WIDTH => 10,
		SPACE         => 1024,
		DATA_WIDTH    => 8
	)
	PORT MAP
	(
		clock   => clock,
		reset_n => reset_n,
		data    => data,
		address => address(9 DOWNTO 0),
		we      => last_we,
		q       => last_q
	);
END rtl;
