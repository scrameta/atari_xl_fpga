---------------------------------------------------------------------------
-- The state of the copper's 8 threads: running, ready (not waiting for a tick) and stopped by an
-- error, and which one is next
--
-- The sequencer changes one thread at a time, the 6502 stops any of them.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity copper_threads is
  port (
    clk        : in  std_logic;
    reset_n    : in  std_logic;

    -- sequencer: a change to one thread, at most one of start, stop, fail and suspend
    thread     : in  unsigned(2 downto 0);
    start      : in  std_logic;                       -- running and ready, its error cleared
    stop       : in  std_logic;
    fail       : in  std_logic;                       -- stopped with its error flag set
    suspend    : in  std_logic;                       -- not ready: waits for its ticks
    resume     : in  std_logic;                       -- ready

    -- 6502
    kill       : in  std_logic_vector(7 downto 0);    -- stop these, on top of a change this clock
    stop_all   : in  std_logic;                       -- ... or all, and clear the errors

    running    : out std_logic_vector(7 downto 0);
    ready      : out std_logic_vector(7 downto 0);
    error      : out std_logic_vector(7 downto 0);

    -- round robin
    last       : in  unsigned(2 downto 0);            -- the thread that ran last
    pick       : out unsigned(2 downto 0);            -- the next one that is running and ready
    pick_valid : out std_logic                        -- ... if there is one
  );
end entity;

architecture vhdl of copper_threads is
  signal running_reg, running_next : std_logic_vector(7 downto 0) := (others => '0');
  signal ready_reg, ready_next     : std_logic_vector(7 downto 0) := (others => '0');
  signal error_reg, error_next     : std_logic_vector(7 downto 0) := (others => '0');
begin
  process (clk, reset_n)
  begin
    if reset_n = '0' then
      running_reg <= (others => '0');
      ready_reg   <= (others => '0');
      error_reg   <= (others => '0');
    elsif rising_edge(clk) then
      running_reg <= running_next;
      ready_reg   <= ready_next;
      error_reg   <= error_next;
    end if;
  end process;

  process (running_reg, ready_reg, error_reg, thread, start, stop, fail, suspend, resume, kill, stop_all)
  begin
    running_next <= running_reg and not kill;
    ready_next   <= ready_reg and not kill;
    error_next   <= error_reg;

    for i in 0 to 7 loop
      if thread = i then
        if start = '1' then
          running_next(i) <= not kill(i);
          error_next(i)   <= '0';
        end if;
        if stop = '1' or fail = '1' then
          running_next(i) <= '0';
        end if;
        if fail = '1' then
          error_next(i) <= '1';
        end if;

        if stop = '1' or fail = '1' or suspend = '1' then
          ready_next(i) <= '0';
        end if;
        if start = '1' or resume = '1' then
          ready_next(i) <= not kill(i);
        end if;
      end if;
    end loop;

    if stop_all = '1' then
      running_next <= (others => '0');
      ready_next   <= (others => '0');
      error_next   <= (others => '0');
    end if;
  end process;

  -- the first after last, last itself at the end
  process (running_reg, ready_reg, last)
    variable t : unsigned(2 downto 0);
  begin
    pick       <= last;
    pick_valid <= '0';
    for i in 8 downto 1 loop
      t := last + to_unsigned(i mod 8, 3);
      if running_reg(to_integer(t)) = '1' and ready_reg(to_integer(t)) = '1' then
        pick       <= t;
        pick_valid <= '1';
      end if;
    end loop;
  end process;

  running <= running_reg;
  ready   <= ready_reg;
  error   <= error_reg;
end architecture;
