#!/bin/bash
# GHDL (4.x) tests for the SIO receive FIFO, the copper's STORE and LDA (R14)+, its tick, CKILL, calls, arithmetic and signal IRQ. Run from pokeyv2/.
set -eo pipefail
W=${W:-/tmp/tb_sio_fifo}
mkdir -p $W
A="ghdl -a --std=08 -frelaxed --workdir=$W"
$A complete_address_decoder.vhdl synchronizer.vhdl delay_line.vhdl latch_delay_line.vhdl \
   wide_delay_line.vhdl syncreset_enable_divider.vhd enable_divider.vhdl pokey/pokey_*.vhdl \
   pokey/pokey.vhdl sample/copper_{alu,bus,host,threads,tick}.vhdl sample/copper.vhdl tb_sio_fifo/tb_sio_fifo.vhd tb_sio_fifo/tb_copper_store.vhd \
   tb_sio_fifo/tb_copper_tick.vhd tb_sio_fifo/tb_copper_ckill.vhd tb_sio_fifo/tb_copper_call.vhd \
   tb_sio_fifo/tb_copper_alu.vhd
# the sample engine; GHDL wants an "others" in adpcm.vhdl's case, Quartus doesn't
sed 's/^when "111" =>/when others =>/' sample/adpcm.vhdl > $W/adpcm.vhdl
$A -fsynopsys $W/adpcm.vhdl sample/channel.vhdl sample/top.vhdl tb_sio_fifo/tb_copper_sigirq.vhd
cd $W
ghdl --elab-run --std=08 -frelaxed --workdir=$W tb_sio_fifo --ieee-asserts=disable | grep -E "note|FAIL|fail"
ghdl --elab-run --std=08 -frelaxed --workdir=$W tb_copper_store --ieee-asserts=disable | grep -E "note|FAIL|fail"
ghdl --elab-run --std=08 -frelaxed --workdir=$W tb_copper_tick --ieee-asserts=disable | grep -E "note|FAIL|fail"
ghdl --elab-run --std=08 -frelaxed --workdir=$W tb_copper_ckill --ieee-asserts=disable | grep -E "note|FAIL|fail"
ghdl --elab-run --std=08 -frelaxed --workdir=$W tb_copper_call --ieee-asserts=disable | grep -E "note|FAIL|fail"
ghdl --elab-run --std=08 -frelaxed --workdir=$W tb_copper_alu --ieee-asserts=disable | grep -E "note|FAIL|fail"
ghdl --elab-run --std=08 -frelaxed -fsynopsys --workdir=$W tb_copper_sigirq --ieee-asserts=disable | grep -E "note|FAIL|fail"
