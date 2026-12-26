#!/usr/bin/env python3
"""test_store.py - STORE and LDA (R14)+ in the copper model: the same programs and
results as the VHDL's test (tb_sio_fifo/tb_copper_store.vhd)."""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
from copper import Model
from copasm import assemble

SERIN = 0x0D


def pat(i): return (i * 37 + 11) & 255


def run(org, pointer, text, data={}):
    """assemble text at org, after setting R15:R14 to pointer, run it on thread 0 -> (model, SERIN reads);
    data: {address: byte} to put in the RAM"""
    code = assemble(text="""
SERIN   = $0D
        .org ORG
        LDA #<POINTER
        STA R14
        LDA #>POINTER
        STA R15
""" + text, defines={'ORG': org, 'POINTER': pointer}).code
    ram = bytearray(65536); ram[org:org + len(code)] = code
    ram[0x3000] = 0xAA
    for a, v in data.items(): ram[a] = v
    m = Model(ram); n = [0]
    def serin():
        n[0] += 1
        return pat(n[0] - 1)
    m.on_read[SERIN] = serin
    m.run({0: [('start', 0, org, 0)]}, 1)
    assert m.running == 0, 'still running'
    return m, n[0]


def test_checksum():
    """40 STOREs across a page boundary, then SIO's checksum in a second pass (copper_spec.md section 3.3)"""
    m, n = run(0x1000, 0x20F0, """
        LDA #40
        STA R0
recv:   STORE SERIN
        DJNZ recv, R0
        LDA #<POINTER           ; back to the start of the block
        STA R14
        LDA #>POINTER
        STA R15
        LDA #40
        STA R0
        LDA #0
        STA R1
sum:    LDA (R14)+
        ADD R1
        JNC @skip
        ADD #1                  ; end-around carry
@skip:  STA R1
        DJNZ sum, R0
        STOP
""")
    data = bytes(pat(i) for i in range(40)); s = sum(data)
    while s > 255: s = (s & 255) + (s >> 8)
    assert n == 40 and m.err == 0
    assert m.ram[0x20F0:0x2119] == data + b'\0'
    assert m.th[0].r[1] == s
    assert (m.th[0].r[15], m.th[0].r[14]) == (0x21, 0x18)


def test_load():
    """LDA (R14)+: the byte, C kept both ways, the pointer's carry, and nothing written to the RAM"""
    m, n = run(0x1400, 0x30FF, """
        SUB #$FF                ; C = 1 (ACC is $30)
        LDA (R14)+
        STA R2
        LDA #0
        JNC bad
        ADD #0                  ; C = 0
        LDA (R14)+
        STA R3
        JC bad
        STOP
bad:    RET                     ; an error
""", {0x30FF: 0x5A, 0x3100: 0xC3})
    assert m.err == 0 and n == 0 and m.th[0].r[2:4] == [0x5A, 0xC3]
    assert (m.th[0].r[15], m.th[0].r[14]) == (0x31, 0x01) and m.ram[0x30FF:0x3102] == b'\x5A\xC3\0'


def test_load_errors():
    """LDA (R14)+ in the context area, and past $FFFF, stops the thread; ACC and the pointer stay"""
    m, n = run(0x1500, 0x01FF, "LDA #7\n LDA (R14)+\n STOP")
    assert m.err == 1 and m.th[0].acc == 7 and m.th[0].r[14] == 0xFF
    m, n = run(0x1600, 0x0200, "LDA (R14)+\n STOP", {0x200: 0x77})
    assert m.err == 0 and m.th[0].acc == 0x77
    m, n = run(0x1700, 0xFFFF, "LDA (R14)+\n LDA (R14)+\n STOP", {0xFFFF: 0x66})
    assert m.err == 1 and m.th[0].acc == 0x66 and (m.th[0].r[15], m.th[0].r[14]) == (0, 0)


def test_context():
    """a pointer in the context area: the thread stops with an error, nothing is written"""
    m, n = run(0x1100, 0x0100, "STORE SERIN\n STOP")
    assert m.err == 1 and not any(m.ram[:0x200])


def test_wrap():
    """the top of the RAM is free; past $FFFF the pointer is in the context area"""
    m, n = run(0x1300, 0xFFFF, "STORE SERIN\n STORE SERIN\n STOP")
    assert m.err == 1 and m.ram[0xFFFF] == pat(0) and not any(m.ram[:0x200])


def test_protected():
    """a register the copper may not read ($0C) stores 0"""
    m, n = run(0x1200, 0x3000, "STORE $0C\n STOP")
    assert m.err == 0 and n == 0 and m.ram[0x3000] == 0 and m.th[0].r[14] == 1


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
