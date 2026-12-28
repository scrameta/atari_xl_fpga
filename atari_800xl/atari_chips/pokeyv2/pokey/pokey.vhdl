---------------------------------------------------------------------------
-- (c) 2013 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Problem - UART on the DE1 does not have all pins connected. Need to use...

ENTITY pokey IS
GENERIC
(
	CUSTOM_KEYBOARD_SCAN : integer := 0; -- 0:drive from hsync-like, 1:otherwise custom increment signal, 2:remove!
	SIO_FIFO_DEPTH_LOG2 : natural := 0;   -- SIO receive FIFO: 2**n bytes (10 = one M9K), 0 = none
	SIO_RECEIVE : integer := 1            -- 0: nothing drives SIO_IN1 and SIO_CLOCKIN_IN, so no receive logic
);
PORT 
( 
	CLK : IN STD_LOGIC;
	ENABLE_179 :in std_logic;
	ADDR : IN STD_LOGIC_VECTOR(3 DOWNTO 0);
	DATA_IN : IN STD_LOGIC_VECTOR(7 DOWNTO 0);
	WR_EN : IN STD_LOGIC;
	
	RESET_N : IN STD_LOGIC;

	-- scanline enable for copper etc
	ENABLE_SCANLINE : out std_logic;
	
	-- keyboard interface
	keyboard_scan_enable : in std_logic := '0';
	keyboard_scan : out std_logic_vector(5 downto 0);
	keyboard_scan_update : out std_logic;
	keyboard_response : in std_logic_vector(1 downto 0);
	
	-- pots - go high as capacitor charges
	POT_IN : in std_logic_vector(7 downto 0);
	
	-- sio interface
	SIO_IN1 : IN std_logic;
	
	DATA_OUT : OUT STD_LOGIC_VECTOR(7 DOWNTO 0);
	
	CHANNEL_0_OUT : OUT STD_LOGIC_VECTOR(3 downto 0);
	CHANNEL_1_OUT : OUT STD_LOGIC_VECTOR(3 downto 0);
	CHANNEL_2_OUT : OUT STD_LOGIC_VECTOR(3 downto 0);
	CHANNEL_3_OUT : OUT STD_LOGIC_VECTOR(3 downto 0);
	
	IRQ_N_OUT : OUT std_logic;
	
	SIO_OUT1 : OUT std_logic;
	SIO_OUT2 : OUT std_logic;
	SIO_OUT3 : OUT std_logic;
	
	SIO_CLOCKIN_IN : IN std_logic := '1';
	SIO_CLOCKIN_OUT : OUT std_logic;
	SIO_CLOCKIN_OE : OUT std_logic;
	SIO_CLOCKOUT : OUT std_logic;
	
	POT_RESET : out std_logic;

	-- SIO receive FIFO (SIO_FIFO_DEPTH_LOG2 > 0), see sio_fifo_spec.md
	SERIN_POP : in std_logic := '0';                          -- one clock, after a completed read of SERIN
	SIO_FIFO_OFF : in std_logic := '0';                       -- saved setting: a change to 1 sets both borders to 0, to 0 sets them to $10
	SIO_EXT_WE : in std_logic := '0';                         -- write DATA_IN to FIFO register SIO_EXT_ADDR:
	SIO_EXT_ADDR : in std_logic_vector(2 downto 0) := "000";  --   0 command ($D20C), 1 SIOBORDER, 2 SIOCTL, 3 SIODIV, 4 SIOTHR
	SIO_EXT_DO : out std_logic_vector(7 downto 0)             -- read back of SIO_EXT_ADDR (1-4)
);
END pokey;

