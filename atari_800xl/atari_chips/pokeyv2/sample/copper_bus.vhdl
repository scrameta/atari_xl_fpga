---------------------------------------------------------------------------
-- The copper's side of the chip register bus: the I/O address, which addresses it may reach,
-- and the byte read
--
-- The address with its check, and the byte read, are registered: neither the address adder nor
-- the device read mux reaches the sequencer in the same clock.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity copper_bus is
  port (
    clk       : in  std_logic;
    reset_n   : in  std_logic;

    area_en   : in  std_logic_vector(8 downto 0);     -- chips present and not restricted, see copper.vhdl

    -- sequencer
    base      : in  unsigned(7 downto 0);
    io        : in  unsigned(7 downto 0);
    check     : in  std_logic;                        -- the clock in which allowed is looked at
    request   : in  std_logic;                        -- held until bus_ack
    allowed   : out std_logic;                        -- base + io may be reached; a clock after them
    rdata     : out std_logic_vector(7 downto 0);     -- the last byte read, 0 if it wasn't allowed

    -- chip registers
    bus_req   : out std_logic;
    bus_addr  : out std_logic_vector(7 downto 0);
    bus_ack   : in  std_logic;
    bus_rdata : in  std_logic_vector(7 downto 0)
  );
end entity;

architecture vhdl of copper_bus is
  signal addr_reg, addr_next       : unsigned(7 downto 0) := (others => '0');
  signal allowed_reg, allowed_next : std_logic := '0';
  signal rdata_reg, rdata_next     : std_logic_vector(7 downto 0) := (others => '0');
begin
  process (clk, reset_n)
  begin
    if reset_n = '0' then
      null;                                           -- data only, set before each use
    elsif rising_edge(clk) then
      addr_reg    <= addr_next;
      allowed_reg <= allowed_next;
      rdata_reg   <= rdata_next;
    end if;
  end process;

  addr_next <= base + io;

  process (addr_next, area_en)
  begin
    case to_integer(addr_next(7 downto 4)) is
      when 0      => allowed_next <= '1';             -- POKEY 1
      when 1      => allowed_next <= area_en(0);
      when 2      => allowed_next <= area_en(1);
      when 3      => allowed_next <= area_en(2);
      when 4 | 5  => allowed_next <= area_en(3);
      when 6 | 7  => allowed_next <= area_en(4);
      when 8 | 9  => allowed_next <= area_en(5);
      when 10     => allowed_next <= area_en(6);
      when 11     => allowed_next <= area_en(7);
      when 12     => allowed_next <= area_en(8);
      when others => allowed_next <= '0';             -- $D0-$FF reserved
    end case;
    if addr_next = x"0C" or addr_next = x"1C" then    -- CONFIG
      allowed_next <= '0';
    end if;
    if addr_next >= x"95" and addr_next <= x"9F" then -- the copper's registers
      allowed_next <= '0';
    end if;
  end process;

  process (rdata_reg, request, bus_ack, bus_rdata, check, allowed_reg)
  begin
    rdata_next <= rdata_reg;
    if request = '1' and bus_ack = '1' then
      rdata_next <= bus_rdata;
    elsif check = '1' and allowed_reg = '0' then
      rdata_next <= (others => '0');
    end if;
  end process;

  allowed  <= allowed_reg;
  rdata    <= rdata_reg;
  bus_req  <= request;
  bus_addr <= std_logic_vector(addr_reg);
end architecture;
