#!/bin/bash
# GHDL (4.x) test of sample_ram_42k, all 42 pages. Run from pokeyv2/: tb_sample_ram/run.sh [cycles]
set -eo pipefail
W=${W:-/tmp/tb_sample_ram}
mkdir -p $W
O="--std=08 --workdir=$W"
ghdl -a $O generic_ram_infer.vhdl generic_ram_infer_1r1w.vhdl sample_ram_42k.vhdl tb_sample_ram/tb_sample_ram.vhdl
cd $W
for seed in 1 2 3 4; do
  ghdl --elab-run $O tb_sample_ram -gSEED=$seed -gCYCLES=${1:-1000000} --ieee-asserts=disable > seed$seed.log 2>&1 &
done
wait
grep -hE "PASSED|FAILED|error" seed?.log
[ "$(cat seed?.log | grep -c PASSED)" = 4 ] && echo "ALL PASSED"
