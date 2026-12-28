# PokeyMAX copper — spec v0.14

A small list processor in PokeyMAX's sample engine. It plays register-write programs from sample memory on a timer, so music, sound effects and I/O sequences cost the 6502 nothing per frame. In the spirit of the Amiga copper, it mostly moves values into registers and waits. With the copper++ instructions (an accumulator, 16 registers per thread, tables and branches), it can also run note engines for any chip from a few parameters per note.

This document describes the hardware only. The programs written for it so far, and the choices they make (such as where they load and the tick they use), are in copper_programs.md. Nothing there is a rule of the copper.

Changes from v0.4, the last spec in the repo:

- **The spec matches `copper.vhdl` v0.7.1 again.** That covers copper++ (`MOVA`, `STA`, `LDA`, `ADD`, `SUB`, `LDT`, the branches, `DJNZ`), `LOCK`/`UNLOCK`, `CPARAM`, freezing outside a lock, the start latch, bus backpressure, and the 512-byte context area.
- **The context area moved** from `$FE00-$FFFF` to `$0000-$01FF`, the start of sample RAM (section 7), so it is in the same place whatever the size of the RAM, and the rest is one block.
- **New: `STORE`** reads an I/O address into sample RAM through a pointer in R15:R14. With the SIO receive FIFO, the copper can receive whole SIO transfers into sample RAM (section 9). This replaces copper_store_ext.md.
- `CAPABILITY2` bit 3 and `$D222-$D224` now belong to the SIO FIFO (section 6).
- **New in v0.9: a tick in exact milliseconds,** `CCTRL` bit 3 (section 5). A `CTICKH` write now also restarts the period.
- **New in v0.10: a call,** `CSTART` bit 7 (section 6). It runs an entry on a waiting thread, which then goes on with its `WAIT`.
- **New in v0.10: `LDA TICK`** reads a tick counter (sections 3.2 and 5).
- **New in v0.11: more arithmetic.** `LDT`, `JZ` and `JNZ` with an `Rn`, `INC` and `RSUB` (section 3.2).
- **New in v0.12: `LDA (R14)+`** loads from sample RAM through the same pointer as `STORE` (section 3.3). It replaces `STOREA`, which stored a byte and added it to ACC, and needs no operand.
- **New in v0.13: `SPLIT`** takes a byte apart into its two nibbles, and **`MUL`** multiplies two bytes (section 3.2).
- **New in v0.14: the opcodes are regrouped** by what follows them (section 3), and there is an `RSUB #x`. Programs assembled for an earlier version must be assembled again; their size and addresses stay the same.
- Logic measured with yosys (section 10).

## 1. Overview

- Programs live in the **64 KiB sample RAM**, shared with sample playback, and are uploaded with RAMADDR/RAMDATAINC.
- **8 threads.** Each has its own program counter, wait counter, I/O base, carry and accumulator, 16 registers R0–R15, and an 8-entry return stack. One thread per sound channel is a natural use, but any thread can drive any chip.
- **Thread state is kept in sample RAM**, in a 512-byte context area at `$0000-$01FF` (section 7). While the copper runs, that area belongs to it: load programs and samples from `$0200` up.
- Threads run on a common **tick**, by default one per video frame, counted from the Atari's own clock, or optionally in exact milliseconds (section 5). On each tick, every running thread whose wait has run out executes instructions until its next `WAIT`.
- I/O accesses go through the same internal register path as CPU accesses, so the copper can drive every chip: the four POKEYs, both SIDs, both PSGs, COVOX and the sample player itself, and AMY.
- Builds: only the 10M16 build with 64 KiB sample RAM has the copper so far (`enable_copper`). The copper itself also works with a smaller RAM.

## 1a. Two ways to use it

**A whole song.** The tune is converted offline into a copper program, one thread per channel. The CPU starts thread 0 once; thread 0 sets each channel's base and `FORK`s the channel threads. From then on the VBI does nothing at all.

**Notes from a player or a game.** The CPU decides when notes start and stop; the copper runs each note. With 8 threads, up to 8 notes or effects run at once.

- **Note on:** start the channel's thread on the instrument's program. Write `CBASE` (the channel), `CADDRL`, `CADDRH`, up to 8 `CPARAM`s (they arrive in R0–R7: pitch, velocity, anything the program wants), then `CSTART`. Bytes that haven't changed since the last start needn't be written again, except the `CPARAM`s, which are counted afresh for each start.
- **Note off:** start the same thread at the instrument's release program. A start replaces whatever the thread was waiting in.
- **Pitch bend or vibrato:** call the thread (`CSTART` bit 7, section 6). The entry writes the pitch and `STOP`s, and the note's program carries on, retriggers included.
- The program ends with `STOP`, or the CPU stops it with `CKILL`.

Because I/O addresses are relative to the base, one program serves every channel:
- an envelope written with offset 1 (AUDC) plays on POKEY 1 channel 1 with base `$00`, channel 2 with `$02`, and POKEY 2 channel 1 with `$10`;
- SID voices step by 7 from `$40`;
- PSG registers sit at `$A0`.