ARCHITECTURE vhdl OF pokey IS
	component synchronizer IS
	PORT 
	( 
		CLK : IN STD_LOGIC;
		RAW : IN STD_LOGIC;
		SYNC : OUT STD_LOGIC
	);
	END component;

	component syncreset_enable_divider IS
	generic(COUNT : natural := 1; RESETCOUNT : natural := 0);
	PORT 
	( 
		CLK : IN STD_LOGIC;
		syncreset : in std_logic;
		reset_n : in std_logic;
		ENABLE_IN : IN STD_LOGIC;
		
		ENABLE_OUT : OUT STD_LOGIC
	);
	END component;
	
	component pokey_poly_17_9 IS
	PORT 
	( 
		CLK : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;
		ENABLE : IN STD_LOGIC;
		SELECT_9_17 : IN STD_LOGIC; -- 9 high, 17 low
		INIT : IN STD_LOGIC;
		
		BIT_OUT : OUT STD_LOGIC;
		
		RAND_OUT : OUT std_logic_vector(7 downto 0)
	);
	END component;
	
	component pokey_poly_5 IS
	PORT 
	( 
		CLK : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;
		ENABLE : IN STD_LOGIC;
		INIT : IN STD_LOGIC;
		
		BIT_OUT : OUT STD_LOGIC
	);
	END component;
	
	component pokey_poly_4 IS
	PORT 
	( 
		CLK : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;
		ENABLE : IN STD_LOGIC;
		INIT : IN STD_LOGIC;
		
		BIT_OUT : OUT STD_LOGIC
	);
	END component;
	
	component pokey_countdown_timer IS
	generic(UNDERFLOW_DELAY : natural := 3);
	PORT 
	( 
		CLK : IN STD_LOGIC;
		ENABLE : IN STD_LOGIC;
		ENABLE_UNDERFLOW : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;
		
		WR_EN : IN STD_LOGIC;
		DATA_IN : IN STD_LOGIC_VECTOR(7 downto 0);

		DATA_OUT : OUT STD_LOGIC
	);
	END component;
	
	component pokey_noise_filter IS
	PORT 
	( 
		CLK : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;

		NOISE_SELECT : IN STD_LOGIC_VECTOR(2 downto 0);
			
		PULSE_IN : IN STD_LOGIC;

		NOISE_4 : IN STD_LOGIC;
		NOISE_5 : IN STD_LOGIC;
		NOISE_LARGE : IN STD_LOGIC;

		SYNC_RESET : IN STD_LOGIC;
		
		PULSE_OUT : OUT STD_LOGIC
	);
	END component;
	
	COMPONENT complete_address_decoder IS
	generic (width : natural := 1);
	PORT 
	( 
		addr_in : in std_logic_vector(width-1 downto 0);			
		addr_decoded : out std_logic_vector((2**width)-1 downto 0)
	);
	END component;
	
	component delay_line IS
	generic(COUNT : natural := 1);
	PORT 
	( 
		CLK : IN STD_LOGIC;
		SYNC_RESET : IN STD_LOGIC;
		DATA_IN : IN STD_LOGIC;
		ENABLE : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;
		
		DATA_OUT : OUT STD_LOGIC
	);
	END component;

	component latch_delay_line IS
	generic(COUNT : natural := 1);
	PORT 
	( 
		CLK : IN STD_LOGIC;
		SYNC_RESET : IN STD_LOGIC;
		DATA_IN : IN STD_LOGIC;
		ENABLE : IN STD_LOGIC;
		RESET_N : IN STD_LOGIC;
		
		DATA_OUT : OUT STD_LOGIC
	);
	END component;
	
	component pokey_keyboard_scanner is
	port
	(
		clk : in std_logic;
		reset_n : in std_logic;
		
		enable : in std_logic; -- typically hsync or equiv timing
		keyboard_response : in std_logic_vector(1 downto 0);
		debounce_disable : in std_logic;
		scan_enable : in std_logic;
		
		keyboard_scan : out std_logic_vector(5 downto 0);
		
		key_held : out std_logic;
		shift_held : out std_logic;
		keycode : out std_logic_vector(7 downto 0);
		other_key_irq : out std_logic;
		break_irq : out std_logic
	);
	end component;
	
	--signal enable_179 : std_logic;
	signal enable_64 : std_logic;
	signal enable_15 : std_logic;

	signal audf0_delayed_reg : std_logic_vector(7 downto 0);
	signal audf1_delayed_reg : std_logic_vector(7 downto 0);
	signal audf2_delayed_reg : std_logic_vector(7 downto 0);
	signal audf3_delayed_reg : std_logic_vector(7 downto 0);

	signal audctl_delayed_reg : std_logic_vector(7 downto 0);

	signal audf0_reg : std_logic_vector(7 downto 0);
	signal audc0_reg : std_logic_vector(7 downto 0);
	signal audf1_reg : std_logic_vector(7 downto 0);
	signal audc1_reg : std_logic_vector(7 downto 0);
	signal audf2_reg : std_logic_vector(7 downto 0);
	signal audc2_reg : std_logic_vector(7 downto 0);
	signal audf3_reg : std_logic_vector(7 downto 0);
	signal audc3_reg : std_logic_vector(7 downto 0);
	signal audctl_reg : std_logic_vector(7 downto 0);	
	signal audf0_next : std_logic_vector(7 downto 0);
	signal audc0_next : std_logic_vector(7 downto 0);
	signal audf1_next : std_logic_vector(7 downto 0);
	signal audc1_next : std_logic_vector(7 downto 0);
	signal audf2_next : std_logic_vector(7 downto 0);
	signal audc2_next : std_logic_vector(7 downto 0);
	signal audf3_next : std_logic_vector(7 downto 0);
	signal audc3_next : std_logic_vector(7 downto 0);
	signal audctl_next : std_logic_vector(7 downto 0);

	signal audf0_pulse_raw : std_logic;
	signal audf1_pulse_raw : std_logic;
	signal audf2_pulse_raw : std_logic;
	signal audf3_pulse_raw : std_logic;

	signal audf0_pulse : std_logic;
	signal audf1_pulse : std_logic;
	signal audf2_pulse : std_logic;
	signal audf3_pulse : std_logic;
	
	signal audf0_reload : std_logic;
	signal audf1_reload : std_logic;
	signal audf2_reload : std_logic;
	signal audf3_reload : std_logic;
	
	signal stimer_write : std_logic;
	signal stimer_write_delayed : std_logic;
	
	signal audf0_pulse_noise : std_logic;
	signal audf1_pulse_noise : std_logic;
	signal audf2_pulse_noise : std_logic;
	signal audf3_pulse_noise : std_logic;
	
	signal audf0_enable : std_logic;
	signal audf1_enable : std_logic;
	signal audf2_enable : std_logic;
	signal audf3_enable : std_logic;
	
	signal chan0_output_next : std_logic;
	signal chan1_output_next : std_logic;
	signal chan2_output_next : std_logic;
	signal chan3_output_next : std_logic;
	signal chan0_output_reg : std_logic;
	signal chan1_output_reg : std_logic;
	signal chan2_output_reg : std_logic;
	signal chan3_output_reg : std_logic;

	-- high-pass latch clocks: timer 3/4 pulses delayed (AHRM 5.3 "High-pass filter")
	constant HIGHPASS_CLOCK_DELAY : natural := 1;
	signal highpass0_clock : std_logic;
	signal highpass1_clock : std_logic;
	
	signal highpass0_next : std_logic;
	signal highpass1_next : std_logic;	
	signal highpass0_reg : std_logic;
	signal highpass1_reg : std_logic;
	
	signal volume_channel_0_next : std_logic_vector(3 downto 0);
	signal volume_channel_1_next : std_logic_vector(3 downto 0);
	signal volume_channel_2_next : std_logic_vector(3 downto 0);
	signal volume_channel_3_next : std_logic_vector(3 downto 0);
	signal volume_channel_0_reg : std_logic_vector(3 downto 0);
	signal volume_channel_1_reg : std_logic_vector(3 downto 0);
	signal volume_channel_2_reg : std_logic_vector(3 downto 0);
	signal volume_channel_3_reg : std_logic_vector(3 downto 0);
	
	signal addr_decoded : std_logic_vector(15 downto 0);
	
	signal noise_4 : std_logic;
	signal noise_5 : std_logic;
	signal noise_large : std_logic;
	signal noise_4_next : std_logic_vector(2 downto 0);
	signal noise_4_reg : std_logic_vector(2 downto 0);
	signal noise_5_next : std_logic_vector(2 downto 0);
	signal noise_5_reg : std_logic_vector(2 downto 0);
	signal noise_large_next : std_logic_vector(2 downto 0);
	signal noise_large_reg : std_logic_vector(2 downto 0);

	signal rand_out : std_logic_vector(7 downto 0); -- snoop part of the shift reg
	
	signal initmode : std_logic;
	
	signal irqen_next : std_logic_vector(7 downto 0);
	signal irqen_reg : std_logic_vector(7 downto 0);

	signal irqst_next : std_logic_vector(7 downto 0);
	signal irqst_reg : std_logic_vector(7 downto 0);
	
	signal irq_n_next : std_logic;
	signal irq_n_reg : std_logic; -- for output
	
	-- serial ports!
	signal serial_ip_ready_interrupt : std_logic;
	signal serial_ip_framing_next : std_logic;
	signal serial_ip_framing_reg : std_logic;
	signal serial_ip_overrun_next : std_logic;
	signal serial_ip_overrun_reg : std_logic;
	signal serial_op_needed_interrupt : std_logic;
	signal serial_op_needed_interrupt_delayed_next : std_logic_vector(1 downto 0);
	signal serial_op_needed_interrupt_delayed_reg : std_logic_vector(1 downto 0);
	
	signal skctl_next : std_logic_vector(7 downto 0);
	signal skctl_reg : std_logic_vector(7 downto 0);
	
	signal serin_shift_next : std_logic_vector(9 downto 0);
	signal serin_shift_reg : std_logic_vector(9 downto 0);
	signal serin_next : std_logic_vector(7 downto 0);
	signal serin_reg : std_logic_vector(7 downto 0);
	signal serin_bitcount_next : std_logic_vector(3 downto 0);
	signal serin_bitcount_reg : std_logic_vector(3 downto 0);
	
	signal sio_in1_reg : std_logic;
	signal sio_in2_reg : std_logic;
	signal sio_clockin_in1_reg : std_logic;
	signal sio_in_next : std_logic;
	signal sio_in_reg : std_logic;
	
	signal sio_out_next : std_logic;
	signal sio_out_reg : std_logic;
	signal serial_out_next : std_logic;
	signal serial_out_reg : std_logic;
	
	signal serout_shift_next : std_logic_vector(9 downto 0);
	signal serout_shift_reg : std_logic_vector(9 downto 0);
	
	signal serout_holding_full_next : std_logic;
	signal serout_holding_full_reg : std_logic;
	signal serout_holding_next : std_logic_vector(7 downto 0);
	signal serout_holding_reg : std_logic_vector(7 downto 0);
	signal serout_holding_load : std_logic;

	signal serout_bitcount_next : std_logic_vector(3 downto 0);
	signal serout_bitcount_reg : std_logic_vector(3 downto 0);
	
	signal serout_active_next : std_logic;
	signal serout_active_reg : std_logic;
	
	signal serial_clock_reset : std_logic;
	signal serout_sync_reset : std_logic;
	signal skrest_write : std_logic;
	
	signal serout_enable : std_logic;
	signal serout_enable_delayed : std_logic;
	signal serin_enable : std_logic;
	signal serin_enable_delayed : std_logic;
	
	signal async_serial_reset : std_logic;
	signal waiting_for_start_bit : std_logic;
	
	signal serin_clock_next : std_logic;
	signal serin_clock_reg : std_logic;
	signal serin_clock_last_next : std_logic;
	signal serin_clock_last_reg : std_logic;

	signal serout_clock_next : std_logic;
	signal serout_clock_reg : std_logic;
	signal serout_clock_last_next : std_logic;
	signal serout_clock_last_reg : std_logic;
	
	signal twotone_reset : std_logic;
	signal twotone_reset_delayed : std_logic;
	signal twotone_next : std_logic;
	signal twotone_reg : std_logic;
	
	signal clock_next : std_logic;
	signal clock_reg : std_logic;
	signal clock_sync_next : std_logic;
	signal clock_sync_reg : std_logic;
	signal clock_input : std_logic;
	
	-- keyboard
	signal keyboard_overrun_next : std_logic;
	signal keyboard_overrun_reg : std_logic;
	
	signal shift_held : std_logic;
	signal break_irq : std_logic;
	signal key_held : std_logic;
	signal other_key_irq : std_logic;
	
	signal kbcode : std_logic_vector(7 downto 0);
	
	-- pots
	signal pot0_next : std_logic_vector(7 downto 0);
	signal pot0_reg : std_logic_vector(7 downto 0);
	signal pot1_next : std_logic_vector(7 downto 0);
	signal pot1_reg : std_logic_vector(7 downto 0);
	signal pot2_next : std_logic_vector(7 downto 0);
	signal pot2_reg : std_logic_vector(7 downto 0);
	signal pot3_next : std_logic_vector(7 downto 0);
	signal pot3_reg : std_logic_vector(7 downto 0);
	signal pot4_next : std_logic_vector(7 downto 0);
	signal pot4_reg : std_logic_vector(7 downto 0);
	signal pot5_next : std_logic_vector(7 downto 0);
	signal pot5_reg : std_logic_vector(7 downto 0);	
	signal pot6_next : std_logic_vector(7 downto 0);
	signal pot6_reg : std_logic_vector(7 downto 0);
	signal pot7_next : std_logic_vector(7 downto 0);
	signal pot7_reg : std_logic_vector(7 downto 0);	

	signal allpot_next : std_logic_vector(7 downto 0);
	signal allpot_reg : std_logic_vector(7 downto 0);	
	
	signal pot_counter_next : std_logic_vector(7 downto 0);
	signal pot_counter_reg : std_logic_vector(7 downto 0);
	
	signal potgo_write : std_logic;
	
	signal pot_reset_next : std_logic; -- '1' = no scan in progress
	signal pot_reset_reg : std_logic;

	signal potgo_pending_next : std_logic;
	signal potgo_pending_reg : std_logic;
	signal pot_stop_next : std_logic;
	signal pot_stop_reg : std_logic;
	signal pot_counter_prev_next : std_logic_vector(7 downto 0);
	signal pot_counter_prev_reg : std_logic_vector(7 downto 0);
	signal pot_updated_next : std_logic_vector(7 downto 0);
	signal pot_updated_reg : std_logic_vector(7 downto 0);

	-- SIO receive FIFO
	signal serin_enable_pokey : std_logic;            -- the POKEY timer clock for the receive shift register
	signal serout_enable_pokey : std_logic;
	signal serin_byte_done : std_logic;               -- a byte has just been received (same clock as the IRQ pulse)
	signal fifo_active : std_logic;                   -- the FIFO is in use (BASIC or FAST)
	signal fifo_empty : std_logic;
	signal fifo_full : std_logic;
	signal fifo_pop : std_logic;                      -- a read of SERIN takes the head byte
	signal fifo_head : std_logic_vector(8 downto 0);  -- framing error & byte
	signal fifo_irq : std_logic;                      -- IRQST bit 5 condition while the FIFO is in use
	signal fifo_level_vis : std_logic;                -- LEVEL readable at $D20B
	signal fifo_level_sat : std_logic_vector(7 downto 0);
	signal fast_rx : std_logic;
	signal fast_tx : std_logic;
	signal fast_pulse : std_logic;
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n = '0') then
			-- FIXME - Pokey does not have RESET - instead this is caused by 'init' sequence
			audf0_reg <= X"00";
			audc0_reg <= X"00";
			audf1_reg <= X"00";
			audc1_reg <= X"00";
			audf2_reg <= X"00";
			audc2_reg <= X"00";
			audf3_reg <= X"00";
			audc3_reg <= X"00";
			audctl_reg <= X"00";
			
			irqen_reg <= X"00";
			irqst_reg <= X"FF";
			irq_n_reg <= '1';
			
			skctl_reg <= X"00";
			
			highpass0_reg <= '0';
			highpass1_reg <= '0';
			
			chan0_output_reg <= '0';
			chan1_output_reg <= '0';
			chan2_output_reg <= '0';
			chan3_output_reg <= '0';


			volume_channel_0_reg <= (others=>'0');
			volume_channel_1_reg <= (others=>'0');
			volume_channel_2_reg <= (others=>'0');
			volume_channel_3_reg <= (others=>'0');
			
			serin_reg <= (others=>'0');
			serin_shift_reg <= (others=>'0');
			serin_bitcount_reg <= (others=>'0');
			serout_shift_reg <= (others=>'0');
			serout_holding_reg <= (others=>'0');
			serout_holding_full_reg <= '0';
			serout_active_reg <= '0';		
			sio_out_reg <= '1';
			serial_out_reg <= '1';
			
			serial_ip_framing_reg <= '0';
			serial_ip_overrun_reg <= '0';
			
			clock_reg <= '0';
			clock_sync_reg <= '0';
	
			keyboard_overrun_reg <= '0';
			
			serin_clock_reg <= '0';
			serin_clock_last_reg <= '0';
			serout_clock_reg <= '0';
			serout_clock_last_reg <= '0';
			
			twotone_reg <= '0';
			
			sio_in_reg <= '0';
			
			pot0_reg <= (others=>'0');
			pot1_reg <= (others=>'0');
			pot2_reg <= (others=>'0');
			pot3_reg <= (others=>'0');
			pot4_reg <= (others=>'0');
			pot5_reg <= (others=>'0');
			pot6_reg <= (others=>'0');
			pot7_reg <= (others=>'0');

			allpot_reg <= (others=>'1');
			
			pot_counter_reg <= (others=>'0');
			
			pot_reset_reg <= '1';
			potgo_pending_reg <= '0';
			pot_stop_reg <= '0';
			pot_counter_prev_reg <= (others=>'0');
			pot_updated_reg <= (others=>'0');

			noise_4_reg <= (others=>'0');
			noise_5_reg <= (others=>'0');
			noise_large_reg <= (others=>'0');

			serial_op_needed_interrupt_delayed_reg <= (others=>'0');
			
		elsif (clk'event and clk='1') then			
			audf0_reg <= audf0_next;
			audc0_reg <= audc0_next;
			audf1_reg <= audf1_next;
			audc1_reg <= audc1_next;
			audf2_reg <= audf2_next;
			audc2_reg <= audc2_next;
			audf3_reg <= audf3_next;
			audc3_reg <= audc3_next;
			audctl_reg <= audctl_next;
			
			irqen_reg <= irqen_next;
			irqst_reg <= irqst_next;
			irq_n_reg <= irq_n_next;
			
			skctl_reg <= skctl_next;
			
			highpass0_reg <= highpass0_next;
			highpass1_reg <= highpass1_next;
			
			chan0_output_reg <= chan0_output_next;
			chan1_output_reg <= chan1_output_next;
			chan2_output_reg <= chan2_output_next;
			chan3_output_reg <= chan3_output_next;

			
			volume_channel_0_reg<= volume_channel_0_next;
			volume_channel_1_reg<= volume_channel_1_next;
			volume_channel_2_reg<= volume_channel_2_next;
			volume_channel_3_reg<= volume_channel_3_next;
			
			serin_reg <= serin_next;
			serin_shift_reg <= serin_shift_next;
			serin_bitcount_reg <= serin_bitcount_next;
			serout_shift_reg <= serout_shift_next;
			serout_bitcount_reg <= serout_bitcount_next;
			
			serout_holding_reg<=serout_holding_next;
			serout_holding_full_reg<=serout_holding_full_next;
			serout_active_reg <= serout_active_next;
			
			sio_out_reg <= sio_out_next;
			serial_out_reg <= serial_out_next;
			
			serial_ip_framing_reg <= serial_ip_framing_next;
			serial_ip_overrun_reg <= serial_ip_overrun_next;
			
			clock_reg <= clock_next;
			clock_sync_reg <= clock_sync_next;
			
			keyboard_overrun_reg <= keyboard_overrun_next;
			
			serin_clock_reg <= serin_clock_next;
			serin_clock_last_reg <= serin_clock_last_next;
			serout_clock_reg <= serout_clock_next;
			serout_clock_last_reg <= serout_clock_last_next;
			
			twotone_reg <= twotone_next;
			
			sio_in_reg <= sio_in_next;
			
			pot0_reg <= pot0_next;
			pot1_reg <= pot1_next;
			pot2_reg <= pot2_next;
			pot3_reg <= pot3_next;
			pot4_reg <= pot4_next;
			pot5_reg <= pot5_next;
			pot6_reg <= pot6_next;
			pot7_reg <= pot7_next;

			allpot_reg <= allpot_next;
			
			pot_counter_reg <= pot_counter_next;
			
			pot_reset_reg <= pot_reset_next;
			potgo_pending_reg <= potgo_pending_next;
			pot_stop_reg <= pot_stop_next;
			pot_counter_prev_reg <= pot_counter_prev_next;
			pot_updated_reg <= pot_updated_next;

			noise_4_reg <= noise_4_next;
			noise_5_reg <= noise_5_next;
			noise_large_reg <= noise_large_next;

			serial_op_needed_interrupt_delayed_reg <= serial_op_needed_interrupt_delayed_next;
		end if;
	end process;
	
	-- decode address
	decode_addr1 : complete_address_decoder
		generic map(width=>4)
		port map (addr_in=>addr, addr_decoded=>addr_decoded);
	
	-- clock selection
	process(enable_64,enable_15,enable_179,audctl_delayed_reg,audf0_pulse,audf2_pulse)
	begin
		audf0_enable <= enable_64;
		audf1_enable <= enable_64;
		audf2_enable <= enable_64;
		audf3_enable <= enable_64;		
		
		if (audctl_delayed_reg(0) = '1') then
			audf0_enable <= enable_15;
			audf1_enable <= enable_15;
			audf2_enable <= enable_15;
			audf3_enable <= enable_15;
		end if;

		if (audctl_delayed_reg(6) = '1') then
			audf0_enable <= enable_179;
		end if;
		
		if (audctl_delayed_reg(5) = '1') then
			audf2_enable <= enable_179;
		end if;
		
		if(audctl_delayed_reg(4) = '1') then
			audf1_enable <= audf0_pulse;
		end if;
		
		if(audctl_delayed_reg(3) = '1') then
			audf3_enable <= audf2_pulse;
		end if;
	end process;

	audf0_delay : entity work.wide_delay_line
		generic map (COUNT=>1, WIDTH=>8)
		port map(clk=>clk,sync_reset=>'0',data_in=>audf0_reg(7 downto 0),enable=>enable_179,reset_n=>reset_n,data_out=>audf0_delayed_reg(7 downto 0));	
	audf1_delay : entity work.wide_delay_line
		generic map (COUNT=>1, WIDTH=>8)
		port map(clk=>clk,sync_reset=>'0',data_in=>audf1_reg(7 downto 0),enable=>enable_179,reset_n=>reset_n,data_out=>audf1_delayed_reg(7 downto 0));	
	audf2_delay : entity work.wide_delay_line
		generic map (COUNT=>1, WIDTH=>8)
		port map(clk=>clk,sync_reset=>'0',data_in=>audf2_reg(7 downto 0),enable=>enable_179,reset_n=>reset_n,data_out=>audf2_delayed_reg(7 downto 0));	
	audf3_delay : entity work.wide_delay_line
		generic map (COUNT=>1, WIDTH=>8)
		port map(clk=>clk,sync_reset=>'0',data_in=>audf3_reg(7 downto 0),enable=>enable_179,reset_n=>reset_n,data_out=>audf3_delayed_reg(7 downto 0));	
	audctl_delay : entity work.wide_delay_line
		generic map (COUNT=>1, WIDTH=>8)
		port map(clk=>clk,sync_reset=>'0',data_in=>audctl_reg(7 downto 0),enable=>enable_179,reset_n=>reset_n,data_out=>audctl_delayed_reg(7 downto 0));	
	
	-- Instantiate timers
	timer0 : pokey_countdown_timer
		generic map (UNDERFLOW_DELAY=>3)
		port map(clk=>clk,enable=>audf0_enable,enable_underflow=>enable_179,reset_n=>reset_n,wr_en=>audf0_reload,data_in=>audf0_delayed_reg,DATA_OUT=>audf0_pulse_raw);
	timer1 : pokey_countdown_timer
		generic map (UNDERFLOW_DELAY=>3)
		port map(clk=>clk,enable=>audf1_enable,enable_underflow=>enable_179,reset_n=>reset_n,wr_en=>audf1_reload,data_in=>audf1_delayed_reg,DATA_OUT=>audf1_pulse_raw);
	timer2 : pokey_countdown_timer
		generic map (UNDERFLOW_DELAY=>3)
		port map(clk=>clk,enable=>audf2_enable,enable_underflow=>enable_179,reset_n=>reset_n,wr_en=>audf2_reload,data_in=>audf2_delayed_reg,DATA_OUT=>audf2_pulse_raw);
	timer3 : pokey_countdown_timer
		generic map (UNDERFLOW_DELAY=>3)
		port map(clk=>clk,enable=>audf3_enable,enable_underflow=>enable_179,reset_n=>reset_n,wr_en=>audf3_reload,data_in=>audf3_delayed_reg,DATA_OUT=>audf3_pulse_raw);		
		
	-- Timer reloading
	process (audctl_delayed_reg, audf0_pulse_raw, audf1_pulse_raw, audf2_pulse_raw, audf3_pulse_raw, stimer_write_delayed, async_serial_reset, twotone_reset_delayed)
	begin
		audf0_reload <= ((not(audctl_delayed_reg(4)) and audf0_pulse_raw)) or (audctl_delayed_reg(4) and audf1_pulse_raw) or stimer_write_delayed or twotone_reset_delayed;
		audf1_reload <= audf1_pulse_raw or stimer_write_delayed or twotone_reset_delayed;
		audf2_reload <= ((not(audctl_delayed_reg(3)) and audf2_pulse_raw)) or (audctl_delayed_reg(3) and audf3_pulse_raw) or stimer_write_delayed or async_serial_reset;
		audf3_reload <= audf3_pulse_raw or stimer_write_delayed or async_serial_reset;
	end process;

	audf0_pulse <= audf0_pulse_raw and not(twotone_reset_delayed) and not(stimer_write_delayed);
	audf1_pulse <= audf1_pulse_raw and not(twotone_reset_delayed) and not(stimer_write_delayed);
	audf2_pulse <= audf2_pulse_raw and not(async_serial_reset) and not(stimer_write_delayed);
	audf3_pulse <= audf3_pulse_raw and not(async_serial_reset) and not(stimer_write_delayed);

	twotone_del : latch_delay_line
		generic map (count=>2)
		port map (clk=>clk, sync_reset=>'0',data_in=>twotone_reset, enable=>enable_179, reset_n=>reset_n, data_out=>twotone_reset_delayed);
--	twotone_reset_delayed <= twotone_reset;
	
	-- Writes to registers
	process(data_in,wr_en,addr_decoded,audf0_reg,audc0_reg,audf1_reg,audc1_reg,audf2_reg,audc2_reg,audf3_reg,audc3_reg,audf0_enable,audf1_enable,audf2_enable,audf3_enable,audctl_reg, irqen_reg, skctl_reg, serout_holding_reg)
	begin
		audf0_next <= audf0_reg;
		audc0_next <= audc0_reg;
		audf1_next <= audf1_reg;
		audc1_next <= audc1_reg;
		audf2_next <= audf2_reg;
		audc2_next <= audc2_reg;
		audf3_next <= audf3_reg;
		audc3_next <= audc3_reg;
		audctl_next <= audctl_reg;		
		
		irqen_next <= irqen_reg;
		skctl_next <= skctl_reg;
		
		stimer_write <= '0';
		
		serout_holding_load <= '0';
		serout_holding_next <= serout_holding_reg;
		
		serial_clock_reset <= '0';
		skrest_write <= '0';
		potgo_write <= '0';
		
		if (wr_en = '1') then
			if(addr_decoded(0) = '1') then
				audf0_next <= data_in;
			end if;
			
			if(addr_decoded(1) = '1') then
				audc0_next <= data_in;
			end if;
			
			if(addr_decoded(2) = '1') then
				audf1_next <= data_in;
			end if;

			if(addr_decoded(3) = '1') then
				audc1_next <= data_in;
			end if;
			
			if(addr_decoded(4) = '1') then
				audf2_next <= data_in;
			end if;

			if(addr_decoded(5) = '1') then
				audc2_next <= data_in;
			end if;
			
			if(addr_decoded(6) = '1') then
				audf3_next <= data_in;
			end if;		

			if(addr_decoded(7) = '1') then
				audc3_next <= data_in;
			end if;
			
			if(addr_decoded(8) = '1') then
				audctl_next <= data_in;
			end if;
			
			if (addr_decoded(9) = '1') then --STIMER
				stimer_write <= '1';
			end if;
			
			if (addr_decoded(10) = '1') then -- skrest - resets the serial input problems - overflow etc
				skrest_write <= '1';
			end if;

			if (addr_decoded(11) = '1') then -- POTGO - start POT scan
				potgo_write <= '1';
			end if;
			
			if (addr_decoded(13) = '1') then --SEROUT								
				serout_holding_next <= data_in;
				serout_holding_load <= '1';
			end if;
			
			if (addr_decoded(14) = '1') then --IRQEN
				irqen_next <= data_in;
			end if;

			if (addr_decoded(15) = '1') then --SKCTL
				skctl_next <= data_in;

				-- Selecting external clocks (%000) resets only the serial clock
				-- flip-flops, not the shift registers or state machines (AHRM 5.6
				-- "Serial port reset"; die: R on the timer 2/4 divide-by-2 latches).
				-- The state machines are reset by init mode instead (see initmode).
				if (data_in(6 downto 4)="000") then
					serial_clock_reset <= '1';
				end if;
			end if;	
	
		end if;
	end process;
	
	-- Read from registers
	process(addr_decoded,kbcode,RAND_OUT,IRQST_REG,key_held,shift_held,sio_in_reg,serin_reg,keyboard_overrun_reg, serial_ip_framing_reg, serial_ip_overrun_reg, waiting_for_start_bit, pot_in, pot0_reg, pot1_reg, pot2_reg, pot3_reg, pot4_reg, pot5_reg, pot6_reg, pot7_reg, allpot_reg, pot_updated_reg, pot_counter_prev_reg, fifo_level_vis, fifo_level_sat, fifo_active, fifo_empty, fifo_head)
	begin
		data_out <= X"FF";

		if(addr_decoded(0) = '1') then --POT0
			data_out <= pot0_reg;
			if (pot_updated_reg(0) = '1') then -- live counter: old AND new
				data_out <= pot0_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(1) = '1') then --POT1
			data_out <= pot1_reg;
			if (pot_updated_reg(1) = '1') then -- live counter: old AND new
				data_out <= pot1_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(2) = '1') then --POT2
			data_out <= pot2_reg;
			if (pot_updated_reg(2) = '1') then -- live counter: old AND new
				data_out <= pot2_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(3) = '1') then --POT3
			data_out <= pot3_reg;
			if (pot_updated_reg(3) = '1') then -- live counter: old AND new
				data_out <= pot3_reg and pot_counter_prev_reg;
			end if;
		end if;
		
		if(addr_decoded(4) = '1') then --POT4
			data_out <= pot4_reg;
			if (pot_updated_reg(4) = '1') then -- live counter: old AND new
				data_out <= pot4_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(5) = '1') then --POT5
			data_out <= pot5_reg;
			if (pot_updated_reg(5) = '1') then -- live counter: old AND new
				data_out <= pot5_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(6) = '1') then --POT6
			data_out <= pot6_reg;
			if (pot_updated_reg(6) = '1') then -- live counter: old AND new
				data_out <= pot6_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(7) = '1') then --POT7
			data_out <= pot7_reg;
			if (pot_updated_reg(7) = '1') then -- live counter: old AND new
				data_out <= pot7_reg and pot_counter_prev_reg;
			end if;
		end if;

		if(addr_decoded(8) = '1') then --ALLPOT
			data_out <= allpot_reg;
		end if;
		
		if(addr_decoded(9) = '1') then --KBCODE
			data_out <= kbcode;
		end if;
		
		if(addr_decoded(10) = '1') then -- RANDOM
			data_out <= RAND_OUT;
		end if;

		if (addr_decoded(11) = '1' and fifo_level_vis = '1') then -- LEVEL (SIO FIFO, FAST mode option)
			data_out <= fifo_level_sat;
		end if;

		if (addr_decoded(13) = '1') then --SERIN			
			data_out <= serin_reg;
			if (fifo_active = '1' and fifo_empty = '0') then
				data_out <= fifo_head(7 downto 0);
			end if;
		end if;
		
		if (addr_decoded(14) = '1') then --IRQST - bits set to low when irq
			data_out <= IRQST_REG;
			--break_irq_n & other_key_irq_n & serial_ip_irq_n & serial_op_irq_n & serial_trans_irq_n & timer3_irq_n & timer_1_irq_n & timer_0_irq_n
		end if;		

		if (addr_decoded(15) = '1') then --SKSTAT
			data_out <= not(serial_ip_framing_reg)&not(keyboard_overrun_reg)&not(serial_ip_overrun_reg)&sio_in_reg&not(shift_held)&not(key_held)&waiting_for_start_bit&"1";
		end if;		
		
	end process;
	
	-- Fire interrupts
	process (irqen_reg, irqst_reg, audf0_pulse, audf1_pulse, audf3_pulse, other_key_irq, serial_ip_ready_interrupt, serout_active_reg, serial_op_needed_interrupt, serial_op_needed_interrupt_delayed_reg, break_irq, enable_179, fifo_active, fifo_irq)
	begin
		serial_op_needed_interrupt_delayed_next <= serial_op_needed_interrupt_delayed_reg;
		if (enable_179='1') then
			serial_op_needed_interrupt_delayed_next(1)<=serial_op_needed_interrupt_delayed_reg(0);
			serial_op_needed_interrupt_delayed_next(0)<='0';
		end if;
		if (serial_op_needed_interrupt ='1') then
			serial_op_needed_interrupt_delayed_next(0)<='1';
		end if;

		-- clear interrupts
		irqst_next <= irqst_reg or not(irqen_reg);
				
		irq_n_next <= '0';

		if ((irqst_reg or "0000"&not(irqen_reg(3))&"000") = X"FF") then
			irq_n_next <= '1';
		end if;
	
		-- set interrupts
		if (audf0_pulse = '1') then
			irqst_next(0) <= not(irqen_reg(0));
		end if;

		if (audf1_pulse = '1') then
			irqst_next(1) <= not(irqen_reg(1));
		end if;

		if (audf3_pulse = '1') then
			irqst_next(2) <= not(irqen_reg(2));
		end if;
		
		if (other_key_irq = '1') then
			irqst_next(6) <= not(irqen_reg(6));			
		end if;
		
		if (break_irq = '1') then
			irqst_next(7) <= not(irqen_reg(7));			
		end if;		
	
		if (serial_ip_ready_interrupt = '1') then
			irqst_next(5) <= not(irqen_reg(5));
		end if;

		-- SIO FIFO: bit 5 follows the FIFO live (not latched), so the OS dispatcher's
		-- ack-then-read leaves no spurious IRQ and the next byte's IRQ follows at once
		if (fifo_active = '1') then
			irqst_next(5) <= not(irqen_reg(5) and fifo_irq);
		end if;
		
		irqst_next(3) <= serout_active_reg;
		
		if (serial_op_needed_interrupt_delayed_reg(1) = '1') then
			irqst_next(4) <= not(irqen_reg(4));
		end if;
		
	end process;
	
	-- Instantiate delay for stimer reload_request
	stimer_delay : latch_delay_line
		generic map (count=>3)
		port map (clk=>clk, sync_reset=>'0',data_in=>stimer_write, enable=>enable_179, reset_n=>reset_n, data_out=>stimer_write_delayed);
		
	--stimer_write_delayed <= stimer_write;
	
	-- Instantiate audio noise filters
	pokey_noise_filter0 : pokey_noise_filter
		port map(clk=>clk,reset_n=>reset_n,noise_select=>audc0_reg(7 downto 5),pulse_in=>audf0_pulse,pulse_out=>audf0_pulse_noise,noise_4=>noise_4,noise_5=>noise_5,noise_large=>noise_large, sync_reset=>stimer_write_delayed);
	pokey_noise_filter1 : pokey_noise_filter
		port map(clk=>clk,reset_n=>reset_n,noise_select=>audc1_reg(7 downto 5),pulse_in=>audf1_pulse,pulse_out=>audf1_pulse_noise,noise_4=>noise_4_reg(0),noise_5=>noise_5_reg(0),noise_large=>noise_large_reg(0), sync_reset=>stimer_write_delayed);
	pokey_noise_filter2 : pokey_noise_filter
		port map(clk=>clk,reset_n=>reset_n,noise_select=>audc2_reg(7 downto 5),pulse_in=>audf2_pulse,pulse_out=>audf2_pulse_noise,noise_4=>noise_4_reg(1),noise_5=>noise_5_reg(1),noise_large=>noise_large_reg(1), sync_reset=>stimer_write_delayed);
	pokey_noise_filter3 : pokey_noise_filter
		port map(clk=>clk,reset_n=>reset_n,noise_select=>audc3_reg(7 downto 5),pulse_in=>audf3_pulse,pulse_out=>audf3_pulse_noise,noise_4=>noise_4_reg(2),noise_5=>noise_5_reg(2),noise_large=>noise_large_reg(2), sync_reset=>stimer_write_delayed);
	
	-- Audio output stage
	-- (toggling now handled in the noise filter - the subtlety on when to toggle and when to sample is important)
	chan0_output_next <= audf0_pulse_noise;
	chan1_output_next <= audf1_pulse_noise;
	chan2_output_next <= audf2_pulse_noise;
	chan3_output_next <= audf3_pulse_noise;
	
	-- High pass filters
	process(audctl_delayed_reg,highpass0_clock,highpass1_clock,chan0_output_reg, chan1_output_reg, chan2_output_reg, chan3_output_reg, highpass0_reg, highpass1_reg)
	begin
		highpass0_next <= highpass0_reg;
		highpass1_next <= highpass1_reg;
		
		if (audctl_delayed_reg(2) = '1') then
			if (highpass0_clock = '1') then
				highpass0_next <= chan0_output_reg;
			end if;
		else
			highpass0_next <= '1';
		end if;
		
		if (audctl_delayed_reg(1) = '1') then
			if (highpass1_clock = '1') then
				highpass1_next <= chan1_output_reg;
			end if;
		else
			highpass1_next <= '1';
		end if;
		
	end process;

	-- The high-pass latch is clocked from the high channel's timer through a longer
	-- path than the low channel's own output: AHRM gives ~1.5 cycles from the high
	-- channel's clock to the XOR, so channels 1 and 3 synchronised with ch3 two
	-- cycles ahead give a half-cycle pulse. With high-pass off, ch1/2 and ch3/4
	-- outputs have the same timing (synchronised ch1+ch3 cancel); the die has no
	-- clocked stage between the ch1/2 output node and the DAC.
	highpass0_clock_delay : delay_line
		generic map (count=>HIGHPASS_CLOCK_DELAY)
		port map (clk=>clk, sync_reset=>'0', data_in=>audf2_pulse, enable=>enable_179, reset_n=>reset_n, data_out=>highpass0_clock);
	highpass1_clock_delay : delay_line
		generic map (count=>HIGHPASS_CLOCK_DELAY)
		port map (clk=>clk, sync_reset=>'0', data_in=>audf3_pulse, enable=>enable_179, reset_n=>reset_n, data_out=>highpass1_clock);
	
	-- Instantiate key pokey clocks
	-- ~1.79MHz - from 25MHz/14
	-- ~64KHz - from 1.79MHz/28
	-- ~15KHz - from 1.79MHz/114
	--enable_179_div : enable_divider
	--	generic map (COUNT=>14)
	--	port map(clk=>clk,reset_n=>reset_n,enable_in=>'1',enable_out=>enable_179);		
		
	-- resetcount 6/33
	enable_64_div : syncreset_enable_divider
		generic map (COUNT=>28,RESETCOUNT=>7) -- 28-22
		port map(clk=>clk,syncreset=>initmode,reset_n=>reset_n,enable_in=>enable_179,enable_out=>enable_64);
		
	enable_15_div : syncreset_enable_divider
		generic map (COUNT=>114,RESETCOUNT=>34) -- 114-81
		port map(clk=>clk,syncreset=>initmode,reset_n=>reset_n,enable_in=>enable_179,enable_out=>enable_15);
		
	-- Instantiate pokey noise circuits (lfsr)
	initmode <= skctl_next(1) nor skctl_next(0);
	poly_17_19_lfsr : pokey_poly_17_9
		port map(clk=>clk,reset_n=>reset_n,init=>initmode,enable=>enable_179,select_9_17=>audctl_delayed_reg(7),bit_out=>noise_large,rand_out=>rand_out);
		
	poly_5_lfsr : pokey_poly_5
		port map(clk=>clk,reset_n=>reset_n,init=>initmode,enable=>enable_179,bit_out=>noise_5);
		
	poly_4_lfsr : pokey_poly_4
		port map(clk=>clk,reset_n=>reset_n,init=>initmode,enable=>enable_179,bit_out=>noise_4);

	-- Delay between feeding noise between channels
	process(noise_large_reg, noise_5_reg, noise_4_reg, noise_large, noise_5, noise_4, enable_179)
	begin
		noise_large_next <= noise_large_reg;
		noise_5_next <= noise_5_reg;
		noise_4_next <= noise_4_reg;

		if (enable_179='1') then
			noise_large_next <= noise_large_reg(1 downto 0)&noise_large;
			noise_5_next <= noise_5_reg(1 downto 0)&noise_5;
			noise_4_next <= noise_4_reg(1 downto 0)&noise_4;
		end if;
	end process;
	
	--AUDIO_LEFT <= "000"&count_reg(15 downto 3);
	process(chan0_output_reg, chan1_output_reg, chan2_output_reg, chan3_output_reg, audc0_reg, audc1_reg, audc2_reg, audc3_reg, highpass0_reg, highpass1_reg)
	begin
		volume_channel_0_next <= "0000";
		volume_channel_1_next <= "0000";
		volume_channel_2_next <= "0000";
		volume_channel_3_next <= "0000";
			
		if (((chan0_output_reg xor highpass0_reg) or audc0_reg(4)) = '1') then
			volume_channel_0_next <= audc0_reg(3 downto 0);
		end if;
		
		if (((chan1_output_reg xor highpass1_reg) or audc1_reg(4)) = '1') then
			volume_channel_1_next <= audc1_reg(3 downto 0);
		end if;
		
		if ((chan2_output_reg or audc2_reg(4)) = '1') then
			volume_channel_2_next <= audc2_reg(3 downto 0);
		end if;
		
		if ((chan3_output_reg or audc3_reg(4)) = '1') then
			volume_channel_3_next <= audc3_reg(3 downto 0);
		end if;
		
	end process;
	
	-- serial port output	
	-- Serial clock pipeline. On the die the timer pulse directly clocks the
	-- divide-by-two flip-flops (Cell 2, Ld = Timer2/Timer4), and the clocked
	-- stages sit after them, in the edge detectors (sdoClock/sdiClock) and the
	-- state latches. STIMER only suppresses timer pulses that have not fired
	-- yet (reload12/34 on the timer output NOR); it does not reach these flip-flops
	-- or anything after them, so a pulse that has already fired still clocks the
	-- serial port. Only the %000 clock mode resets them (R input).
	-- Output: timer 2/4 pulse to shift register load (and IRQST bit 3) is one
	-- cycle; with two, Acid800 pokey_sertiming fails ("loaded too late").
	serout_sync_reset <= serial_clock_reset;
	serout_clock_delay : delay_line
		generic map (count=>1)
		port map (clk=>clk, sync_reset=>serout_sync_reset,data_in=>serout_enable, enable=>enable_179, reset_n=>reset_n, data_out=>serout_enable_pokey);

	serin_clock_delay : delay_line
		generic map (count=>5)
		port map (clk=>clk, sync_reset=>serout_sync_reset,data_in=>serin_enable, enable=>enable_179, reset_n=>reset_n, data_out=>serin_enable_pokey);

	-- SIO FIFO FAST mode: the fine divisor clocks the shift registers instead (no 1.79 MHz grid)
	serin_enable_delayed <= fast_pulse when fast_rx = '1' else serin_enable_pokey;
	serout_enable_delayed <= fast_pulse when fast_tx = '1' else serout_enable_pokey;
		
	
	process(serout_enable_delayed, skctl_reg, serout_active_reg, serout_clock_last_reg,serout_clock_reg, serout_holding_load, serout_holding_reg, serout_holding_full_reg, serout_shift_reg, serout_bitcount_reg, serial_out_reg, twotone_reg, audf0_pulse, audf1_pulse, serial_clock_reset, initmode)
	begin
		serout_clock_next <= serout_clock_reg;
		serout_clock_last_next <= serout_clock_reg;
	
		serout_shift_next <= serout_shift_reg;
		serout_bitcount_next <= serout_bitcount_reg;
		serout_holding_full_next <= serout_holding_full_reg;
		serout_active_next <= serout_active_reg;
		
		serial_out_next <= serial_out_reg; -- output from shift reg (if unchanged)
		sio_out_next <= serial_out_reg and not(skctl_reg(7));

		-- two tone output
		twotone_next <= twotone_reg;
		twotone_reset <= '0';
		
		if ((audf1_pulse or (audf0_pulse and (serial_out_reg and not skctl_reg(7)))) = '1') then
			twotone_next <= not(twotone_reg);
			twotone_reset <= skctl_reg(3);
		end if;
		
		if (skctl_reg(3) = '1') then
			sio_out_next <= twotone_reg;
		end if;
		
		serial_op_needed_interrupt <= '0';		
		
		-- generate clock from enable signals
		if (serout_enable_delayed = '1') then
			serout_clock_next <= not(serout_clock_reg);
		end if;
		
		-- output bits over sio
		if (serout_clock_last_reg = '0' and serout_clock_reg = '1') then
			-- reload
			if (serout_bitcount_reg = X"0") then
				if (serout_holding_full_reg='1') then -- unless, more to send in holding reg?
					serout_bitcount_next <= X"9"; -- 10 bits to send, 9 more after this
					serout_shift_next <= '1'&serout_holding_reg&'0';
					serial_out_next <= '0'; -- start bit (serout_shift_reg(0) after this cycle)
					serout_holding_full_next <= '0';
					serial_op_needed_interrupt <= '1'; -- more data please!
					serout_active_next <= '1';
				else
					-- Idle: keep driving the last bit shifted out. After a complete
					-- byte that is the stop bit (1); after a byte interrupted by init
					-- mode it can be a 0 (AHRM 5.6 "Serial port reset").
					serout_active_next <= '0';
				end if;
			else
				serout_shift_next <= '0'&serout_shift_reg(9 downto 1); -- next
				serial_out_next <= serout_shift_reg(1); -- i.e. next serout_shift_reg(0)
				serout_bitcount_next <= std_logic_vector(unsigned(serout_bitcount_reg)-1);
			end if;
		end if;

		-- register to load has been written too, update our state to reflect that it is full
		if (serout_holding_load = '1') then
			serout_holding_full_next <= '1';
		end if;

		-- Two-tone divide-by-two is held at 0 while two-tone mode is off
		-- (AHRM 5.6 "Serial port reset"; die: NOR with /SKCTL3 in the toggle loop).
		if (skctl_reg(3) = '0') then
			twotone_next <= '0';
		end if;

		-- %000 serial clock mode: reset the clock flip-flops only.
		if (serial_clock_reset = '1') then
			serout_clock_next <= '0';
			serout_clock_last_next <= '0';
		end if;

		-- Init mode holds the output state machine and the SEROUT-valid flag in
		-- reset and stops the shifter, but does not change the bit currently
		-- driven on SIO DATA OUT (AHRM 5.1 "Initialization mode"; die: Init on
		-- the SDO state latch P input and on the SEROUT-valid NOR latch).
		if (initmode = '1') then
			serout_bitcount_next <= (others=>'0');
			serout_shift_next <= serout_shift_reg;
			serout_holding_full_next <= '0';
			serout_active_next <= '0';
			serial_out_next <= serial_out_reg;
			serial_op_needed_interrupt <= '0';
		end if;
	end process;
	
	-- serial port input
	sio_in1_synchronizer : synchronizer
		port map (clk=>clk, raw=>sio_in1, sync=>sio_in1_reg);	
	sio_in2_synchronizer : synchronizer
		port map (clk=>clk, raw=>sio_in1_reg, sync=>sio_in2_reg);	

	sio_clk1_synchronizer : synchronizer
		port map (clk=>clk, raw=>sio_clockin_in, sync=>sio_clockin_in1_reg);	

	sio_in_next <= sio_in2_reg when SIO_RECEIVE=1 else '1';
		
	waiting_for_start_bit <= '1' when serin_bitcount_reg = X"9" or SIO_RECEIVE=0 else '0';
	serin_byte_done <= serial_ip_ready_interrupt;
	process(serin_enable_delayed,serin_clock_last_reg,serin_clock_reg, sio_in_reg, serin_reg,serin_shift_reg, serin_bitcount_reg, serial_ip_overrun_reg, serial_ip_framing_reg, skrest_write, irqst_reg, skctl_reg, waiting_for_start_bit, serial_clock_reset, initmode, fifo_active, fifo_full, fifo_pop, fifo_head)
	begin
		serin_clock_next <= serin_clock_reg;
		serin_clock_last_next <= serin_clock_reg;
	
		serin_shift_next <= serin_shift_reg;
		serin_bitcount_next <= serin_bitcount_reg;
		serin_next <= serin_reg;
		
		serial_ip_overrun_next <= serial_ip_overrun_reg;
		serial_ip_framing_next <= serial_ip_framing_reg;
		serial_ip_ready_interrupt <= '0';
		
		async_serial_reset <= '0';
		
		-- generate clock from enable signals
		if (serin_enable_delayed = '1') then
			serin_clock_next <= not(serin_clock_reg);
		end if;
		
		-- resync clock on receipt of start bit
		if ((skctl_reg(4) and sio_in_reg and waiting_for_start_bit)= '1') then
			async_serial_reset <= '1';
			serin_clock_next <= '1';
		end if;
		
		-- receive bits into shift reg		
		if (serin_clock_last_reg='1' and serin_clock_reg='0') then -- failing edge					
			if (((waiting_for_start_bit and not(sio_in_reg)) or not(waiting_for_start_bit))='1') then				
				serin_shift_next <= sio_in_reg&serin_shift_reg(9 downto 1);
			
				if (serin_bitcount_reg = X"0") then -- full byte
					serin_bitcount_next <= X"9"; -- next... no disable for serial input, always happening.
					
					-- irq to alert new data avilable
					serial_ip_ready_interrupt <= '1';

					if (fifo_active = '0') then
						serin_next <= serin_shift_reg(9 downto 2); -- not shifted yet

						-- flag up overrun
						if (irqst_reg(5) = '0') then -- if interrupt bit not cleared yet...
							serial_ip_overrun_next <= '1';
						end if;				
						
						-- flag up framing problem (stop bit is 1 - pull from sio since reg not yet shifted)
						if (sio_in_reg='0') then
							serial_ip_framing_next <= '1';
						end if;
					else
						-- SIO FIFO: the byte goes into the FIFO (sio_fifo block); overrun is a full
						-- FIFO, and a framing error is flagged when its byte is read
						if (fifo_full = '1') then
							serial_ip_overrun_next <= '1';
						end if;
					end if;
				else			
					serin_bitcount_next <= std_logic_vector(unsigned(serin_bitcount_reg)-1);
				end if;
			end if;
		end if;
		
		-- SIO FIFO: a read of SERIN takes the head byte; reading an empty FIFO then gives it again
		if (fifo_pop = '1') then
			serin_next <= fifo_head(7 downto 0);
			if (fifo_head(8) = '1') then
				serial_ip_framing_next <= '1';
			end if;
		end if;

		if (skrest_write = '1') then
			serial_ip_overrun_next <= '0';
			serial_ip_framing_next <= '0';
		end if;
		
		-- %000 serial clock mode: reset the clock flip-flop only. With it at 0 the
		-- input next samples after two input clocks (AHRM 5.6 "Serial port reset").
		if (serial_clock_reset = '1') then
			serin_clock_next <= '0';
			serin_clock_last_next <= '0';
		end if;

		-- Init mode holds the input state machine and shift register in reset
		-- (AHRM 5.1 "Initialization mode"; die: Init on the SI state latch P input).
		-- SERIN and the SKSTAT error flags are kept.
		if (initmode = '1') then
			serin_bitcount_next <= X"9"; -- i.e. waiting for start bit
			serin_shift_next <= (others=>'0');
			serin_next <= serin_reg;
			serial_ip_ready_interrupt <= '0';
			serial_ip_overrun_next <= serial_ip_overrun_reg and not(skrest_write);
			serial_ip_framing_next <= serial_ip_framing_reg and not(skrest_write);
		end if;

		-- With the input always 1 it waits for a start bit forever: the resync
		-- (async_serial_reset) is all that's left
		if (SIO_RECEIVE=0) then
			serin_clock_next <= '0';
			serin_clock_last_next <= '0';
			serin_bitcount_next <= (others=>'0');
			serin_shift_next <= (others=>'0');
			serin_next <= (others=>'0');
			serial_ip_ready_interrupt <= '0';
			serial_ip_overrun_next <= '0';
			serial_ip_framing_next <= '0';
		end if;
	end process;
	
	-- serial clocks
	process(sio_clockin_in1_reg,skctl_reg,clock_reg,clock_sync_reg,audf1_pulse,audf2_pulse,audf3_pulse,enable_179)
		variable clk_edge : std_logic;
	begin
		clock_next <= clock_reg;
		clock_sync_next <= clock_sync_reg;

		clk_edge := (not(clock_sync_reg) and clock_reg) or (clock_sync_reg and not(clock_reg));
		if (SIO_RECEIVE=0) then
			clk_edge := '0';
		end if;

		if (enable_179='1') then
			clock_next <= sio_clockin_in1_reg;
			clock_sync_next <= clock_reg;
		end if;
	
		serout_enable <= '0';
		serin_enable <= '0';
		clock_input <= '1'; -- when output, outputs channel 4
		
		case skctl_reg(6 downto 4) is
			when "000" =>
				serin_enable <= clk_edge;
				serout_enable <= clk_edge;
			when "001" =>
				serin_enable <= audf3_pulse;
				serout_enable <= clk_edge;
			when "010" =>
				serin_enable <= audf3_pulse;
				serout_enable <= audf3_pulse;
				clock_input <= '0';
			when "011" =>
				serin_enable <= audf3_pulse;
				serout_enable <= audf3_pulse;
			when "100" =>
				serin_enable <= clk_edge;
				serout_enable <= audf3_pulse;
			when "101" =>
				serin_enable <= audf3_pulse;
				serout_enable <= audf3_pulse;
			when "110" =>
				serin_enable <= audf3_pulse;
				serout_enable <= audf1_pulse;
				clock_input <= '0';
			when "111" =>			
				serin_enable <= audf3_pulse;
				serout_enable <= audf1_pulse;
			when others =>
				-- nop
		end case;
	end process;
	
	-- keyboard overrun (i.e. second key pressed before interrupt cleared)
	process(other_key_irq,keyboard_overrun_reg,skrest_write,irqst_reg)
	begin
		keyboard_overrun_next <= keyboard_overrun_reg;
		
		if (other_key_irq='1' and irqst_reg(6)='0') then
			keyboard_overrun_next <= '1';
		end if;
		
		if (skrest_write = '1') then
			keyboard_overrun_next <= '0';
		end if;
	end process;
	
	-- keyboard scan
