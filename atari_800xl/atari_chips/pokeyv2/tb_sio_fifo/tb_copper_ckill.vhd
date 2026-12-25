-- GHDL testbench for CKILL in the copper (copper_spec.md section 6): stopping one thread must not
-- disturb another. CKILL of thread 7 is written at every clock from thread 1's start to past its
-- WAIT, then the same for its STOP. Thread 1 must make its first register write (its start isn't
-- lost) and not its second (nor its WAIT or STOP).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_copper_ckill is
end entity;

architecture sim of tb_copper_ckill is
  constant TCLK : time := 17.438 ns;
  signal clk : std_logic := '0';
  signal reset_n : std_logic := '0';
  signal cpu_we : std_logic := '0';
  signal cpu_addr : std_logic_vector(4 downto 0) := (others => '0');
  signal cpu_di : std_logic_vector(7 downto 0) := (others => '0');
  signal cpu_do : std_logic_vector(7 downto 0);
  signal ram_req, ram_we, ram_ack : std_logic := '0';
  signal ram_addr : std_logic_vector(15 downto 0);
  signal ram_wdata, ram_rdata : std_logic_vector(7 downto 0) := (others => '0');
  signal bus_req, bus_we, bus_ack : std_logic := '0';
  signal bus_addr, bus_wdata : std_logic_vector(7 downto 0) := (others => '0');
  signal done : boolean := false;
  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  shared variable mem : mem_t := (others => (others => '0'));
  signal nlog : natural := 0;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  dut : entity work.copper
    port map (clk => clk, reset_n => reset_n, tick_15k => '0',
              cpu_we => cpu_we, cpu_addr => cpu_addr, cpu_di => cpu_di, cpu_do => cpu_do,
              sig_any => open, sig_clear => '0',
              ram_req => ram_req, ram_we => ram_we, ram_addr => ram_addr, ram_wdata => ram_wdata,
              ram_ack => ram_ack, ram_rdata => ram_rdata,
              area_en => (others => '1'),
              bus_req => bus_req, bus_we => bus_we, bus_addr => bus_addr, bus_wdata => bus_wdata,
              bus_ack => bus_ack, bus_rdata => x"00");

  ram : process (clk)
  begin
    if rising_edge(clk) then
      ram_ack <= '0';
      if ram_req = '1' and ram_ack = '0' then
        ram_ack <= '1';
        if ram_we = '1' then mem(to_integer(unsigned(ram_addr))) := ram_wdata;
        else ram_rdata <= mem(to_integer(unsigned(ram_addr))); end if;
      end if;
    end if;
  end process;

  regbus : process (clk)
  begin
    if rising_edge(clk) then
      bus_ack <= '0';
      if bus_req = '1' and bus_ack = '0' then
        bus_ack <= '1';
        if bus_we = '1' then
          nlog <= nlog + 1;
        end if;
      end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable n0 : natural;

    procedure tick(n : natural := 1) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then report "FAIL: " & msg severity error; errors := errors + 1; end if;
    end procedure;

    procedure wr(r : natural; d : natural) is      -- a write without the 6502's gap
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5));
      cpu_di <= std_logic_vector(to_unsigned(d, 8));
      cpu_we <= '1'; tick; cpu_we <= '0';
    end procedure;

    procedure host(r : natural; d : natural) is
    begin
      wr(r, d); tick(31);
    end procedure;

    procedure poke(ad : natural; bytes : std_logic_vector) is
      variable bb : std_logic_vector(bytes'length - 1 downto 0) := bytes;
    begin
      for i in 0 to bytes'length / 8 - 1 loop
        mem(ad + i) := bb(bb'left - 8 * i downto bb'left - 8 * i - 7);
      end loop;
    end procedure;

    procedure stopall is
    begin
      host(21, 3); tick(400);
    end procedure;
  begin
    -- WAITER $1700: MOVE 0,$A1; WAIT 64; MOVE 0,$A2; STOP     STOPPER $1800: MOVE 0,$A1; STOP; MOVE 0,$A2; STOP
    poke(16#1700#, x"00A1" & x"7F" & x"00A2" & x"FF");
    poke(16#1800#, x"00A1" & x"FF" & x"00A2" & x"FF");
    tick(10); reset_n <= '1'; tick(10);
    host(21, 1);

    for p in 0 to 1 loop
      for i in 0 to 150 loop
        stopall; host(21, 1); n0 := nlog;
        host(29, 16#40#); host(22, 0); host(23, 16#17# + p); wr(24, 1); tick(i); wr(25, 16#80#); tick(600);
        check(nlog = n0 + 1, "program " & integer'image(p) & ", CKILL at clock " & integer'image(i));
      end loop;
    end loop;

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
