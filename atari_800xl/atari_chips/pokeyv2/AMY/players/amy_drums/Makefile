# AMY Rev C drum machine, copper version
#   make          -> build/amy_drums.xex: the copper note engine's load segment, then the player
#                    (needs cc65 on PATH and python3)
#   make install  -> copies it to ../bin
#   make host     -> build/amy_drums_host, which writes amy_log.txt
#   make check    -> the log through the copper model and the chip model, against the
#                    engine version's log (tests/engine_log.txt)
#   make test     -> the cc65 build run in sim65 must give the host's log

CL65 ?= cl65
SIM65 ?= sim65
ENGINE = ../note_engine
INC = -Isrc -Ibuild -I$(ENGINE)/src
HOST_SRC = src/amy_drums.c src/amy_host.c

all: build/amy_drums.xex

build:
	mkdir -p build

# the kit's engine words -> the copper note engine
build/kitdump: $(HOST_SRC) src/amy_io.h | build
	$(CC) -O2 -DKITDUMP $(INC) -o $@ $(HOST_SRC)

build/kit.json: build/kitdump
	build/kitdump > $@

build/copper_kit.xex: build/kit.json $(ENGINE)/tools/*.py $(ENGINE)/src/*.cop ../../../../../common/rtl/pokeymax/sample/copper_tools/copasm.py
	python3 $(ENGINE)/tools/copgen.py build/kit.json build/copper_kit

build/player.xex: src/amy_drums.c src/amy_io.h build/copper_kit.xex $(ENGINE)/src/cop.h
	$(CL65) -t atari -O $(INC) -c -o build/amy_drums.o src/amy_drums.c
	$(CL65) -t atari -Ln build/amy_drums.lbl -o $@ build/amy_drums.o

build/amy_drums.xex: build/copper_kit.xex build/player.xex
	cat $^ > $@

install: all
	cp build/amy_drums.xex ../bin/

host: build/amy_drums_host

build/amy_drums_host: $(HOST_SRC) src/amy_io.h build/copper_kit.xex $(ENGINE)/src/cop.h
	$(CC) -O2 -Wall -Wextra $(INC) -o $@ $(HOST_SRC)

build/amy_log.txt: build/amy_drums_host
	cd build && ./amy_drums_host

check: build/amy_log.txt
	python3 ../models/copsim.py build/amy_log.txt build/copper_kit.bin build/check --ref tests/engine_log.txt

build/sim/amy_drums.sim: $(HOST_SRC) src/amy_io.h build/copper_kit.xex $(ENGINE)/src/cop.h
	mkdir -p build/sim
	$(CL65) -t sim6502 -O -DAMY_SIM $(INC) -c -o build/sim/amy_drums.o src/amy_drums.c
	$(CL65) -t sim6502 -O -DAMY_SIM $(INC) -c -o build/sim/amy_host.o src/amy_host.c
	$(CL65) -t sim6502 -o $@ build/sim/amy_drums.o build/sim/amy_host.o

test: build/sim/amy_drums.sim build/amy_log.txt
	cd build/sim && $(SIM65) amy_drums.sim && cmp amy_log.txt ../amy_log.txt && echo "sim65 log identical to host"

clean:
	rm -rf build

.PHONY: all install host check test clean