With copper++ the program can also compute pitches and envelopes from its parameters and tables, so a generic note engine needs only its tables per instrument.

## 2. I/O space

The copper addresses the `$D2xx` page by its low byte, with the same addresses as the 6502 and the full map (`$D200` POKEY 1 ... `$D2C0` AMY). To the copper these are **I/O addresses**, as with a CPU that has separate I/O instructions, and only `MOVE`, `MOVA`, `WAITBIT`, `WAITCLR` and `STORE` use them. The instruction has an offset, `io`, and accesses I/O address `base + io`, which the 6502 sees at `$D200 + base + io`. `base` is the thread's 8-bit I/O base. The sum wraps within the page. The base can point anywhere in it, so `MOVE`, whose `io` is only 0–63, still reaches every address. The rules below apply to the resulting address, for reads and writes alike.

The copper's decode doesn't depend on the CPU's view:

- **Configuration is out of reach.** `$D210-$D22F` are always POKEY 2 and POKEY 3 for the copper, even while the CPU has the configuration mapped there. Copper accesses to CONFIG (`$D20C`, `$D21C`) are dropped, so a program can't switch the configuration in.
- **Its own registers are out of reach.** `$D295-$D29F` are dropped. Programs use `FORK`, `KILL`, `STOP` and `SIGNAL` instead.
- **Absent or restricted chips.** An access to an area whose chip is missing from the build, or turned off in RESTRICT, is dropped: a write does nothing and a read gives 0. The CPU sees POKEY 1's shadows there, but passing copper writes on to POKEY 1 would let a SID tune scribble over POKEY 1 on a machine without a SID.
- `$D2D0-$D2FF` (reserved) are dropped.

Everything else is reachable, including all of POKEY 1: its audio, and its serial port, interrupts and the rest (SEROUT, SKCTL, IRQEN, STIMER, SKRES, POTGO, SERIN, IRQST, SKSTAT), so the copper can also run SIO (section 9).

**Backpressure.** A device can hold the bus ack, and the copper waits for it. A write to AMY's command registers (`$D2C0-$D2C3`) waits while AMY's write FIFO is full, so it is never dropped and needs no `WAITBIT` first.

**Reads with side effects.** A copper read is a real read. A `STORE` of SERIN (`$0D`) with the SIO FIFO active removes a byte, which is how receiving works (section 9). Don't point `WAITBIT` at SERIN; wait on `LEVEL` (`$0B`) instead. The exception is RAMDATAINC (`$87`): only the 6502's reads step RAMADDR. A copper read of RAMDATA or RAMDATAINC gives an undefined value; use `LDA (R14)+`.

**Ownership.** A multi-register sequence must not be interleaved with CPU writes to the same registers. Examples are an AMY command (A, B, C, then the command) and a sample channel set-up (CHANSEL, then SAMADDR...). Each chip, or each function of POKEY 1, is driven either by the CPU or by the copper at any one time. This is a software rule; the hardware doesn't enforce it. `LOCK` keeps a sequence together against other threads (section 4), and freezing gives the CPU a clean point to take a chip over (section 6).

## 3. Instructions

The first byte is the opcode. The three most common instructions keep a 6-bit value in it, to save a byte, so the top two bits tell them apart:

| Top two bits | Instruction | Low 6 bits |
|---|---|---|
| `00` | `MOVE` | the I/O address, `io` |
| `01` | `WAIT` | ticks − 1 |
| `10` | `REF` | instruction count − 1 |
| `11` | all the others | which one |

The `11` codes are grouped by what follows them:

| Codes | Followed by | Instructions, in order |
|---|---|---|
| `$C0-$C7` | one byte | `LDA`, `ADD`, `SUB`, `RSUB`, each with `#x` and then with `Rn` |
| `$C8-$CF` | one byte | `MOVA`, `STA`, `STORE`, `INC`, `BASE`, `SPLIT`, `WAITL`, `MUL` |
| `$D0-$D5` | nothing | `LOCK`, `UNLOCK`, `RET`, `STOP`, `LDA TICK`, `LDA (R14)+` |
| `$D6-$D7` | `ii mm` | `WAITBIT`, `WAITCLR` |
| `$D8-$DF` | nothing | `SIGNAL s`: the signal is the low 3 bits |
| `$E0-$E7` | `lo hi` | `FORK t`: the thread is the low 3 bits |
| `$E8-$EF` | nothing | `KILL t`: the same |
| `$F0-$F7` | `lo hi` | `JUMP`, `CALL`, `JZ`, `JNZ`, `JC`, `JNC`, `LDT`, reserved |
| `$F8-$FF` | `lo hi nn` | `DJNZ`, `REFL`, `JZ Rn`, `JNZ Rn`, reserved, reserved, `LDT Rn`, reserved |

- In `$C0-$CF`, bit 0 says whether the byte is a register: the odd codes take an `Rn`.
- In `$F0-$FF`, bit 3 adds a third byte. `JZ`, `JNZ` and `LDT` with an `Rn` are the plain instruction plus 8.

**I/O addresses and registers** are separate things, and an operand is one or the other:

