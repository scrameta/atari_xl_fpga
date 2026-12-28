#!/bin/bash
# Lockstep test of POKEY's SIO_RECEIVE generic, with GHDL (mcode). usage: ./run.sh [writes]
set -e
cd "$(dirname "$0")/.."
W=$(mktemp -d); trap 'rm -rf $W' EXIT
O="--std=08 -fsynopsys -frelaxed --workdir=$W"
ghdl -a $O complete_address_decoder.vhdl synchronizer.vhdl delay_line.vhdl latch_delay_line.vhdl \
  wide_delay_line.vhdl syncreset_enable_divider.vhd enable_divider.vhdl pokey/pokey_*.vhdl pokey/pokey.vhdl \
  tb_pokey_rx/tb_pokey_rx.vhd
pids=""; fail=0
for s in 1 2 3 4; do
  ghdl --elab-run $O tb_pokey_rx -gseed=$s -gwrites=${1:-8000} --ieee-asserts=disable > $W/log.$s 2>&1 & pids="$pids $!"
done
for p in $pids; do wait $p || fail=1; done
grep -h "PASSED\|failure" $W/log.* || true
[ $fail = 0 ] && echo "ALL PASSED" || { echo FAILED; exit 1; }
