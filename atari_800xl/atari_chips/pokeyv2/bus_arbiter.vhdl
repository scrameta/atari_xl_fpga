---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use work.CommonFunctions.all;

-- Arbitrate the CPU (6502, or 6510 on sidmax) and the copper for the device bus (ADDR, WRITE_DATA,
-- WRITE_N, REQUEST).
-- The CPU always wins and owns the bus for its request cycle and the one after, where
-- slave_timing_6502 takes its read data (CPU_ACK): by then a RAMDATA read's byte has come
-- from the sample RAM. The copper gets any other cycle. A copper access is one cycle, acked at
-- once: device read data is combinational from ADDR, so it is valid with the ack.
-- A copper write to AMY's command registers ($D2C0-$D2C3) waits while AMY's FIFO is full,
-- so it is never dropped (the copper holds its request until the ack).
-- The sample RAM takes no access while it finishes a write (SAMPLE_RAM_BUSY), and a copper write can
-- start in the clock before a CPU access. So a CPU access to RAMDATA or RAMDATAINC ($D286/$D287)
-- waits until it is done: 1 clock, or up to 8 for a page in the RAMs' ninth bits.
-- A CPU write to RAMDATAINC after a read of it waits 1 clock too, while the read's step of the
-- address is undone (sample/top.vhdl).
-- Without the copper the CPU's address and write data go straight to the device bus. Gating them for a
-- master that isn't there costs logic in every register behind it.
ENTITY bus_arbiter IS
GENERIC
(
	enable_sample : integer := 0;
	enable_copper : integer := 0
);
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- CPU
	CPU_REQUEST : IN STD_LOGIC;                           -- one clock, from the bus
	CPU_ADDR : IN STD_LOGIC_VECTOR(7 downto 0);
	CPU_WRITE_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	CPU_WRITE_N : IN STD_LOGIC;
	CPU_ACK : OUT STD_LOGIC;                              -- the clock after the access: read data is taken then

	-- copper
	COPPER_REQUEST : IN STD_LOGIC;                        -- held until COPPER_ACK
	COPPER_ADDR : IN STD_LOGIC_VECTOR(7 downto 0);
	COPPER_WRITE_DATA : IN STD_LOGIC_VECTOR(7 downto 0);
	COPPER_WRITE_ENABLE : IN STD_LOGIC;
	COPPER_ACK : OUT STD_LOGIC;                           -- the copper has the device bus this cycle

	-- reasons to wait
	AMY_FULL : IN STD_LOGIC;
	SAMPLE_VISIBLE : IN STD_LOGIC;                        -- the sample engine isn't restricted
	SAMPLE_RAM_BUSY : IN STD_LOGIC;
	SAMPLE_READ_STEPPED : IN STD_LOGIC;                   -- a read of RAMDATAINC made the last step of its address
	SAMPLE_STEP_BACK : OUT STD_LOGIC;                     -- undo that step, before a CPU write to RAMDATAINC

	-- device bus
	REQUEST : OUT STD_LOGIC;
	ADDR : OUT STD_LOGIC_VECTOR(7 downto 0);
	WRITE_DATA : OUT STD_LOGIC_VECTOR(7 downto 0);
	WRITE_N : OUT STD_LOGIC
);
END bus_arbiter;

ARCHITECTURE vhdl OF bus_arbiter IS
	signal cpu_after_reg : std_logic;
	signal cpu_after_next : std_logic;
	signal cpu_pending_reg : std_logic;                   -- a request waits for the sample RAM
	signal cpu_pending_next : std_logic;

	signal cpu_wants_bus : std_logic;
	signal cpu_wait : std_logic;
	signal cpu_access : std_logic;
	signal cpu_has_bus : std_logic;
	signal copper_access : std_logic;
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			cpu_after_reg <= '0';
			cpu_pending_reg <= '0';
		elsif (clk'event and clk='1') then
			cpu_after_reg <= cpu_after_next;
			cpu_pending_reg <= cpu_pending_next;
		end if;
	end process;

	-- next state
	cpu_after_next <= cpu_access;
	cpu_pending_next <= cpu_wants_bus and cpu_wait;

	-- CPU
	cpu_wants_bus <= CPU_REQUEST or cpu_pending_reg;

	cpu_wait <= (SAMPLE_RAM_BUSY or (SAMPLE_READ_STEPPED and CPU_ADDR(0) and not(CPU_WRITE_N))) and SAMPLE_VISIBLE
		when enable_sample=1 and CPU_ADDR(7 downto 1)="1000011" else '0';

	cpu_access <= cpu_wants_bus and not(cpu_wait);
	cpu_has_bus <= cpu_access or cpu_after_reg;

	-- copper
	copper_on : if enable_copper=1 generate
		copper_access <= COPPER_REQUEST and not(cpu_access) and not(cpu_after_reg) and
			not(AMY_FULL and COPPER_WRITE_ENABLE and to_sl(COPPER_ADDR(7 downto 2)="110000"));

		ADDR <= CPU_ADDR when cpu_has_bus='1' else COPPER_ADDR;
		WRITE_DATA <= CPU_WRITE_DATA when cpu_has_bus='1' else COPPER_WRITE_DATA;
		WRITE_N <= CPU_WRITE_N when cpu_has_bus='1' else not(COPPER_WRITE_ENABLE);
	end generate copper_on;

	copper_off : if enable_copper=0 generate
		copper_access <= '0';

		ADDR <= CPU_ADDR;
		WRITE_DATA <= CPU_WRITE_DATA;
		WRITE_N <= CPU_WRITE_N;
	end generate copper_off;

	-- output
	CPU_ACK <= cpu_after_reg;
	COPPER_ACK <= copper_access;

	SAMPLE_STEP_BACK <= cpu_wants_bus and SAMPLE_READ_STEPPED and not(CPU_WRITE_N) and SAMPLE_VISIBLE
		when enable_sample=1 and CPU_ADDR="10000111" else '0';

	REQUEST <= cpu_access or copper_access;

END vhdl;