gen_scan_off : if custom_keyboard_scan=2 generate
        key_held <= '0';
        shift_held <= '0';
        kbcode <= (others=>'1');
        other_key_irq <= '0';
        break_irq <= '0';
		  keyboard_scan <= (others=>'0');
end generate;

keyboard_scan_update <= skctl_reg(1) and enable_15;
gen_custom_scan : if custom_keyboard_scan=1 generate
	pokey_keyboard_scanner1 : pokey_keyboard_scanner
		port map (clk=>clk, reset_n=>reset_n, enable=>keyboard_scan_enable, keyboard_response=>keyboard_response, debounce_disable=>not(skctl_reg(0)), scan_enable=>skctl_reg(1), keyboard_scan=>keyboard_scan, key_held=>key_held, shift_held=>shift_held, keycode=>kbcode, other_key_irq=>other_key_irq, break_irq=>break_irq);
end generate;

gen_normal_scan : if custom_keyboard_scan=0 generate
	pokey_keyboard_scanner1 : pokey_keyboard_scanner
		port map (clk=>clk, reset_n=>reset_n, enable=>enable_15, keyboard_response=>keyboard_response, debounce_disable=>not(skctl_reg(0)), scan_enable=>skctl_reg(1), keyboard_scan=>keyboard_scan, key_held=>key_held, shift_held=>shift_held, keycode=>kbcode, other_key_irq=>other_key_irq, break_irq=>break_irq);
