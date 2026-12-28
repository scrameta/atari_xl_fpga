-- GHDL testbench for the 6502's reads of sample RAM through RAMDATAINC ($D287): on the whole of
-- pokeymax.vhd, with a model of the 6502's bus. Each read must give its byte and step the address
-- once, also while the copper and the sample channels use the RAM. The copper's reads must not step it.
-- The 6502's STA abs,X and STA (zp),Y read the address before they write it: they must still write
-- one byte after the other, also when ANTIC's DMA comes between the read and the write.

library ieee;
use ieee.std_logic_1164.all;
entity pllv3 is
  port (inclk0 : in std_logic := '0'; c0, c1, c2, c3, locked : out std_logic);
end entity;
architecture sim of pllv3 is
  signal clk116 : std_logic := '0';
  signal clk57 : std_logic := '0';
begin
  clk116 <= not clk116 after 4.36 ns;
  process (clk116) begin
    if rising_edge(clk116) then clk57 <= not clk57; end if;
  end process;
  c0 <= clk57; c1 <= clk116; c2 <= clk116; c3 <= '0';
  locked <= '0', '1' after 200 ns;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_sample_read is
  generic (PART : natural := 0);   -- 0: the 6502 alone, 1: with sample channels, 2: and the copper, 3: 1 with 42K of RAM
end entity;