| | `io` | `Rn` |
|---|---|---|
| What | an **I/O address**: a register of POKEY, SID, PSG, AMY and so on | a **register**: one of the thread's own R0–R15 |
| Where | at `$D200 + base + io` (section 2) | in the thread's part of the context area (section 7) |
| Range | 0–63 in `MOVE`, 0–255 in the others | 0–15, the low 4 bits of the operand byte `nn` |
| I/O base | is added | plays no part |
| Shared | by all threads, and the 6502 | no: an instruction can't name another thread's |

In the encodings, `ii` is the byte with `io`, and `lo hi` a 16-bit sample RAM address.

### 3.1 Moves, waits and flow

| Encoding | Bytes | Instruction | Meaning |
|---|---|---|---|
| `00iiiiii vv` | 2 | `MOVE io, v` | `IO[base + io] = v` (io = 0–63) |
| `01nnnnnn` | 1 | `WAIT n` | Wait `n` ticks (1–64; the field holds `n−1`) |
| `10nnnnnn lo hi` | 3 | `REF addr, n` | Execute the `n` instructions (1–64; field `n−1`) at `addr`, then continue after the `REF` |
| `11001100 nn` | 2 | `BASE n` | Set this thread's I/O base to `n` |
| `11010000` | 1 | `LOCK` | The slice no longer ends at the budget, nor at a freeze (section 4) |
| `11010001` | 1 | `UNLOCK` | Ends `LOCK` |
| `11001110 nn` | 2 | `WAITL n` | Wait `n` ticks (1–256; field `n−1`) |
| `11111001 lo hi nn` | 4 | `REFL addr, n` | Like `REF`, `n` instructions (1–256; field `n−1`) |
| `11110000 lo hi` | 3 | `JUMP addr` | Continue at `addr` |
| `11110001 lo hi` | 3 | `CALL addr` | Push the return address; continue at `addr` until `RET` |
| `11010010` | 1 | `RET` | Return from `CALL` |
| `1101011p ii mm` | 3 | `WAITBIT io, m` (p=0) / `WAITCLR io, m` (p=1) | Stall while `(IO[base + io] & m) != 0` (p=0) or `== 0` (p=1) |
| `11001010 ii` | 2 | `STORE io` | `RAM[R15:R14] = IO[base + io]`, then `R15:R14 += 1` (section 3.3) |
| `11011sss` | 1 | `SIGNAL s` | Set signal flag `s` (0–7); IRQ if enabled (section 6) |
| `11100ttt lo hi` | 3 | `FORK t, addr` | Start thread `t` at `addr` with this thread's base (restarts it if running) |
| `11101ttt` | 1 | `KILL t` | Stop thread `t` |
| `11010011` | 1 | `STOP` | Stop this thread |

`IO[...]` is a read or write of that I/O address, after the rules of section 2.

### 3.2 copper++: accumulator, registers, tables, branches

| Encoding | Bytes | Instruction | Meaning |
|---|---|---|---|
| `11001000 ii` | 2 | `MOVA io` | `IO[base + io] = ACC` |
| `11001001 nn` | 2 | `STA Rn` | `Rn = ACC` |
| `11000000 xx` | 2 | `LDA #x` | `ACC = x` |
| `11000001 nn` | 2 | `LDA Rn` | `ACC = Rn` |
| `11010101` | 1 | `LDA (R14)+` | `ACC = RAM[R15:R14]`, then `R15:R14 += 1` (section 3.3) |
| `11000010 xx` | 2 | `ADD #x` | `ACC += x`; C = carry out |
| `11000011 nn` | 2 | `ADD Rn` | `ACC += Rn`; C = carry out |
| `11000100 xx` | 2 | `SUB #x` | `ACC -= x`; C = borrow (1 if ACC was below x) |
| `11000101 nn` | 2 | `SUB Rn` | `ACC -= Rn`; C = borrow |
| `11000110 xx` | 2 | `RSUB #x` | `ACC = x - ACC`; C = borrow (1 if x was below ACC) |
| `11000111 nn` | 2 | `RSUB Rn` | `ACC = Rn - ACC`; C = borrow (1 if Rn was below ACC) |
| `11001011 nn` | 2 | `INC Rn` | `Rn += 1`; ACC and C stay |
| `11001101 nn` | 2 | `SPLIT Rn` | `Rn = ACC >> 4`, `ACC = ACC & 15`: the high nibble and the low one |
| `11001111 nn` | 2 | `MUL Rn` | `Rn:ACC = ACC * Rn`, unsigned: the high byte of the product goes to `Rn`, the low one to ACC |
| `11010100` | 1 | `LDA TICK` | `ACC` = the tick counter (section 5) |
| `11110110 lo hi` | 3 | `LDT addr` | `ACC = RAM[addr + ACC]` (16-bit address, ACC added unsigned) |
| `11111110 lo hi nn` | 4 | `LDT addr, Rn` | `ACC = RAM[addr + Rn]` (the same, with Rn as the index) |
| `11110010 lo hi` | 3 | `JZ addr` | Jump if ACC = 0 |
| `11110011 lo hi` | 3 | `JNZ addr` | Jump if ACC ≠ 0 |
| `11111010 lo hi nn` | 4 | `JZ addr, Rn` | `ACC = Rn`; jump if it is 0 |
| `11111011 lo hi nn` | 4 | `JNZ addr, Rn` | `ACC = Rn`; jump if it isn't 0 |
| `11110100 lo hi` | 3 | `JC addr` | Jump if C = 1 |
| `11110101 lo hi` | 3 | `JNC addr` | Jump if C = 0 |
| `11111000 lo hi nn` | 4 | `DJNZ addr, Rn` | `Rn -= 1`; jump if Rn ≠ 0 |

