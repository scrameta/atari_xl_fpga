#!/usr/bin/env python3
"""test_store.py - STORE and STOREA in the copper model: the same programs and
results as the VHDL's test (tb_sio_fifo/tb_copper_store.vhd)."""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
from copper import Model
from copasm import assemble

SERIN = 0x0D


def pat(i): return (i * 37 + 11) & 255


def run(org, pointer, text):
    """assemble text at org, after setting R15:R14 to pointer, run it on thread 0 -> (model, SERIN reads)"""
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
    m = Model(ram); n = [0]
    def serin():
        n[0] += 1
        return pat(n[0] - 1)
    m.on_read[SERIN] = serin
    m.run({0: [('start', 0, org, 0)]}, 1)
    assert m.running == 0, 'still running'
    return m, n[0]


def test_storea():
    """40 STOREAs across a page boundary, and SIO's checksum"""
    m, n = run(0x1000, 0x20F0, """
        LDA #40
        STA R0
        LDA #0
        ADD #0                  ; clears C
loop:   STOREA SERIN
        DJNZ loop, R0
        STA R1
        STOP
""")
    acc = c = 0
    for i in range(40):
        s = acc + pat(i) + c; acc = s & 255; c = s >> 8
    assert n == 40 and m.err == 0
    assert m.ram[0x20F0:0x2119] == bytes(pat(i) for i in range(40)) + b'\0'
    assert m.th[0].r[1] == acc and m.th[0].c == bool(c)
    assert (m.th[0].r[15], m.th[0].r[14]) == (0x21, 0x18)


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
