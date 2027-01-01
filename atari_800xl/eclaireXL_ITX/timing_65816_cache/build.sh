#!/bin/bash
# Standalone Quartus Fmax/fit check for cpu_65816 + cpu_cache on EclaireXL A4 (5CEBA4F23C8).
# Requires rtl/cpu_cache (common PR #46) in ../../common (or pass COMMON=/path/to/atari_xl_fpga_common).
set -e
cd "$(dirname "$0")"
COMMON=${COMMON:-../../common}

if [ ! -f "$COMMON/rtl/cpu_cache/cpu_cache.vhdl" ]; then
	echo "ERROR: $COMMON/rtl/cpu_cache/cpu_cache.vhdl not found (merge common PR #46 or pass COMMON=...)"
	exit 1
fi

DIR=build_timing
rm -rf "$DIR"
mkdir -p "$DIR"
cp top_65816_cache.vhdl top_65816_cache.qsf top_65816_cache.sdc "$DIR/"
cp "$COMMON/rtl/components/sdram_pkg.vhdl" "$DIR/"
cp "$COMMON/rtl/cpu_65816/cpu_65816_pkg.vhdl" "$COMMON/rtl/cpu_65816/cpu_65816.vhdl" "$DIR/"
cp "$COMMON/rtl/cpu_cache/cpu_cache_ram.vhdl" "$COMMON/rtl/cpu_cache/cpu_write_buffer.vhdl" "$COMMON/rtl/cpu_cache/cpu_cache.vhdl" "$DIR/"

cd "$DIR"
quartus_sh --flow compile top_65816_cache > build.log 2> build.err

echo "=== Summary ==="
grep -h -E "Flow Status|Logic utilization|Total registers|Total block memory bits|Total RAM Blocks" output_files/*.fit.summary output_files/*.flow.rpt 2>/dev/null || true
echo "=== Fmax (Slow 1100mV 85C) ==="
grep -A 5 "Slow 1100mV 85C Model Fmax Summary" output_files/*.sta.rpt 2>/dev/null || true
