---------------------------------------------------------------------------
-- The copper's registers as the 6502 sees them ($D295-$D29E), with the latch for a thread start
-- and the signal flags
--
-- The registers are described in copper.vhdl.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity copper_host is
  port (
    clk          : in  std_logic;
    reset_n      : in  std_logic;

    cpu_we       : in  std_logic;                     -- one clock per 6502 write
    cpu_addr     : in  std_logic_vector(4 downto 0);  -- $D280 + n
    cpu_di       : in  std_logic_vector(7 downto 0);
    cpu_do       : out std_logic_vector(7 downto 0);  -- 0 outside the copper's registers

    -- settings
    run          : out std_logic;
    ms           : out std_logic;                     -- the period is in ms, not scanlines
    period       : out unsigned(15 downto 0);

    -- strobes, in the clock of the write
    sync         : out std_logic;                     -- a tick now
    restart      : out std_logic;                     -- SYNC or a CTICKH write: the period starts now
    stop_all     : out std_logic;
    kill         : out std_logic_vector(7 downto 0);  -- threads to stop

    -- the start latch
    start        : out std_logic;                     -- a start is waiting
    start_done   : in  std_logic;                     -- ... it has been served
    start_thread : out unsigned(2 downto 0);
    start_call   : out std_logic;
    start_pc     : out std_logic_vector(15 downto 0);
    start_base   : out std_logic_vector(7 downto 0);
    start_params : out unsigned(3 downto 0);          -- the number of parameters
    param_index  : in  unsigned(2 downto 0);
    param        : out std_logic_vector(7 downto 0);

    -- signal flags
    sig_set      : in  std_logic_vector(7 downto 0);
    sig_clear    : in  std_logic;                     -- clear all
    sig_any      : out std_logic;

    -- status, for reads
    frozen       : in  std_logic;
    running      : in  std_logic_vector(7 downto 0);
    error        : in  std_logic_vector(7 downto 0)
  );
end entity;

architecture vhdl of copper_host is
  type param_t is array (0 to 7) of std_logic_vector(7 downto 0);

  signal reg : natural range 0 to 15;                 -- register 0..9, 15 = not the copper's

  signal run_reg, run_next                   : std_logic := '0';
  signal ms_reg, ms_next                     : std_logic := '0';
  signal caddr_reg, caddr_next               : std_logic_vector(15 downto 0) := (others => '0');
  signal cbase_reg, cbase_next               : std_logic_vector(7 downto 0) := (others => '0');
  signal tickl_reg, tickl_next               : std_logic_vector(7 downto 0) := (others => '0');
  signal period_reg, period_next             : unsigned(15 downto 0) := (others => '0');
  signal param_count_reg, param_count_next   : unsigned(3 downto 0) := (others => '0');   -- CPARAMs written
  signal param_reg, param_next               : param_t := (others => (others => '0'));

  signal start_reg, start_next               : std_logic := '0';
  signal start_thread_reg, start_thread_next : unsigned(2 downto 0) := (others => '0');
  signal start_call_reg, start_call_next     : std_logic := '0';
  signal start_pc_reg, start_pc_next         : std_logic_vector(15 downto 0) := (others => '0');
  signal start_base_reg, start_base_next     : std_logic_vector(7 downto 0) := (others => '0');
  signal start_params_reg, start_params_next : unsigned(3 downto 0) := (others => '0');

  signal sig_reg, sig_next                   : std_logic_vector(7 downto 0) := (others => '0');
  signal sig_keep                            : std_logic_vector(7 downto 0);
  signal sync_i, stop_all_i                  : std_logic;
