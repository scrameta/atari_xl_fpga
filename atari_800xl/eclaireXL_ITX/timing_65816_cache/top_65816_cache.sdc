# EclaireXL core clock target: 32 * 1.7897725 MHz = 57.27 MHz (~17.46 ns)
create_clock -name clk -period 17.46 [get_ports {CLK}]
derive_clock_uncertainty
set_false_path -from [all_inputs] -to [all_registers]
set_false_path -from [all_registers] -to [all_outputs]
