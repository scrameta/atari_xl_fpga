-- GHDL testbench for recording into sample RAM (SAMREC) while the bus is busy: the other accesses
-- to the chips must not write to sample RAM, the 6502's own reads and writes of sample RAM must
-- still work, and the recording must be complete.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sample_record is
end entity;

architecture sim of tb_sample_record is
	constant GAP : natural := 16;           -- clocks from one bus access to the next
	constant GUARD : natural := 16#8000#;   -- where the 6502's sample RAM address points
	constant LEN : natural := 256;          -- bytes in the recording
	type ram_type is array(0 to 65535) of std_logic_vector(7 downto 0);
	signal ram : ram_type := (others => x"11");

	signal clk : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal enable : std_logic := '0';
	signal request, write_enable, read_enable : std_logic := '0';
	signal addr : std_logic_vector(4 downto 0) := (others => '0');
	signal di, do : std_logic_vector(7 downto 0) := (others => '0');
	signal ram_addr : std_logic_vector(15 downto 0);
	signal ram_we : std_logic;
	signal ram_data, ram_wdata : std_logic_vector(7 downto 0) := (others => '0');
	-- the input: 1 to 100, one step every 200 clocks
	signal level : unsigned(7 downto 0) := x"01";
	signal audio : signed(15 downto 0);
	signal guard_writes : natural := 0;
	signal finished : boolean := false;
begin
	clk <= not clk after 5 ns when not finished else '0';
	audio <= signed(std_logic_vector(level & to_unsigned(0, 8)));

	dut : entity work.sample_top
	generic map (enable_record => 1, enable_copper => 0)
	port map (CLK => clk, RESET_N => reset_n, ENABLE => enable, REQUEST => request, WRITE_ENABLE => write_enable,
		READ_ENABLE => read_enable, ADDR => addr, DI => di, DO => do, AUDIO0 => open, AUDIO1 => open, IRQ => open,
		AUDIO_IN0 => audio, AUDIO_IN1 => audio, AUDIO_IN2 => audio, AUDIO_IN3 => audio,
		RAM_ADDR => ram_addr, RAM_WRITE_ENABLE => ram_we, RAM_DATA => ram_data, RAM_WRITE_DATA => ram_wdata,
		RAM_READ_STEPPED => open, INTBUS_REQUEST => open, INTBUS_ACK => '0', INTBUS_ADDR => open,
		INTBUS_WRITE_ENABLE => open, INTBUS_DI => x"00", INTBUS_WRITE_DATA => open,
		ADPCM_STEP_ADDR => open, ADPCM_STEP_REQUEST => open, ADPCM_STEP_READY => '1', ADPCM_STEP_VALUE => (others => '0'));

	process(clk)
		variable count : natural := 0;
	begin
		if rising_edge(clk) then
			ram_data <= ram(to_integer(unsigned(ram_addr)));
			if ram_we = '1' then
				ram(to_integer(unsigned(ram_addr))) <= ram_wdata;
				if to_integer(unsigned(ram_addr)) = GUARD then guard_writes <= guard_writes + 1; end if;
			end if;
			count := count + 1;
			enable <= '1' when count mod 16 = 0 else '0';
			if count mod 200 = 0 then
				level <= level + 1 when level < 100 else x"01";
			end if;
		end if;
	end process;

	process
		variable v : std_logic_vector(7 downto 0);
		variable n : natural;
		variable jumps : natural := 0;

		-- one access: 6502 writes and reads as pokeymax.vhd passes them on. sel: to the sample engine
		procedure bus_access(sel : boolean; a : natural; write : boolean; d : std_logic_vector(7 downto 0)) is
		begin
			for i in 1 to GAP - 2 loop wait until rising_edge(clk); end loop;
			addr <= std_logic_vector(to_unsigned(a, 5));
			if write then di <= d; end if;
			request <= '1';
			write_enable <= '1' when sel and write else '0';
			read_enable <= '1' when sel and not write else '0';
			wait until rising_edge(clk);
			request <= '0'; write_enable <= '0'; read_enable <= '0';
			wait for 1 ns; v := do;
			wait until rising_edge(clk);
		end procedure;
		procedure sta(a : natural; d : natural) is
		begin
			bus_access(true, a, true, std_logic_vector(to_unsigned(d, 8)));
		end procedure;
	begin
		wait for 100 ns;
		reset_n <= '1';
		-- channel 1: LEN bytes to $1000, one every 40 enables, 8 bits
		sta(8, 1); sta(9, 0); sta(10, 16#10#); sta(11, 0); sta(12, LEN/256); sta(13, 40); sta(14, 0);
		sta(4, GUARD mod 256); sta(5, GUARD / 256); sta(6, 16#55#);
		sta(16#13#, 16#F0#);
		sta(16#14#, 1); sta(16#10#, 1);                 -- record, DMA on
		n := guard_writes;
		for i in 1 to 2 * LEN * 40 * 16 / GAP / 3 loop  -- twice through, with a busy bus
			bus_access(false, i mod 32, true, x"AA");     -- a write to another chip
			bus_access(false, i mod 32, false, x"00");    -- a read of another chip
			bus_access(true, 6, false, x"00");            -- a read of RAMDATA
			assert v = x"55" report "RAMDATA reads " & to_hstring(v) & ", not 55" severity failure;
		end loop;
		assert guard_writes = n report integer'image(guard_writes - n) & " stray writes to the 6502's sample RAM address" severity failure;
		sta(6, 16#66#); bus_access(true, 6, false, x"00");
		assert v = x"66" and guard_writes = n + 1 report "a 6502 write while recording" severity failure;
		sta(16#14#, 0); sta(16#10#, 0);
		for i in 16#1000# to 16#1000# + LEN - 1 loop
			-- neighbours were recorded 640 clocks apart: the level is 3 or 4 on,
			-- except once, where the last pass stopped
			assert unsigned(ram(i)) >= 1 and unsigned(ram(i)) <= 100 report "recorded byte " & integer'image(i) & " is " & to_hstring(ram(i)) severity failure;
			if i > 16#1000# then
				n := (to_integer(unsigned(ram(i))) + 100 - to_integer(unsigned(ram(i-1)))) mod 100;
				if n < 3 or n > 4 then jumps := jumps + 1; end if;
			end if;
		end loop;
		assert jumps <= 1 report "the recording has " & integer'image(jumps) & " jumps" severity failure;
		report "PASSED";
		finished <= true;
		wait;
	end process;
end architecture;
