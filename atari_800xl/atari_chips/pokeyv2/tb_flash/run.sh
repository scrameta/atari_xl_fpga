#!/bin/bash
# GHDL (4.x) test of flash_controller.vhd with a model of the flash block. Run from pokeyv2/.
set -e -o pipefail
W=${W:-/tmp/tb_flash}
mkdir -p $W
ghdl -a --std=08 -frelaxed -fsynopsys --workdir=$W ${F:-flash_controller.vhd} tb_flash/tb_flash_controller.vhd
cd $W
for en in 111111111 001000011 000000001; do     # all requesters, the smallest build, one alone
  ghdl --elab-run --std=08 -frelaxed -fsynopsys --workdir=$W tb_flash_controller -gEN=$en --ieee-asserts=disable-at-0 2>&1 | grep -E "note|fail|error"
done
