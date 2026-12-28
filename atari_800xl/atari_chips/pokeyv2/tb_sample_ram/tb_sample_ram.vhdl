-- Random reads and writes of sample_ram_42k against an array, as sample_top does them:
-- an access in a cycle with BUSY high doesn't count. Ends by reading all of the 42K.
LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE ieee.math_real.ALL;

ENTITY tb_sample_ram IS
	GENERIC (SEED : positive := 1; CYCLES : natural := 1000000);
END tb_sample_ram;

ARCHITECTURE sim OF tb_sample_ram IS
	CONSTANT SIZE  : natural := 43008;
	SIGNAL clock   : std_logic := '0';
	SIGNAL reset_n : std_logic := '0';
	SIGNAL data    : std_logic_vector(7 DOWNTO 0) := (others => '0');
	SIGNAL address : std_logic_vector(15 DOWNTO 0) := (others => '0');
	SIGNAL we      : std_logic := '0';
	SIGNAL q       : std_logic_vector(7 DOWNTO 0);
	SIGNAL busy    : std_logic;
	SIGNAL done    : boolean := false;
BEGIN
	clock <= not clock AFTER 5 ns WHEN not done ELSE '0';

	dut : ENTITY work.sample_ram_42k
	PORT MAP (clock => clock, reset_n => reset_n, data => data, address => address, we => we, q => q, busy => busy);

	PROCESS
		TYPE mem_t IS ARRAY(0 TO SIZE-1) OF natural RANGE 0 TO 255;
		TYPE count_t IS ARRAY(0 TO 63) OF natural;
		VARIABLE mem    : mem_t;
		VARIABLE reads  : count_t := (others => 0);
		VARIABLE writes : count_t := (others => 0);
		VARIABLE ignored : natural := 0;
		VARIABLE s1     : positive := SEED;
		VARIABLE s2     : positive := 1234;
		VARIABLE r      : real;
		VARIABLE a, d, near : natural := 0;
		VARIABLE w      : boolean;
		VARIABLE busy_cycles : natural;

		IMPURE FUNCTION rnd(n : positive) RETURN natural IS
		BEGIN
			uniform(s1, s2, r);
			RETURN integer(floor(r * real(n)));
		END;

		-- one clock cycle: checks a read that was served, notes a write that was taken
		PROCEDURE cycle(a : natural; w : boolean; d : natural) IS
			VARIABLE taken : boolean;
		BEGIN
			address <= std_logic_vector(to_unsigned(a, 16));
			data    <= std_logic_vector(to_unsigned(d, 8));
			we      <= '1' WHEN w ELSE '0';
			WAIT UNTIL falling_edge(clock);
			taken := busy = '0';
			WAIT UNTIL rising_edge(clock);
			WAIT FOR 1 ns;
			IF not taken THEN
				ignored := ignored + 1;
			ELSIF w THEN
				writes(a / 1024) := writes(a / 1024) + 1;
				IF a < SIZE THEN
					mem(a) := d;
				END IF;
			ELSIF a < SIZE THEN
				reads(a / 1024) := reads(a / 1024) + 1;
				ASSERT to_integer(unsigned(q)) = mem(a)
					REPORT "FAILED: read " & to_hstring(q) & " at " & to_hstring(to_unsigned(a, 16)) &
						", expected " & to_hstring(to_unsigned(mem(a), 8)) SEVERITY failure;
			END IF;
		END;
	BEGIN
		WAIT FOR 21 ns;
		reset_n <= '1';
		WAIT UNTIL rising_edge(clock);
		WAIT FOR 1 ns;

		-- fill, from the end so that the ninth bits are written before the pages they share
		FOR i IN SIZE-1 DOWNTO 0 LOOP
			cycle(i, true, rnd(256));
			busy_cycles := 0;
			WHILE busy = '1' LOOP
				busy_cycles := busy_cycles + 1;
				cycle(rnd(65536), rnd(2) = 0, rnd(256));
			END LOOP;
			CASE i / 1024 IS
				WHEN 32 TO 39 => ASSERT busy_cycles = 1 REPORT "FAILED: busy, pages 32-39" SEVERITY failure;
				WHEN 40       => ASSERT busy_cycles = 8 REPORT "FAILED: busy, page 40" SEVERITY failure;
				WHEN others   => ASSERT busy_cycles = 0 REPORT "FAILED: busy" SEVERITY failure;
			END CASE;
		END LOOP;

		FOR i IN 1 TO CYCLES LOOP
			-- mostly the same few places in every page, so that they meet
			CASE rnd(4) IS
				WHEN 0      => a := rnd(65536);
				WHEN 1      => a := (32 + rnd(10)) * 1024 + rnd(1024);
				WHEN 2      => a := (32 + rnd(10)) * 1024 + near;
				WHEN others => a := rnd(64) * 1024 + near;
			END CASE;
			IF rnd(50) = 0 THEN
				near := rnd(1024);
			END IF;
			cycle(a, rnd(3) = 0, rnd(256));
		END LOOP;

		WHILE busy = '1' LOOP
			cycle(0, false, 0);
		END LOOP;
		FOR i IN 0 TO SIZE-1 LOOP
			cycle(i, false, 0);
		END LOOP;

		FOR i IN 0 TO 41 LOOP
			ASSERT reads(i) > 1024 and writes(i) > 1024 REPORT "FAILED: page not tested" SEVERITY failure;
		END LOOP;
		REPORT "PASSED seed " & integer'image(SEED) & ": page 40 had " & integer'image(writes(40)) & " writes and " &
			integer'image(reads(40)) & " reads, " & integer'image(ignored) & " accesses while busy";
		done <= true;
		WAIT;
	END PROCESS;
END sim;
