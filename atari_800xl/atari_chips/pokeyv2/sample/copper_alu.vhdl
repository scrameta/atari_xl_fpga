---------------------------------------------------------------------------
-- The copper's arithmetic: LDA, ADD, SUB, RSUB (one adder), INC, DJNZ and MUL
--
-- op is the instruction (copper.vhdl has the list). x is the operand: #x or Rn.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity copper_alu is
  port (
    clk      : in  std_logic;

    op       : in  std_logic_vector(7 downto 0);
    acc      : in  unsigned(7 downto 0);
    c        : in  std_logic;
    x        : in  unsigned(7 downto 0);
    rn       : in  unsigned(7 downto 0);              -- a register's value, for INC, DJNZ, MUL

    result   : out unsigned(7 downto 0);              -- LDA, ADD, SUB, RSUB: the new ACC
    c_out    : out std_logic;                         -- ... and C
    rn_step  : out unsigned(7 downto 0);              -- INC: Rn + 1, DJNZ: Rn - 1
    product  : out unsigned(15 downto 0)              -- MUL: ACC * Rn, a clock after them
  );
end entity;

architecture vhdl of copper_alu is
  signal a, b     : unsigned(7 downto 0);             -- the adder's inputs, one inverted to subtract
  signal subtract : std_logic;                        -- carry in 1, and C is a borrow, the inverted carry
  signal sum      : unsigned(9 downto 0);             -- carry out, sum, and the carry in's bit
  signal step     : unsigned(7 downto 0);

  signal product_reg, product_next : unsigned(15 downto 0) := (others => '0');
begin
  -- free-running and without a reset, so that the register can be the DSP block's own
  process (clk)
  begin
    if rising_edge(clk) then
      product_reg <= product_next;
    end if;
  end process;

  product_next <= acc * rn;
  product <= product_reg;

  -- op(2) is 1 to subtract (SUB $C4/C5, RSUB $C6/C7), 0 to add (ADD $C2/C3)
  subtract <= op(2);
  a   <= not acc when op(2) = '1' and op(1) = '1' else acc;    -- RSUB: x - ACC
  b   <= not x   when op(2) = '1' and op(1) = '0' else x;      -- SUB: ACC - x
  sum <= ('0' & a & '1') + ('0' & b & subtract);

  process (op, x, c, sum, subtract)
  begin
    result <= sum(8 downto 1);
    c_out  <= sum(9) xor subtract;
    if op(2 downto 1) = "00" then                              -- LDA
      result <= x;
      c_out  <= c;
    end if;
  end process;

  step    <= x"01" when op(1) = '1' else x"FF";                -- INC $CB, DJNZ $F8
  rn_step <= rn + step;
end architecture;
