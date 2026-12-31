# copasm: an assembler for the PokeyMAX copper

`copasm.py` turns copper assembly source into the bytes to load into sample RAM. It's one Python 3
file and needs nothing else. The instructions are those of
[copper_spec.md](https://github.com/scrameta/atari_xl_fpga_common/blob/main/rtl/pokeymax/sample/copper_spec.md), section 3, written the same way.

[amycop.cop](../AMY/players/note_engine/src/amycop.cop) and [amyvoice.cop](../AMY/players/note_engine/src/amyvoice.cop) are a complete, commented program: the
note engine that the three AMY players use.

## A first program

A note on POKEY that fades out, one step every 2 ticks. The 6502 passes the pitch:

```
; beep.cop - start it with CBASE = the channel's AUDF ($00, $02, $04 or $06), CPARAM = the pitch
PITCH   = R0                    ; a name for a register
VOLUME  = R1
AUDF    = 0                     ; offsets from CBASE
AUDC    = 1

        .org $0200              ; $0000-$01FF belongs to the copper
beep:   LDA  PITCH
        MOVA AUDF
        LDA  #15
        STA  VOLUME
@fade:  LDA  VOLUME
        ADD  #$A0               ; a pure tone
        MOVA AUDC
        WAIT 2
        DJNZ @fade, VOLUME
        MOVE AUDC, 0
        STOP
```

    python3 copasm.py beep.cop -o beep.bin -l beep.lst -s beep.inc

- `beep.bin` is the program: write it to sample RAM at the address that copasm prints, through
  RAMADDR and RAMDATAINC. If the source has several `.org`s, gaps are filled with 0.
- `beep.lst` is the listing: each line's address and bytes, macros expanded (marked `+`).
- `beep.inc` has the labels for the 6502 side, as `beep = $0200`, which ca65 can include.
- `-I DIR` adds a directory to look for `.include` files in, and `-D NAME=VALUE` defines a constant.

Section 6 of the spec shows how the 6502 starts a program.

## Lines

`label: INSTRUCTION operands ; comment`, where every part is optional.

- **Instructions** can be in upper or lower case. Names are case sensitive.
- **`#`** means a number for ACC, as on the 6502: `LDA #5` is the number 5 and `LDA R5` a register.
  `LDA (R14)+` loads the byte that R15:R14 points to, and `(NAME)+` works if `NAME = R14`.
  The other operands are written plain, as in the spec: `MOVE 1, $A8`, `WAITCLR $0B, $F0`, `WAIT 8`.
- **`NAME = value`** defines a constant, or a name for a register: `PITCH = R0`. Define it
  before its first use. Labels can be used before they are defined.
- **`@label`** belongs to the ordinary label above it, so each routine can have its own `@loop`.

## Values

- Numbers: `10`, `$0A`, `%1010`, `'A'`. `*` is the address of the current line.
- `<x` and `>x` are the low and high byte of x.
- `-` `~` `*` `/` `+` `<<` `>>` `&` `^` `|` and parentheses, then the comparisons `=` `<>` `<` `>` `<=`
  `>=`, which give 1 or 0. The order is as in C, except that `&`, `^` and `|` bind more tightly than
  the comparisons. `<` and `>` in front of a value apply to that value only: `>addr + 1` is `(>addr) + 1`.

An operand that doesn't fit (`WAIT 65`, `MOVE 64, 0`) is an error, not cut to size.

## Directives

| Directive | Meaning |
|---|---|
| `.org address` | Go on at this address. Going back is fine, but overlapping code is an error |
| `.byte 1, $FF, "text"` | Bytes |
| `.word label, $1234` | 16-bit values, low byte first |
| `.res count[, value]` | This many bytes (of 0) |
| `.align n` | Fill with 0 up to a multiple of n |
| `.include "file"` | Another source file, looked for beside this one, then in the `-I` directories |
| `.if value` ... `.else` ... `.endif` | Assemble the first part if the value isn't 0, else the second |
| `.repeat count, I` ... `.endrepeat` | Repeat the lines; `I` (optional) is 0, 1, 2, ... |
| `.macro NAME a, b` ... `.endmacro` | Define a macro, used like an instruction: `NAME 1, 2` |
| `.scope name` ... `.endscope` | Names defined inside are `name::label` from outside |
| `.assert value, "message"` | Stop with the message if the value is 0 |

- In a macro, each parameter is replaced by the text it was given.
- A macro can use `@labels` of the code around it, but shouldn't define labels: used twice, they
  would clash. `NEXT_HARMONIC @loop` in amycop.cop takes the label as a parameter instead.
- These are ca65's names and mostly its meanings. The bodies of macros and repeats are plain text here.

## Mistakes it can't catch

- **`REF addr, n` counts instructions,** not bytes, and nobody checks the count.
- **Registers are per thread,** not per routine. `CALL` saves only the return address, 8 levels deep.
- **A `WAIT` can end your program:** a new start of the thread replaces it. A call overwrites the
  registers it has parameters for, from R0 up.

`copper.py` is a model of the copper, to try a program without the hardware. `tests/test_store.py`
and `tests/test_call.py` show how: assemble the text, put it in RAM, and look at the register writes.

## From Python

```python
from copasm import assemble
p = assemble('beep.cop')            # or assemble(text='...', defines={'X': 1}, files={'name.cop': '...'})
p.org, p.code, p.symbols['beep']    # the address, the bytes, a label's value
```

`python3 tests/test_copasm.py` tests the assembler, every instruction against the spec's encoding included.

## Assembling the AMY note engine

In `AMY/players/note_engine/src`:

    python3 ../../../../copper_tools/copasm.py -I ../example amycop.cop -o amycop.bin -l amycop.lst

`../example/instruments.cop` has the drum machine's instruments. For the players, `copgen.py` does this
with each player's own, and also makes the 6502's constants and the XEX segment that loads it.
Beside them it leaves the instruments (`.cop`) and the listing (`.lst`).
