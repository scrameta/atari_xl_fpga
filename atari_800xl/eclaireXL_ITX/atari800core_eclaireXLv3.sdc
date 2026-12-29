create_clock -period 50MHz [get_ports CLOCK_50]
derive_pll_clocks

# DRAM_CLK as it leaves the FPGA: counter 1 of the PLL, 180 degrees
create_generated_clock -name dram_clk \
  -source [get_pins {pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|counter[1].output_counter|divclk}] \
  [get_ports {DRAM_CLK}]

derive_clock_uncertainty

set_clock_groups -asynchronous \
  -group { CLOCK_50 } \
  -group { \
    pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk \
    pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|counter[1].output_counter|divclk \
    pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|counter[2].output_counter|divclk \
    pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|counter[3].output_counter|divclk \
    pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|fpll_0|fpll|vcoph[0]  \
    dram_clk \
  } \
  -group { \
    pll_hdmi_inst|pll_hdmi_inst|altera_pll_i|general[0].gpll~FRACTIONAL_PLL|vcoph[0] \
    pll_hdmi_inst|pll_hdmi_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk \
    pll_hdmi_inst|pll_hdmi_inst|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk \
  } \
  -group { \
    pllusbinstance|pll_usb_inst|altera_pll_i|general[0].gpll~FRACTIONAL_PLL|vcoph[0] \
    pllusbinstance|pll_usb_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk \
  }

set_max_skew -to [get_ports {USB1DP USB1DM}] 1
set_max_skew -to [get_ports {USB2DP USB2DM}] 1

# SDRAM pins
# At cas latency 3 (ns), the worst of the -6 and -7 grades that are likely here: AS4C16M16SA (-6: 5.0 access, 2.5 hold),
# IS42S16160J (5.4, 2.5), W9825G6KH (5.0, 3.0), MT48LC16M16A2 (5.4, 3.0), and K4S561632E-75 (5.4, 3.0).
# AS4C16M16S, without the final A, holds its data for only 2.0 and isn't covered. It is only on older boards with an A2,
# which build.sh gives the old controller.
set dram_setup 1.5
set dram_hold 1.0
set dram_access 5.4
set dram_output_hold 2.5

# Traces at 6ps/mm, from hardware/kicad_project: DRAM_CLK is 33mm, the others are 28 to 59mm
set dram_trace_clock 0.20
set dram_trace_min 0.17
set dram_trace_max 0.36
# DQ0 to DQ15, in mm. Reads have so little to spare that each needs its own
set dram_trace_ns_mm 0.006
set dram_trace_dq {48.0 54.3 54.7 59.4 52.7 51.9 53.1 53.3 33.3 36.5 29.2 30.0 33.7 28.6 32.4 27.8}

# The firmware sets the PLL for the video mode (firmware_eclairexl/pll/pll.c). That changes the dividers, not the phase:
# DRAM_CLK stays 2 periods of the VCO after CLK_SDRAM. With a divider of 5 that is 3.49 to 3.52ns, not the 4.35ns that
# Quartus sees. All between the FPGA and the SDRAM moves by this, in the worst of these modes:
set dram_early_setup 0.86
set dram_early_hold 0.93
set dram_early_access 0.92
# Set these to 0 for the PLL as it is built, which is only used until the firmware has read its settings.
# The dividers 8 and 9, that the firmware had for RGB, scandoubler, S-Video and composite, are 1.3 to 1.6ns worse.

set dram_dq [get_ports {DRAM_DQ[*]}]
set dram_outputs [get_ports {DRAM_DQ[*] DRAM_ADDR[*] DRAM_BA_0 DRAM_BA_1 DRAM_RAS_N DRAM_CAS_N DRAM_WE_N DRAM_CS_N DRAM_CKE DRAM_LDQM DRAM_UDQM}]

# Commands and write data: taken by the SDRAM at the next edge of DRAM_CLK
set_output_delay -clock dram_clk -max [expr {$dram_setup + $dram_early_setup + $dram_trace_max - $dram_trace_clock}] $dram_outputs
set_output_delay -clock dram_clk -min [expr {-$dram_hold + $dram_trace_min - $dram_trace_clock}] $dram_outputs

# Read data: taken at the second edge of CLK_SDRAM after the edge of DRAM_CLK that it comes from
for {set i 0} {$i < 16} {incr i} {
  set dram_trace [expr {[lindex $dram_trace_dq $i] * $dram_trace_ns_mm}]
  set_input_delay -clock dram_clk -max [expr {$dram_access - $dram_early_access + $dram_trace_clock + $dram_trace}] [get_ports "DRAM_DQ\[$i\]"]
  set_input_delay -clock dram_clk -min [expr {$dram_output_hold - $dram_early_hold + $dram_trace_clock + $dram_trace}] [get_ports "DRAM_DQ\[$i\]"]
}
set_multicycle_path -setup -end -from [get_clocks dram_clk] \
  -to [get_clocks {pll_acore_inst|pll_acore_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk}] 2
