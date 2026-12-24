#!/usr/bin/env python3
"""test_store.py - STORE and STOREA in the copper model and assembler: the same programs and
results as the VHDL's test (tb_sio_fifo/tb_copper_store.vhd)."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from copper import Model, Asm

SERIN = 0x0D


def pat(i): return (i * 37 + 11) & 255


def run(org, build):
    """assemble build(a) at org, run it on thread 0 -> (model, SERIN reads)"""
    a = Asm(org); build(a); code = a.bytes()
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


def ptr(a, p): a.lda(p & 255); a.sta(14); a.lda(p >> 8); a.sta(15)


def test_storea():
    """40 STOREAs across a page boundary, and SIO's checksum"""
    def prog(a):
        ptr(a, 0x20F0); a.lda(40); a.sta(0); a.lda(0); a.add(0)
        a.label('loop'); a.storea(SERIN); a.djnz('loop', 0); a.sta(1); a.stop()
    m, n = run(0x1000, prog)
    acc = c = 0
    for i in range(40):
        s = acc + pat(i) + c; acc = s & 255; c = s >> 8
    assert n == 40 and m.err == 0
    assert m.ram[0x20F0:0x2119] == bytes(pat(i) for i in range(40)) + b'\0'
    assert m.th[0].r[1] == acc and m.th[0].c == bool(c)
    assert (m.th[0].r[15], m.th[0].r[14]) == (0x21, 0x18)


def test_context():
    """a pointer in the context area: the thread stops with an error, nothing is written"""
    def prog(a): ptr(a, 0x0100); a.store(SERIN); a.stop()
    m, n = run(0x1100, prog)
    assert m.err == 1 and not any(m.ram[:0x200])


def test_wrap():
    """the top of the RAM is free; past $FFFF the pointer is in the context area"""
    def prog(a): ptr(a, 0xFFFF); a.store(SERIN); a.store(SERIN); a.stop()
    m, n = run(0x1300, prog)
    assert m.err == 1 and m.ram[0xFFFF] == pat(0) and not any(m.ram[:0x200])


def test_protected():
    """a register the copper may not read ($0C) stores 0"""
    def prog(a): ptr(a, 0x3000); a.store(0x0C); a.stop()
    m, n = run(0x1200, prog)
    assert m.err == 0 and n == 0 and m.ram[0x3000] == 0 and m.th[0].r[14] == 1


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
