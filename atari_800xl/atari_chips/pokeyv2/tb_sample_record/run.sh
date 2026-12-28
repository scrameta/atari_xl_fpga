#!/bin/bash
# GHDL test of recording into sample RAM while the bus is busy. usage: ./run.sh
set -e
cd "$(dirname "$0")/.."
W=$(mktemp -d); trap 'rm -rf $W' EXIT
O="--std=08 -fsynopsys -frelaxed --workdir=$W"
# GHDL wants an "others" in adpcm.vhdl's case; Quartus doesn't
sed 's/^when "111" =>/when others =>/' sample/adpcm.vhdl > $W/adpcm.vhdl
ghdl -a $O -Wno-hide complete_address_decoder.vhdl sample/channel.vhdl sample/copper_*.vhdl sample/copper.vhdl $W/adpcm.vhdl sample/top.vhdl \
  tb_sample_record/tb_sample_record.vhd
cd $W && ghdl --elab-run $O tb_sample_record --ieee-asserts=disable --stop-time=20ms
