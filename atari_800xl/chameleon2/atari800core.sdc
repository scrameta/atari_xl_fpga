create_clock -period 50MHz [get_ports CLK50M]
derive_pll_clocks
derive_clock_uncertainty

set_clock_groups -asynchronous \
  -group { clk50m } \
  -group { \
	\gen_pal_pll:chameleon_pll2|altpll_component|auto_generated|pll1|clk[0]
	\gen_pal_pll:chameleon_pll2|altpll_component|auto_generated|pll1|clk[1]
	\gen_pal_pll:chameleon_pll2|altpll_component|auto_generated|pll1|clk[2]
  }

# The flash slot is written once, long before the firmware reads it
set_false_path -from [get_registers {*chameleon_usb:usb|flashslot_reg[*]}]
# clk8 or clk50m to the core clock, through a synchronizer: only its first register is asynchronous
set_false_path -to [get_registers {*synchronizer:tick_toggle_synchronizer|ff_reg[2]}]
