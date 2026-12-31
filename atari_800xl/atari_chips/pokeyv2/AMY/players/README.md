# AMY players on the copper

Three players for the PokeyMAX AMY. The copper plays the notes, and the 6502 only sends it events.
Ready to run in `bin/`:

| XEX | What |
|---|---|
| `amy_drums.xex` | the drum machine |
| `amybox.xex` | AMY Music Box: the songs of the 1983 AMY demo disks |
| `amyconv.xex`, `amyconv2.xex`, `amyconv3.xex`, `amyconv4.xex` | Atari classics and a MOD, converted |

**They need a core with copper spec v0.14.** Cores without a copper are detected. A test core with an
older copper isn't: the program loads, but every note stops its copper thread at the first unknown
instruction, so nothing plays.

## Folders

| Folder | What |
|---|---|
| `note_engine` | the copper program that all three share. `src/`: `amycop.cop` and `amyvoice.cop`, commented copper assembly, and `cop.h`, the C driver for it. `tools/copgen.py` builds it with a player's instruments; `example/` has a set to assemble it with by hand |
| `amy_drums`, `amybox`, `amyconv` | the players |
| `models` | models of the AMY chip and of its old note engine, and `copsim.py`, which plays a player's register log through them and the copper model |
| `bin` | the built XEXs |

Each player has its 6502 source in `src/`, the scripts that make its data in `tools/`, and its checks in
`tests/`. Everything that is generated goes to `build/`, which isn't in git.

The copper assembler and the copper model aren't specific to AMY, so they are with the copper in the
shared core: [`copper_tools`](https://github.com/scrameta/atari_xl_fpga_common/blob/main/doc/pokeymax/copasm.md), `common/rtl/pokeymax/sample/copper_tools` in the submodule.

## Building

    make                    # all three, into each player's build/
    make check              # play them through the models, against the old note engine's versions
    make install            # copy the XEXs to bin/

This works in each player's folder too. It needs cc65, Python 3 with py65, numpy and scipy, and a C
compiler. `CC65_HOME` says where cc65's `cfg` and `lib` are, if not in `share/cc65`.

The drum machine's and the Music Box's XEXs in `bin/` were linked with another cc65 version than Ubuntu's
2.19-1, so your own build may differ from them in the 6502 part. amyconv's four are built with 2.19-1 and
come out the same, byte for byte.

In the models, every tune sounds exactly as it did with AMY's old note engine, Rev C on and off.
