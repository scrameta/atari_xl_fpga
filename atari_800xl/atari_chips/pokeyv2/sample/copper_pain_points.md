# Copper pain points: porting the three AMY players

What got in the way while moving the drum machine, the AMY Music Box and amyconv (all four
sets) from the AMY note engine to copper++ (spec v0.6), roughly in order of how much it hurt.
Each has the workaround the players use now and a suggested fix. Items marked **resolved** are
in the core now (spec v0.11), and are kept so that the numbering stays the same. The players
use the exact tick (6a), calls (2) and the arithmetic (7), but still work around 3.

Still open: 6 and the rest of 7 and 8. Item 1 turned out not to be a problem.

How it went overall: one generic copper program (`amycop.py`, 1.2 KB of code, the same for
every player; only its tables come from the instruments) replaces the engine. In the models,
every player except Draconus produces audio bit-identical to its engine version (item 6 below
explains Draconus). The 6502 sends one copper start per old engine event, and its worst frame
costs about 7–8 % more cycles than with the engine.

## 1. A start to a busy thread makes the 6502 wait (not a problem in practice)

There's one start latch, and a start is only taken when its thread is at rest. So when the 6502
sends a second event to a voice that is still busy, the latch stays full, and its next start, for
any voice, waits until the copper has finished the first event. That could happen with:

- a closed hat's off straight after its on;
- a snare's wires choke;
- amyconv's legato second note;
- a vibrato jump just before a note.

**The estimates here were wrong.** This item used to give waits of 0.2 to 0.7 ms in the worst frame.
They assumed the 6502 needs only 10 µs between two starts to the same voice. The players take much
longer, and by then the copper has finished. In py65 against a timed copper model (uncontended
core-clock RAM):

- **amyconv:** typically 200 µs or more between two starts to the same voice, and never under 120 µs
  in the first minute of each tune. None of the nine tunes ever waits, vibrato included, even in
  the build that doesn't merge events (`NOMERGE`). `latchbench.py`, next to the player, repeats this.
- **Drum machine and Music Box:** their driver, `cop.h`, takes at least 270 µs between two starts, even
  called back to back. With each player's instruments, a select, an on and an off sent as separate
  starts to one voice never waited. The whole players weren't run this way.

So the players' merging of back-to-back events into one start (`cop.h`, `amyconv.s`) isn't needed for
this, though it does no harm.

