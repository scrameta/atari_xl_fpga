#!/bin/sh
# Copies the PokeyMAX core from common/rtl/pokeymax into a board's build folder: ../copy_pokeymax.sh build_x/common/pokeymax
#
# Only the folders listed here are copied, and not the folders inside them. So testbenches, the decap and other notes
# beside the core stay out of the build. A new part of the core needs adding here.
PARTS="AMY PSG SID covox pokey sample"

# In AMY, but not for synthesis
NOT_BUILT="AMY/amy1_core_flat.vhd AMY/amy1_dpram_sim.vhd"

set -e
[ $# -eq 1 ] || { echo "Usage: $0 destination" >&2; exit 1; }
src=$(dirname "$0")/common/rtl/pokeymax
[ -e "$src/pokeymax_core.vhdl" ] || { echo "$src is missing: run git submodule update --init" >&2; exit 1; }

for part in . $PARTS
do
	mkdir -p "$1/$part"
	find "$src/$part" -maxdepth 1 -type f -exec cp {} "$1/$part" \;
	[ -n "$(ls "$1/$part")" ] || { echo "$src/$part has no files" >&2; exit 1; }
done

for file in $NOT_BUILT
do
	rm -f "$1/$file"
done
