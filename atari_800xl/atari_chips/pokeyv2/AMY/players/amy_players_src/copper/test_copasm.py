#!/usr/bin/env python3
"""test_copasm.py - the copper assembler: every instruction against the bytes in copper_spec.md
section 3, the directives, the errors, and the AMY engine with the example instruments."""
import sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import copasm
from copasm import assemble, AsmError

SPEC = """
MOVE 63, $AB      | 3F AB
WAIT 1            | 40
WAIT 64           | 7F
REF $1234, 1      | 80 34 12
REF $1234, 64     | BF 34 12
BASE $C0          | C0 C0
LOCK              | C1
UNLOCK            | C2
WAITL 256         | C4 FF
REFL $1234, 256   | C5 34 12 FF
JUMP $1234        | C6 34 12
CALL $1234        | C7 34 12
RET               | C8
WAITBIT $0E, $10  | CA 0E 10
WAITCLR $0B, $F0  | CB 0B F0
STORE $0D         | CC 0D
STOREA $0D        | CD 0D
INC R5            | CE 05
RSUB R4           | CF 04
SIGNAL 7          | D7
LDT $1234, R7     | D8 34 12 07
JZ $1234, R1      | D9 34 12 01
JNZ $1234, R1     | DA 34 12 01
FORK 5, $1234     | E5 34 12
KILL 6            | EE
MOVA 200          | F0 C8
STA R15           | F1 0F
LDA #$55          | F2 55
LDA R9            | F3 09
ADD #-1           | F4 FF
ADD R2            | F5 02
SUB #3            | F6 03
SUB R3            | F7 03
LDT $1234         | F8 34 12
JZ $1234          | F9 34 12
JNZ $1234         | FA 34 12
JC $1234          | FB 34 12
JNC $1234         | FC 34 12
DJNZ $1234, R3    | FD 34 12 03
LDA TICK          | FE
STOP              | FF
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
    assert p.code.hex(' ').upper() == 'C6 03 10 C6 06 10 C6 09 10 C6 0C 10 F2 07 C6 11 10 C6 11 10'
    assert p.symbols['in::x'] == 0x100C and p.symbols['x'] == 0x1011


def test_directives():
    assert code('count = R3\n INC count') == 'CE 03'
    assert code('.byte "A;", 1\n .res 2\n .res 1, $EE\n .org $210\n .byte 9') == '41 3B 01 00 00 EE' + ' 00' * 10 + ' 09'
    assert code('.org $201\n .byte 1\n .align 4\n .byte 2') == '01 00 00 02'
    assert code('.repeat 3, I\n .byte I * 2 ; I\n .endrepeat') == '00 02 04'
    assert code('.macro put r, v\n MOVE r, v\n .endmacro\n put 1, (2 + 3)\n put 2, 6') == '01 05 02 06'
    for x, want in ((1, 'C1 FF'), (0, 'C2 FF')):
        assert code('.if X\n LOCK\n .if 0\n RET\n .else\n .endif\n .else\n UNLOCK\n .endif\n STOP', defines={'X': x}) == want
    assert code('.include "a.cop"\n STOP', files={'a.cop': 'LOCK'}) == 'C1 FF'
    assert code('.org $300\n .byte 3\n .org $2FF\n .byte 2') == '02 03'      # back is fine, if nothing overlaps


def test_errors():
    for text, line, msg in (
            ('STOP\nFROB', 2, 'unknown instruction FROB'), ('JUMP x', 1, 'x is not defined'), ('x:\nx:', 2, 'x is already defined'),
            ('LDA 5', 1, 'LDA takes #byte or Rn or TICK'), ('LDA #R5', 1, 'R5 is a register, not a number'),
            ('LDT $1000, 3', 1, 'LDT takes addr or addr, Rn'), ('WAIT 65', 1, 'count 65 is not in 1 to 64'), ('WAIT 0', 1, 'count 0'),
            ('MOVE 64, 0', 1, 'reg 64'), ('MOVE 0, 256', 1, 'byte 256'), ('WAIT x\nx = 99', 1, 'count 99'),
            ('.if x\n.endif\nx = 1', 1, 'x must be defined before'), ('.if 1', 1, '.if without .endif'), ('.endif', 1, 'cannot read .endif'),
            ('.org $1FF\nSTOP', 2, 'context area'), ('.org $FFFF\nJUMP $1000', 2, 'past the end'),
            ('.org $300\nSTOP\n.org $300\nRET', 4, 'overlaps'), ('.byte 1 +', 1, 'not a complete expression'), ('.byte (1', 1, 'missing )'),
            ('.byte 1 / 0', 1, 'division by 0'), ('.assert 1 = 2, "no"', 1, 'no'), ('.scope a', 1, 'no .endscope'), ('stop:', 1, 'reserved'),
            ('.include "nowhere"', 1, 'cannot find nowhere'), ('.macro m\nm\n.endmacro\nm', 2, 'nested too deep')):
        try: assemble(text=text)
        except AsmError as e: assert str(e).startswith('text:%d: ' % line) and msg in str(e), (text, str(e))
        else: raise AssertionError('no error: ' + text)


def test_engine():
    p = assemble(os.path.join(HERE, 'amycop.cop'), include=[os.path.join(HERE, 'example')])
    assert p.org == 0xE000 and p.org + len(p.code) == p.symbols['finished'] + 1
    e = p.symbols['e_on'] - p.org + 5 * 2                                 # instrument 2's note on
    assert p.code[e:e + 5] == bytes([0xF2, 2 * p.symbols['HPV'], 0xC6, p.symbols['revc::on'] & 255, p.symbols['revc::on'] >> 8])


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
