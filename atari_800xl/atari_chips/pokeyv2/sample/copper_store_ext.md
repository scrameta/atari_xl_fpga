# Copper extension: `STORE` — v0.2 (implemented)

Implemented in `sample/copper.vhdl` on `feature/fifo-impl`, with a GHDL testbench (`tb_sio_fifo/tb_copper_store.vhd`). Changes from v0.1:
- `STOREA` is in.
- The pointer goes through `tadr_reg`, as `LDT`'s table address does, so the RAM address mux gains no input. That costs one clock per `STORE`.
- Logic measured with yosys (section 6).


A copper instruction that reads a chip register and writes it to sample RAM through a pointer. With the SIO receive FIFO (sio_fifo_spec.md), the copper can then pull a whole SIO transfer into sample RAM in the background: samples for the MOD player, copper programs, AMY data, with no 6502 copy.

Written against `copper.vhdl` v0.7.1 (copper++). The `copper_spec.md` in the repo is still v0.4, so section numbers refer to the v0.7 spec. This replaces the **[open]** `STORE r` note in "Serial I/O".

## 1. Instruction

| Encoding | Bytes | Instruction | Meaning |
|---|---|---|---|
| `11001100 rr` | 2 | `STORE r` | `RAM[R15:R14] <= chip[base + r]`; then `R15:R14 += 1` |

- `$CC` is currently reserved (it stops the thread with an error), so no existing program changes meaning.
- **The pointer is R14 (low) and R15 (high)** of the running thread, a 16-bit value that wraps at `$FFFF`. It needs no new per-thread state, because R0–R15 already live in the context page. Programs set it with `LDA #lo / STA R14 / LDA #hi / STA R15`, and can read it back the same way.
- **The chip read** uses the same copper-side decode as `WAITBIT`: base + offset, area checks, protected addresses. A read from a disallowed or absent area returns 0, and 0 is stored.
- **A read can have side effects.** A `STORE` of SERIN (`$0D`) with the FIFO active removes the byte, which is the point. Other read side effects behave as they would for a 6502 read.

## 2. Protection

- **A pointer inside the context area** (`CTX_ADDR`, `$FE00–$FFFF`) stops the thread with its error flag set, and nothing is written. Without this, a runaway pointer could overwrite other threads' state. The check is the existing `CTX_HI` compare on R15 bits 7–1.
- Program memory is not protected. A `STORE` can overwrite the program that runs it, as a 6502 can.

## 3. Execution

```
st_exec (CC/CD) → st_chk → st_bus (chip read, byte in brd_reg; not allowed: brd_reg = 0)
                → st_sp:  read R14 into o1, R15 into o2 (o1, the register, is done with)
                          [pointer in the context area? → error]   STOREA: ACC += byte + C
                → st_sw:  one clock for tadr_reg (= o2:o1), then write the byte there
                → st_spw: write R14 + 1, and R15 + 1 if R14 was $FF
                → st_next
```
- **Cost per `STORE`:** 2 fetches, 1 chip read, 2 register reads, 1 data write, 1 register write (2 every 256 bytes). That's 6 RAM accesses at 3 clocks each, plus the bus access: about 25 clocks, 0.44 µs, uncontended.
- Sample DMA and 6502 RAMDATA accesses have priority on the RAM and the 6502 has priority on the register bus. Even so, it keeps far ahead of a 1.5 Mbaud line (6.7 µs a byte).
- `STORE` counts as one instruction towards the 16-instruction budget and toward `REF` counts.

## 4. Receiving SIO into sample RAM

This assumes the FIFO in FAST mode, with `SIOCTL` bit 3 set (`LEVEL` readable at `$D20B`) and the copper's base at 0 (POKEY 1).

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

- **Wait for 16 bytes, not 1.** A stalled `WAITBIT` saves the thread's context and retries on its next turn. Polling byte by byte would mean a context switch for every byte.
- **`LOCK`** keeps the 16 `STORE`s in one slice, past the budget.
- **Sending** the command frame works with v0.7 as it is: `MOVE SEROUT` / `WAITBIT IRQST, $10` pairs ("Serial I/O"). A thread can send the command, check the ACK and receive the data, then `SIGNAL`. The 6502 only starts it and waits for the signal.
- **The 6502's own SIO IRQs must be off** (IRQEN bits 3–5) while the copper owns the serial port.
- **Checksum:** the stored byte never reaches ACC, so v0.7's `ADD` can't sum it. Two options **[open]**:
  - The 6502 checks it afterwards through `RAMDATAINC`, at 6502 speed.
  - A second opcode, `STOREA r` (`$CD`): `STORE`, plus ACC := ACC + value + C, with C the carry out. Chained over the frame and followed by `JNC skip / ADD #1 / skip:`, that is SIO's end-around-carry checksum. It reuses the ALU adder, for about 5–10 more LEs.

## 5. Other uses

`STORE` reads any register the copper can reach:
- capturing POT, RANDOM or KBCODE values per tick
- recording SID voice 3's OSC3/ENV3 into a table
- logging AMY read-backs

## 6. Logic

**Measured** with yosys 0.33 (`synth_intel -family max10`) on `copper.vhdl` alone:

| | LUTs | flip-flops |
|---|---|---|
| copper v0.7.1 | 1294 | 350 |
| with `STORE` only | 1402 | 350 |
| with `STORE` and `STOREA` | 1441 | 350 |
| **Difference** | **+147** (`STORE` ~108, `STOREA` ~35) | **0** |

- That is well above the v0.1 estimate of 25–40. Yosys maps muxes and FSMs less tightly than Quartus, so check the Quartus fitter report before reading much into it.
- If it is too big, drop `STOREA` (about 35) first.
- Most of the rest is the three new states, which add sources to `wv_next`, `o1_next`/`o2_next`, `idx_next` and the RAM offset mux. Folding `STORE` into the existing `st_reg`/`st_regw` states would remove some of that.

Only in builds with the copper (64 KiB sample RAM). The SIO FIFO doesn't need the copper, and the copper doesn't need the FIFO; `STORE` just makes them useful together.