- Only `ADD`, `SUB` and `RSUB` change C. `LDA`, `STA`, `LDT`, `INC` and the rest leave it alone.
- `LDT`, `JZ` and `JNZ` with an `Rn` do what `LDA Rn` and the plain instruction do, in one instruction.
- A loop upwards over a table: `INC` the index, and count with `DJNZ` in another register.
- ACC and C are part of the thread's context, and survive waits and context switches.
- R0–R15 live in the context area, so each `Rn` access is one RAM access (section 4). A host start loads R0–R7 from its `CPARAM`s; a `FORK` leaves the registers as they were.
- `SPLIT` alone also gives a shift right by 4 (`SPLIT Rn`, `LDA Rn`) or a mask with 15 (ignore `Rn`).
- `MUL` overwrites its register, so copy a value that is needed again first. `Rn` alone is `ACC * Rn / 256`: a volume or other fraction of 256.
- A 16-bit value times a byte takes two `MUL`s:

```
; R1:R0 = R3:R2 * ACC / 256, the top 16 bits of the product
        STA  R0
        STA  R1
        LDA  R2
        MUL  R0             ; R0 = the high byte of R2 * ACC
        LDA  R3
        MUL  R1             ; R1:ACC = R3 * ACC
        ADD  R0
        STA  R0
        JNC  done
        INC  R1
done:
```

### 3.3 The pointer: `STORE` and `LDA (R14)+`

`STORE io` reads I/O address `base + io` and writes the byte to sample RAM at R15:R14 (R14 the low byte). `LDA (R14)+` loads ACC from sample RAM at R15:R14, and leaves C alone. Both then increment R15:R14 as a 16-bit pointer, wrapping at `$FFFF`.

- **The pointer** is two ordinary registers, so it needs no new per-thread state. Programs set it with `LDA #lo / STA R14 / LDA #hi / STA R15`, and read it back the same way. There is one pointer per thread: to read one block while writing another, swap it.
- **A pointer inside the context area** (`$0000-$01FF`) stops the thread with its error flag set; nothing is written, and ACC and the pointer stay. A runaway `STORE` can't overwrite other threads' state. A pointer that wraps past `$FFFF`, or was never set and is still 0, stops the thread the same way. Program memory is not protected.
- **A read the copper may not make** (section 2): `STORE` stores 0. There is then no bus access, so no read side effect.
- **Buffers and long tables.** `LDA (R14)+` then `MOVA io` plays a buffer out to an I/O address, such as SEROUT, and a table read in order can be longer than `LDT`'s 256 bytes.
- **Cost,** uncontended: `STORE` takes 2 fetches, 1 chip read, 2 `Rn` reads, 1 data write, 1 `Rn` write (2 when R14 wraps), plus one clock for the address, about 26 clocks (0.45 µs). `LDA (R14)+` has 1 fetch and no chip read, about 20 clocks (0.35 µs).

**SIO's checksum** is a second pass over the block:

```
; R15:R14 = the start of the block, R0 = its length (0 = 256), R1 = 0
sum:    LDA  (R14)+
        ADD  R1
        JNC  skip
        ADD  #1             ; end-around carry
skip:   STA  R1
        DJNZ sum, R0        ; R1 = the checksum
```

This takes about 1.6 µs a byte: 0.21 ms for a 128-byte sector, which itself takes 0.85 ms to arrive at 1.5 Mbaud.

### 3.4 Entries and `REF`

`REF addr, n` is a subroutine call where the caller gives the length. The thread executes the `n` instructions it finds at `addr`, exactly as if they were written in place of the `REF`, then carries on with the instruction after the `REF`. The instructions at `addr` don't need a `RET`, and they are usually just an earlier stretch of the same program. So when a passage repeats, the second time is a 3-byte `REF` back to the first:

```
$1000  MOVE 0, $51      ; AUDF1 - the first time the bar is played
$1002  MOVE 1, $A8      ; AUDC1
$1004  WAIT 2
$1005  MOVE 1, $A4
$1007  WAIT 3
       ...
$2000  REF  $1000, 5    ; the same bar again: executes $1000-$1007, then goes on at $2003
$2003  MOVE 0, $60
```

