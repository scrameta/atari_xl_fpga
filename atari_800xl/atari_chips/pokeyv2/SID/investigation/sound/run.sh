#!/bin/bash
# Play the SID VHDL (SID_pair) in simulation and write WAVs, with the combined waves from
# flash, exact logic and the formula (wave_logic 0, 1 and 2). One SID is an 8580, the other a 6581.
# Also writes compare.html, a player that switches between the three. It has the sounds inside.
#   ./run.sh <out dir> [common repo] [ticks]   all sounds. Takes about 30 minutes on 4 cores,
#                                              or stop each sound after so many 1MHz ticks
#   ./run.sh check <out dir> [common repo]     compare 3000 ticks with GHDL's simulation of the VHDL
# The common repo needs SID/wave_logic.vhdl and SID/wave_formula.vhdl, default is the submodule.
# Needs ghdl, verilator, gcc and python3 with numpy and scipy.
set -e
check=0; if [ "$1" = check ]; then check=1; shift; fi
[ -n "$1" ] || { sed -n 2,9p "$0"; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
pokeyv2=$here/../../..
mkdir -p "$1"; out=$(cd "$1" && pwd)
rtl=$(cd "${2:-$pokeyv2/../../common}" && pwd)/rtl
[ -f $rtl/pokeymax/SID/wave_formula.vhdl ] || { echo "no SID/wave_formula.vhdl in $rtl/pokeymax: give the path of a newer common repo"; exit 1; }
O="--std=08 -fsynopsys -fexplicit -frelaxed"
cd $out

# the flash, as in the real core: filter tables from init.c, waves from sidwavedata.c
mkdir -p flash
gcc -w -o flash/init $pokeyv2/init.c -lm
gcc -w -I$pokeyv2 -o flash/sidwavedata $pokeyv2/sidwavedata.c -lm
cp $pokeyv2/{6581.csv,fir_rom.bin,amy1_mem.bin} flash/
(cd flash && ./init > /dev/null && ./sidwavedata)
python3 $here/score.py
python3 $here/make_rom.py

build() {
  mkdir -p v$1
  (cd $rtl/pokeymax && ghdl -a $O --workdir=$out/v$1 common_functions.vhdl audiotypes.vhdl ../components/complete_address_decoder.vhdl \
    SID/{amplitudeModulator,preFilterSum,filter,postFilterSum,f_distortion,f_distortion_mux,wave_logic,wave_logic_mux,wave_formula_step,wave_formula,wave_constants,wave_formula_mux,oscillator,wavegen,envelope_params,envelope_tapmatch,envelope,voices,top,pair}.vhdl)
  ghdl --synth $O --workdir=v$1 -gwave_logic=$1 --out=verilog SID_pair > v$1/ghdl.v 2> v$1/ghdl.log || { grep error v$1/ghdl.log; return 1; }
  python3 $here/fix_ghdl_verilog.py v$1/ghdl.v v$1/sid.v
  rm -rf v$1/obj
  verilator -O3 --language 1364-2005 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint --cc --exe --build \
    -MAKEFLAGS "OPT_FAST=-O3 OPT_SLOW=-O1" --top-module sid_player --prefix Vsid_player --Mdir $out/v$1/obj \
    $here/sid_player.v v$1/sid.v $here/main.cpp -o sim > v$1/verilator.log 2>&1 || { tail v$1/verilator.log; return 1; }
}
pids=""; for v in 0 1 2; do build $v & pids="$pids $!"; done; for p in $pids; do wait $p; done

if [ $check = 1 ]; then
  ref() {
    ghdl -a $O --workdir=v$1 $here/tb_sid_player.vhdl
    ghdl --elab-run $O --workdir=v$1 tb_sid_player -gwave_logic=$1 -gscore=tune.txt -gresult=v$1/check.txt --ieee-asserts=disable
    ./v$1/obj/sim tune.txt v$1/check.raw 3000
  }
  pids=""; for v in 0 1 2; do ref $v & pids="$pids $!"; done; for p in $pids; do wait $p; done
  python3 $here/check.py
  exit
fi

# the exact logic is the slowest, so start with that
mkdir -p raw
for sound in tune st pt ps pst; do for v in 1 2 0; do echo $v $sound $3; done; done |
  xargs -P$(nproc) -L1 sh -c './v$0/obj/sim $1.txt raw/$1-$0.raw $2'
python3 $here/make_wavs.py
