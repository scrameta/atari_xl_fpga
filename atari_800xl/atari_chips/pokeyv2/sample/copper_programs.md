# Programs for the PokeyMAX copper

The copper programs written so far, and the choices they make. None of this is part of the hardware: copper_spec.md describes that, and another program is free to do everything differently.

| Program | Sample RAM it uses | Where |
|---|---|---|
| AMY note engine | `$E000-$EFFF` | section 1 |
| MOD loader | `$0200-$07FF` | section 2 |

## 1. The AMY note engine

The three AMY players (drum machine, AMY Music Box, amyconv) share one generic copper++ note engine of about 1.2 KB. Only the tables come from each player's instruments.

- **Source:** `AMY/players/note_engine/src/amycop.cop`, with comments. It is the example to start from. `AMY/players/README.md` describes the players and how to build them.
- **Address:** it loads at `$E000-$EFFF` in sample RAM. That is only where its source puts it (`STUBS` in `amycop.cop`).
- **RAM:** because of that address, the players need the 64 KiB sample RAM, and check for it. The copper itself doesn't need it.
- **Threads:** thread *v* plays AMY voice *v*, with the I/O base at `$C0`.
- **Tick:** 1 ms (`CTICK` = 1 with `CCTRL` bit 3).
- **Vibrato** is a call (`CSTART` bit 7). `AMY/players/note_engine/tests/test_vib.py` tests it.
- **The start latch:** in practice the 6502 never waits for it. The copper finishes a note before the player can send the next start to the same voice, which takes amyconv at least 120 µs and the C driver `cop.h` at least 270 µs. That is from simulation, with a timed model of the copper; `AMY/players/amyconv/tests/latchbench.py` repeats it for amyconv. A player that sends its starts much faster could wait: with 8 cycles between register writes, up to 0.9 ms in the worst frame.

## 2. The MOD loader

The MOD player's loader is in another repo: scrameta/pokeymod, `copper/modload.cop` (on its branch `feature/fifo` for now). It receives samples from disk through the SIO FIFO, checks and converts them. The program starts at `$0200` and fits below `$0800` with its two sector buffers, so samples start at `$0800`.
