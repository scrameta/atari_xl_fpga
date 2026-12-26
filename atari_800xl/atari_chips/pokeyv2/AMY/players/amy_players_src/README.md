# AMY copper players: source

The latest source of the three PokeyMAX AMY players that run on the copper (copper++, with the
arithmetic and calls of spec v0.11), with the generator and checking tools they build with. Each player's XEX is included, built from
exactly this source.

**They need a core with copper spec v0.11.** Cores without a copper are detected as before. A test
core with an older copper isn't: the program loads, but every note stops its copper thread at the
first unknown instruction, so nothing plays.

The XEXs of the drum machine and the Music Box were first linked with another cc65 version, whose code
differs from Ubuntu's 2.19-1. Their 6502 part is still those bytes, as its source and the entry
addresses haven't changed; only the copper's load segment in front is new. amyconv's four are built
with 2.19-1 throughout.

| Directory | What | Build |
|---|---|---|
| `players/amy_drums` | the drum machine | `make` (`make check`: copper vs engine version; `make test`: sim65 vs host) |
| `players/amybox` | AMY Music Box | `make` (`make check`) |
| `conv/amyconv` | the POKEY/MOD conversions, four sets | `./build.sh`; `python3 copbench.py N [secs]` checks set N |
| `players/common/cop.h` | the C copper driver (held event, combined entries) | |
| `copper` | `amycop.cop` and `amyvoice.cop` (the copper note engine, commented assembly source), `copasm.py` (the assembler; [copasm.md](copper/copasm.md) describes it), `example/` (instruments to assemble it with by hand), `amycop.py` (assembles it with a player's instruments), `copgen.py` (image, XEX loader segment, `.h`/`.inc`, listing), `copper.py` (the copper model), `copsim.py` (replays a player log through the copper and AMY models, against the engine version), `test_copasm.py` (tests the assembler), `test_store.py`, `test_call.py` and `test_alu.py` (test `STORE`/`STOREA`, calls and `LDA TICK`, and the arithmetic in the model), `test_vib.py` (a vibrato call during a voice's retriggers or release changes none of its other writes), `tools/` (the engine and AMY models) | |
| `conv/asma` | the eight SAP files the conversion sets need, from ASMA | |

Needs cc65 on PATH (`CC65_HOME` for amyconv's ld65 config), Python 3 with py65 and numpy, and a C
compiler for the drums' and amybox's host builds. The paths are relative, so build in place.

amyconv here is the 10 November converter (Warhawk's note extraction, SWELL, the MOD improvements,
instrument selects after the loop) with the copper player: event merging, the variables cleared at
start, copper detection. Every tune of all four sets is bit-identical to the engine version in the
models, Rev C on and off. The preview MP3s are left out; they are unchanged.
