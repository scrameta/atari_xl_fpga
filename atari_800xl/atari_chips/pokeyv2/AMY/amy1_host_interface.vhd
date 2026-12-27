-------------------------------------------------------------------------------
-- AMY1 host interface: the command register and registers A, B, C. See AMY1_SPEC.md 4.8.
--
--   addr   write             read
--   0      command (CMND)    FF
--   1      A (8 bits)        A
--   2      B (5 bits)        B (bits 7..5 read 1)
--   3      C (8 bits)        C
--
-- A synchronous port: we writes wdata at the clk edge; rdata is the addressed register.
-- A read command loads B and C from the envelope generator's read-back value (ld_rb,
-- ld_rc, at the end of the chip clock).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity amy1_host_interface is
  port (
    clk      : in  std_logic;
    ce       : in  std_logic;                     -- chip clock enable: read-back loads
    -- register port
    addr     : in  std_logic_vector(1 downto 0);
    we       : in  std_logic;
    wdata    : in  std_logic_vector(7 downto 0);
    rdata    : out std_logic_vector(7 downto 0);
    -- read-back
    ld_rb    : in  std_logic;
    ld_rc    : in  std_logic;
    readback : in  std_logic_vector(12 downto 0);
    -- registers
    cmnd     : out std_logic_vector(7 downto 0);
    cmd_wr   : out std_logic;                     -- the command register is being written
    reg_a    : out std_logic_vector(7 downto 0);
    reg_b    : out std_logic_vector(4 downto 0);
    reg_c    : out std_logic_vector(7 downto 0);
    reg_b7   : out std_logic                      -- Rev C: B bit 7 (proportional mode, §7.6)
  );
end entity;

architecture rtl of amy1_host_interface is

  signal cmnd_reg, cmnd_next : std_logic_vector(7 downto 0) := (others => '0');
  signal a_reg,    a_next    : std_logic_vector(7 downto 0) := (others => '0');
  signal b_reg,    b_next    : std_logic_vector(4 downto 0) := (others => '0');
  signal b7_reg,   b7_next   : std_logic := '0';
  signal c_reg,    c_next    : std_logic_vector(7 downto 0) := (others => '0');

begin

  process (clk)
  begin
    if rising_edge(clk) then
      cmnd_reg <= cmnd_next;
      a_reg    <= a_next;
      b_reg    <= b_next;
      b7_reg   <= b7_next;
      c_reg    <= c_next;
    end if;
  end process;

  process (cmnd_reg, a_reg, b_reg, b7_reg, c_reg, we, addr, wdata, ce, ld_rb, ld_rc, readback)
  begin
    cmnd_next <= cmnd_reg;
    a_next    <= a_reg;
    b_next    <= b_reg;
    b7_next   <= b7_reg;
    c_next    <= c_reg;

    -- register writes, on any clk
    if we = '1' then
      case addr is
        when "00" =>
          cmnd_next <= wdata;
        when "01" =>
          a_next <= wdata;
        when "10" =>
          b_next  <= wdata(4 downto 0);
          b7_next <= wdata(7);
        when others =>
          c_next <= wdata;
      end case;
    end if;

    -- the chip's read-back
    if ce = '1' and ld_rb = '1' then
      b_next <= readback(12 downto 8);
    end if;
    if ce = '1' and ld_rc = '1' then
      c_next <= readback(7 downto 0);
    end if;
  end process;

  with addr select rdata <=
    a_reg         when "01",
    "111" & b_reg when "10",
    c_reg         when "11",
    x"FF"         when others;

  cmnd   <= cmnd_reg;
  cmd_wr <= we when addr = "00" else '0';
  reg_a  <= a_reg;
  reg_b  <= b_reg;
  reg_c  <= c_reg;
  reg_b7 <= b7_reg;

end architecture;
