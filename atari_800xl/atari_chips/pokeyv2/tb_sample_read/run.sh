#!/bin/bash
# GHDL (4.x) test of the 6502's reads of sample RAM through RAMDATAINC ($D287), on the whole of
# PokeyMAX (pokeymax.vhd) with a model of the 6502 bus. Run from pokeyv2/.
set -eo pipefail
C=../../common/rtl # the core, in the atari_xl_fpga_common submodule
W=${W:-/tmp/tb_sample_read}
mkdir -p $W/src
O="--std=08 -frelaxed -fsynopsys --workdir=$W"
# GHDL wants an "others" in adpcm.vhdl's case; Quartus accepts it without.
sed 's/^when "111" =>/when others =>/' $C/pokeymax/sample/adpcm.vhdl > $W/src/adpcm.vhdl
ghdl -a -Wno-hide -Wno-binding $O $C/components/complete_address_decoder.vhdl $C/components/synchronizer.vhdl $C/components/syncreset_enable_divider.vhd $C/a8core/enable_divider.vhdl \
   $C/components/delay_line.vhdl $C/a8core/wide_delay_line.vhdl $C/components/latch_delay_line.vhdl $C/pokeymax/audiotypes.vhdl generic_ram_infer.vhdl generic_ram_infer_1r1w.vhdl m9k_grouped.vhdl sample_ram_42k.vhdl \
   flash_controller.vhd stereo_detect.vhd iox_glue.vhdl slave_timing_6502.vhd pll_reset_sync.vhdl \
   simple_low_pass_filter.vhdl sigmadelta_1storder.vhd sigmadelta_2ndorder.vhd sigmadelta_dither.vhd \
   sigmadelta_2ndorder_dither.vhd filtered_sigmadelta.vhd $C/pokeymax/pokey/pokey_*.vhdl $C/pokeymax/pokey/pokey.vhdl phi_mult.vhdl \
   $C/pokeymax/dc_blocker.vhdl $C/pokeymax/dc_blocker_shared.vhdl $C/pokeymax/mixer.vhdl $C/pokeymax/clockgen.vhd spdif_transmitter.vhdl ps2_keyboard.vhdl \
   ps2_to_atari800.vhdl $C/pokeymax/PSG/freqdiv.vhdl $C/pokeymax/PSG/envelope.vhdl $C/pokeymax/PSG/noise.vhdl $C/pokeymax/PSG/mixer.vhdl $C/pokeymax/PSG/volume.vhdl \
   $C/pokeymax/PSG/volume_profile.vhdl $C/pokeymax/PSG/top.vhdl $C/pokeymax/SID/{oscillator,wavegen,envelope_params,envelope_tapmatch,envelope,voices,amplitudeModulator}.vhdl \
   $C/pokeymax/SID/{preFilterSum,filter,f_distortion,f_distortion_mux,postFilterSum,top}.vhdl $C/pokeymax/AMY/amy1_pkg.vhd $C/pokeymax/AMY/amy1_mem_pkg.vhd \
   $C/pokeymax/sample/channel.vhdl $C/pokeymax/sample/copper_{alu,bus,host,threads,tick}.vhdl $C/pokeymax/sample/copper.vhdl $W/src/adpcm.vhdl $C/pokeymax/sample/top.vhdl $C/pokeymax/covox/top.vhdl
# not in the test's build: their entities, empty
for f in fir_filter.vhdl i2c_master.vhd audio_signal_detector.vhd $C/pokeymax/AMY/amy1_top.vhd; do
  e=$(basename ${f%.*})
  { sed '/^architecture /I,$d' $f; echo "architecture none of $e is begin end architecture;"; } > $W/src/$(basename $f)
  ghdl -a -Wno-hide -Wno-binding $O $W/src/$(basename $f)
done
ghdl -a -Wno-hide -Wno-binding $O $C/pokeymax/common_functions.vhdl $C/pokeymax/bus_arbiter.vhdl $C/pokeymax/address_decode.vhdl $C/pokeymax/config_regs.vhdl $C/pokeymax/config_flash.vhdl \
   $C/pokeymax/ext_clock_enable.vhdl $C/pokeymax/audio_capture.vhdl audio_dacs.vhdl spdif_output.vhdl adc_input.vhdl sio_audio.vhdl keyboard_input.vhdl \
   $C/pokeymax/pokey/audio_mix.vhdl $C/pokeymax/PSG/pair.vhdl $C/pokeymax/SID/pair.vhdl sample/ram.vhdl $C/pokeymax/pokeymax_core.vhdl pokeymax.vhd tb_sample_read/tb_sample_read.vhd
python3 $C/pokeymax/sample/copper_tools/copasm.py tb_sample_read/background.cop -o $W/background.bin > /dev/null
od -An -v -tu1 -w1 $W/background.bin > $W/background.txt
cd $W
# the parts side by side, about a minute; PARTS picks some of them
PARTS=${PARTS:-0 1 2 3}
rm -f part?.log
pids=()
for part in $PARTS; do
  ghdl --elab-run $O -Wno-binding tb_sample_read -gPART=$part --ieee-asserts=disable --stop-time=60ms > part$part.log 2>&1 &
  pids+=($!)
done
for p in "${pids[@]}"; do wait $p || bad=1; done
grep -hE "note|FAIL|fail|error" part?.log
[ -z "$bad" ] && [ "$(cat part?.log | grep -c PASSED)" = ${#pids[@]} ]
