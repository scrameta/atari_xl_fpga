# Programs for the PokeyMAX copper

The copper programs written so far, and the choices they make. None of this is part of the hardware: copper_spec.md describes that, and another program is free to do everything differently.

| Program | Sample RAM it uses | Where |
|---|---|---|
| AMY note engine | `$E000-$EFFF` | section 1 |
| Converted POKEY tunes | 2.5–8.3 KB each | section 2 |
| MOD loader | `$0200-$07FF` | section 3 |

## 1. The AMY note engine

The three AMY players (drum machine, AMY Music Box, amyconv) share one generic copper++ note engine of about 1.2 KB. Only the tables come from each player's instruments.

- **Source:** `AMY/players/note_engine/src/amycop.cop`, with comments. It is the example to start from. `AMY/players/README.md` describes the players and how to build them.
- **Address:** it loads at `$E000-$EFFF` in sample RAM. That is only where its source puts it (`STUBS` in `amycop.cop`).
- **RAM:** because of that address, the players need the 64 KiB sample RAM, and check for it. The copper itself doesn't need it.
- **Threads:** thread *v* plays AMY voice *v*, with the register base at `$C0`.
- **Tick:** 1 ms (`CTICK` = 1 with `CCTRL` bit 3).
- **Vibrato** is a call (`CSTART` bit 7). `AMY/players/note_engine/tests/test_vib.py` tests it.
- **The start latch:** in practice the 6502 never waits for it (copper_pain_points.md item 1).

copper_pain_points.md tells what moving the players to the copper was like, and what it changed in the hardware.

## 2. Converted POKEY tunes

These are POKEY tunes converted from their register logs (sapcap). Each has one thread per channel plus AUDCTL, and is compressed with greedy nested `REF`s:

| Tune | Length | Flat MOVE/WAIT | Copper program |
|---|---|---|---|
| Draconus | 3:00 | 56 KB | 4.1 KB |
| Zybex | 2:11 | 34 KB | 2.5 KB |
| Warhawk | 3:37 | 102 KB | 8.3 KB |

The 6502 players for these tunes cost 5–6 scanlines a frame on average and 11–14 at worst; the copper takes that to zero.

One thread per channel compresses much better than one for the whole chip, because each channel repeats its own patterns.

The converter is `mkcopper.py` (not in this repo): register log → threads → nested-`REF` compression → binary plus a 6502 loader.

## 3. The MOD loader

The MOD player's loader is in another repo: scrameta/pokeymod, `copper/modload.cop` (on its branch `feature/fifo` for now). It receives samples from disk through the SIO FIFO, checks and converts them. The program starts at `$0200` and fits below `$0800` with its two sector buffers, so samples start at `$0800`.
