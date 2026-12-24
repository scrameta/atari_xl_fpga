-- flash_controller with CLK_SLOW clients at CLK/2, as in pokeymax.vhd: every request must
-- complete exactly once, for one CLK_SLOW clock, with its own data, and cause exactly one
-- flash access. The clients drop the request or present the next address in the clock they
-- see the complete. The flash model has the Avalon behaviour of altera_onchip_flash:
-- waitrequest partly from the falling edge, readdata only looked at with readdatavalid.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity flash is
  port (
    clock : in std_logic;
    avmm_csr_addr, avmm_csr_read : in std_logic;
    avmm_csr_writedata : in std_logic_vector(31 downto 0);
    avmm_csr_write : in std_logic;
    avmm_csr_readdata : out std_logic_vector(31 downto 0) := (others => '0');
    avmm_data_addr : in std_logic_vector(15 downto 0);
    avmm_data_read : in std_logic;
    avmm_data_writedata : in std_logic_vector(31 downto 0);
    avmm_data_write : in std_logic;
    avmm_data_readdata : out std_logic_vector(31 downto 0) := (others => 'X');
    avmm_data_waitrequest : out std_logic;
    avmm_data_readdatavalid : out std_logic := '0';
    avmm_data_burstcount : in std_logic_vector(1 downto 0);
    reset_n : in std_logic);
end entity;

architecture model of flash is
  type st_t is (idle, waiting, ending);
  signal st : st_t := idle;
  signal busy, busy_neg, wr : std_logic := '0';
  signal cnt : natural := 0;
  signal a : std_logic_vector(15 downto 0);
begin
  avmm_csr_readdata <= x"C5A0000" & "000" & avmm_csr_addr;
  avmm_data_waitrequest <= not reset_n or busy or busy_neg or
    ((avmm_data_read or avmm_data_write) and not to_x01(busy) and (not busy_neg)) when st = idle else
    not reset_n or busy or busy_neg;
  process (clock)
    variable s1, s2 : positive := 5;
    variable r : real;
  begin
    if falling_edge(clock) then busy_neg <= busy; end if;
    if rising_edge(clock) then
      avmm_data_readdatavalid <= '0';
      avmm_data_readdata <= (others => 'X');
      case st is
        when idle =>
          if avmm_data_read = '1' or avmm_data_write = '1' then
            assert not (avmm_data_read = '1' and avmm_data_write = '1') severity failure;
            uniform(s1, s2, r); cnt <= integer(floor(r * 6.0)) + 1;
            a <= avmm_data_addr; wr <= avmm_data_write;
            busy <= '1'; st <= waiting;
          end if;
        when waiting =>
          assert avmm_data_addr = a report "address moved" severity failure;
          if cnt = 0 then busy <= '0'; st <= ending; else cnt <= cnt - 1; end if;
        when ending =>
          -- waitrequest is low in the second half of this clock: the master drops its strobe
          if wr = '0' then
            avmm_data_readdatavalid <= '1';
            avmm_data_readdata <= not a & a;
          end if;
          st <= idle;
      end case;
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_flash_controller is
  generic (EN : std_logic_vector(8 downto 0) := "111111111"; NREQ : natural := 3000);
end entity;

architecture sim of tb_flash_controller is
  signal clk, clk_slow, reset_n, done : std_logic := '0';
  signal req, comp : std_logic_vector(8 downto 0) := (others => '0');
  type a_t is array (0 to 8) of std_logic_vector(15 downto 0);
  signal addr : a_t := (others => (others => '0'));
  signal cfg : std_logic_vector(8 downto 0) := (others => '0');   -- only bit 0 is used
  signal wn : std_logic_vector(8 downto 0) := (others => '1');
  signal q : std_logic_vector(31 downto 0);
  signal finished : std_logic_vector(8 downto 0) := not EN;
  type n_t is array (0 to 8) of natural;
  signal ncomp : n_t := (others => 0);
  signal phase : n_t := (others => 0);
  signal st : std_logic_vector(3 downto 0);
  signal acc, half0, half1 : natural := 0;
