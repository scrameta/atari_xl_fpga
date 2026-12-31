#!/bin/sh
# Compares pll_reconfig_small with Altera's altera_pll_reconfig, for the settings in pll.c. Needs ghdl and iverilog.
set -e
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
ip=../pll_acore_reconfig

grep '^[[:space:]]*setVideoPLL(0x' ../../firmware_eclairexl/pll/pll.c | sed 's/.*setVideoPLL(//; s/).*//; s/0x//g; s/,/ /g' > "$build/settings.hex"

ghdl -a --std=08 --workdir="$build" ../pll_reconfig_small.vhd
ghdl --synth --std=08 --workdir="$build" --out=verilog pll_reconfig_small > "$build/small.v"

iverilog -g2012 -o "$build/tb" -s tb_pll_reconfig tb_pll_reconfig.v cell_model.v pll_model.v ../pll_reconfig_luts.v "$build/small.v" \
	$ip/altera_pll_reconfig_top.v $ip/altera_pll_reconfig_core.v $ip/altera_std_synchronizer.v
cd "$build"
vvp tb | tee log
grep -q '^PASS' log
