# Copper pain points: porting the three AMY players

What got in the way while moving the drum machine, the AMY Music Box and amyconv (all four
sets) from the AMY note engine to copper++ (spec v0.6), roughly in order of how much it hurt.
Each has the workaround the players use now and a suggested fix. Items marked **resolved** are
in the core now (spec v0.10), and are kept so that the numbering stays the same. The players
use the exact tick (6a), but still work around 1, 3 and 4.

Still open: 2, 5, 6, 7 and the rest of 8.

How it went overall: one generic copper program (`amycop.py`, 1.2 KB of code, the same for
every player; only its tables come from the instruments) replaces the engine. In the models,
every player except Draconus produces audio bit-identical to its engine version (item 6 below
explains Draconus). The 6502 sends one copper start per old engine event, and its worst frame
costs about 7–8 % more cycles than with the engine, before any waits on the start latch.

## 1. A start to a busy thread makes the 6502 wait (resolved)

There's one start latch, and a start was only taken when its thread was at rest. So when the
6502 sent a second event to a busy voice, the latch stayed full, and its next start, for any
voice, waited until the copper had finished the first event. That could happen with:

- a closed hat's off straight after its on;
- a snare's wires choke;
- amyconv's legato second note;
- a vibrato jump just before a note.

| Player | Back-to-back starts | 6502 wait per frame, worst (core-clock RAM / 2×PHI2 RAM) |
|---|---|---|
| Drum machine | 325 of 1,140 | 0.2 / 1.0 ms |
| AMY Music Box | 12 of 864 | 0.7 / 2.6 ms (set-up: four Rev C selects) |
| amyconv Draconus | 638 | 0.45 / 2.7 ms |
| amyconv Axel F (MOD) | 1,930 | 0.4 / 2.0 ms |

The waits are estimates: the earlier start's RAM accesses and AMY commands at about 2.44 µs
each, less the 6502's own time between the two starts. The old engine had a 16-event queue,
so the 6502 never waited.

The players now merge most back-to-back events into one start (`cop.h`, `amyconv.s`), so they
send far fewer of them than the table says. The estimates were also too high: they gave the
6502 only 10 µs between two starts, but amyconv takes about 200 µs. With the 6502 player in py65
against a timed copper model (uncontended core-clock RAM), none of amyconv's nine tunes ever waits
on the old core, even in the build that merges nothing.

**Now:** a start to a busy thread becomes its pending start, in the spare bytes of its context
area, and the latch is free again (spec section 6). One per thread, with up to 4 parameters. Only a
player that sends its starts much faster notices. As a bound, here are the 6502's waits with the
register writes only 8 cycles apart (first 60 s of a tune; the drum machine's and Music Box's
test logs):

| Player | Merging | Old core: total, worst frame | With pending starts |
|---|---|---|---|
| amyconv Axel F (MOD) | yes | 9.3 ms, 0.21 ms | 0.7 ms, 0.17 ms |
| amyconv Axel F (MOD) | no | 31.1 ms, 0.93 ms | 0.7 ms, 0.17 ms |
| amyconv Warhawk | no | 13.7 ms, 0.45 ms | 0.004 ms |
| amyconv Draconus | no | 10.0 ms, 0.44 ms | 0 |
| Drum machine | yes | 0.04 ms, 0.04 ms | 0 |
| AMY Music Box | yes | 0.5 ms, 0.47 ms (set-up) | 0 |

So new players can send each event as its own start. The combined two-note-on start has 5
parameters, so it still waits in the latch if its voice is busy.

## 2. A start always replaces the program

amyconv's vibrato is a frequency jump, now a copper start on the voice, so it ends whatever
that thread was waiting in: a retrigger loop or the release ceiling's decay loop. amyconv's
instruments have no retriggers, and vibrato only goes to sounding voices, so nothing is lost
today. Any instrument with a retrigger would break, though: a pitch effect would cancel its
retriggers.

**Fix:** a start flag, for example in a CSTART bit, meaning "call this entry from where the
thread is". The thread pushes its PC and remaining wait, runs the entry to RET, then carries on
waiting. That gives message handling without losing state. A cheaper partial fix is a host
write to one thread register (`CPOKE t, r, v`), for parameters that only change a running loop.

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

## 5. No clock a program can read

Threads can't tell the time. That means:

- they can't share a vibrato phase;
- they can't timestamp an event;
- they can't reproduce the engine's global 8 ms grid (item 6).

**Fix:** `LDA TICK`, giving the low byte of a free-running tick counter (8 flip-flops plus a
mux input).

## 6. The one difference from the engine: release decay timing

The engine decays a released note's ceiling in steps of its global 8 ms grid. It counts grid
lines between the release and the next note: `t/8 − t_off/8`. The copper decays it every 8 ms
from the release, so `(t − t_off)/8`. The two counts differ by one when the release's phase
on the grid is later than the note's.

Only once in all the tests does that change a "rising attack" decision: Draconus at 80.04 s,
voice 3, seven harmonics with an attack slope instead of a jump. The audio difference there is
37 RMS against a signal of about 2,660 RMS, roughly −37 dB. Arguably the copper is the more
accurate of the two. Matching the engine exactly needs item 5.

## 6a. The tick isn't 1 ms (resolved)

The players used CTICK = 16 scanlines for a "1 ms" tick, which is 1.0285 ms in PAL and 1.0191 ms in
NTSC. So retriggers and the release ceiling's 8 ms steps ran 2.9 % (PAL) or 1.9 % (NTSC) slow.

**Now:** with CCTRL bit 3 (MS) set, CTICK counts exact milliseconds instead of scanlines. They are
divided from the 57.344 MHz core clock, which AMY's chip clock also comes from, so a tick is always
4,096 AMY clocks and keeps step with the envelopes the ceiling model shadows. It works without AMY
in the build too. Scanlines stay the default, for frame-locked music. The players now write
CTICK = 1 and set bit 3 in every CCTRL write, so they need a core with spec v0.9.

## 7. Arithmetic gaps

Each of these cost code or registers in the generic program:

- **No add-with-carry or subtract-with-borrow:** the 16-bit pitch-offset sum and clamp take
  14 instructions of branches.
- **No shifts:** the voice's harmonic base (8v or 16v) has to come in as a start parameter.
- **`LDT` indexes only 256 bytes:** tables per instrument and harmonic must fit in 256 entries
  (12 × 16 = 192 just fits), and the 13 per-instrument fields are packed into the unused slots
  of those blocks.
- **WAIT takes only constants:** a retrigger period from a table is a DJNZ loop of `WAIT 8`.
- **A thread can't know its own number:** each voice's constants come in through a one-off
  start at set-up (vinit).

**Fixes, roughly by value:**
- ADC/SBC.
- ASL/LSR.
- `WAIT Rn`.
- `LDT addr, Rn` (address + ACC + 256 × Rn).
- R15 set to the thread number at every start.

## 8. Smaller things

- **Detection (resolved):** `CAPABILITY2` bit 1 says there is a copper, and `RESTRICT2` can hide
  it (spec §6). The players still detect it by reading CCTRL's run bit back.
- **Writes per event:** a note on is 5 writes plus a latch poll, against the engine's 4.
- **6502 cycles:** about the same. Draconus's worst frame is 2,373 cycles (2,213 with the
  engine) and the MOD's is 2,785 (2,571), not counting the waits in item 1.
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
