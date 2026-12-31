# AMY Music Box, copper version
#   make          -> build/amybox.xex: the copper note engine's load segment, then the player
#   make install  -> copies it to ../bin
#   make host     -> build/amybox_host (logs every AMY and copper register write)
#   make check    -> CANTINA, PIANO, Rev C on: the log through the copper model and the chip
#                    model, against the engine version's log (tests/engine_cantina.txt)

CL65 ?= cl65
ENGINE = ../note_engine
INC = -Isrc -Ibuild -I$(ENGINE)/src
SRC = src/amybox.c src/songs.h build/copper_box.xex $(ENGINE)/src/cop.h

all: build/amybox.xex

# inst.h and inst_words.json: the instruments
build/inst.h: tools/mkinst.py
	mkdir -p build
	cd build && python3 ../tools/mkinst.py > /dev/null

build/copper_box.xex: build/inst.h $(ENGINE)/tools/*.py $(ENGINE)/src/*.cop ../../../../../common/rtl/pokeymax/sample/copper_tools/copasm.py
	python3 $(ENGINE)/tools/copgen.py build/inst_words.json build/copper_box

build/player.xex: $(SRC)
	$(CL65) -t atari -Oirs $(INC) -c -o build/amybox.o src/amybox.c
	$(CL65) -t atari -o $@ build/amybox.o

build/amybox.xex: build/copper_box.xex build/player.xex
	cat $^ > $@

install: all
	cp build/amybox.xex ../bin/

host: build/amybox_host

build/amybox_host: $(SRC)
	$(CC) -O2 $(INC) -o $@ src/amybox.c

build/cantina.txt: build/amybox_host
	build/amybox_host 5 0 1500 $@ 1

check: build/cantina.txt
	python3 ../models/copsim.py build/cantina.txt build/copper_box.bin build/check --frames --ref tests/engine_cantina.txt

clean:
	rm -rf build

.PHONY: all install host check clean
