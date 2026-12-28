#!/bin/bash
# GHDL (4.x) test of the 6502's reads of sample RAM through RAMDATAINC ($D287), on the whole of
# PokeyMAX (pokeymax.vhd) with a model of the 6502 bus. Run from pokeyv2/.
set -eo pipefail
W=${W:-/tmp/tb_sample_read}
mkdir -p $W/src
O="--std=08 -frelaxed -fsynopsys --workdir=$W"
# GHDL wants an "others" in adpcm.vhdl's case; Quartus accepts it without.
sed 's/^when "111" =>/when others =>/' sample/adpcm.vhdl > $W/src/adpcm.vhdl
ghdl -a -Wno-hide -Wno-binding $O complete_address_decoder.vhdl synchronizer.vhdl syncreset_enable_divider.vhd enable_divider.vhdl \
   delay_line.vhdl wide_delay_line.vhdl latch_delay_line.vhdl audiotypes.vhdl generic_ram_infer.vhdl generic_ram_infer_1r1w.vhdl m9k_grouped.vhdl sample_ram_42k.vhdl \
   flash_controller.vhd stereo_detect.vhd iox_glue.vhdl slave_timing_6502.vhd pll_reset_sync.vhdl \
   simple_low_pass_filter.vhdl sigmadelta_1storder.vhd sigmadelta_2ndorder.vhd sigmadelta_dither.vhd \
   sigmadelta_2ndorder_dither.vhd filtered_sigmadelta.vhd pokey/pokey_*.vhdl pokey/pokey.vhdl phi_mult.vhdl \
   dc_blocker.vhdl dc_blocker_shared.vhdl mixer.vhdl clockgen.vhd spdif_transmitter.vhdl ps2_keyboard.vhdl \
   ps2_to_atari800.vhdl PSG/freqdiv.vhdl PSG/envelope.vhdl PSG/noise.vhdl PSG/mixer.vhdl PSG/volume.vhdl \
   PSG/volume_profile.vhdl PSG/top.vhdl SID/{oscillator,wavegen,envelope_params,envelope_tapmatch,envelope,voices,amplitudeModulator}.vhdl \
   SID/{preFilterSum,filter,f_distortion,f_distortion_mux,postFilterSum,top}.vhdl AMY/amy1_pkg.vhd AMY/amy1_mem_pkg.vhd \
   sample/channel.vhdl sample/copper_{alu,bus,host,threads,tick}.vhdl sample/copper.vhdl $W/src/adpcm.vhdl sample/top.vhdl covox/top.vhdl
# not in the test's build: their entities, empty
for f in fir_filter.vhdl i2c_master.vhd audio_signal_detector.vhd AMY/amy1_top.vhd; do
  e=$(basename ${f%.*})
  { sed '/^architecture /I,$d' $f; echo "architecture none of $e is begin end architecture;"; } > $W/src/$(basename $f)
  ghdl -a -Wno-hide -Wno-binding $O $W/src/$(basename $f)
done
ghdl -a -Wno-hide -Wno-binding $O common_functions.vhdl bus_arbiter.vhdl address_decode.vhdl config_regs.vhdl config_flash.vhdl \
   ext_clock_enable.vhdl audio_capture.vhdl audio_dacs.vhdl spdif_output.vhdl adc_input.vhdl sio_audio.vhdl keyboard_input.vhdl \
   pokey/audio_mix.vhdl PSG/pair.vhdl SID/pair.vhdl sample/ram.vhdl pokeymax_core.vhdl pokeymax.vhd tb_sample_read/tb_sample_read.vhd
python3 copper_tools/copasm.py tb_sample_read/background.cop -o $W/background.bin > /dev/null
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
