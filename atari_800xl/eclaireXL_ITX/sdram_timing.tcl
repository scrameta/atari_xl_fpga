# Checks the SDRAM pins of a build that is already there, without compiling it again. In build_<variant>:
#   cp ../atari800core_eclaireXLv3.sdc .
#   quartus_sta -t ../sdram_timing.tcl
# Writes sdram_timing.txt, the worst paths in each corner.
project_open atari800core_eclaireXLv3
create_timing_netlist
read_sdc
set f sdram_timing.txt
file delete $f
foreach_in_collection corner [get_available_operating_conditions] {
	set_operating_conditions $corner
	update_timing_netlist
	foreach check {setup hold} {
		report_timing -$check -npaths 5 -detail full_path -to_clock dram_clk -file $f -append
		report_timing -$check -npaths 5 -detail full_path -from_clock dram_clk -file $f -append
	}
}
delete_timing_netlist
project_close