end generate;

	-- POT scan (AHRM 5.9; die: pot section, sheet 3)
	-- * POTGO clears the counter in the cycle after the write; it then counts on the
	--   15KHz keyboard clock, or every cycle in fast mode (SKCTL bit 2).
	-- * While a scan is active, each POTn follows the counter every cycle until its
	--   input reaches threshold (pot_in='1'); ALLPOT is (scan active AND below
	--   threshold), evaluated every cycle, so a bit can go back to 1.
	-- * The terminal count of 228 takes a cycle to detect: the scan stops two cycles
	--   after the counter reaches 228. In fast mode the counter overruns to 229 ($E5)
	--   first, and ALLPOT reads $00 from 231 cycles after the POTGO write.
	-- * A live POTn read on the cycle it changes returns old AND new (the
	--   "transitional" values in AHRM 5.9 "Reading live counters").
	-- * Dump transistors are on only in slow mode with no scan in progress.
	process(potgo_write, potgo_pending_reg, pot_reset_reg, pot_stop_reg, pot_counter_reg, pot_in, enable_15, enable_179, skctl_reg, pot0_reg, pot1_reg, pot2_reg, pot3_reg, pot4_reg, pot5_reg, pot6_reg, pot7_reg, pot_counter_prev_reg, pot_updated_reg)
		variable count : std_logic_vector(7 downto 0);
		variable latch : std_logic_vector(7 downto 0);
	begin
		pot0_next <= pot0_reg;
		pot1_next <= pot1_reg;
		pot2_next <= pot2_reg;
		pot3_next <= pot3_reg;
		pot4_next <= pot4_reg;
		pot5_next <= pot5_reg;
		pot6_next <= pot6_reg;
		pot7_next <= pot7_reg;

		pot_reset_next <= pot_reset_reg;
		pot_stop_next <= pot_stop_reg;
		potgo_pending_next <= potgo_pending_reg or potgo_write;
		pot_counter_next <= pot_counter_reg;
		pot_counter_prev_next <= pot_counter_prev_reg;
		pot_updated_next <= pot_updated_reg;

		count := pot_counter_reg;
		latch := (others=>'0');

		if (enable_179 = '1') then
			pot_counter_prev_next <= pot_counter_reg;
			pot_updated_next <= (others=>'0');

			if (potgo_pending_reg = '1') then
				-- counter cleared in the cycle after the POTGO write
				potgo_pending_next <= potgo_write;
				count := (others=>'0');
				pot_reset_next <= '0';
				pot_stop_next <= '0';
				latch := not(pot_in);
			elsif (pot_reset_reg = '0') then
				if (pot_stop_reg = '1') then
					pot_reset_next <= '1'; -- scan over: ALLPOT forced to $00
				else
					if ((enable_15 and not(skctl_reg(2))) = '1' or skctl_reg(2) = '1') then
						count := std_logic_vector(unsigned(pot_counter_reg) + 1);
					end if;
					if (pot_counter_reg = X"E4") then -- 228, seen one cycle late
						pot_stop_next <= '1';
					end if;
					latch := not(pot_in);
				end if;
			end if;

			pot_counter_next <= count;
			pot_updated_next <= latch;

			if (latch(0) = '1') then pot0_next <= count; end if;
			if (latch(1) = '1') then pot1_next <= count; end if;
			if (latch(2) = '1') then pot2_next <= count; end if;
			if (latch(3) = '1') then pot3_next <= count; end if;
			if (latch(4) = '1') then pot4_next <= count; end if;
			if (latch(5) = '1') then pot5_next <= count; end if;
			if (latch(6) = '1') then pot6_next <= count; end if;
			if (latch(7) = '1') then pot7_next <= count; end if;
		end if;
	end process;

	-- ALLPOT: 1 while a scan is in progress and the input is below threshold
	allpot_next <= not(pot_in) when pot_reset_reg = '0' else (others=>'0');

	-- Outputs
 	enable_scanline <= enable_15;

	irq_n_out <= irq_n_reg;	
	
	CHANNEL_0_OUT <= volume_channel_0_reg;
	CHANNEL_1_OUT <= volume_channel_1_reg;
	CHANNEL_2_OUT <= volume_channel_2_reg;
	CHANNEL_3_OUT <= volume_channel_3_reg;
	
	sio_out1 <= sio_out_reg;	
	sio_out2 <= sio_out_reg;	
	sio_out3 <= sio_out_reg;	
	
	sio_clockout <= serout_clock_reg;
	sio_clockin_oe <= not(clock_input);
	sio_clockin_out <= serin_clock_reg;
	
	-- dump transistors: slow pot scan mode and no scan in progress
	pot_reset <= pot_reset_reg and not(skctl_reg(2));
		
	---------------------------------------------------------------------------
	-- SIO receive FIFO (sio_fifo_spec.md)
	--   BASIC: in use while AUDCTL = $28, SKCTL bits 5:4 /= 00, AUDF4 = 0 and AUDF3 < border
	--          (border 0 = never); invisible to
	--          software: SERIN reads take bytes from the FIFO, IRQST bit 5 follows it live
	--   FAST:  SIOCTL bit 0 (RX) / bit 1 (TX): the shift registers are clocked from the
	--          fine divisor, CLK/(2(SIODIV+1)) a bit; bit 2 threshold IRQ; bit 3 LEVEL at $D20B
	--   Registers (SIO_EXT_ADDR): 0 the $D20C command (Simius): $3F nothing (the config
	--   window), $00-$7F flush, %10aaaaaa border, %11aaaaaa border and default;
	--   1 SIOBORDER (the default, also sets the border); 2 SIOCTL (bit 7: flush strobe);
	--   3 SIODIV; 4 SIOTHR
	--   Both borders start at $10. SIO_FIFO_OFF (saved in flash) sets them only when it
	--   changes, so writing its register with the same value leaves a border set by software.
	---------------------------------------------------------------------------
	fifo_on : if SIO_FIFO_DEPTH_LOG2 > 0 generate
		constant L : natural := SIO_FIFO_DEPTH_LOG2;
		type fifo_ram_t is array (0 to 2**L-1) of std_logic_vector(8 downto 0);
		signal fifo_ram : fifo_ram_t;
		signal ram_q : std_logic_vector(8 downto 0);

		signal wr_ptr_reg, wr_ptr_next : unsigned(L downto 0);
		signal rd_ptr_reg, rd_ptr_next : unsigned(L downto 0);
		signal level : unsigned(L downto 0);
		signal fifo_write : std_logic;
		signal flush : std_logic;

		signal active_reg, active_next : std_logic;
		signal border_reg, border_next : std_logic_vector(5 downto 0);
		signal default_reg, default_next : std_logic_vector(5 downto 0);
		constant border_on : std_logic_vector(5 downto 0) := "010000";  -- $10: AUDF3 0-15, as Simius' board
		signal off_reg : std_logic;
		signal ctl_reg, ctl_next : std_logic_vector(3 downto 0);
		signal div_reg, div_next : std_logic_vector(7 downto 0);
		signal thr_reg, thr_next : std_logic_vector(7 downto 0);
		signal fcnt_reg, fcnt_next : unsigned(7 downto 0);
		signal idle_reg, idle_next : unsigned(5 downto 0);
		signal frcnt_reg, frcnt_next : unsigned(7 downto 0);
		signal idle_tick : std_logic;
		signal border_hit : std_logic;
		signal thr_hit : std_logic;
	begin
		process(clk,reset_n)
		begin
			if (reset_n='0') then
				wr_ptr_reg <= (others=>'0');
				rd_ptr_reg <= (others=>'0');
				active_reg <= '0';
				border_reg <= border_on;
				default_reg <= border_on;
				off_reg <= '0';
				ctl_reg <= (others=>'0');
				div_reg <= (others=>'0');
				thr_reg <= (others=>'0');
				fcnt_reg <= (others=>'0');
				idle_reg <= (others=>'0');
				frcnt_reg <= (others=>'0');
			elsif (clk'event and clk='1') then
				wr_ptr_reg <= wr_ptr_next;
				rd_ptr_reg <= rd_ptr_next;
				active_reg <= active_next;
				border_reg <= border_next;
				default_reg <= default_next;
				off_reg <= SIO_FIFO_OFF;
				ctl_reg <= ctl_next;
				div_reg <= div_next;
				thr_reg <= thr_next;
				fcnt_reg <= fcnt_next;
				idle_reg <= idle_next;
				frcnt_reg <= frcnt_next;
			end if;
		end process;

		-- one M9K: write port from the shift register, read port at the read pointer
		-- (registered: the head byte is there two clocks after a pop or a write to an empty FIFO)
		process(clk)
		begin
			if (clk'event and clk='1') then
				if (fifo_write='1') then
					fifo_ram(to_integer(wr_ptr_reg(L-1 downto 0))) <= (not(sio_in_reg)) & serin_shift_reg(9 downto 2);
				end if;
				ram_q <= fifo_ram(to_integer(rd_ptr_reg(L-1 downto 0)));
			end if;
		end process;

		level <= wr_ptr_reg - rd_ptr_reg;
		fifo_empty <= '1' when level = 0 else '0';
		fifo_full <= level(L);
		fifo_head <= ram_q;
		fifo_active <= active_reg;

		fifo_write <= serin_byte_done and active_reg and not(level(L));
		fifo_pop <= SERIN_POP and active_reg and not(fifo_empty);

		fast_rx <= ctl_reg(0);
		fast_tx <= ctl_reg(1);
		fifo_level_vis <= ctl_reg(3);
		fifo_level_sat <= std_logic_vector(level(7 downto 0)) when level < 256 else x"FF";

		-- BASIC, as Simius' SIO_FIFO: AUDCTL = $28 (channels 3+4 joined at 1.79 MHz), SKCTL
		-- not on the external clock (bits 5:4 /= 00), AUDF4 ($D206) = 0 and AUDF3 ($D204)
		-- below the border
		border_hit <= '1' when audctl_reg = x"28" and skctl_reg(5 downto 4) /= "00" and
			audf3_reg = x"00" and unsigned(audf2_reg) < resize(unsigned(border_reg), 8) else '0';

		-- the register writes, flushes and the mode
		process(SIO_EXT_WE, SIO_EXT_ADDR, data_in, initmode, border_reg, default_reg, ctl_reg, div_reg, thr_reg, SIO_FIFO_OFF, off_reg)
		begin
			border_next <= border_reg;
			default_next <= default_reg;
			if (SIO_FIFO_OFF /= off_reg) then
				if (SIO_FIFO_OFF = '1') then
					border_next <= (others=>'0');
					default_next <= (others=>'0');
				else
					border_next <= border_on;
					default_next <= border_on;
				end if;
			end if;
			ctl_next <= ctl_reg;
			div_next <= div_reg;
			thr_next <= thr_reg;
			flush <= initmode;

			if (SIO_EXT_WE = '1') then
				case SIO_EXT_ADDR is
					when "000" =>   -- $D20C
						if (data_in(7) = '0') then
							if (data_in /= x"3F") then -- $3F only opens the config window
								flush <= '1';
							end if;
						else
							border_next <= data_in(5 downto 0);
							if (data_in(6) = '1') then
								default_next <= data_in(5 downto 0);
							end if;
						end if;
					when "001" =>   -- SIOBORDER
						default_next <= data_in(5 downto 0);
						border_next <= data_in(5 downto 0);
					when "010" =>   -- SIOCTL
						ctl_next <= data_in(3 downto 0);
						flush <= data_in(7);
					when "011" =>
						div_next <= data_in;
					when "100" =>
						thr_next <= data_in;
					when others =>
				end case;
			end if;

		end process;

		-- the pointers and the mode (flush comes from the process above)
		process(flush, wr_ptr_reg, rd_ptr_reg, fifo_write, fifo_pop, level, active_reg, ctl_reg, border_hit)
			variable wr_ptr_new : unsigned(L downto 0);
		begin
			wr_ptr_new := wr_ptr_reg;
			if (fifo_write = '1') then
				wr_ptr_new := wr_ptr_reg + 1;
			end if;
			wr_ptr_next <= wr_ptr_new;

			rd_ptr_next <= rd_ptr_reg;
			if (fifo_pop = '1') then
				rd_ptr_next <= rd_ptr_reg + 1;
			end if;
			if (flush = '1') then
				rd_ptr_next <= wr_ptr_new;
			end if;

			-- the mode only changes while the FIFO is empty, so no byte is ever stranded in it
			active_next <= active_reg;
			if (level = 0 and fifo_write = '0') then
				active_next <= ctl_reg(0) or border_hit;
			end if;
		end process;

		-- FAST: the fine divisor, one pulse every SIODIV+1 clocks (two per bit); held while
		-- an async receive waits for its start bit, so the first sample lands mid-bit
		process(fcnt_reg, div_reg, ctl_reg, async_serial_reset)
		begin
			fcnt_next <= fcnt_reg;
			fast_pulse <= '0';
			if ((ctl_reg(0) or ctl_reg(1)) = '1') then
				if (async_serial_reset = '1' and ctl_reg(0) = '1') then
					fcnt_next <= unsigned(div_reg);
				elsif (fcnt_reg = 0) then
					fast_pulse <= '1';
					fcnt_next <= unsigned(div_reg);
				else
					fcnt_next <= fcnt_reg - 1;
				end if;
			end if;
		end process;

		-- idle: 32 half-bit ticks (16 bit times) since the last byte. The receive clock
		-- stops while the line waits for a start bit, so the ticks come from a free-running
		-- copy of the fine divisor (FAST RX), or the 15 kHz clock otherwise (about 2 ms)
		process(frcnt_reg, div_reg)
		begin
			idle_tick <= '0';
			if (frcnt_reg = 0) then
				idle_tick <= '1';
				frcnt_next <= unsigned(div_reg);
			else
				frcnt_next <= frcnt_reg - 1;
			end if;
		end process;

		process(idle_reg, fifo_write, idle_tick, enable_15, ctl_reg)
			variable t : std_logic;
		begin
			if (ctl_reg(0) = '1') then t := idle_tick; else t := enable_15; end if;
			idle_next <= idle_reg;
			if (fifo_write = '1') then
				idle_next <= (others=>'0');
			elsif (t = '1' and idle_reg(5) = '0') then
				idle_next <= idle_reg + 1;
			end if;
		end process;

		-- IRQST bit 5: any byte, or (threshold mode) LEVEL >= SIOTHR or a waiting tail
		thr_hit <= '1' when level >= resize(unsigned(thr_reg), L+1) else '0';
		fifo_irq <= not(fifo_empty) and (not(ctl_reg(2)) or thr_hit or idle_reg(5));

		process(SIO_EXT_ADDR, default_reg, ctl_reg, div_reg, thr_reg)
		begin
			case SIO_EXT_ADDR is
				when "001" => SIO_EXT_DO <= "00" & default_reg;
				when "010" => SIO_EXT_DO <= "0000" & ctl_reg;
				when "011" => SIO_EXT_DO <= div_reg;
				when "100" => SIO_EXT_DO <= thr_reg;
				when others => SIO_EXT_DO <= x"FF";
			end case;
		end process;
	end generate fifo_on;

	fifo_off : if SIO_FIFO_DEPTH_LOG2 = 0 generate
		fifo_active <= '0';
		fifo_empty <= '1';
		fifo_full <= '0';
		fifo_pop <= '0';
		fifo_head <= (others=>'0');
		fifo_irq <= '0';
		fifo_level_vis <= '0';
		fifo_level_sat <= (others=>'0');
		fast_rx <= '0';
		fast_tx <= '0';
		fast_pulse <= '0';
		SIO_EXT_DO <= x"FF";
	end generate fifo_off;

END vhdl;