- **Counting:** the count is in instructions, not bytes (a 2-byte `MOVE` and a 1-byte `WAIT` are one each). An instruction executed inside a `REF` can itself be a `REF` or `CALL`; it counts as one instruction of the outer `REF`, however many it runs in turn.
- **Nesting** is limited by the 8-entry return stack. A `REF` or `CALL` that is the last instruction of a counted level replaces that level (a tail call), so it doesn't use a stack entry.
- This is an LZ-style back-reference: any earlier passage can be reused without having been written as a subroutine, which is what makes converted music small. `REF`s suit a converter, which can find the repeats; `CALL`/`RET` are easier to write by hand.
- **A jump inside a level** (`JUMP`, a branch, `DJNZ`) leaves the stack alone. The level still returns to where it was called from when its count runs out (or at `RET`). Programs can use this to take a different route through shared material and still come back to the original place.
- **Stack entry:** the return address (16 bits) and the outer level's remaining count (8 bits; `CALL` stores "unlimited"). Each instruction executed inside a `REF` decrements that `REF`'s count. When the count reaches zero the level pops.

### 3.5 Errors

These stop the thread and set its error flag:
- stack overflow (a 9th level);
- `RET` with an empty stack;
- a `STORE` or `LDA (R14)+` pointer in the context area;
- a reserved opcode: `$F7`, `$FC`, `$FD` or `$FF`.

There are no timeouts: a `WAITBIT` on a bit that never changes stalls its thread until it is stopped.

## 4. Execution

- **Scheduling.** The scheduler takes the ready threads in turn (round robin). A thread runs until one of these ends its slice; its context is then saved and the next ready thread is loaded:
  - it executes a `WAIT`;
  - it stalls on `WAITBIT`/`WAITCLR`;
  - it stops;
  - it uses up a budget of **16 instructions**.

  The budget stops a thread that never waits from starving the others.
- **A stalled `WAITBIT`** saves the thread and retries on its next turn, so each poll costs a context switch. Wait for several bytes at a time rather than one (section 9).
- **`LOCK`** lets a slice run past the budget and past a freeze, until `UNLOCK`. A `WAIT` or a stall still ends the slice, and with it the lock. Use it to keep a multi-register sequence together; it isn't needed for AMY flow control, which the bus handles (section 2).
- **On a tick,** the wait counter of every waiting thread is counted down: one read and maybe one write of its context byte. A thread whose counter was already 0 becomes ready.
- **Sample RAM.** The copper takes the RAM in every clock nobody else needs it: no CPU access, no sample DMA, no ADPCM fetch. An access takes 3 clocks. While the sample engine records (SAMREC not 0, only in builds with recording), it gets no RAM at all, so every thread stands still until the recording ends.
- **Register bus.** An I/O access takes a free cycle of the internal register bus. The 6502 has priority, and its bus cycles are about 560 ns apart. A chip access costs 2 clocks more than a RAM access.
- **Typical costs,** uncontended: `MOVE` about 10 clocks, an `Rn` operand 3 more, `STORE` about 26, `LDA (R14)+` about 20. A context switch saves and loads 6 bytes. A busy tick of a few hundred instructions takes well under a millisecond.

## 5. Tick

PokeyMAX sits in the POKEY socket and sees no video signals, so it can't detect the VBI itself. But it doesn't need to: the tick counts periods of POKEY's own 15 kHz base clock (PHI2/114), and an ANTIC scanline is exactly 114 PHI2 cycles. A period of **312** (PAL) or **262** (NTSC) is therefore exactly one frame, from the same crystal, and once aligned it stays aligned.

- `CTICK` sets the period in scanlines (1–65535). Other rates, such as 156 for a tune that runs twice a frame, are just other values.
- `CTICK = 0` gives the default, 312. NTSC software writes 262.
- **Milliseconds.** With `CCTRL` bit 3 (`MS`) set, `CTICK` counts milliseconds instead: 1 gives a 1 ms tick, 20 a 20 ms one. They are divided from the 57.344 MHz core clock, so they are the same in PAL and NTSC, and one is always 4,096 clocks of AMY's 4.096 MHz chip clock, but they drift against the video frame. AMY needn't be in the build. `CTICK = 0` is still 312, so set the period.
- `MS` is a level, like run: set it in every `CCTRL` write, or the tick goes back to scanlines.
- A `CTICKH` write restarts the count, so the next tick comes one whole new period later. (Before v0.9 the count carried on; if it had already passed the new period, no tick came until it wrapped at 65,536, about 4 s.) To change the period of a tune locked to the frame, write `SYNC` from the VBI again.
- The phase starts arbitrary. The `SYNC` strobe (`CCTRL` bit 2) restarts the count and gives a tick at once; writing it once from the VBI locks ticks to the frame.
- **`LDA TICK`** gives a program the time: the low 8 bits of a counter that every thread shares. It goes up by one each time a tick counts the waits, so a thread that `WAIT`s *n* ticks reads *n* more afterwards, unless it had to wait for its turn past another tick.
  - It wraps from 255 to 0. `SUB` gives the time since an earlier reading, up to 255 ticks.
  - It stands still while frozen, like the waits. `SYNC`'s tick counts, and only a reset sets it to 0.

## 6. Control registers, IRQ and feature flags

Ten registers at the free end of the SAMPLE block:

