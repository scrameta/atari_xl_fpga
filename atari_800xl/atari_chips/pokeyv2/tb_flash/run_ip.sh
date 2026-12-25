#!/bin/bash
# Icarus Verilog test of the changed Altera flash IP, for each device. Run from pokeyv2/.
# LOCKSTEP=<commit> also compares it, half clock by half clock, with the IP in that commit;
# 0bf23b8 is the last one with the IP as Altera generated it.
set -e -o pipefail
W=${W:-/tmp/tb_flash_ip}
for d in 04 08 16; do
  mkdir -p $W/$d
  S=flash_$d/flash/synthesis/submodules
  # the generics of this device, from the generated wrapper
  sed -n '/generic map/,/port map/p' flash_$d/flash/synthesis/flash.vhd |
    sed -nE 's/^\s*(\w+)\s*=> *("[^"]*"|\w+).*/\1 \2/p' | sed -E 's/ true$/ 1/; s/ false$/ 0/' > $W/$d/generics
  { sed -E 's/^(\w+) (.*)/`define \1 \2/' $W/$d/generics
    echo "\`define OPS ${OPS:-20000}"
    echo "\`define PARAMS $(sed -E 's/^(\w+) (.*)/.\1(\2)/' $W/$d/generics | grep -v '^clock\|^reset' | paste -sd,)"; } > $W/$d/params.vh
  opt=
  if [ -n "$LOCKSTEP" ]; then
    for f in altera_onchip_flash altera_onchip_flash_util altera_onchip_flash_avmm_csr_controller \
             altera_onchip_flash_avmm_data_controller; do
      git show $LOCKSTEP:./$S/$f.v
    done | sed -E 's/^(module +|\s+)altera_onchip_flash/\1old_altera_onchip_flash/
                   s/old_(altera_onchip_flash_block)/\1/' > $W/$d/old.v
    opt="-DLOCKSTEP $W/$d/old.v"
  fi
  iverilog -g2012 -o $W/$d/tb -s tb -I $W/$d $opt tb_flash/tb_flash_ip.v $S/altera_onchip_flash*.v
  echo -n "10M$d: "; vvp -n $W/$d/tb | grep -v finish
done
