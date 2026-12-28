#!/bin/bash
# Lockstep test of the SID against the one with separate logic per voice (ref/), with GHDL (mcode).
# usage: ./run.sh [ticks] [add to the seeds, a multiple of 2]
set -e
cd "$(dirname "$0")/.."
W=$(mktemp -d); trap 'rm -rf $W' EXIT
O="--std=08 -fsynopsys -fexplicit -frelaxed --workdir=$W -P$W"
# the filter isn't compared and takes most of the time: leave it empty
{ sed '/^ARCHITECTURE /I,$d' SID/filter.vhdl; echo "architecture none of SID_filter is begin end architecture;"; } > $W/filter.vhdl
{ sed '/^ARCHITECTURE /I,$d' SID/postFilterSum.vhdl; echo "architecture none of SID_postFilterSum is begin end architecture;"; } > $W/postFilterSum.vhdl
SAME="complete_address_decoder.vhdl SID/amplitudeModulator.vhdl SID/preFilterSum.vhdl $W/filter.vhdl $W/postFilterSum.vhdl"
ghdl -a $O --work=sidref $SAME tb_sid/ref/{oscillator,wavegen,envelope_tapmatch,envelope,top}.vhdl
ghdl -a $O $SAME SID/{oscillator,wavegen,envelope_params,envelope_tapmatch,envelope,voices}.vhdl SID/top.vhdl tb_sid/tb_sid.vhdl
fail=0
pids=""
for s in 1 2 3 4; do
  # 1: 6581, 2: 8580, 3 and 4 the same with a slow flash
  ghdl --elab-run $O tb_sid -gseed=$((s+${2:-0})) -gticks=${1:-20000} -gslow_flash=$((s>2)) --ieee-asserts=disable > $W/log.$s 2>&1 & pids="$pids $!"
done
for p in $pids; do wait $p || fail=1; done
grep -h "PASSED\|failure\|error" $W/log.* || true
[ $fail = 0 ] && [ $(grep -l PASSED $W/log.* | wc -l) = 4 ] && echo "ALL PASSED" || { echo FAILED; exit 1; }
