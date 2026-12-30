create_clock -period 8MHz [get_ports CLK8]
derive_pll_clocks
derive_clock_uncertainty

# The flash slot is written once, long before the firmware reads it
set_false_path -from [get_registers {*chameleon_usb:usb|flashslot_reg[*]}]
# clk8 or clk50m to the core clock, through a synchronizer: only its first register is asynchronous
set_false_path -to [get_registers {*synchronizer:tick_toggle_synchronizer|ff_reg[2]}]
