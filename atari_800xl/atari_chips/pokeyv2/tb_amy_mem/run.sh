#!/bin/bash
# GHDL (4.x) test of the Rev C state in AMY/amy1_mem_packed.vhd: clear on reset, commands and
# the core's own accesses to the shared M9K. Run from pokeyv2/. 14 clks per ce is PokeyMAX.
set -e -o pipefail
W=${W:-/tmp/tb_amy_mem}
mkdir -p $W
ghdl -a --std=08 --workdir=$W AMY/amy1_mem_pkg.vhd AMY/amy1_mem.vhd AMY/amy1_dpram_sim.vhd \
   AMY/amy1_mem_packed.vhd tb_amy_mem/tb_amy_ext_clear.vhd
cd $W
for c in 14 10 9; do
  ghdl --elab-run --std=08 --workdir=$W tb_amy_ext_clear -gCLKS=$c --ieee-asserts=disable 2>&1 | grep -E "note|fail|error"
done
