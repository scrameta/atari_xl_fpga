---------------------------------------------------------------------------
-- (c) 2026 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
--
-- Lockstep test of SID_top: library work against library sidref, which has the SID from before
-- the voices shared their logic (tb_sid/ref). Same random register writes to both, and
-- the waves and envelopes must be the same just before each ENABLE.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
library sidref;

entity tb_sid is
	generic
	(
		seed : integer := 1;
		ticks : integer := 100000;
		-- slow flash: combined waves come in at any time, also after the next ENABLE. Those aren't compared.
		slow_flash : integer := 0
	);
end tb_sid;

architecture test of tb_sid is
	constant period : integer := 57; -- clocks per ENABLE
	type addr_array is array(0 to 1) of std_logic_vector(16 downto 0);
	type data_array is array(0 to 1) of std_logic_vector(31 downto 0);
	type wave_array is array(0 to 2) of std_logic_vector(11 downto 0);
	type env_array is array(0 to 2) of std_logic_vector(7 downto 0);

	signal clk : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal enable : std_logic := '0';
	signal addr : std_logic_vector(4 downto 0) := (others=>'0');
	signal di : std_logic_vector(7 downto 0) := (others=>'0');
	signal we : std_logic := '0';
	signal sidtype : std_logic := '0';
	signal rom_addr : addr_array;
	signal rom_data : data_array := (others=>(others=>'0'));
	signal rom_request : std_logic_vector(0 to 1);
	signal rom_ready : std_logic_vector(0 to 1) := "00";
	signal am_ref, am_new : signed(15 downto 0);
	type int_array is array(0 to 1) of integer;
	signal reads : int_array := (0,0);
	signal finished : boolean := false;