| Address | Name | Write | Read |
|---|---|---|---|
| `$D295` | `CCTRL` | bit 0 run; bit 1 `STOPALL` strobe; bit 2 `SYNC` strobe; bit 3 `MS`: the tick period is in ms | bit 0 run; bit 3 `MS`; bit 5 frozen; bit 6 a start is waiting in the latch; bit 7 a thread has an error |
| `$D296` | `CADDRL` | start address, low byte | — |
| `$D297` | `CADDRH` | start address, high byte | — |
| `$D298` | `CSTART` | bits 2–0 thread number: start it at `CADDR` with base `CBASE` and the `CPARAM`s written since the last `CSTART`; bit 7: call it instead; write bits 3–6 as 0 | mask of running threads |
| `$D299` | `CKILL` | mask: stop those threads | mask of threads stopped by an error |
| `$D29A` | `CSIG` | mask: clear those signal flags | signal flags |
| `$D29B` | `CTICKL` | tick period in scanlines, or ms with `MS` set; low byte (taken on the `CTICKH` write) | — |
| `$D29C` | `CTICKH` | high byte; the new period starts on this write | — |
| `$D29D` | `CBASE` | I/O base for `CSTART` | — |
| `$D29E` | `CPARAM` | the next start parameter: R0, R1, … R7 of the started thread (at most 8; more are ignored) | — |

- **Persistence:** `CADDR` and `CBASE` keep their values, so starting the same program again needs only `CSTART`. The `CPARAM` count resets at each `CSTART` and at `STOPALL`.
- **The start latch.** There is one latch. A start waits in it until its thread is at rest, meaning stopped or waiting at a `WAIT`. It never cuts a running slice short.
  - It is served between two instructions of another thread, or between slices.
  - The started thread gets wait 0, an empty stack, ACC = 0 and C = 0.
  - While the latch is full (`CCTRL` bit 6), the 6502 must not write `CPARAM` or `CSTART`. So a start to a busy thread can make the 6502 wait at its next one.
- **A call** (`CSTART` bit 7) runs an entry on a waiting thread without losing the program it is in.
  - The entry runs to its `STOP`, and the thread then goes on with the rest of its `WAIT`. Its PC, base, ACC, C, stack and `REF` counts are as they were.
  - The entry has its own base (`CBASE`), ACC = 0 and C = 0. **R0–R15 are the thread's own,** and `CPARAM`s go to R0 up, as in a start. So the entry can change what the program does next, but a program that is called with parameters must not keep anything in those registers.
  - It runs as one slice, as if locked, so keep it short: other threads and the tick wait until it ends. A tick that comes meanwhile is counted straight after it; a second one would be lost.
  - Its `CALL`s and `REF`s stack above the thread's own, sharing the 8 entries.
  - A call to a stopped thread is an ordinary start. A call to a busy one waits in the latch like any start, and one to a waiting thread is served between slices.
  - While run = 0, a call to a waiting thread stays in the latch (`CCTRL` bit 6 stays 1). Set run = 1 before waiting for the latch.
  - An entry that executes `WAIT`, stalls on `WAITBIT`/`WAITCLR`, or `FORK`s its own thread takes the thread over: the program that was waiting is gone, as after an ordinary start. An error or a `KILL` stops the thread.
- **Run and freeze.** With run = 0, each thread stops at its next instruction outside a `LOCK`. `CCTRL` bit 5 reads 1 once run is 0 and no thread is loaded. At that point the 6502 may write the chips itself, without landing in the middle of a locked sequence. Setting run = 1 resumes every thread where it was.
- **`STOPALL`** stops every thread, clears the error and signal flags, empties the start latch and resets the `CPARAM` count. Power-on does the same. Nothing in PokeyMAX sees an Atari reset, so software writes `STOPALL` before uploading or starting programs.

**IRQ.** The copper uses the sample engine's IRQ registers, whose bits 4–7 were free. Bit 4 of SAMIRQEN (`$D291`) enables the copper IRQ. Bit 4 of SAMIRQACT (`$D292`) reads 1 while any signal flag is set and the IRQ is enabled. `CSIG` says which `SIGNAL`s fired. Unlike the end-of-sample bits it isn't latched: a handler reads `CSIG` and writes the same value back, which clears the flags it saw, and the IRQ ends when no flag is left. Another flag that is set after the read stays set and keeps the IRQ on. The same flag set again between the read and the write merges with the first, since a flag doesn't count, so clear the flags before doing the work they ask for. A `SIGNAL` in the clock of the write or later sets its flag again. Writing 0 to SAMIRQACT bit 4 clears all the flags at once, including any not yet read, so write 1 there when acknowledging a sample IRQ. There is one enable for all eight flags; `$D29F` is free if they ever need one each.

**Feature flags.** The configuration window is 32 bytes: writing `$3F` to CONFIG maps it into `$D210-$D22F`.

