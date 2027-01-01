---------------------------------------------------------------------------
-- Standalone Quartus timing harness for cpu_65816 + cpu_cache on Cyclone V A4.
-- All external ports are registered at the boundary so TimeQuest measures the
-- real internal register-to-register Fmax of cpu_65816 + cpu_cache at 57.3 MHz.
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use work.sdram_pkg.all;

entity top_65816_cache is
	port (
		CLK           : in  std_logic;
		RESET_N       : in  std_logic;
		IRQ_N         : in  std_logic;
		NMI_N         : in  std_logic;
		HOLD          : in  std_logic;
		CLEAR         : in  std_logic;
		CACHED        : in  std_logic;
		MEMORY_ADDR   : in  std_logic_vector(24 downto 13);
		SLOW_READY    : in  std_logic;
		SLOW_DATA     : in  std_logic_vector(7 downto 0);
		SDRAM_READY   : in  std_logic;
		SDRAM_RVALID  : in  std_logic;
		SDRAM_RDATA   : in  std_logic_vector(31 downto 0);

		SLOW_REQUEST  : out std_logic;
		SDRAM_VALID   : out std_logic;
		SDRAM_WRITE   : out std_logic;
		SDRAM_ADDR    : out std_logic_vector(24 downto 2);
		SDRAM_DATA    : out std_logic_vector(31 downto 0);
		SDRAM_BE      : out std_logic_vector(3 downto 0);
		CPU_ADDR_OUT  : out std_logic_vector(23 downto 0);
		CPU_DATA_OUT  : out std_logic_vector(7 downto 0);
		CPU_RWB_OUT   : out std_logic
	);
end entity top_65816_cache;

architecture rtl of top_65816_cache is
	-- Registered boundary inputs
	signal reset_n_r      : std_logic;
	signal irq_n_r        : std_logic;
	signal nmi_n_r        : std_logic;
	signal hold_r         : std_logic;
	signal clear_r        : std_logic;
	signal cached_r       : std_logic;
	signal mem_addr_r     : std_logic_vector(24 downto 13);
	signal slow_ready_r   : std_logic;
	signal slow_data_r    : std_logic_vector(7 downto 0);
	signal sdram_rsp_r    : sdram_response_t;

	-- Core <-> cache internal wires
	signal cpu_addr       : std_logic_vector(23 downto 0);
	signal cpu_addr_next  : std_logic_vector(23 downto 0);
	signal cpu_d          : std_logic_vector(7 downto 0);
	signal cpu_q          : std_logic_vector(7 downto 0);
	signal cpu_rwb        : std_logic;
	signal cpu_vda        : std_logic;
	signal cpu_vpa        : std_logic;
	signal cpu_valid      : std_logic;
	signal cache_ready    : std_logic;
	signal slow_req_i     : std_logic;
	signal sdram_req_i    : sdram_request_t;
begin
	-- Input boundary registers
	process(CLK)
	begin
		if rising_edge(CLK) then
			reset_n_r <= RESET_N;
			irq_n_r <= IRQ_N;
			nmi_n_r <= NMI_N;
			hold_r <= HOLD;
			clear_r <= CLEAR;
			cached_r <= CACHED;
			mem_addr_r <= MEMORY_ADDR;
			slow_ready_r <= SLOW_READY;
			slow_data_r <= SLOW_DATA;
			sdram_rsp_r.ready <= SDRAM_READY;
			sdram_rsp_r.rvalid <= SDRAM_RVALID;
			sdram_rsp_r.rdata <= SDRAM_RDATA;
		end if;
	end process;

	cpu_valid <= cpu_vda or cpu_vpa;

	u_cpu : entity work.cpu_65816
		generic map (
			enable_abort     => false,
			enable_test_load => false
		)
		port map (
			clk           => CLK,
			reset_n       => reset_n_r,
			enable        => cache_ready,
			rdy_in        => '1',
			irq_n         => irq_n_r,
			nmi_n         => nmi_n_r,
			abort_n       => '1',
			d             => cpu_d,
			q             => cpu_q,
			addr          => cpu_addr,
			addr_next_out => cpu_addr_next,
			rwb           => cpu_rwb,
			vda           => cpu_vda,
			vpa           => cpu_vpa,
			vpb_n         => open,
			mlb_n         => open,
			e_out         => open,
			m_out         => open,
			x_out         => open,
			wait_n        => open,
			stopped       => open,
			debug_pc      => open,
			debug_pbr     => open,
			debug_dbr     => open,
			debug_a       => open,
			debug_x       => open,
			debug_y       => open,
			debug_s       => open,
			debug_d       => open,
			debug_p       => open,
			debug_e       => open,
			debug_opcode  => open
		);

	u_cache : entity work.cpu_cache
		port map (
			CLK          => CLK,
			RESET_N      => reset_n_r,
			ADDR_NEXT    => cpu_addr_next,
			ADDR         => cpu_addr,
			VALID        => cpu_valid,
			WRITE_N      => cpu_rwb,
			DATA_IN      => cpu_q,
			DATA_OUT     => cpu_d,
			READY        => cache_ready,
			HOLD         => hold_r,
			CLEAR        => clear_r,
			CACHED       => cached_r,
			MEMORY_ADDR  => mem_addr_r,
			SLOW_REQUEST => slow_req_i,
			SLOW_READY   => slow_ready_r,
			SLOW_DATA    => slow_data_r,
			REQ          => sdram_req_i,
			RSP          => sdram_rsp_r
		);

	-- Output boundary registers
	process(CLK)
	begin
		if rising_edge(CLK) then
			SLOW_REQUEST <= slow_req_i;
			SDRAM_VALID <= sdram_req_i.valid;
			SDRAM_WRITE <= sdram_req_i.write;
			SDRAM_ADDR <= sdram_req_i.addr;
			SDRAM_DATA <= sdram_req_i.data;
			SDRAM_BE <= sdram_req_i.be;
			CPU_ADDR_OUT <= cpu_addr;
			CPU_DATA_OUT <= cpu_q;
			CPU_RWB_OUT <= cpu_rwb;
		end if;
	end process;
end architecture rtl;