begin
	clk <= not(clk) after 5 ns when not(finished) else '0';

	ref : entity sidref.SID_top
	generic map(wave_base=>"01000000000000000")
	port map(CLK=>clk, RESET_N=>reset_n, ENABLE=>enable, ADDR=>addr, READ_ENABLE=>'0', WRITE_ENABLE=>we,
		POT_X=>'0', POT_Y=>'0', DI=>di, SIDTYPE=>sidtype, EXT=>"00", EXT_ADC=>x"0000", DEBUG_AM1=>am_ref,
		ROM_ADDR=>rom_addr(0), ROM_DATA=>rom_data(0), ROM_REQUEST=>rom_request(0), ROM_READY=>rom_ready(0),
		FILTER_F_BP=>(others=>'0'), FILTER_F_HP=>(others=>'0'));

	new_sid : entity work.SID_top
	generic map(wave_base=>"01000000000000000")
	port map(CLK=>clk, RESET_N=>reset_n, ENABLE=>enable, ADDR=>addr, READ_ENABLE=>'0', WRITE_ENABLE=>we,
		POT_X=>'0', POT_Y=>'0', DI=>di, SIDTYPE=>sidtype, EXT=>"00", EXT_ADC=>x"0000", DEBUG_AM1=>am_new,
		ROM_ADDR=>rom_addr(1), ROM_DATA=>rom_data(1), ROM_REQUEST=>rom_request(1), ROM_READY=>rom_ready(1),
		FILTER_F_BP=>(others=>'0'), FILTER_F_HP=>(others=>'0'));

	-- flash: some function of the address
	flash : for s in 0 to 1 generate
		process
			variable s1 : positive := seed + 7;
			variable s2 : positive := 11;
			variable r : real;
			variable latency : integer;
			variable a : std_logic_vector(16 downto 0);
			variable h : unsigned(33 downto 0);
		begin
			wait until rising_edge(clk) and rom_request(s)='1' and rom_ready(s)='0';
			a := rom_addr(s);
			uniform(s1, s2, r);
			latency := 1 + integer(floor(r*4.0));
			if (slow_flash=1) then
				latency := 1 + integer(floor(r*60.0));
			end if;
			for i in 1 to latency loop
				wait until rising_edge(clk);
			end loop;
			assert rom_request(s)='1' report "request dropped" severity failure;
			assert s=0 or rom_addr(s)=a report "address changed during a request" severity failure;
			h := unsigned(a)*to_unsigned(40503,17);
			rom_data(s) <= std_logic_vector(h(31 downto 0) xor ("0" & h(31 downto 1)));
			rom_ready(s) <= '1';
			if (a(16)='0' and a(15)='1') then
				reads(s) <= reads(s)+1;
			end if;
			wait until rising_edge(clk);
			rom_ready(s) <= '0';
		end process;
	end generate;

	process
		alias wave_a_ref is << signal .tb_sid.ref.wave_a_reg : std_logic_vector(11 downto 0) >>;
		alias wave_b_ref is << signal .tb_sid.ref.wave_b_reg : std_logic_vector(11 downto 0) >>;
		alias wave_c_ref is << signal .tb_sid.ref.wave_c_reg : std_logic_vector(11 downto 0) >>;
		alias env_a_ref is << signal .tb_sid.ref.envelope_a_reg : std_logic_vector(7 downto 0) >>;
		alias env_b_ref is << signal .tb_sid.ref.envelope_b_reg : std_logic_vector(7 downto 0) >>;
		alias env_c_ref is << signal .tb_sid.ref.envelope_c_reg : std_logic_vector(7 downto 0) >>;
		alias wave_a_new is << signal .tb_sid.new_sid.wave_a_reg : std_logic_vector(11 downto 0) >>;
		alias wave_b_new is << signal .tb_sid.new_sid.wave_b_reg : std_logic_vector(11 downto 0) >>;
		alias wave_c_new is << signal .tb_sid.new_sid.wave_c_reg : std_logic_vector(11 downto 0) >>;
		alias env_a_new is << signal .tb_sid.new_sid.envelope_a_reg : std_logic_vector(7 downto 0) >>;
		alias env_b_new is << signal .tb_sid.new_sid.envelope_b_reg : std_logic_vector(7 downto 0) >>;
		alias env_c_new is << signal .tb_sid.new_sid.envelope_c_reg : std_logic_vector(7 downto 0) >>;

		alias voice_new is << signal .tb_sid.new_sid.voices.voice_reg : std_logic_vector(1 downto 0) >>;
		alias adsr_new is << signal .tb_sid.new_sid.voices.adsr : std_logic_vector(15 downto 0) >>;

		variable s1 : positive := seed;
		variable s2 : positive := 12345;
		impure function rnd(n : integer) return integer is
			variable r : real;
		begin
			uniform(s1, s2, r);
			return integer(floor(r*real(n)));
		end function;

		variable wr, wn : wave_array;
		variable er, en : env_array;
		variable a, d, voice, quiet : integer;
		type bool_array is array(0 to 2) of boolean;
		variable unknown : bool_array := (others=>false); -- slow flash: a combined wave, or what is left of it
		variable waves, envelopes : integer := 0;
		variable last_wave : wave_array := (others=>(others=>'0'));
		variable last_env : env_array := (others=>(others=>'0'));
		variable sel : std_logic_vector(3 downto 0);
		type sel_array is array(0 to 2) of std_logic_vector(3 downto 0);
		variable last_sel : sel_array := (others=>"0000");
	begin
		sidtype <= '1' when (seed mod 2)=1 else '0';
		for i in 1 to 5 loop
			wait until rising_edge(clk);
		end loop;
		reset_n <= '1';
		for i in 1 to 200 loop
			wait until rising_edge(clk);
		end loop;

		quiet := 0;
		for t in 1 to ticks loop
			enable <= '1';
			wait until rising_edge(clk);
			enable <= '0';
			for i in 2 to period-6 loop
				wait until rising_edge(clk);
			end loop;

			wr := (wave_a_ref, wave_b_ref, wave_c_ref);
			wn := (wave_a_new, wave_b_new, wave_c_new);
			er := (env_a_ref, env_b_ref, env_c_ref);
			en := (env_a_new, env_b_new, env_c_new);
			for v in 0 to 2 loop
				assert er(v)=en(v) report "tick " & integer'image(t) & " voice " & integer'image(v) &
					": envelope " & to_hstring(en(v)) & ", should be " & to_hstring(er(v)) severity failure;
				if (not(unknown(v))) then
					assert wr(v)=wn(v) report "tick " & integer'image(t) & " voice " & integer'image(v) &
						": wave " & to_hstring(wn(v)) & ", should be " & to_hstring(wr(v)) severity failure;
				end if;
				if (wr(v)/=last_wave(v)) then
					waves := waves+1;
				end if;
				if (er(v)/=last_env(v)) then
					envelopes := envelopes+1;
				end if;
			end loop;
			last_wave := wr;
			last_env := er;
			if (unknown=(false,false,false)) then
				assert am_ref=am_new report "modulated differs" severity failure;
			end if;

			-- a write in some ticks, with quiet times so that slow envelopes and the fade get somewhere
			if (quiet>0) then
				quiet := quiet-1;
			elsif (rnd(4)=0) then
				if (rnd(40)=0) then
					quiet := rnd(3000);
				end if;
				voice := rnd(3);
				a := rnd(7);
				if (rnd(40)=0) then
					a := 21+rnd(4);
					voice := 0;
				end if;
				d := rnd(256);
				if (a=1 and rnd(3)=0) then
					d := 255 - rnd(16);                   -- fast, for sync and noise
				end if;
				if (a=4) then
					if (rnd(4)/=0) then
						d := to_integer(to_unsigned(d,8) and x"F7");  -- mostly no test bit
					end if;
					if (rnd(3)=0) then
						d := (d mod 16) + 16*2**rnd(4);     -- plain waves
					end if;
					sel := std_logic_vector(to_unsigned(d/16,4));
					-- From pulse to a wave that is held, with TEST set in the same write: the old SID
					-- had TEST a clock before the selection, and so held $FFF. Not copied.
					if (last_sel(voice)(2)='1' and (sel="0000" or sel="0011" or sel="0101" or sel="0110" or sel="0111")) then
						d := to_integer(to_unsigned(d,8) and x"F7");
					end if;
					last_sel(voice) := sel;
					if (slow_flash=1) then
						if (sel="0011" or sel="0101" or sel="0110" or sel="0111") then
							unknown(voice) := true;
						elsif (sel/="0000") then
							unknown(voice) := false;
						end if;
					end if;
				end if;
				-- mostly the same, fastest, rate: after a change to a faster one the counter often has to
				-- go all the way round, 32767 ticks
				if (a=5 and rnd(40)/=0) then
					d := 0;
				elsif (a=6 and rnd(40)/=0) then
					d := to_integer(to_unsigned(d,8) and x"F0");
				end if;
				addr <= std_logic_vector(to_unsigned(voice*7+a,5));
				di <= std_logic_vector(to_unsigned(d,8));
				we <= '1';
			end if;
			wait until rising_edge(clk);
			we <= '0';
			for i in 1 to 5 loop
				wait until rising_edge(clk);
			end loop;
		end loop;

		-- all ADSR registers written in consecutive clocks, as the copper might: none may be lost
		for v in 0 to 2 loop
			for r in 5 to 6 loop
				addr <= std_logic_vector(to_unsigned(v*7+r,5));
				di <= std_logic_vector(to_unsigned(v*64+r*21,8));
				we <= '1';
				wait until rising_edge(clk);
			end loop;
		end loop;
		we <= '0';
		for t in 1 to 5 loop
			enable <= '1';
			wait until rising_edge(clk);
			enable <= '0';
			for i in 2 to period loop
				voice := to_integer(unsigned(voice_new));
				wait until rising_edge(clk);
				wait for 1 ns;
				assert t<5 or adsr_new=std_logic_vector(to_unsigned(voice*64+5*21,8)) & std_logic_vector(to_unsigned(voice*64+6*21,8))
					report "ADSR write lost" severity failure;
			end loop;
		end loop;

		assert waves>ticks/10 and envelopes>ticks/50 and reads(1)>ticks/100 report "not much happened" severity failure;
		report "PASSED seed " & integer'image(seed) & ": " & integer'image(ticks) & " ticks, " & integer'image(waves) & " wave changes, " &
			integer'image(envelopes) & " envelope changes, " & integer'image(reads(1)) & " combined waves read";
		finished <= true;
		wait;
	end process;
end test;