| Address | Name | Bits |
|---|---|---|
| `$D220` | `CAPABILITY2` (R) | bit 0 AMY; bit 1 COPPER; bit 2 64 KiB sample RAM (0 = less: 42 KiB, on the 10M08 41 or 45 KiB); bit 3 SIO receive FIFO; bits 4–7 reserved |
| `$D221` | `RESTRICT2` (R/W) | bit 0 COPPER on; bits 1–7 reserved |
| `$D222-$D224` | SIO FIFO | `SIOCTL`, `SIODIV`, `SIOTHR` (sio_fifo_spec.md) |
| `$D225-$D22F` | reserved | |

- `$D22C` stays reserved, so it isn't confused with CONFIG at `$D20C`/`$D21C`.
- **Detect:** a core without the wider window shows POKEY 3 (or a POKEY 1 shadow) at `$D220` even with the configuration mapped. So software maps the configuration, checks that `$D21C` reads 1, and then reads RESTRICT (`$D217`): bit 7 is 0 on a core with the wider window, and 1 on an older one. Only if it is 0 does it read `CAPABILITY2`.
- With RESTRICT2 COPPER = 0 (or RESTRICT SAMPLE = 0), the copper's registers are hidden and read as shadows like the rest of the SAMPLE area.

**Typical start.**
1. Write `STOPALL`.
2. Upload the program.
3. Set the tick period (`CTICKL`, then `CTICKH`).
4. Write `CADDR`, `CBASE`, any `CPARAM`s and `CSTART = 0`.
5. Set `CCTRL` run, and `MS` if the period is in ms.

Thread 0 sets each channel's `BASE`, `FORK`s the channel threads and `STOP`s. Optionally write `SYNC` from the VBI once.

## 7. Context area

The first 512 bytes of sample RAM, `$0000-$01FF`, hold 64 bytes per thread (thread *t* at `64t`):

| Offset | Content |
|---|---|
| 0–1 | PC |
| 2 | wait: ticks left − 1 (the thread is ready when a tick finds it 0) |
| 3 | I/O base |
| 4 | bits 3–0 stack depth, bit 4 count bit 8, bit 5 carry, bit 6 running, bit 7 error |
| 5 | count bits 7–0: instructions left at this level (0 = unlimited) |
| 6 | ACC |
| 8–14 | the last call's start header, laid out like 0–6 |
| 7, 15 | unused |
| 16–31 | R0–R15 (R14/R15: the `STORE` and `LDA (R14)+` pointer) |
| 32–63 | stack: 8 × (return address low, high, outer count, unused) |

- Only the running thread's header is held in flip-flops. The others live in RAM, and R0–R15 are always in RAM.
- Samples and programs must leave this area alone while the copper runs; `STORE` refuses to write into it. The copper only writes to a thread's part once that thread is started, so software that doesn't use the copper can still load samples from `$0000`.
- The address is the `CTX_ADDR` generic of `copper.vhdl` (512-byte aligned).
- The CPU can read it through RAMADDR/RAMDATA, for debugging or to fetch a thread's results (an ACC stored to an `Rn`, a `STORE` pointer). Writing it while the copper runs is undefined.

## 8. Where programs go

The hardware fixes only two things: the context area at `$0000-$01FF`, and that programs are in sample RAM. The rest is up to the software:

- **Address.** A program can be anywhere from `$0200` to the end of the RAM; no address is special. A thread starts where `CADDR` or `FORK` says.
- **Layout.** There can be any number of programs, in any order, and threads can share code and tables. Addresses in `REF`, `JUMP`, `CALL`, `FORK`, `LDT` and the branches are absolute, so a program has to be assembled for the address it is loaded at.
- **Sharing with samples.** Programs, tables, buffers and samples share the RAM. Nothing but the context area is protected, so the software has to keep them apart.

## 9. Serial I/O

The copper can drive POKEY 1's serial port both ways while the 6502 does something else. The 6502's own SIO IRQs (IRQEN bits 3–5) must be off while the copper owns the port.

**Sending.** POKEY 1's IRQST bits are active low (0 = pending), so `WAITBIT IRQST, $10` waits for "serial output needed" and `WAITBIT IRQST, $08` for "serial output complete". Sending a prepared SIO frame is a run of `MOVE SEROUT` / `WAITBIT` pairs, with `MOVE IRQEN` to re-arm the bits.

**Receiving** uses the SIO receive FIFO (sio_fifo_spec.md) and `STORE`. The bytes go straight into sample RAM: MOD samples, copper programs, AMY data. The 6502 never copies them. This example assumes FAST mode with `LEVEL` visible at `$D20B` (`SIOCTL` bit 3), and the thread's base at 0 (POKEY 1):

```
; R0 = number of 16-byte blocks, R1 = remaining bytes (0-15), R15:R14 = destination
rx:     WAITCLR $0B, $F0    ; stall while LEVEL < 16
        LOCK
        REF  st16, 16       ; 16 x STORE $0D
        UNLOCK
        DJNZ rx, R0
        LDA  R1
        JZ   done
tail:   WAITCLR $0B, $FF    ; stall while LEVEL = 0
        STORE $0D
        DJNZ tail, R1
done:   SIGNAL 0            ; tell the 6502 (IRQ if enabled)
        STOP

st16:   STORE $0D           ; 16 of these, 32 bytes
        STORE $0D
        ...
```

