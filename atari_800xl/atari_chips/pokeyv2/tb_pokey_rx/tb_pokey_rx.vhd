-- Lockstep test of the POKEYs with nothing on their serial input (2 to 4): SIO_RECEIVE 0
-- against 1. Random writes, and every register read all the time: the reads, the channels
-- and the IRQ must be the same.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_pokey_rx is
	generic (seed : integer := 1; writes : integer := 20000);
end tb_pokey_rx;

architecture test of tb_pokey_rx is
	type vec8 is array(0 to 1) of std_logic_vector(7 downto 0);
	type vec16 is array(0 to 1) of std_logic_vector(15 downto 0);
	signal clk : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal enable : std_logic := '0';
	signal addr : std_logic_vector(3 downto 0) := x"0";
	signal di : std_logic_vector(7 downto 0) := x"00";
	signal we : std_logic := '0';
	signal do : vec8;
	signal ch : vec16;
	signal irq : std_logic_vector(0 to 1);
	signal finished : boolean := false;
begin
	clk <= not(clk) after 5 ns when not(finished) else '0';

	duts : for i in 0 to 1 generate
		dut : entity work.pokey
		generic map (CUSTOM_KEYBOARD_SCAN => 2, SIO_RECEIVE => i)
		port map (CLK=>clk, ENABLE_179=>enable, ADDR=>addr, DATA_IN=>di, WR_EN=>we, RESET_N=>reset_n,
			keyboard_response=>"00", POT_IN=>x"00", SIO_IN1=>'1', DATA_OUT=>do(i),
			CHANNEL_0_OUT=>ch(i)(3 downto 0), CHANNEL_1_OUT=>ch(i)(7 downto 4),
			CHANNEL_2_OUT=>ch(i)(11 downto 8), CHANNEL_3_OUT=>ch(i)(15 downto 12), IRQ_N_OUT=>irq(i));
	end generate;

	process
		variable s1 : positive := seed;
		variable s2 : positive := 4711;
		variable changes, irqs : integer := 0;
		variable last : std_logic_vector(15 downto 0) := x"0000";
		impure function rnd(n : integer) return integer is
			variable r : real;
		begin
			uniform(s1, s2, r);
			return integer(floor(r*real(n)));
		end function;
		procedure tick(n : integer) is  -- 4 clocks per 1.79MHz enable
		begin
			for i in 1 to n loop
				enable <= '1' when (i mod 4)=0 else '0';
				if (we='0') then
					addr <= std_logic_vector(to_unsigned((to_integer(unsigned(addr))+1) mod 16,4));
				end if;
				wait until rising_edge(clk);
				we <= '0';
				wait for 1 ns;
				assert ch(0)=ch(1) report "channels differ" severity failure;
				assert irq(0)=irq(1) report "IRQ differs" severity failure;
				assert do(0)=do(1) report "read of " & to_hstring(addr) & " differs: " & to_hstring(do(0)) & ", should be " & to_hstring(do(1)) severity failure;
				if (ch(1)/=last) then
					changes := changes+1;
				end if;
				last := ch(1);
				if (irq(1)='0') then
					irqs := irqs+1;
				end if;
			end loop;
		end procedure;
		procedure wr(a : integer; d : integer) is
		begin
			addr <= std_logic_vector(to_unsigned(a,4));
			di <= std_logic_vector(to_unsigned(d,8));
			we <= '1';
			wait for 0 ns;
			tick(4);
		end procedure;
		variable a, d : integer;
	begin
		wait until rising_edge(clk);
		wait until rising_edge(clk);
		reset_n <= '1';
		for i in 1 to 40 loop   -- the synchronisers settle
			wait until rising_edge(clk);
		end loop;
		wr(15, 0);
		wr(15, 3);
		for i in 1 to writes loop
			a := rnd(16);
			d := rnd(256);
			if (a<8 and (a mod 2)=0 and rnd(3)/=0) then
				d := rnd(12);           -- short periods
			end if;
			if (a=15 and rnd(8)/=0) then
				d := (d/4)*4 + 3;     -- mostly not in init mode
			end if;
			wr(a, d);
			tick(4*rnd(60));
		end loop;
		assert changes>writes/10 and irqs>writes/10 report "not much happened: " & integer'image(changes) & " " & integer'image(irqs) severity failure;
		report "PASSED seed " & integer'image(seed) & ": " & integer'image(changes) & " channel changes, IRQ low for " & integer'image(irqs) & " clocks";
		finished <= true;
		wait;
	end process;
end test;