begin
  process (clk, reset_n)
  begin
    if reset_n = '0' then
      run_reg          <= '0';
      ms_reg           <= '0';
      caddr_reg        <= (others => '0');
      cbase_reg        <= (others => '0');
      tickl_reg        <= (others => '0');
      period_reg       <= (others => '0');
      param_count_reg  <= (others => '0');
      param_reg        <= (others => (others => '0'));
      start_reg        <= '0';
      start_thread_reg <= (others => '0');
      start_call_reg   <= '0';
      start_pc_reg     <= (others => '0');
      start_base_reg   <= (others => '0');
      start_params_reg <= (others => '0');
      sig_reg          <= (others => '0');
    elsif rising_edge(clk) then
      run_reg          <= run_next;
      ms_reg           <= ms_next;
      caddr_reg        <= caddr_next;
      cbase_reg        <= cbase_next;
      tickl_reg        <= tickl_next;
      period_reg       <= period_next;
      param_count_reg  <= param_count_next;
      param_reg        <= param_next;
      start_reg        <= start_next;
      start_thread_reg <= start_thread_next;
      start_call_reg   <= start_call_next;
      start_pc_reg     <= start_pc_next;
      start_base_reg   <= start_base_next;
      start_params_reg <= start_params_next;
      sig_reg          <= sig_next;
    end if;
  end process;

  reg <= to_integer(unsigned(cpu_addr)) - 21 when unsigned(cpu_addr) >= 21 and unsigned(cpu_addr) <= 30 else 15;

  -- strobes
  stop_all_i <= '1' when cpu_we = '1' and reg = 0 and cpu_di(1) = '1' else '0';
  sync_i     <= '1' when cpu_we = '1' and reg = 0 and cpu_di(2) = '1' else '0';
  restart    <= '1' when sync_i = '1' or (cpu_we = '1' and reg = 7) else '0';
  kill       <= cpu_di when cpu_we = '1' and reg = 4 else (others => '0');

  -- settings
  process (run_reg, ms_reg, caddr_reg, cbase_reg, tickl_reg, period_reg, cpu_we, reg, cpu_di)
  begin
    run_next    <= run_reg;
    ms_next     <= ms_reg;
    caddr_next  <= caddr_reg;
    cbase_next  <= cbase_reg;
    tickl_next  <= tickl_reg;
    period_next <= period_reg;

    if cpu_we = '1' then
      case reg is
        when 0 =>
          run_next <= cpu_di(0);
          ms_next  <= cpu_di(3);
        when 1 =>
          caddr_next(7 downto 0) <= cpu_di;
        when 2 =>
          caddr_next(15 downto 8) <= cpu_di;
        when 6 =>
          tickl_next <= cpu_di;
        when 7 =>
          period_next <= unsigned(cpu_di) & unsigned(tickl_reg);
        when 8 =>
          cbase_next <= cpu_di;
        when others =>
          null;
      end case;
    end if;
  end process;

  -- the start latch and the parameters
  process (start_reg, start_thread_reg, start_call_reg, start_pc_reg, start_base_reg, start_params_reg,
           param_count_reg, param_reg, caddr_reg, cbase_reg, cpu_we, reg, cpu_di, start_done, stop_all_i)
  begin
    start_next        <= start_reg;
    start_thread_next <= start_thread_reg;
    start_call_next   <= start_call_reg;
    start_pc_next     <= start_pc_reg;
    start_base_next   <= start_base_reg;
    start_params_next <= start_params_reg;
    param_count_next  <= param_count_reg;
    param_next        <= param_reg;

    if start_done = '1' then
      start_next <= '0';
    end if;

    if cpu_we = '1' and reg = 3 then                  -- CSTART
      start_next        <= '1';
      start_thread_next <= unsigned(cpu_di(2 downto 0));
      start_call_next   <= cpu_di(7);
      start_pc_next     <= caddr_reg;
      start_base_next   <= cbase_reg;
      start_params_next <= param_count_reg;
      param_count_next  <= (others => '0');
    end if;

    if cpu_we = '1' and reg = 9 and param_count_reg(3) = '0' then   -- CPARAM
      param_next(to_integer(param_count_reg(2 downto 0))) <= cpu_di;
      param_count_next <= param_count_reg + 1;
    end if;

    if stop_all_i = '1' then
      start_next       <= '0';
      param_count_next <= (others => '0');
    end if;
  end process;

  -- the signal flags: a SIGNAL in the clock of a clear isn't lost
  process (sig_reg, sig_keep, sig_set, sig_clear, cpu_we, reg, cpu_di, stop_all_i)
  begin
    sig_keep <= sig_reg;
    if cpu_we = '1' and reg = 5 then                  -- CSIG
      sig_keep <= sig_reg and not cpu_di;
    end if;
    if sig_clear = '1' then
      sig_keep <= (others => '0');
    end if;

    sig_next <= sig_keep or sig_set;
    if stop_all_i = '1' then
      sig_next <= (others => '0');
    end if;
  end process;

  -- reads
  process (reg, run_reg, ms_reg, frozen, start_reg, error, running, sig_reg)
  begin
    cpu_do <= (others => '0');
    case reg is
      when 0 =>
        cpu_do(0) <= run_reg;
        cpu_do(3) <= ms_reg;
        cpu_do(5) <= frozen;
        cpu_do(6) <= start_reg;
        if error /= x"00" then
          cpu_do(7) <= '1';
        end if;
      when 3 =>
        cpu_do <= running;
      when 4 =>
        cpu_do <= error;
      when 5 =>
        cpu_do <= sig_reg;
      when others =>
        null;
    end case;
  end process;

  run          <= run_reg;
  ms           <= ms_reg;
  period       <= period_reg;
  sync         <= sync_i;
  stop_all     <= stop_all_i;
  start        <= start_reg;
  start_thread <= start_thread_reg;
  start_call   <= start_call_reg;
  start_pc     <= start_pc_reg;
  start_base   <= start_base_reg;
  start_params <= start_params_reg;
  param        <= param_reg(to_integer(param_index));
  sig_any      <= '0' when sig_reg = x"00" else '1';
end architecture;