- **Wait for 16 bytes, not 1.** A stalled `WAITBIT` costs a context switch per poll (section 4).
- **`LOCK`** keeps the 16 `STORE`s in one slice, past the budget.
- **The whole transfer** can be one thread: send the command frame, wait for ACK and COMPLETE (`STORE` them, or check them with `LDT`), store the data, then `SIGNAL`. The 6502 only starts the thread and waits for the signal.
- **Checksum:** make a second pass over each block with `LDA (R14)+` (section 3.3), or check it from the 6502 through `RAMDATAINC` afterwards. The FIFO goes on receiving during the pass.
- **Sending a buffer:** `LDA (R14)+` / `MOVA $0D` sends the next byte of a frame prepared in sample RAM.
- **Speed:** a `STORE` takes about 0.45 µs, and a 1.5 Mbaud line delivers a byte every 6.7 µs, so the copper keeps far ahead even sharing the RAM with sample DMA.

## 10. Logic

**Measured** with yosys 0.33 (`synth_intel -family max10`) on `copper.vhdl` alone:

| | LUTs | Flip-flops |
|---|---|---|
| copper v0.7.1 | 1294 | 350 |
| with `STORE` | 1402 | 350 |
| with `STORE` and `STOREA` (v0.8) | 1441 | 350 |
| with the 1 ms tick (v0.9) | 1454 | 370 |

The next ones went through GHDL's Verilog output, which gives other totals, so v0.9 is measured again:

| | LUTs | Flip-flops |
|---|---|---|
| v0.9 | 1436 | 370 |
| with the call (v0.10) | 1450 | 372 |
| with the call and `LDA TICK` (v0.10) | 1483 | 380 |
| one adder shared by all the arithmetic | 1433 | 380 |
| with `LDT`, `JZ` and `JNZ` with a register | 1433 | 380 |
| with `INC` | 1470 | 380 |
| with `RSUB` (v0.11) | 1473 | 380 |
| `CSIG` ends the signal IRQ | 1476 | 380 |
| `LDA (R14)+` instead of `STOREA` (v0.12) | 1467 | 380 |
| with `SPLIT` | 1477 | 380 |
| with `MUL` (v0.13), and one 9-bit embedded multiplier | 1513 | 380 |

Regrouping the opcodes (v0.14) makes no real difference: yosys gives 1,652 logic cells after it and 1,664 before, counted another way than in the table.

The copper is in parts now: `copper.vhdl` is the sequencer, with `copper_host.vhdl`, `copper_tick.vhdl`, `copper_threads.vhdl`, `copper_alu.vhdl` and `copper_bus.vhdl` around it. The logic is the same: yosys gives 1,624 LUTs for all of it, and 1,650 for the single file before.

Quartus, the whole `full_quad` build with `SPLIT` and `MUL`: 15,254 of 15,840 LEs, against 15,326 in the build before. The combinational functions went up by 28, the registers by 1 and the 9-bit multipliers from 55 to 56; the fitter packed the rest better.

- No M9K: all thread state is in sample RAM.
- Yosys maps muxes and state machines less tightly than Quartus, so these are upper bounds; the Quartus fitter report for the `full_quad` build is the real figure.
- v0.4's estimate of 410–590 LEs was for the copper before copper++.
- `STORE` and `LDA (R14)+` share three states of their own. If space is ever tight, they could be folded into `st_reg` and `st_regw`.

## 11. Tools and tests

- **Model and assembler:**
  - `copper_tools/copper.py`: a Python model of the instruction set and scheduler, with its tests in `tests/` (`test_store.py` for `STORE` and `LDA (R14)+`);
  - `copasm.py`, beside it: an assembler for this spec's syntax. `copasm.md` describes it.
- `tb_sio_fifo/tb_copper_store.vhd` (GHDL; `tb_sio_fifo/run.sh`) tests `STORE` and `LDA (R14)+`:
  - 40 `STORE`s across a page boundary, then the checksum loop of section 3.3 over them, with the final pointer checked;
  - `LDA (R14)+` keeping C, and the byte going out with `MOVA`;
  - the context-area error for both, also for a pointer that wraps past `$FFFF`;
  - a protected I/O address storing 0;
  - the clocks that both instructions and the checksum loop take.
- `tb_sio_fifo/tb_copper_call.vhd` tests the call: a program with state in its stack, `REF` count, base, ACC and C makes the same writes in the same ticks with calls as without, at each clock around a tick. It also covers freezing, stopped threads, entries that take over, `FORK`s and starts of other threads during a call, and `CKILL`. `test_call.py` runs the same programs in the model.
- `tb_sio_fifo/tb_copper_tick.vhd` tests the tick periods and `LDA TICK`.
- `tb_sio_fifo/tb_copper_sigirq.vhd` tests the signal IRQ through `sample/top.vhdl`: which writes end it, and a `SIGNAL` at each clock around a `CSIG` write.
- `tb_sio_fifo/tb_copper_alu.vhd` tests the arithmetic: each result and carry, with edge values and pseudo-random ones. `test_alu.py` does the same in the model.