Only a player that sends its starts much faster would wait. As a bound, here are the 6502's waits
with the register writes only 8 cycles apart (first 60 s of a tune; the drum machine's and Music
Box's test logs):

| Player | Merging | Total | Worst frame |
|---|---|---|---|
| amyconv Axel F (MOD) | yes | 9.3 ms | 0.21 ms |
| amyconv Axel F (MOD) | no | 31.1 ms | 0.93 ms |
| amyconv Warhawk | no | 13.7 ms | 0.45 ms |
| amyconv Draconus | no | 10.0 ms | 0.44 ms |
| Drum machine | yes | 0.04 ms | 0.04 ms |
| AMY Music Box | yes | 0.5 ms | 0.47 ms (set-up) |

**Tried and left out:** a pending start per thread, kept in the thread's context area, which frees the
latch at once. It works in simulation and cuts the MOD's bound to 0.7 ms, but costs about 56 LUTs
for no gain in today's players. It is in PR 12 (closed, not merged), branch
`feature/scrameta/copper-pending-start`, in case a faster player ever needs it.

## 2. A start always replaces the program (resolved)

amyconv's vibrato is a frequency jump. As a copper start on the voice, it ended whatever that
thread was waiting in: a retrigger loop or the release ceiling's decay loop. amyconv's
instruments have no retriggers, and vibrato only goes to sounding voices, so nothing was lost.
Any instrument with a retrigger would have broken, though: a pitch effect would cancel its
retriggers.

**Now:** `CSTART` bit 7 is a call (spec §6). The entry runs to its STOP, and the thread then goes on
with the rest of its WAIT. It costs about 14 LUTs and 2 flip-flops, because the waiting thread's
context stays where it is in sample RAM: nothing is pushed. The other idea here, a host write to one
thread register (`CPOKE t, r, v`), couldn't write a pitch in the middle of a wait: the program would
have had to look for it.

amyconv sends its vibrato as a call now. The vib entry takes its frequency in R0 and R1, where the
note's program keeps its note and level, so that program moves the level to another register while it
waits for a retrigger. `test_vib.py` checks it; no tune has both yet, so every tune's AMY writes are
the same as before.

## 3. The 6502 can't safely write the chip while the copper runs (resolved)

Freezing (CCTRL run = 0) could stop a thread inside a locked command, so the players stop every
thread with STOPALL before they write the chip themselves, and lose the threads' loops.

**Now:** a freeze takes effect only outside a LOCK, and CCTRL bit 5 reads 1 once every thread is
at a clean point. The 6502 sets run = 0, waits for the bit, writes the chip, and sets run = 1
again, without losing any thread.

## 4. No flow control from AMY (resolved)

AMY's write FIFO is 4 deep and drops a write when it's full, so the copper programs wait for AMY
to be idle (`WAITBIT $C0, $80`) before every command.

**Now:** the register bus holds the copper's write until AMY's FIFO has room. Its writes are never
dropped, and its programs need no WAITBITs for AMY. The 6502 still has to poll before its own
writes.

## 5. No clock a program can read (resolved)

Threads couldn't tell the time. That meant:

- they couldn't share a vibrato phase;
- they couldn't timestamp an event;
- they couldn't reproduce the engine's global 8 ms grid (item 6).

**Now:** `LDA TICK` (`$FE`) gives the low byte of a tick counter that all threads share (spec §5).
It costs about 33 LUTs and 8 flip-flops. The players don't use it.

## 6. The one difference from the engine: release decay timing

The engine decays a released note's ceiling in steps of its global 8 ms grid. It counts grid
lines between the release and the next note: `t/8 − t_off/8`. The copper decays it every 8 ms
from the release, so `(t − t_off)/8`. The two counts differ by one when the release's phase
on the grid is later than the note's.

Only once in all the tests does that change a "rising attack" decision: Draconus at 80.04 s,
voice 3, seven harmonics with an attack slope instead of a jump. The audio difference there is
37 RMS against a signal of about 2,660 RMS, roughly −37 dB. Arguably the copper is the more
accurate of the two. Matching the engine exactly would need the program
to follow the grid with `LDA TICK` (item 5).

## 6a. The tick isn't 1 ms (resolved)

The players used CTICK = 16 scanlines for a "1 ms" tick, which is 1.0285 ms in PAL and 1.0191 ms in
NTSC. So retriggers and the release ceiling's 8 ms steps ran 2.9 % (PAL) or 1.9 % (NTSC) slow.

**Now:** with CCTRL bit 3 (MS) set, CTICK counts exact milliseconds instead of scanlines. They are
divided from the 57.344 MHz core clock, which AMY's chip clock also comes from, so a tick is always
4,096 AMY clocks and keeps step with the envelopes the ceiling model shadows. It works without AMY
in the build too. Scanlines stay the default, for frame-locked music. The players now write
CTICK = 1 and set bit 3 in every CCTRL write, so they need a core with spec v0.9.

## 7. Arithmetic gaps (mostly resolved)

The program had no way to do these directly:

- **Look up by a register:** every `LDT` had an `LDA Rn` in front of it.
- **Subtract from a register:** the value went to a temporary register first.
- **Count up:** `LDA`, `ADD #1`, `STA`, twice per harmonic.

**Now:** spec v0.11 has `LDT`, `JZ` and `JNZ` with a register, `INC` and `RSUB` (§3.2).
The copper is no larger, because the arithmetic now shares one adder (§10).

The players use them now (all but `LDA TICK`, item 5). Measured on a trial version of `amycop.py`, with
every tune of the four amyconv sets, the drum machine and the Music Box (78.6 million instructions, 8
harmonics); the shipped one is 1,201 bytes, 8 of them to keep the level during a vibrato call:

| Trial program | Instructions executed | RAM accesses | Code bytes |
|---|---|---|---|
| before | 100 % | 100 % | 1,299 |
| with all of them | 70.2 % | 78.4 % | 1,193 |

Every AMY write is the same, in the same tick. Each one's share, measured
by itself on top of the rewriting, on the first 14 s of each tune:

| Added | Instructions | RAM accesses | Code bytes |
|---|---|---|---|
| rewriting only: the band test as `k - harmonics`, one branch | -2.2 % | -2.2 % | -12 |
| `LDT`, `JZ`, `JNZ` with a register | -8.8 % | -3.5 % | -50 |
| `INC` (with a `DJNZ` counter) | -11.3 % | -8.3 % | -8 |
| `RSUB` | -7.2 % | -7.5 % | -36 |

**Still open,** and not worth their logic for the players:

- **No add or subtract with carry:** the 16-bit pitch-offset sum takes branches. `ADC` and `SBC` were
  tried, and would save 14 bytes and no time. They are in commit 0344e4d, before they were taken out.
- **No shifts:** the voice's harmonic base (8v or 16v) has to come in as a start parameter.
- **`LDT` indexes only 256 bytes:** tables per instrument and harmonic must fit in 256 entries
  (12 × 16 = 192 just fits), and the 13 per-instrument fields are packed into the unused slots
  of those blocks.
- **WAIT takes only constants:** a retrigger period from a table is a DJNZ loop of `WAIT 8`.
- **A thread can't know its own number:** each voice's constants come in through a one-off
  start at set-up (vinit).

## 8. Smaller things

- **Detection (resolved):** `CAPABILITY2` bit 1 says there is a copper, and `RESTRICT2` can hide
  it (spec §6). The players still detect it by reading CCTRL's run bit back.
- **Writes per event:** a note on is 5 writes plus a latch poll, against the engine's 4.
- **6502 cycles:** about the same. Draconus's worst frame is 2,373 cycles (2,213 with the
  engine) and the MOD's is 2,785 (2,571).
- **Copper time:** a note costs 550–940 copper instructions and 1,900–3,200 RAM accesses,
  most of them register operands. How fast that is depends on the RAM arbiter: give the
  copper every free cycle at the core clock.
- **The image needs a home:** the players put it at $E000-$EFFF of sample RAM, so they can't
  use that part for samples. A player that also plays samples has to share the RAM by
  convention.

## What worked well

- **One copper program for three players:** they only supply tables.
- **No instrument data or engine code left in the 6502's memory:** the image is uploaded by an
  XEX load segment that the player then overwrites. amyconv's set 1 shrinks by about 1 KB.
- **LOCK made multi-write commands safe:** the RTL check found every AMY command whole.
- **The model and RTL agree:** the drum machine's first 1.5 s on the testbench gives every
  voice's commands in the model's order.
