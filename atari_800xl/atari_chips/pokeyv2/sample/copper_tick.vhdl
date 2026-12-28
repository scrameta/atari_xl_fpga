---------------------------------------------------------------------------
-- The copper's tick: counts scanlines or milliseconds up to the period
--
-- The 1 ms pulse comes from clk, so it is exact in PAL and NTSC, and AMY's chip clock (clk / 14)
-- keeps step with it: 4096 AMY clocks a ms.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity copper_tick is
  generic (
    DEFAULT_PERIOD : natural := 312;                  -- the period while it is set to 0
    CLK_PER_MS     : positive := 57344
  );
  port (
    clk      : in  std_logic;
    reset_n  : in  std_logic;

    tick_15k : in  std_logic;                         -- one pulse per scanline
    ms       : in  std_logic;                         -- 1: count ms, 0: scanlines
    period   : in  unsigned(15 downto 0);
    restart  : in  std_logic;                         -- the period starts now
    sync     : in  std_logic;                         -- a tick now

    pending  : out std_logic;                         -- a tick to be served
    take     : in  std_logic;                         -- ... it is
    count    : out unsigned(7 downto 0)               -- ticks served (LDA TICK)
  );
end entity;

architecture vhdl of copper_tick is
  signal msdiv_reg, msdiv_next     : unsigned(16 downto 0) := (others => '0');  -- clks left; bit 16: below 0, a ms is over
  signal pulse_reg, pulse_next     : std_logic := '0';                          -- the selected pulse
  signal div_reg, div_next         : unsigned(15 downto 0) := (others => '0');
  signal pending_reg, pending_next : std_logic := '0';
  signal count_reg, count_next     : unsigned(7 downto 0) := (others => '0');
  signal period_used               : unsigned(15 downto 0);
begin
  process (clk, reset_n)
  begin
    if reset_n = '0' then
      msdiv_reg   <= (others => '0');
      pulse_reg   <= '0';
      div_reg     <= (others => '0');
      pending_reg <= '0';
      count_reg   <= (others => '0');
    elsif rising_edge(clk) then
      msdiv_reg   <= msdiv_next;
      pulse_reg   <= pulse_next;
      div_reg     <= div_next;
      pending_reg <= pending_next;
      count_reg   <= count_next;
    end if;
  end process;

  msdiv_next <= to_unsigned(CLK_PER_MS - 2, 17) when msdiv_reg(16) = '1' or restart = '1' else msdiv_reg - 1;
  pulse_next <= '0' when restart = '1' else msdiv_reg(16) when ms = '1' else tick_15k;

  period_used <= to_unsigned(DEFAULT_PERIOD, 16) when period = 0 else period;

  process (div_reg, pending_reg, count_reg, pulse_reg, period_used, take, sync, restart)
  begin
    div_next     <= div_reg;
    pending_next <= pending_reg;
    count_next   <= count_reg;

    if pulse_reg = '1' then
      if div_reg + 1 = period_used then
        div_next     <= (others => '0');
        pending_next <= '1';
      else
        div_next <= div_reg + 1;
      end if;
    end if;

    if take = '1' then
      pending_next <= '0';
      count_next   <= count_reg + 1;
    end if;

    if sync = '1' then
      pending_next <= '1';
    end if;
    if restart = '1' then
      div_next <= (others => '0');
    end if;
  end process;

  pending <= pending_reg;
  count   <= count_reg;
end architecture;
