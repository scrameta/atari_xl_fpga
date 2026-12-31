# amyconv: POKEY and MOD tunes on AMY, one XEX per tune set
#   make          -> build/amyconv.xex  (set 1: Draconus, Zybex, Warhawk)
#                    build/amyconv2.xex (set 2: Happy Train, Axel F, Bitter Reality)
#                    build/amyconv3.xex (set 3: International Karate, Jet Set Willy)
#                    build/amyconv4.xex (set 4: Axel F, the MOD)
#   make install  -> copies them to ../bin
#   make check    -> every tune against the engine version (tests/copbench.py); -j4 runs the sets side by
#                    side. SECS=20 stops early, and then the last ms differ, as the cut falls elsewhere
# Each XEX is the set's copper note engine, as a load segment, and then the player.
# Needs cc65 on PATH, python3 with py65 and numpy.

CC65_HOME ?= $(patsubst %/bin/ca65,%/share/cc65,$(shell command -v ca65))
ENGINE = ../note_engine
XEXS = build/amyconv.xex build/amyconv2.xex build/amyconv3.xex build/amyconv4.xex
SECS ?=

all: $(XEXS)

# the tunes and their instruments, converted
build/set%/convset.inc: tools/*.py tools/mod/*.py songs/axelf.mod songs/asma/*/*.sap
	mkdir -p $(@D)
	AMYCONV_SET=$* python3 tools/mkconv.py $@

build/set%/copper_conv.xex: build/set%/convset.inc $(ENGINE)/tools/*.py $(ENGINE)/src/*.cop ../../../../../common/rtl/pokeymax/sample/copper_tools/copasm.py
	python3 $(ENGINE)/tools/copgen.py $(@D)/copper_words.json $(@D)/copper_conv

build/set%/player.xex: src/amyconv.s build/set%/convset.inc build/set%/copper_conv.xex
	ca65 -g -t atari -I $(@D) src/amyconv.s -o $(@D)/amyconv.o
	ld65 -C $(CC65_HOME)/cfg/atari-asm.cfg -o $@ $(@D)/amyconv.o $(CC65_HOME)/lib/atari.lib -Ln $(@D)/amyconv.lbl

build/amyconv.xex: build/set1/copper_conv.xex build/set1/player.xex
	cat $^ > $@

build/amyconv%.xex: build/set%/copper_conv.xex build/set%/player.xex
	cat $^ > $@

install: all
	cp $(XEXS) ../bin/

check: check1 check2 check3 check4

check1 check2 check3 check4: check%: all
	python3 tests/copbench.py $* $(SECS)

clean:
	rm -rf build

.PHONY: all install check check1 check2 check3 check4 clean
.SECONDARY:
