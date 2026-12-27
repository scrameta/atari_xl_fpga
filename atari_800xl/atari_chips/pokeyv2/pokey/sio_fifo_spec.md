# PokeyMAX SIO receive FIFO — spec v0.7 (implemented)

A receive FIFO on POKEY 1's serial input, so data can come into the Atari faster and survive DMA and interrupt latency. Receive only: SEROUT is unchanged.

Changes from v0.6:

- **On/off is a saved setting, on by default** (section 2.4): bit 6 of `$D210` and of config word 0, 0 = on. The border powers up at `$10`, as on Simius' board, or at `$00` when the setting is off. The settings list (section 9) isn't needed for this and is still not implemented.

Changes from v0.5, after Simius' answers:

- **Two more conditions for BASIC mode,** as on his board: AUDCTL must be `$28`, and SKCTL must not be on the external clock (bits 5–4 both 0). Otherwise the FIFO is transparent (section 2.1). Implemented and tested.
- **The temporary border is kept until power-off or the next border write**, which matches what was implemented (a flush leaves it alone).
- **His new device's default border is `$10`** (section 2.4).

Changes from v0.4 (from the implementation on `feature/fifo-impl`):

- **Implemented** in `pokey/pokey.vhdl` (generic `SIO_FIFO_DEPTH_LOG2`) and wired in `pokeymax_core.vhdl` (generic `enable_sio_fifo`, on in the `full_quad` copper build in `build.sh`). The settings list (section 9) is not implemented yet.
- **Writing `SIOBORDER` sets the current border as well as the default**, like `%11aaaaaa`, so a value written at power-up takes effect at once (section 2.4).
- **The idle timeout** runs from a free-running copy of the fine divisor in FAST RX. The receive clock can't be used, because it stops while the line waits for a start bit. Outside FAST RX it uses the 15 kHz clock: 32 ticks, about 2 ms (section 3.3).
- **Indexed stores to `$D20D` pop a byte** (section 2.3).
- Logic, measured with yosys (section 7).

Changes from v0.3:

- **Neither the FIFO nor the settings list needs the copper or the sample engine** (new section 10). Both work in a build with `enable_sample = 0` and `enable_copper = 0`.
- **Any read of SERIN pops, the copper's included**, so the copper's new `STORE` instruction (copper_spec.md v0.8) can receive into sample RAM (section 4.1).
- When the pop happens on a 6502 read (section 6).

Changes from v0.2:

- **Saved settings become a list of register writes in flash** (new section 9), replacing the two fixed packed words. The packed words have no room left: `SIOBORDER` alone needs 6 bits and there are no 6 free contiguous bits. The 3-bit border code from v0.2 is dropped; `SIOBORDER` is saved in full.
- `CAPABILITY2` bit 4 says a core loads the list. Cores without it, including every core with the 16-byte config window, keep the old packed words.

Changes from v0.1:

- **BASIC mode is controlled only by the border.** Border `$00` means the FIFO is never active (transparent). Software turns the FIFO on by writing a border to `$D20C`, so there is no separate enable bit (section 2).
- **The power-up default border is a saved setting** (`SIOBORDER`, `$D21A`, stored in flash by pokeycfg). Users of software that relies on Simius' always-on default can set it there; the PokeyMAX default is `$00`, transparent (section 2.4). *(Superseded in v0.7.)*
- **FAST mode is for custom software with matching peripheral firmware.** The software detects PokeyMAX and the peripheral, then sets up both ends itself, so there's no rate negotiation to standardise (section 5).
- `SIOCTL` bits renumbered now that the enable bit is gone.

Constraints:

- One M9K (freed from AMY) and about 300–400 spare LEs, on the 10M16 build.
- POKEY can't DMA into Atari memory, so the 6502 still copies every byte. The design aims to make that copy as cheap as possible, not to get round it.
- With the border at `$00` and FAST off, the chip behaves exactly as now.

Items marked **[open]** still need a decision.