architecture sim of tb_sample_read is
  function choose(small, large : natural) return natural is
  begin
    if PART = 3 then return small; else return large; end if;
  end function;
  constant RAM_SIZE : natural := choose(43008, 65536);
  constant NINTH    : natural := choose(16#A000#, 16#F800#);   -- a page of the ninth bits
  signal phi2 : std_logic := '1';
  signal a : std_logic_vector(7 downto 0) := x"00";
  signal d : std_logic_vector(7 downto 0) := (others => 'Z');
  signal w_n : std_logic := '1';
  signal cs0_n : std_logic := '1';
  signal ext : std_logic_vector(4 downto 1);
  signal irq, sda, scl, bclk : std_logic := 'Z';
  signal pp, pn : std_logic_vector(0 downto 1);

  constant RAMADDRL : natural := 16#84#;
  constant RAMADDRH : natural := 16#85#;
  constant RAMDATA : natural := 16#86#;
  constant RAMDATAINC : natural := 16#87#;

  function pat(i : natural) return natural is       -- the test data: differs between neighbours and pages
  begin
    return (i * 7 + i / 256 * 13 + 5) mod 256;
  end function;
begin
  ext <= a(7 downto 4);

  dut : entity work.pokeymax
    generic map (pokeys => 1, ext_bits => 4, a4_bit => 1, a5_bit => 2, a6_bit => 3, a7_bit => 4, pll_v2 => 0,
                 enable_covox => 1, enable_sample => 1, enable_copper => 1, enable_iox => 0,
                 sample_ram_size => RAM_SIZE, paddle_lvds => 0, paddle_comp => 1)
    port map (PHI2 => phi2, CLK_OUT => open, CLK_SLOW => '0', CLK0 => '0', CLK1 => '0', D => d, A => a(3 downto 0),
              W_N => w_n, IRQ => irq, SOD => open, ACLK => open, BCLK => bclk, SID => '1', CS0_N => cs0_n, CS1 => '1',
              AUD => open, EXT => ext, PADDLE_P => open, PADDLE_N => open, K => open, KR1 => '1', KR2 => '1',
              ADC_TX_P => open, ADC_RX_P => '0', PADDLE => (others => '0'), POTRESET_N => open,
              IOX_RST => open, IOX_INT => '1', IOX_SDA => sda, IOX_SCL => scl);

  cpu : process
    variable errors : natural := 0;
    variable v, w : natural;
    variable tmp : integer;
    file prog : text;
    variable l : line;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then
        errors := errors + 1;
        if errors < 20 then report "FAIL: " & msg severity error; end if;
      end if;
    end procedure;

    -- one cycle of the 6502: PAL PHI2, which drifts against the core's clock. sel: $D2xx is addressed
    procedure cycle(sel : boolean; adr : natural; write : boolean; dw : natural; variable dr : out natural) is
      variable x : std_logic_vector(7 downto 0);
    begin
      phi2 <= '0';
      wait for 20 ns; d <= (others => 'Z');
      wait for 100 ns;
      a <= std_logic_vector(to_unsigned(adr mod 256, 8));
      if sel then cs0_n <= '0'; else cs0_n <= '1'; end if;
      if write then w_n <= '0'; else w_n <= '1'; end if;
      wait for 161.9 ns;
      phi2 <= '1';
      if write then wait for 80 ns; d <= std_logic_vector(to_unsigned(dw, 8)); wait for 202 ns;
      else wait for 230 ns; x := to_x01(d); wait for 52 ns; end if;   -- 6502: data valid 50 ns before the edge
      dr := 0;
      if sel and not write then
        -- memory not written yet reads as undefined: 999, which no check accepts
        if is_x(x) then dr := 999; else dr := to_integer(unsigned(x)); end if;
      end if;
    end procedure;

    procedure idle(n : natural) is
      variable x : natural;
    begin
      for i in 1 to n loop cycle(false, 16#80# + i mod 32, false, 0, x); end loop;
    end procedure;

    procedure lda(adr : natural; variable x : out natural) is      -- LDA abs, 4 cycles
    begin
      idle(3); cycle(true, adr, false, 0, x);
    end procedure;

    procedure sta(adr : natural; x : natural) is                   -- LDA #, STA abs
      variable y : natural;
    begin
      idle(5); cycle(true, adr, true, x, y);
    end procedure;

    procedure sta_ind(adr : natural; x : natural; dma : natural) is  -- STA (zp),Y: reads first
      variable y : natural;
    begin
      idle(6); cycle(true, adr, false, 0, y); idle(dma); cycle(true, adr, true, x, y);
    end procedure;

    procedure setaddr(x : natural) is
    begin
      sta(RAMADDRL, x mod 256); sta(RAMADDRH, x / 256);
    end procedure;

    procedure expect_addr(x : natural; msg : string) is
      variable lo, hi : natural;
    begin
      lda(RAMADDRL, lo); lda(RAMADDRH, hi);
      check(hi * 256 + lo = x mod 65536, msg & ": address " & integer'image(hi * 256 + lo) & ", not " & integer'image(x mod 65536));
    end procedure;

    procedure fill(start, n : natural; msg : string) is
    begin
      setaddr(start);
      for i in start to start + n - 1 loop sta(RAMDATAINC, pat(i mod 65536)); end loop;
      expect_addr(start + n, msg);
    end procedure;

    -- LDA $D287 / STA dst,X unrolled (9 cycles a byte), or LDA $D287 / LDA $D287 (4)
    procedure readback(start, n, gap : natural; msg : string) is
      variable x : natural;
    begin
      setaddr(start);
      for i in start to start + n - 1 loop
        lda(RAMDATAINC, x); idle(gap);
        check(x = pat(i mod 65536), msg & ": byte " & integer'image(i mod 65536) & " is " & integer'image(x));
      end loop;
      expect_addr(start + n, msg);
    end procedure;

    procedure all_reads(msg : string) is
    begin
      readback(16#0480#, 150, 5, msg & ", 9 cycles");
      readback(16#0400#, 100, 0, msg & ", 4 cycles");
      readback(NINTH + 16#2C0#, 100, 5, msg & ", ninth bits");
      if PART < 2 then readback(16#FFF0#, 32, 5, msg & ", wrap to 0"); end if;   -- $0000 is the copper's
      -- RAMDATA doesn't step
      setaddr(16#0410#);
      lda(RAMDATA, v); lda(RAMDATA, w); check(v = pat(16#410#) and w = v, msg & ": RAMDATA");
      expect_addr(16#0410#, msg & ": RAMDATA");
      lda(RAMDATAINC, v); lda(RAMDATA, w);
      check(v = pat(16#410#) and w = pat(16#411#), msg & ": RAMDATA after RAMDATAINC");
    end procedure;

    procedure all_writes(msg : string) is
      variable x : natural;
    begin
      -- cc65's sample[7] = x
      for page in 0 to 1 loop
        x := 16#0A80# + page * (NINTH - 16#0800#);                       -- also in the ninth bits
        setaddr(x);
        for i in 0 to 63 loop sta_ind(RAMDATAINC, pat(i + 9), (i mod 8) * (i mod 3) * 4); end loop;
        expect_addr(x + 64, msg & ": STA (zp),Y");
        setaddr(x);
        for i in 0 to 63 loop
          lda(RAMDATAINC, v);
          check(v = pat(i + 9), msg & ": STA (zp),Y byte " & integer'image(i) & " is " & integer'image(v));
        end loop;
      end loop;
      -- change bytes in place
      setaddr(16#0AA0#);
      for i in 0 to 15 loop lda(RAMDATAINC, v); sta(RAMDATAINC, 255 - v); end loop;
      expect_addr(16#0AB0#, msg & ": in place");
      setaddr(16#0AA0#);
      for i in 0 to 15 loop
        lda(RAMDATAINC, v); check(v = 255 - pat(32 + i + 9), msg & ": in place, byte " & integer'image(i));
      end loop;
      -- a new address after a read: the write goes there
      setaddr(16#0B20#); lda(RAMDATAINC, v);
      setaddr(16#0B40#); sta(RAMDATAINC, 16#5A#); expect_addr(16#0B41#, msg & ": read, new address, write");
      setaddr(16#0B40#); lda(RAMDATAINC, v); check(v = 16#5A#, msg & ": read, new address, write");
    end procedure;
  begin
    idle(20);
    for i in 0 to 7 loop cycle(false, 16#10# * (i mod 2), false, 0, v); end loop;   -- A4 moves: stereo is detected
    fill(16#0400#, 300, "fill"); fill(NINTH + 16#2C0#, 100, "fill, ninth bits");
    if PART < 3 then fill(16#FFF0#, 32, "fill, wrap"); end if;
    if PART = 0 then
      all_reads("alone"); all_writes("alone");

      -- the sample engine restricted (RESTRICT bit 4): the 6502 gets POKEY 1 there, and the address stays
      setaddr(16#0410#); lda(RAMDATAINC, v);
      sta(16#0C#, 16#3F#); sta(16#17#, 16#2F#);
      lda(RAMDATAINC, v); lda(RAMDATAINC, v); sta(RAMDATAINC, 0);
      sta(16#17#, 16#3F#); sta(16#0C#, 0);
      expect_addr(16#0411#, "restricted");
    end if;

    if PART > 0 then     -- four 8-bit sample channels at a high rate, from a page of the ninth bits
      for ch in 1 to 4 loop
        sta(16#88#, ch); sta(16#89#, 0); sta(16#8A#, choose(16#A0#, 16#E8#)); sta(16#8B#, 255); sta(16#8C#, 0);
        sta(16#8D#, 7 + ch); sta(16#8E#, 0); sta(16#8F#, 0);
      end loop;
      sta(16#93#, 16#F0#); sta(16#90#, 15);
    end if;

    if PART = 1 or PART = 3 then
      all_reads("samples"); all_writes("samples");
    end if;

    if PART = 2 then
      file_open(prog, "background.txt", read_mode);
      setaddr(16#0200#);
      while not endfile(prog) loop readline(prog, l); read(l, tmp); sta(RAMDATAINC, tmp); end loop;
      sta(16#95#, 1); sta(16#96#, 0); sta(16#97#, 2); sta(16#9D#, 0); sta(16#98#, 0);
      setaddr(16#0410#); idle(1000); expect_addr(16#0410#, "copper reads of RAMDATAINC");
      lda(16#98#, v); check(v = 1, "the copper's thread runs");
      setaddr(16#E001#); lda(RAMDATA, v); check(v < 256, "the copper's STORE of RAMADDRL");
      all_reads("samples and copper"); all_writes("samples and copper");
      lda(16#98#, v); check(v = 1, "the copper's thread still runs");
    end if;

    if errors = 0 then report "PART " & integer'image(PART) & " PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    std.env.finish;
  end process;
end architecture;
