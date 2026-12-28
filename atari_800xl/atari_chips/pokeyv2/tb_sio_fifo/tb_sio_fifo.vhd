-- GHDL testbench for the POKEY SIO receive FIFO (sio_fifo_spec.md)
--   ghdl -a --std=08 -frelaxed ... ; ghdl --elab-run --std=08 -frelaxed tb_sio_fifo
-- Drives POKEY 1 the way pokeymax.vhd does: register writes, reads with SERIN_POP a clock
-- later, the FIFO registers on SIO_EXT_*; a UART model sends into SIO_IN1.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sio_fifo is
end entity;

architecture sim of tb_sio_fifo is
  constant TCLK : time := 17.438 ns;               -- 57.344 MHz
  signal clk : std_logic := '0';
  signal reset_n : std_logic := '0';
  signal enable_179 : std_logic := '0';
  signal addr : std_logic_vector(3 downto 0) := (others => '0');
  signal din : std_logic_vector(7 downto 0) := (others => '0');
  signal wr_en : std_logic := '0';
  signal dout : std_logic_vector(7 downto 0);
  signal irq_n : std_logic;
  signal sio_in : std_logic := '1';
  signal sio_out : std_logic;
  signal serin_pop : std_logic := '0';
  signal ext_we : std_logic := '0';
  signal ext_addr : std_logic_vector(2 downto 0) := "111";
  signal ext_do : std_logic_vector(7 downto 0);
  signal fifo_off : std_logic := '0';      -- the saved setting

  -- UART model
  type bytes_t is array (0 to 2047) of std_logic_vector(7 downto 0);
  signal tx_data : bytes_t := (others => (others => '0'));
  signal tx_count : natural := 0;          -- bytes to send from tx_data(0)
  signal tx_bad : integer := -1;           -- this index gets a 0 stop bit
  signal tx_bit : natural := 448;          -- clocks per bit
  signal tx_go : std_logic := '0';
  signal tx_busy : std_logic := '0';
  signal tx_sent : natural := 0;

  signal errors : natural := 0;
  signal done : boolean := false;

  function pat(i : natural) return std_logic_vector is
  begin
    return std_logic_vector(to_unsigned((i * 37 + 11) mod 256, 8));
  end function;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  process (clk)
    variable n : natural := 0;
  begin
    if rising_edge(clk) then
      if n = 31 then n := 0; enable_179 <= '1'; else n := n + 1; enable_179 <= '0'; end if;
    end if;
  end process;

  dut : entity work.pokey
    generic map (CUSTOM_KEYBOARD_SCAN => 2, SIO_FIFO_DEPTH_LOG2 => 10)
    port map (
      CLK => clk, ENABLE_179 => enable_179, ADDR => addr, DATA_IN => din, WR_EN => wr_en,
      RESET_N => reset_n, ENABLE_SCANLINE => open,
      keyboard_scan_enable => '0', keyboard_scan => open, keyboard_scan_update => open,
      keyboard_response => "11", POT_IN => (others => '0'),
      SIO_IN1 => sio_in, DATA_OUT => dout,
      CHANNEL_0_OUT => open, CHANNEL_1_OUT => open, CHANNEL_2_OUT => open, CHANNEL_3_OUT => open,
      IRQ_N_OUT => irq_n, SIO_OUT1 => sio_out, SIO_OUT2 => open, SIO_OUT3 => open,
      SIO_CLOCKIN_IN => '1', SIO_CLOCKIN_OUT => open, SIO_CLOCKIN_OE => open, SIO_CLOCKOUT => open,
      POT_RESET => open,
      SERIN_POP => serin_pop, SIO_FIFO_OFF => fifo_off, SIO_EXT_WE => ext_we, SIO_EXT_ADDR => ext_addr, SIO_EXT_DO => ext_do);

  -- UART transmitter: 8N1, LSB first, back to back
  uart : process
  begin
    wait until tx_go = '1';
    tx_busy <= '1';
    for i in 0 to tx_count - 1 loop
      sio_in <= '0';
      for c in 1 to tx_bit loop wait until rising_edge(clk); end loop;
      for b in 0 to 7 loop
        sio_in <= tx_data(i)(b);
        for c in 1 to tx_bit loop wait until rising_edge(clk); end loop;
      end loop;
      if i = tx_bad then
        -- a 0 stop bit, held past its sampling point only, then a spare idle bit,
        -- so the receiver doesn't take the low stop bit as the next start bit
        sio_in <= '0';
        for c in 1 to (tx_bit * 6) / 10 loop wait until rising_edge(clk); end loop;
        sio_in <= '1';
        for c in 1 to tx_bit + tx_bit - (tx_bit * 6) / 10 loop wait until rising_edge(clk); end loop;
      else
        sio_in <= '1';
        for c in 1 to tx_bit loop wait until rising_edge(clk); end loop;
      end if;
      tx_sent <= i + 1;
    end loop;
    for c in 1 to tx_bit loop wait until rising_edge(clk); end loop;
    tx_busy <= '0';
    if tx_go = '1' then wait until tx_go = '0'; end if;
  end process;

  stim : process
    variable v : std_logic_vector(7 downto 0);
    variable k : natural;

    procedure tick(n : natural := 1) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure wr(a : natural; d : std_logic_vector(7 downto 0)) is
    begin
      addr <= std_logic_vector(to_unsigned(a, 4)); din <= d; wr_en <= '1';
      tick; wr_en <= '0'; tick(31);              -- one 6502 cycle apart
    end procedure;

    procedure ext(a : natural; d : std_logic_vector(7 downto 0)) is
    begin
      ext_addr <= std_logic_vector(to_unsigned(a, 3)); din <= d; ext_we <= '1';
      tick; ext_we <= '0'; ext_addr <= "111"; tick(31);
    end procedure;

    -- a 6502 read: the request cycle, then the cycle where the data is taken (and SERIN pops)
    procedure rd(a : natural; d : out std_logic_vector(7 downto 0)) is
    begin
      addr <= std_logic_vector(to_unsigned(a, 4));
      tick;
      if a = 13 then serin_pop <= '1'; end if;
      wait until rising_edge(clk);
      d := dout;                                 -- the value just before this edge
      serin_pop <= '0';
      tick(30);
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then
        report "FAIL: " & msg severity error;
        errors <= errors + 1;
        wait for 0 ns;
      end if;
    end procedure;

    procedure send(n : natural; bitclks : natural; bad : integer := -1; base : natural := 0) is
    begin
      for i in 0 to n - 1 loop tx_data(i) <= pat(base + i); end loop;
      tx_count <= n; tx_bit <= bitclks; tx_bad <= bad;
      tick;
      tx_go <= '1';
      wait until tx_busy = '1';
      tx_go <= '0';
    end procedure;

    procedure wait_sent is
    begin
      if tx_busy = '1' then wait until tx_busy = '0'; end if;
      tick(64);
    end procedure;

    -- the XL OS IRQ dispatcher and VSERIN: ack (IRQEN bit 5 off, then on), then read SERIN
    procedure os_irq(d : out std_logic_vector(7 downto 0)) is
    begin
      wr(14, x"00");
      wr(14, x"20");
      rd(13, d);
    end procedure;

    procedure setup_audf(audf : natural) is
    begin
      wr(8, x"28");                                       -- AUDCTL: ch3 1.79 MHz, ch3+4 joined
      wr(4, std_logic_vector(to_unsigned(audf mod 256, 8)));   -- AUDF3
      wr(6, std_logic_vector(to_unsigned(audf / 256, 8)));     -- AUDF4
      wr(15, x"13");                                      -- SKCTL: async receive, ch4 clock
      wr(9, x"00");                                       -- STIMER
    end procedure;

  begin
    tick(10);
    reset_n <= '1';
    tick(10);

    ---------------------------------------------------------------- 0. the power-up setting
    report "0. on from reset (border $10), with nothing written to the FIFO registers";
    ext_addr <= "001"; tick; check(ext_do = x"10", "0: SIOBORDER is $10"); ext_addr <= "111";
    setup_audf(15);                                       -- the last divisor below the border
    wr(14, x"20");
    send(3, 44 * 32, -1, 600);                            -- divisor 15: 2*(15+7) cycles a bit
    wait_sent;                                            -- nobody reading
    for i in 0 to 2 loop
      rd(13, v); check(v = pat(600 + i), "0: byte " & integer'image(i));
    end loop;
    rd(15, v); check(v(5) = '1', "0: no overrun");
    wr(14, x"00");

    report "0b. the setting loads as off: border 0";
    fifo_off <= '1'; tick(3);
    ext_addr <= "001"; tick; check(ext_do = x"00", "0b: SIOBORDER is 0"); ext_addr <= "111";

    ---------------------------------------------------------------- 1. border 0: plain POKEY
    report "1. transparent (border 0)";
    setup_audf(0);                                        -- divisor 0, 127.8 kbaud: bit = 14 cycles
    wr(14, x"20");
    send(1, 448, -1, 500);
    wait_sent;
    rd(14, v); check(v(5) = '0', "1: IRQST bit 5 pending");
    rd(13, v); check(v = pat(500), "1: SERIN");
    wr(14, x"00"); wr(14, x"20");
    rd(14, v); check(v(5) = '1', "1: IRQST bit 5 cleared by the ack");
    -- two bytes without servicing: POKEY overruns
    send(2, 448, -1, 501);
    wait_sent;
    rd(15, v); check(v(5) = '0', "1: overrun without the FIFO");
    wr(10, x"00");                                        -- SKRES
    wr(14, x"00"); wr(14, x"20");

    ---------------------------------------------------------------- 2. BASIC, OS-style IRQs
    report "2. BASIC mode, 40 bytes, OS dispatcher";
    ext(0, x"90");                                        -- $D20C: temporary border $10
    send(40, 448);
    wait_sent;                                            -- all 40 arrive with nobody reading
    ext(2, x"08");                                        -- LEVEL visible
    rd(11, v); check(v = x"28", "2: LEVEL 40, got " & integer'image(to_integer(unsigned(v))));
    ext(2, x"00");
    rd(15, v); check(v(5) = '1', "2: no overrun");
    k := 0;
    while irq_n = '0' and k < 50 loop
      os_irq(v);
      check(v = pat(k), "2: byte " & integer'image(k) & " got " & integer'image(to_integer(unsigned(v))) & " want " & integer'image(to_integer(unsigned(pat(k)))));
      k := k + 1;
      tick(4);
    end loop;
    check(k = 40, "2: 40 IRQs, got " & integer'image(k));
    rd(14, v); check(v(5) = '1', "2: IRQST bit 5 clear when empty");
    rd(13, v); check(v = pat(39), "2: empty read gives the last byte");

    report "2b. reading while receiving";
    send(30, 448, -1, 100);
    k := 0;
    for guard in 1 to 400000 loop
      exit when k = 30;
      if irq_n = '0' then
        os_irq(v);
        check(v = pat(100 + k), "2b: byte " & integer'image(k));
        k := k + 1;
      else
        tick;
      end if;
    end loop;
    check(k = 30, "2b: 30 bytes, got " & integer'image(k));
    wait_sent;
    check(irq_n = '1', "2b: no IRQ left");

    ---------------------------------------------------------------- 3. above the border: transparent
    report "3. AUDF3 $28 >= border $10: transparent";
    setup_audf(16#28#);                                   -- 19,040 baud: bit = 94 cycles
    send(1, 3008, -1, 600);
    wait_sent;
    rd(14, v); check(v(5) = '0', "3: IRQST bit 5 pending (latched)");
    rd(13, v); check(v = pat(600), "3: SERIN");
    wr(14, x"00"); wr(14, x"20");
    rd(14, v); check(v(5) = '1', "3: cleared");

    ---------------------------------------------------------------- 3b. Simius' other conditions
    report "3b. AUDCTL /= $28 or SKCTL external clock: transparent";
    setup_audf(0);                                        -- back to divisor 0, below the border
    wr(8, x"68");                                         -- AUDCTL $68: not $28
    send(1, 448, -1, 610);                                -- the timing doesn't matter: no FIFO
    wait_sent;
    rd(14, v); check(v(5) = '0', "3b: AUDCTL $68: latched IRQ (transparent)");
    rd(13, v);
    wr(14, x"00"); wr(14, x"20");
    rd(14, v); check(v(5) = '1', "3b: AUDCTL $68: the ack clears it");
    wr(8, x"28");                                         -- AUDCTL $28 again: FIFO
    send(2, 448, -1, 620);
    wait_sent;
    rd(15, v); check(v(5) = '1', "3b: AUDCTL $28: FIFO, no overrun");
    os_irq(v); check(v = pat(620), "3b: FIFO byte 0");
    os_irq(v); check(v = pat(621), "3b: FIFO byte 1");
    check(irq_n = '1', "3b: FIFO empty");
    wr(15, x"03");                                        -- SKCTL bits 5:4 = 00: external clock
    tick(4);
    wr(15, x"13");                                        -- (restore, and check it switched off)
    wr(15, x"03");
    send(1, 448, -1, 630);                                -- clocked by nothing: no byte at all
    wait_sent;
    ext(2, x"08"); rd(11, v); ext(2, x"00");
    check(v = x"00", "3b: SKCTL external clock: nothing in the FIFO");
    wr(15, x"13");
    wr(10, x"00");                                        -- SKRES
    wr(14, x"00"); wr(14, x"20");

    ---------------------------------------------------------------- 4. FAST
    report "4. FAST: SIODIV 18 (1.509 Mbaud), threshold 32, LEVEL";
    ext(3, std_logic_vector(to_unsigned(18, 8)));         -- SIODIV
    ext(4, std_logic_vector(to_unsigned(32, 8)));         -- SIOTHR
    ext(2, x"0D");                                        -- SIOCTL: FAST RX, threshold IRQ, LEVEL
    ext(2, x"FF"); ext_addr <= "010"; tick; check(ext_do = x"0F", "4: SIOCTL reads back, flush bit 0");
    ext(2, x"0D");
    send(10, 38);
    tick(10 * 10 * 38 + 200);
    rd(11, v); check(v = x"0A", "4: LEVEL = 10, got " & integer'image(to_integer(unsigned(v))));
    rd(14, v); check(v(5) = '1', "4: below threshold, not idle yet: no IRQ");
    tick(40 * 38);
    rd(14, v); check(v(5) = '0', "4: idle tail: IRQ");
    for i in 0 to 9 loop rd(13, v); check(v = pat(i), "4: tail byte " & integer'image(i)); end loop;
    rd(14, v); check(v(5) = '1', "4: empty: no IRQ");

    report "4b. 300 bytes, framing error on byte 100";
    send(300, 38, 100, 0);
    wait until tx_sent = 32;
    tick(400);
    rd(14, v); check(v(5) = '0', "4b: threshold reached: IRQ");
    wait_sent;
    rd(11, v); check(v = x"FF", "4b: LEVEL saturates at 255");
    for i in 0 to 299 loop
      rd(13, v);
      check(v = pat(i), "4b: byte " & integer'image(i));
      rd(15, v);
      if i < 100 then
        check(v(7) = '1', "4b: no framing error before byte 100 (at " & integer'image(i) & ")");
      elsif i = 100 then
        check(v(7) = '0', "4b: framing error with byte 100");
        wr(10, x"00");                                    -- SKRES
      else
        check(v(7) = '1', "4b: framing error cleared");
      end if;
    end loop;
    rd(11, v); check(v = x"00", "4b: LEVEL 0");

    ---------------------------------------------------------------- 5. overflow
    report "5. 1030 bytes into 1024";
    send(1030, 38, -1, 0);
    wait_sent;
    rd(15, v); check(v(5) = '0', "5: overrun flagged");
    rd(11, v); check(v = x"FF", "5: LEVEL 255");
    for i in 0 to 1023 loop
      rd(13, v);
      check(v = pat(i), "5: byte " & integer'image(i));
    end loop;
    rd(11, v); check(v = x"00", "5: empty after 1024");
    wr(10, x"00");
    rd(15, v); check(v(5) = '1', "5: SKRES clears overrun");

    ---------------------------------------------------------------- 6. flush
    report "6. flush";
    send(5, 38);
    wait_sent;
    ext(0, x"3F");                                        -- config window: no flush
    rd(11, v); check(v = x"05", "6: $3F keeps the bytes");
    ext(0, x"00");                                        -- init: flush
    rd(11, v); check(v = x"00", "6: $00 flushes");
    send(3, 38);
    wait_sent;
    ext(2, x"8D");                                        -- SIOCTL bit 7: flush
    rd(11, v); check(v = x"00", "6: SIOCTL bit 7 flushes");

    ---------------------------------------------------------------- 7. FAST TX
    report "7. FAST TX bit time";
    ext(2, x"0E" or x"01");                               -- RX + TX
    wr(15, x"23");                                        -- SKCTL: transmit
    wr(13, x"55");                                        -- SEROUT
    wait until sio_out = '0' for 50 us;
    check(sio_out = '0', "7: start bit");
    k := 0;
    while sio_out = '0' and k < 1000 loop tick; k := k + 1; end loop;
    check(k >= 36 and k <= 40, "7: start bit 38 clocks, got " & integer'image(k));

    ---------------------------------------------------------------- 8. SIOBORDER
    report "8. SIOBORDER sets the default and the border";
    ext(2, x"00");
    ext(1, x"08");
    ext_addr <= "001"; tick; check(ext_do = x"08", "8: SIOBORDER reads back"); ext_addr <= "111";
    ext(0, x"C4");                                        -- %11 command: default 4
    ext_addr <= "001"; tick; check(ext_do = x"04", "8: %11aaaaaa sets the default"); ext_addr <= "111";
    ext(0, x"82");                                        -- %10: temporary only
    ext_addr <= "001"; tick; check(ext_do = x"04", "8: %10aaaaaa leaves the default"); ext_addr <= "111";

    ---------------------------------------------------------------- 9. changing the setting
    report "9. the setting changes the borders, and only when it changes";
    ext(1, x"08"); tick(100);                             -- the setting is still off
    ext_addr <= "001"; tick; check(ext_do = x"08", "9: a border from software stays"); ext_addr <= "111";
    fifo_off <= '0'; tick(3);
    ext_addr <= "001"; tick; check(ext_do = x"10", "9: on sets $10"); ext_addr <= "111";
    setup_audf(0); wr(14, x"20");
    send(3, 448, -1, 700); wait_sent;
    for i in 0 to 2 loop
      rd(13, v); check(v = pat(700 + i), "9: on, byte " & integer'image(i));
    end loop;
    fifo_off <= '1'; tick(3);
    ext_addr <= "001"; tick; check(ext_do = x"00", "9: off sets 0"); ext_addr <= "111";
    wr(10, x"00"); send(2, 448, -1, 710); wait_sent;
    rd(15, v); check(v(5) = '0', "9: off, two unread bytes overrun as on a plain POKEY");

    tick(100);
    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