## 1. Overview

- The FIFO is **1024 × 9 bits** in one M9K, used simple dual port:
  - write port: the serial side (POKEY's receive shift register)
  - read port: the 6502 side (SERIN)
  - bits 7–0 hold the byte, bit 8 its framing error.
- It sits **after** POKEY's shift register, not before it as Simius' board does. Bytes go straight into the FIFO with no re-serialising, so no latency is added.
- Two modes:

| Mode | Turned on by | For |
|---|---|---|
| BASIC | a border above `$00` (written to `$D20C`, or the saved default) | Simius-compatible: invisible to software, per-byte IRQs, makes the standard high-speed divisors reliable with DMA on |
| FAST | `SIOCTL` bit 0 | custom software and peripheral firmware: a fine baud divisor of 1–2 Mbaud, a level register for unrolled block reads, a threshold IRQ |

- A generic `SIO_FIFO_DEPTH_LOG2` (10, or 0 for none) lets builds without a free M9K (10M08, 42 KiB) leave it out. `CAPABILITY2` bit 3 says whether it is there.

## 2. BASIC mode (Simius-compatible)

### 2.1 When the FIFO is in use

As on Simius' board, the FIFO is active only above a baud-rate **border**:

```
fifo_active = FAST RX
           or (AUDCTL = $28 and SKCTL(5:4) /= 00 and AUDF4 = 0 and AUDF3 < border)
```

- Border `$00` can never be beaten (`AUDF3 < 0` is impossible), so it means transparent. No enable bit is needed.
- The other conditions are Simius':
  - **AUDCTL `$28`:** channels 3 and 4 joined, channel 3 at 1.79 MHz, the usual high-speed SIO set-up.
  - **SKCTL bits 5–4 not both 0:** not clocked from the external clock pin.
  - **AUDF4 = 0.**
- With the FIFO bypassed, SERIN, IRQST bit 5 and SKSTAT behave exactly as now. That always applies to cassette, 19,200 baud and so on.
- The OS writes SKCTL `$23` to transmit the command frame and `$13` to receive; both keep the FIFO active.
- A change of `fifo_active` takes effect **only while the FIFO is empty**, so bytes already in it are never lost or reordered.

### 2.2 Commands written to `$D20C`

`$D20C` is also PokeyMAX's CONFIG register (`$3F` opens the config window, anything else closes it), so both decodes see every write:

| Value | Simius meaning | PokeyMAX here |
|---|---|---|
| `$3F` | init (flush) | **opens the config window only, no flush** (otherwise opening the window mid-transfer would drop bytes) |
| `$00–$7F` except `$3F` | init: flush the FIFO | flush; closes the config window |
| `%10aaaaaa` | temporary border = `aaaaaa` | border := `aaaaaa`; closes the config window |
| `%11aaaaaa` | default border = `aaaaaa` | default := `aaaaaa` and border := `aaaaaa`; closes the config window. This is the same register as `SIOBORDER`, and it is not saved in flash. |

- **The temporary border is kept until power-off or the next border write** (Simius). A flush doesn't change it; on PokeyMAX, reset means power-off.
- **The default on Simius' board doesn't survive power-off.** It powers up at `$10`, and a `%11aaaaaa` write sets it to `aaaaaa` until power-off.
  - PokeyMAX does the same: a `%11` write sets the default and the border, and never touches flash. The power-up value comes from the saved setting instead (section 2.4).
  - **[open, minor]** He said "the first write" of `%11aaaaaa`: whether later `%11` writes are ignored until power-off. PokeyMAX takes every one.
- A write closing the config window is harmless for Simius software; on a stock machine, the same writes go to unused POKEY space anyway.

### 2.3 What software sees while the FIFO is active

- **SERIN** returns the oldest byte and removes it. Reading an empty FIFO returns the last byte read and removes nothing.
  - **Any read pops**: the 6502's, and the copper's (`STORE $0D`). Copper programs must not point `WAITBIT` at SERIN; they wait on `LEVEL` instead.
  - **Dummy reads count.** The 6502's indexed and indirect stores (`STA $D20D,X`, `STA (zp),Y`) read their target before writing it, so writing SEROUT that way while the FIFO holds bytes takes one. The OS writes SEROUT with an absolute `STA`, which doesn't.
- **IRQST bit 5** follows "FIFO not empty" (gated by IRQEN bit 5) **live; it is not latched.**
  - The XL OS IRQ dispatcher clears and re-enables IRQEN bit 5 *before* jumping through VSERIN to read SERIN. Driven live, the bit comes back straight after the re-enable (the byte is still there), drops again when SERIN is read and the FIFO empties, and stays down if more bytes remain, so the next IRQ follows the RTI immediately. Unmodified IRQ-driven code takes one IRQ per byte and never sees a spurious one.
  - Code that polls IRQST and then acks works the same way.
- **SKSTAT bit 5 (overrun, active low)** goes low when a byte arrives with the FIFO full; that byte is dropped. SKRES clears it.
  - The POKEY rule ("IRQ still pending") does not apply in FIFO mode.
- **SKSTAT bit 7 (framing, active low)** goes low when **the byte just read from SERIN** had a framing error (bit 8 of the FIFO word), so the error lines up with the byte it belongs to. SKRES clears it.
- **SKSTAT bits 4 and 1** (serial in, shift register busy) still show the line and the shift register, not the FIFO.
- **Flush** happens on a `$D20C` init write, on SKCTL init mode (bits 1:0 = 00), on `SIOCTL` bit 7, and on reset. SKRES does not flush.

### 2.4 The saved setting and the default border

The FIFO has one saved setting, on or off:

| Where | |
|---|---|
| `$D210` bit 6, config word 0 bit 6 | 0: on, the border powers up at `$10`. 1: off, it powers up at `$00` |

- **0 means on**, because no core or pokeycfg has used the bit, so every board already configured has 0 there. After an update the FIFO is on without saving the settings again.
- **Off is only the starting point.** Software can still turn the FIFO on with a border write.
- **The core sets both borders only when the bit changes**, at power-up or on a `$D210` write. A program that writes `$D210` for another setting doesn't disturb a border set by software.
- pokeycfg shows the setting when `CAPABILITY2` bit 3 is set. Without the FIFO the bit reads 0 and does nothing.
- It needs `enable_flash = 1` to be saved, but not the copper or the sample engine.

| Addr | Name | |
|---|---|---|
| `$D21A` | `SIOBORDER` | bits 5–0: the default border (read/write). A write also sets the current border. `$10` after power-up, or `$00` if the saved setting is off. The value itself is not saved. |

- `$D21A` is config page 1, offset A, which is unused today. **[check]** whether sidmax uses it.
- Useful values:

| Border | FIFO active for |
|---|---|
| `$00` | never (transparent; the saved setting off) |
| `$08` | `AUDF3` ≤ `$07`, about 64 kbaud and up |
| `$10` | `AUDF3` ≤ `$0F`, about 41 kbaud and up (the saved setting on, the default; also Simius' default on his new device) |

- `$10` was chosen because software written for Simius' board may never write a border and rely on that default. Existing high-speed SIO code works either way: with `$00` it just doesn't get the FIFO.

## 3. FAST mode (custom software)

FAST mode keeps everything in section 2.3 and adds:

### 3.1 Registers

These are setup registers in config page 2. Open the window with `$3F` → `$D20C`, write them, and close it with a flush value (e.g. `$00` → `$D20C`) **before** sending the command.

| Addr | Name | Bits |
|---|---|---|
| `$D222` | `SIOCTL` | 0 FAST RX, 1 FAST TX, 2 threshold IRQ, 3 LEVEL visible at `$D20B`, 7 flush (strobe, reads 0) |
| `$D223` | `SIODIV` | fine divisor D: bit rate = 57.344 MHz / (2·(D+1)) = 28.672 MHz / (D+1) |
| `$D224` | `SIOTHR` | IRQ threshold, 1–255 |

And one runtime register in POKEY 1 space, so the transfer loop never needs the config window:

| Addr | Name | |
|---|---|---|
| `$D20B` read | `LEVEL` | bytes in the FIFO, saturating at 255 (when `SIOCTL` bit 3 is set; otherwise `$D20B` reads as now) |

- `SIOCTL` resets to `$00`, so FAST mode is always off until the software turns it on. It is not a saved setting.
- `CAPABILITY2` (`$D220`) bit 3 = SIO FIFO present. Together with the version, that's what the software checks before using FAST mode. (Bit 4 is the settings list, section 9.)

### 3.2 Fine baud divisor

| D | Bit rate | Nearest FTDI rate | Error |
|---|---|---|---|
| 13 | 2.048 M | 2 M | +2.4 % |
| 18 | 1.509 M | 1.5 M | +0.6 % |
| 28 | 0.989 M | 1 M | −1.1 % |
| 55 | 0.512 M | 0.5 M | +2.4 % |

- **FAST RX:** the receive shift register is clocked from the D counter in place of `audf3_pulse`, and it bypasses the `enable_179` delay line. The start-bit resync (`async_serial_reset`) reloads the D counter. Each bit is two enables, as now, so sampling lands mid-bit to within one 57 MHz clock.
- In FAST RX the FIFO is always active (the border is ignored).
- **FAST TX** clocks SEROUT from the same counter, so command frames go out fast as well. Since the custom software controls both ends, running everything at one rate avoids switching the peripheral's UART between command and data (awkward for FTDI). Recommended; about 10 LEs. **[open]**

### 3.3 Threshold IRQ

With `SIOCTL` bit 2 set, IRQST bit 5 follows, live:

```
(LEVEL >= SIOTHR) or (not empty and idle)
```

- *idle*: no byte has finished for 32 half-bit ticks.
  - In FAST RX the ticks come from a free-running copy of the fine divisor, so that's 16 bit times, about 1.6 characters at any rate. The receive clock itself can't be used, because it stops while the line waits for a start bit.
  - Outside FAST RX the ticks are the 15 kHz clock, about 2 ms.
  - This releases the tail of a frame that never reaches the threshold.
- Fixed timeout, no register.

### 3.4 Reading it

Without DMA, the copy loop is the limit. With `LEVEL`, there is no status check per byte:

```
wait    LDA LEVEL        ; $D20B
        CMP #32
        BCC tail         ; fewer than 32: done, or wait/time out
        LDA SERIN
        STA buf+0,Y      ; 4 + 5 = 9 cycles a byte
        LDA SERIN
        STA buf+1,Y
        ...              ; x32
        TYA
        CLC
        ADC #32
        TAY
        BNE wait         ; next block in this page
```

- About 9.5 cycles a byte including the loop overhead. A fully unrolled `LDA SERIN / STA abs` costs 8.
- In `tail`, LEVEL below 255 is exact, so the last bytes can be read without guessing.

## 4. Speed

| | Line rate | Bytes/s |
|---|---|---|
| POKEY divisor 0 (BASIC, any peripheral) | 127.8 kbaud | 12.8 K |
| CPU copy, screen off, 9.5 cycles/byte | — | ~188 K |
| CPU copy with a normal GR.0 screen | — | roughly a third less **[measure]** |
| FAST, D = 18 | 1.5 Mbaud | 150 K |

- The CPU drains while the frame arrives, so a transfer takes roughly max(line time, copy time). Going much above the copy rate gains little, which supports capping the useful range at about 1–2 Mbaud.
- The 1 KiB FIFO still lets a whole frame (up to a 512-byte sector: 515 bytes with ACK, checksum and COMPLETE) arrive while the CPU is busy elsewhere, and be copied afterwards.
- **Per-sector overhead dominates small sectors.** A 5-byte command at 19,200 baud takes 2.6 ms, plus the device's ACK and COMPLETE turnaround; a 256-byte sector at 1.5 Mbaud takes 1.7 ms. Custom software and firmware can avoid it: send commands at the FAST rate (FAST TX), and ask for large transfers rather than one sector at a time.

### 4.1 Memory-mapped access, DMA to sample RAM

- **A memory-mapped window gives no gain.** `LDA SERIN` is already a 4-cycle absolute read, and the other half of the cost is the `STA` into Atari RAM, which only DMA could remove.
- **Into sample RAM, use the copper**, not a dedicated DMA. Data meant for PokeyMAX itself (MOD samples, copper programs, AMY data) need never pass through the 6502:
  - The copper's `STORE io` instruction (copper_spec.md, section 3.3) reads an I/O address and writes it to sample RAM through a pointer. `LDA (R14)+` reads the RAM back through the same pointer, for the checksum or to send a buffer (yosys: about +140 LUTs for both, section 10 there).
  - A dedicated SIO→sample RAM DMA would cost about 40–60 LEs.
  - A copper thread can send the command frame, store the reply as the FIFO fills, and `SIGNAL` the 6502 at the end. At about 0.44 µs per `STORE`, it keeps well ahead of a 1.5 Mbaud line.
  - This needs a build with the copper. The FIFO itself doesn't (section 10).

## 5. Peripherals

- **BASIC** needs nothing new: any peripheral at the existing high-speed divisors (RespeQT, SIO2PC, FujiNet, SDrive-Max).
- **FAST** is for custom software with matching peripheral firmware. The software:
  1. detects PokeyMAX (version, `CAPABILITY2` bit 3),
  2. detects the peripheral (its own command at a standard rate),
  3. tells the peripheral the rate and switches to it,
  4. sets `SIODIV` and `SIOCTL`.

  How the peripheral is told is up to that software and firmware; this spec doesn't define it. A defined way back to a standard rate (a timeout, or a command sent at the standard rate) is worth building into the firmware, so a crashed program doesn't leave the peripheral deaf.

## 6. Implementation notes (pokey.vhdl)

- FIFO write: where `serial_ip_ready_interrupt` fires, write `{framing, serin_shift_reg(9 downto 2)}` when `fifo_active`; when it's not, update `serin_reg` as now.
- Pointers: 11-bit write and read pointers. Level = write − read; full = level(10), empty = (level = 0).
- The M9K read address is the read pointer itself, with the output registered. Reads of SERIN are always well apart, so the head byte is always ready without a look-ahead mux. 6502 reads are dozens of clocks apart, and copper `STORE`s about 25.
- **When to pop.**
  - **6502:** pop in the clock *after* slave_timing has taken the read data (the `CPU_AFTER_REG` cycle, or the end of the bus cycle). It must happen exactly once per bus cycle, however many clocks the address is presented for. Popping earlier would hand the 6502 the next byte.
  - **Copper:** data is taken at the ack (`COPPER_CYCLE`), so pop on that clock.
  - In both cases the decrement takes effect on the next clock, and the new head byte appears about two clocks later.
- IRQST bit 5: in FIFO mode, replace the `serial_ip_ready_interrupt` set with the live term from 2.3 / 3.3. The existing `irqst_next <= irqst_reg or not(irqen_reg)` masking stays.
- `$D20C` writes reach the CONFIG decoder in `address_decode.vhdl` (`config_addr(12)`). Pass the write strobe and data to the FIFO from there, so mono/stereo folding doesn't matter.
- The border compare (AUDCTL = `$28`, SKCTL bits 5–4 ≠ 00, AUDF4 = 0, AUDF3 < border) uses registers already in pokey.vhdl. With border `$00` the compare is always false, so no separate enable is needed.

## 7. Logic

**Measured** with yosys 0.33 (`synth_intel -family max10`) on `pokey.vhdl` alone, with `SIO_FIFO_DEPTH_LOG2` 0 and 10:

| | LUTs (`lcell_comb`) | flip-flops | M9K |
|---|---|---|---|
| POKEY, no FIFO | 459 | 438 | 0 |
| POKEY with the FIFO, BASIC + FAST | 639 | 515 | 1 |
| **Difference** | **+180** | **+77** | **+1** |

- Yosys maps less tightly than Quartus, so take this as an upper bound. The Quartus fitter report for the `full_quad` build is the real number.
- The decode and read-back outside pokey.vhdl (about 15–20 LEs) is not included.

The v0.4 estimate it replaces:

| Part | LEs |
|---|---|
| Pointers, level, full/empty (11-bit) | ~45 |
| Border and default registers, compare, AUDF4 = 0, mode switch on empty | ~25 |
| SERIN mux, pop, IRQST/SKSTAT changes, flush | ~25 |
| `$D20C` command decode, `SIOBORDER` register | ~15 |
| **BASIC total** | **~110** |
| `SIOCTL`, `SIOTHR`, threshold compare, idle counter, LEVEL saturate and read mux | ~45 |
| Fine divisor counter, enable muxes (RX and TX) | ~25 |
| **Total** | **~180** |

The settings list (section 9) is counted separately: about break-even against the logic it replaces.

## 8. Open questions

1. Whether only the first `%11` write counts on Simius' board (section 2.2; minor).
2. ~~PokeyMAX's power-up default~~: Simius' `$10`, or `$00` with the saved setting off (section 2.4).
3. FAST TX: recommended (section 3.2).
4. Fixed or programmable idle timeout (section 3.3).
5. The settings-list upgrade path and pokeycfg changes (section 9.5; Mark).

## 9. Saved settings: a list of register writes

### 9.1 Why

Saved settings today are two fixed 32-bit flash words (config words 0 and 1). Each field has its own bit position, and the core loads each field with dedicated logic: a second load source on every saved register bit, in the `CONFIG_FLASH_COMPLETE` case of the config next-state process.

- **The space is full.** Word 0 has bits 1, 7 and 31 free (bit 6 is now the FIFO on/off setting, section 2.4); word 1 has bits 3, 7, 14–15 and 29–31, plus a few left over from sidmax. Nothing is 6 bits wide, so `SIOBORDER` can't be saved without splitting it or rounding it, and each new setting makes the packing worse.
- **Each setting costs flash-load logic**, on top of the register itself.

So the saved settings become **a list of register writes**, replayed through the normal register bus at power-up. A new setting then costs one entry in the list and no logic beyond its register.

### 9.2 Format

In config flash, from word 2 (words 0–1 are left as they are, for older cores):

| Word | Contents |
|---|---|
| 2 | header: bits 31–16 magic **[open: value]**, bits 15–0 reserved (0) |
| 3–127 | pairs, two per word: bits 15–0 the first, bits 31–16 the second. Each pair is `{addr (15–8), data (7–0)}`. |

- `addr` is the low byte of a `$D2xx` address.
- The list ends at the first pair with `addr = $FF`. Erased flash reads `$FFFF`, so a list ends where nothing was written. It also ends after word 127: word 128 is the start of the ADPCM table.
- Without the magic in word 2, nothing is replayed and every register keeps its reset value. A board that has never saved a list then boots with defaults instead of running whatever is in those words.
- 125 words is room for 250 writes.

### 9.3 What the writes do

The writes go through **exactly the decode a 6502 write gets**, config window included. A list is just a recorded write sequence, e.g.:

```
$0C $3F    ; open the config window ($D20C)
$10 ...    ; $D210 flags
$12 ...    ; POST_DIVIDE
$13 ...    ; GTIA_ENABLE, ADC and SIO volume
$1A $10    ; SIOBORDER
...
$0C $00    ; close the window (with the FIFO, also a harmless flush)
```

- Any register can be in the list, not just config ones.
- Order matters, and pokeycfg decides it: the list is replayed in order.

### 9.4 Hardware

- **Loader FSM:** replaces the fixed `ADDR1`/`ADDR2` states. A 7-bit word counter on `flash_req2`, the magic check on word 2, then per word: write the low pair, write the high pair, next word; stop at `addr = $FF` or after word 127.
- **Bus:** a third requester on the arbiter (`ADDR_IN`, `WRITE_DATA`, `WRITE_N`, `REQUEST`), taking cycles with no CPU request, like `COPPER_CYCLE`. Its `INIT_CYCLE` must get the **CPU's decode** in the `DEVICE_ADDR` process, not the copper's "full map, never the config" path. The copper doesn't run during boot, so the two never compete in practice.
- **The loader belongs to the flash, not the sample engine.** It sits in `flash_on` and the arbiter, which are in every build with `enable_flash = 1`.
- **Removed:** the whole `CONFIG_FLASH_COMPLETE` case. The saved registers keep only the CPU write as a load source.
- **Timing:** the list is replayed in the first ~100 µs after PokeyMAX leaves reset. The 6502 may already be running then, which is the same race as today. The PSG and POKEY profile loaders look up `PSG_PROFILESEL` and `SATURATE` on demand, so they follow the values as the list writes them.
- **Optional:** a "reload settings" strobe in config page 2 that restarts the FSM, so software can go back to the saved settings without a power cycle. A few LEs.
- **LEs:** the FSM and the third bus source cost about 35–45 LEs. Removing the second load source on the ~51 saved bits saves up to about as much, unless the MAX 10's register synchronous load was already absorbing it. Expect break-even or a small saving; the gain is that settings stop costing logic.

### 9.5 Detection and upgrades

- **`CAPABILITY2` (`$D220`) bit 4 = settings list.** pokeycfg writes the list format when it is set, and the packed words 0–1 when it isn't.
- Cores with the 16-byte config window (no `CAPABILITY2`) keep the old packed words.
- A core with bit 4 set ignores words 0–1.
- **[open, Mark]** The upgrade path:
  - converting an existing board's words 0–1 into a list on the first save;
  - whether pokeycfg also keeps writing words 0–1, so going back to an older core still finds the settings;
  - what happens between flashing a new core and the first save (with no list, reset defaults).

## 10. Dependencies

The FIFO and the settings list work with **the copper and the sample engine both disabled**.

| Feature | Needs | Doesn't need |
|---|---|---|
| FIFO, BASIC and FAST | one free M9K (`SIO_FIFO_DEPTH_LOG2`) | copper, sample engine, sample RAM |
| Settings list | `enable_flash = 1` | copper, sample engine |
| Receiving into sample RAM | the copper with `STORE` (64 KiB sample RAM) | — |

- **FIFO:** it lives in pokey.vhdl, with its own M9K. All its registers are in POKEY 1 space (SERIN, IRQST, SKSTAT, `LEVEL` at `$D20B`), in config page 1 (`SIOBORDER`) and in config page 2 (`SIOCTL`, `SIODIV`, `SIOTHR`). The 32-byte config window and `CAPABILITY2` exist in every build.
  - `CAPABILITY2` bit 3 follows only the FIFO generic. It must not be gated by RESTRICT's SAMPLE bit or by RESTRICT2's COPPER bit, as the copper's bit is.
  - Builds without the sample engine also have more M9Ks free, so the FIFO fits there too.
- **Settings list:** the loader uses the register-bus arbiter (`bus_arbiter.vhdl`), which the copper shares, but it is not part of the copper.
- **Existing issue to fix along the way:** `COPPER_REQUEST` is only driven inside `sample_on`. With `enable_sample = 0` it is undriven, but it still feeds `COPPER_CYCLE` and the arbiter. Quartus may tie it low with a warning, and simulation sees `'U'`. Add a `sample_off` default (`COPPER_REQUEST <= '0'`, and the copper's address and data) so the arbiter, and the loader's third input, are well defined in every build.
