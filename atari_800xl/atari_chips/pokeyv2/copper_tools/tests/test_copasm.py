#!/usr/bin/env python3
"""test_copasm.py - the copper assembler: every instruction against the bytes in copper_spec.md
section 3, the directives and the errors."""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import copasm
from copasm import assemble, AsmError

SPEC = """
MOVE 63, $AB      | 3F AB
WAIT 1            | 40
WAIT 64           | 7F
REF $1234, 1      | 80 34 12
REF $1234, 64     | BF 34 12
BASE $C0          | CC C0
LOCK              | D0
UNLOCK            | D1
WAITL 256         | CE FF
REFL $1234, 256   | F9 34 12 FF
JUMP $1234        | F0 34 12
CALL $1234        | F1 34 12
RET               | D2
WAITBIT $0E, $10  | D6 0E 10
WAITCLR $0B, $F0  | D7 0B F0
STORE $0D         | CA 0D
LDA (R14)+        | D5
INC R5            | CB 05
RSUB #1           | C6 01
RSUB R4           | C7 04
SPLIT R12         | CD 0C
MUL R11           | CF 0B
SIGNAL 7          | DF
LDT $1234, R7     | FE 34 12 07
JZ $1234, R1      | FA 34 12 01
JNZ $1234, R1     | FB 34 12 01
FORK 5, $1234     | E5 34 12
KILL 6            | EE
MOVA 200          | C8 C8
STA R15           | C9 0F
LDA #$55          | C0 55
LDA R9            | C1 09
ADD #-1           | C2 FF
ADD R2            | C3 02
SUB #3            | C4 03
SUB R3            | C5 03
LDT $1234         | F6 34 12
JZ $1234          | F2 34 12
JNZ $1234         | F3 34 12
JC $1234          | F4 34 12
JNC $1234         | F5 34 12
DJNZ $1234, R3    | F8 34 12 03
LDA TICK          | D4
STOP              | D3
"""


def code(text, **kw): return assemble(text=text, **kw).code.hex(' ').upper()


def test_instructions():
    names = set()
    for l in SPEC.strip().splitlines():
        src, want = (x.strip() for x in l.split('|'))
        assert code(src) == want and code(src.lower().replace(' ', '\t', 1)) == want, l
        names.add(src.split()[0])
    assert names == set(copasm.FORMS)


def test_expressions():
    for e, v in (('$FF', 255), ('%101', 5), ("'A'", 65), ("';'", 59), ('1 + 2 * 3', 7), ('(1 + 2) * 3', 9), ('<$1234', 0x34),
                 ('>$1234 + 1', 0x13), ('1 << 4 | 3', 19), ('6 / 4', 1), ('~0 & $0F', 15), ('10 - 3 - 2', 5), ('2 <= 3', 1),
                 ('2 = 3', 0), ('2 <> 3', 1), ('-1', 255)):
        assert assemble(text='.byte ' + e).code == bytes([v]), e
    assert code('.org $1234\n.word *, * + 1') == '34 12 37 12'


def test_labels():
    p = assemble(text="""
        .org $1000
one:    JUMP @end               ; @end is one's
@end:   JUMP two
two:    JUMP @end               ; this one is two's
@end:   JUMP in::x
        .scope in
VAL     = 7
x:      LDA #VAL
        JUMP ::x
        .endscope
x:      JUMP x
""")
    assert p.code.hex(' ').upper() == 'F0 03 10 F0 06 10 F0 09 10 F0 0C 10 C0 07 F0 11 10 F0 11 10'
    assert p.symbols['in::x'] == 0x100C and p.symbols['x'] == 0x1011


def test_directives():
    assert code('count = R3\n INC count') == 'CB 03'
    assert code('ptr = R14\n LDA ( ptr ) +') == 'D5'
    assert code('.byte "A;", 1\n .res 2\n .res 1, $EE\n .org $210\n .byte 9') == '41 3B 01 00 00 EE' + ' 00' * 10 + ' 09'
    assert code('.org $201\n .byte 1\n .align 4\n .byte 2') == '01 00 00 02'
    assert code('.repeat 3, I\n .byte I * 2 ; I\n .endrepeat') == '00 02 04'
    assert code('.macro put r, v\n MOVE r, v\n .endmacro\n put 1, (2 + 3)\n put 2, 6') == '01 05 02 06'
    for x, want in ((1, 'D0 D3'), (0, 'D1 D3')):
        assert code('.if X\n LOCK\n .if 0\n RET\n .else\n .endif\n .else\n UNLOCK\n .endif\n STOP', defines={'X': x}) == want
    assert code('.include "a.cop"\n STOP', files={'a.cop': 'LOCK'}) == 'D0 D3'
    assert code('.org $300\n .byte 3\n .org $2FF\n .byte 2') == '02 03'      # back is fine, if nothing overlaps


def test_errors():
    for text, line, msg in (
            ('STOP\nFROB', 2, 'unknown instruction FROB'), ('JUMP x', 1, 'x is not defined'), ('x:\nx:', 2, 'x is already defined'),
            ('LDA 5', 1, 'LDA takes #byte or Rn or TICK or (R14)+'), ('LDA (R13)+', 1, 'LDA takes'), ('LDA (R14)', 1, 'LDA takes'),
            ('ADD (R14)+', 1, 'ADD takes'), ('LDA #R5', 1, 'R5 is a register, not a number'),
            ('LDT $1000, 3', 1, 'LDT takes addr or addr, Rn'), ('WAIT 65', 1, 'count 65 is not in 1 to 64'), ('WAIT 0', 1, 'count 0'),
            ('MOVE 64, 0', 1, 'io 64'), ('MOVE 0, 256', 1, 'byte 256'), ('WAIT x\nx = 99', 1, 'count 99'),
            ('.if x\n.endif\nx = 1', 1, 'x must be defined before'), ('.if 1', 1, '.if without .endif'), ('.endif', 1, 'cannot read .endif'),
            ('.org $1FF\nSTOP', 2, 'context area'), ('.org $FFFF\nJUMP $1000', 2, 'past the end'),
            ('.org $300\nSTOP\n.org $300\nRET', 4, 'overlaps'), ('.byte 1 +', 1, 'not a complete expression'), ('.byte (1', 1, 'missing )'),
            ('.byte 1 / 0', 1, 'division by 0'), ('.assert 1 = 2, "no"', 1, 'no'), ('.scope a', 1, 'no .endscope'), ('stop:', 1, 'reserved'),
            ('.include "nowhere"', 1, 'cannot find nowhere'), ('.macro m\nm\n.endmacro\nm', 2, 'nested too deep')):
        try: assemble(text=text)
        except AsmError as e: assert str(e).startswith('text:%d: ' % line) and msg in str(e), (text, str(e))
        else: raise AssertionError('no error: ' + text)


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
