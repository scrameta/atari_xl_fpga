-- GHDL testbench for the copper's signal IRQ through the sample engine (copper_spec.md section 6):
-- SAMIRQACT bit 4 and the IRQ follow the signal flags. Writing CSIG ends the IRQ when it clears the
-- last flag. A SIGNAL of another flag at any clock around the write is never lost, nor is one of the
-- same flag in the clock of the write.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_copper_sigirq is
end entity;

architecture sim of tb_copper_sigirq is
  constant TCLK : time := 17.438 ns;
  signal clk : std_logic := '0';
  signal reset_n : std_logic := '0';
  signal we, request : std_logic := '0';
  signal addr : std_logic_vector(4 downto 0) := (others => '0');
  signal di, do : std_logic_vector(7 downto 0) := (others => '0');
  signal irq : std_logic;
  signal enable : std_logic := '0';
  signal ram_addr : std_logic_vector(15 downto 0);
  signal ram_we : std_logic;
  signal ram_rdata, ram_wdata : std_logic_vector(7 downto 0) := (others => '0');
  signal bus_req, bus_ack : std_logic := '0';
  signal done : boolean := false;
  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  shared variable mem : mem_t := (others => (others => '0'));

  constant IRQEN  : natural := 16#11#;
  constant IRQACT : natural := 16#12#;
  constant CCTRL  : natural := 16#15#;
  constant CSIG   : natural := 16#1A#;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  dut : entity work.sample_top
    generic map (enable_record => 0, enable_copper => 1)
    port map (CLK => clk, RESET_N => reset_n, ENABLE => enable, ENABLE_SCANLINE => '0', REQUEST => request,
              WRITE_ENABLE => we, ADDR => addr, DI => di, DO => do, AUDIO0 => open, AUDIO1 => open, IRQ => irq,
              AUDIO_IN0 => (others => '0'), AUDIO_IN1 => (others => '0'),
              AUDIO_IN2 => (others => '0'), AUDIO_IN3 => (others => '0'),
              RAM_ADDR => ram_addr, RAM_WRITE_ENABLE => ram_we, RAM_DATA => ram_rdata, RAM_WRITE_DATA => ram_wdata,
              INTBUS_REQUEST => bus_req, INTBUS_ACK => bus_ack, INTBUS_ADDR => open, INTBUS_WRITE_ENABLE => open,
              INTBUS_DI => x"00", INTBUS_WRITE_DATA => open,
              ADPCM_STEP_ADDR => open, ADPCM_STEP_REQUEST => open, ADPCM_STEP_READY => '1',
              ADPCM_STEP_VALUE => (others => '0'));

  ram : process (clk)
    variable n : natural := 0;
  begin
    if rising_edge(clk) then
      if ram_we = '1' then mem(to_integer(unsigned(ram_addr))) := ram_wdata; end if;
      ram_rdata <= mem(to_integer(unsigned(ram_addr)));
      bus_ack <= bus_req and not bus_ack;
      n := (n + 1) mod 16;
      if n = 0 then enable <= '1'; else enable <= '0'; end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable early, late, both : natural;
    variable v : std_logic_vector(7 downto 0);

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
      addr <= std_logic_vector(to_unsigned(r, 5));
      di <= std_logic_vector(to_unsigned(d, 8));
      we <= '1'; tick; we <= '0';
    end procedure;

    procedure host(r : natural; d : natural) is
    begin
      wr(r, d); tick(31);
    end procedure;

    procedure rd(r : natural; variable d : out std_logic_vector(7 downto 0)) is
    begin
      addr <= std_logic_vector(to_unsigned(r, 5)); tick(2); d := do;
    end procedure;

    procedure expect(flags : natural; active : std_logic; msg : string) is
      variable f, a : std_logic_vector(7 downto 0);
    begin
      rd(CSIG, f); rd(IRQACT, a);
      check(f = std_logic_vector(to_unsigned(flags, 8)), msg & ": CSIG is " & to_hstring(f));
      check(a(4) = active, msg & ": SAMIRQACT bit 4");
      check(irq = active, msg & ": IRQ");
    end procedure;

    procedure start(s : natural) is                -- thread s runs SIGNAL s; STOP
    begin
      host(16#16#, 2 * s); host(16#17#, 16#17#); wr(16#18#, s);
    end procedure;

    procedure sig(s : natural) is
    begin
      start(s); tick(400);
    end procedure;
  begin
    for s in 0 to 7 loop
      mem(16#1700# + 2 * s) := std_logic_vector(to_unsigned(16#D0# + s, 8));
      mem(16#1701# + 2 * s) := x"FF";
    end loop;
    tick(10); reset_n <= '1'; tick(10);
    host(CCTRL, 3); tick(400); host(CCTRL, 1);

    sig(0);                 expect(16#01#, '0', "SIGNAL 0 with the IRQ off");
    host(IRQEN, 16#10#);    expect(16#01#, '1', "IRQ turned on with a flag set");
    host(IRQEN, 16#00#);    expect(16#01#, '0', "IRQ turned off");
    host(IRQEN, 16#10#);
    host(CSIG, 16#01#);     expect(16#00#, '0', "the only flag cleared");
    sig(1); sig(7);         expect(16#82#, '1', "SIGNAL 1 and 7");
    host(CSIG, 16#02#);     expect(16#80#, '1', "one of two flags cleared");
    host(CSIG, 16#7F#);     expect(16#80#, '1', "other flags cleared");
    host(CSIG, 16#80#);     expect(16#00#, '0', "the last flag cleared");
    sig(2); sig(3);
    host(IRQACT, 16#1E#);   expect(16#0C#, '1', "a sample IRQ cleared");
    host(IRQACT, 16#0F#);   expect(16#00#, '0', "0 written to SAMIRQACT bit 4");
    sig(4); host(CCTRL, 3); expect(16#00#, '0', "STOPALL");
    host(CCTRL, 1);

    -- the handler: flag 0 is set, and SIGNAL 1 comes at every clock around the CSIG write that clears it
    early := 0; late := 0;
    for i in 0 to 150 loop
      host(CSIG, 16#FF#); sig(0);
      start(1); tick(i);
      rd(CSIG, v);
      if v(1) = '1' then early := early + 1; else late := late + 1; end if;
      wr(CSIG, 1); tick(400);
      expect(16#02#, '1', "SIGNAL 1, clear of flag 0 at clock " & integer'image(i));
    end loop;
    check(early > 0 and late > 0, "the sweep doesn't cross SIGNAL 1");

    -- the same flag again: whatever the read didn't show must still be there after the write
    both := 0;
    for i in 0 to 150 loop
      host(CSIG, 16#FF#);
      start(1); tick(i);
      wr(CSIG, 2); tick(2); rd(CSIG, v); tick(400);
      if v(1) = '0' and irq = '1' then both := both + 1; end if;   -- cleared too early: comes later
      if v(1) = '1' then                                           -- set in the clock of the write, or just after
        check(irq = '1', "SIGNAL 1 with the clear of flag 1 at clock " & integer'image(i));
      end if;
    end loop;
    check(both > 0, "the second sweep doesn't cross SIGNAL 1");

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