begin
  process
  begin
    while done = '0' loop                     -- CLK_SLOW rises with every other CLK
      clk <= '1'; clk_slow <= '1'; wait for 4 ns; clk <= '0'; wait for 4 ns;
      clk <= '1'; clk_slow <= '0'; wait for 4 ns; clk <= '0'; wait for 4 ns;
    end loop;
    wait;
  end process;
  reset_n <= '1' after 100 ns;

  dut: entity work.flash_controller
    generic map (addr_bits => 16, req_enable => EN)
    port map (CLK => clk, CLK_SLOW => clk_slow, RESET_N => reset_n,
      flash_req1_addr_config => cfg(0), flash_req1_data_in => x"12345678", flash_req1_write_n => wn(0),
      flash_req_request => req, flash_req_complete => open, flash_req_complete_slow => comp,
      flash_req1_addr => addr(0), flash_req2_addr => addr(1)(12 downto 0), flash_req3_addr => addr(2)(12 downto 0),
      flash_req4_addr => addr(3), flash_req5_addr => addr(4), flash_req6_addr => addr(5)(12 downto 0),
      flash_req7_addr => addr(6)(12 downto 0), flash_req8_addr => addr(7)(12 downto 0),
      flash_req9_addr => addr(8)(12 downto 0), flash_data_out => open, flash_data_out_slow => q);

  g: for i in 0 to 8 generate
    client: process (clk_slow)
      variable s1 : positive := 17 + i;
      variable s2 : positive := 1000 + i;
      variable r : real;
      variable gap, wait_n : natural := 0;
      variable a : std_logic_vector(15 downto 0);
    begin
      if rising_edge(clk_slow) and reset_n = '1' and EN(i) = '1' then
        assert comp(i) = '0' or req(i) = '1' report "complete without a request" severity failure;
        if req(i) = '1' then wait_n := wait_n + 1; end if;
        assert wait_n < 1000 report "request never completed" severity failure;
        if comp(i) = '1' then
          if i = 0 and wn(i) = '0' then null;
          elsif i = 0 and cfg(i) = '1' then
            assert q = x"C5A0000" & "000" & addr(0)(0) report "config data" severity failure;
          else
            assert q = not addr(i) & addr(i) report "data" severity failure;
          end if;
          ncomp(i) <= ncomp(i) + 1; wait_n := 0;
          uniform(s1, s2, r);
          if r < 0.5 then gap := 0; else gap := integer(floor(r * 20.0)) - 9; end if;
        elsif gap /= 0 then
          gap := gap - 1;
        end if;
        if req(i) = '0' or comp(i) = '1' then
          req(i) <= '0';
          if ncomp(i) >= NREQ then
            finished(i) <= '1';
          elsif gap = 0 then
            uniform(s1, s2, r);
            a := std_logic_vector(to_unsigned(integer(floor(r * 65536.0)), 16));
            if i /= 0 and i /= 3 and i /= 4 then a(15 downto 13) := "000"; end if;
            addr(i) <= a; req(i) <= '1';
            if i = 0 then
              uniform(s1, s2, r);
              cfg(i) <= '0'; wn(i) <= '1';
              if r < 0.3 then cfg(i) <= '1'; elsif r < 0.6 then wn(i) <= '0'; end if;
            end if;
          end if;
        end if;
      end if;
    end process;
  end generate;

  st <= << signal dut.state_reg : std_logic_vector(3 downto 0) >>;
  process (clk)
  begin
    if rising_edge(clk) and reset_n = '1' then
      if st = "0001" or st = "0010" then acc <= acc + 1; end if;       -- one per access started
      if st = "0100" then                                              -- which CLK_SLOW half
        if clk_slow = '1' then half0 <= half0 + 1; else half1 <= half1 + 1; end if;
      end if;
    end if;
  end process;

  process
    variable n : natural := 0;
  begin
    wait until finished = "111111111";
    wait for 2 us;
    for i in 0 to 8 loop n := n + ncomp(i); end loop;
    assert acc = n report "accesses " & integer'image(acc) & ", completes " & integer'image(n) severity failure;
    assert half0 > 100 and half1 > 100 report "only one clock phase tested" severity failure;
    report "tb_flash_controller passed: " & integer'image(n) & " requests, ended in each half "
      & integer'image(half0) & "/" & integer'image(half1);
    done <= '1';
    wait;
  end process;
end architecture;
