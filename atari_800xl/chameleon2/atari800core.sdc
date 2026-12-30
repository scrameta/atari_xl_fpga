create_clock -period 50MHz [get_ports CLK50M]
derive_pll_clocks
derive_clock_uncertainty

# clk50m only runs the timer tick counter, which crosses to the core through a
# synchronizer and is reset asynchronously. The wildcard takes the PLL clocks
# of both the PAL and the NTSC build (gen_pal_pll, gen_ntsc_pll).
set_clock_groups -asynchronous \
  -group [get_clocks {clk50m}] \
  -group [get_clocks {*chameleon_pll2|*}]

# The flash slot is written once, long before the firmware reads it
set_false_path -from [get_registers {*chameleon_usb:usb|flashslot_reg[*]}]
