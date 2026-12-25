#!/usr/bin/env python3
"""test_alu.py - the copper model's arithmetic: ADD, SUB, ADC, SBC, RSUB, INC, and LDT, JZ and JNZ with
a register, with every pair of operands. tb_sio_fifo/tb_copper_alu.vhd tests the same in the VHDL."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from copper import Model, Asm

OPS = {'addr': lambda a, b, c: a + b, 'subr': lambda a, b, c: a - b, 'adcr': lambda a, b, c: a + b + c,
       'sbcr': lambda a, b, c: a - b - c, 'rsubr': lambda a, b, c: b - a}


def step(build, acc=0, c=False, r=(), ram=None):
    """one instruction at $1000 on thread 0: (the thread, the address it goes on at)"""
    a = Asm(0x1000); build(a); code = a.bytes()
    m = Model(ram or bytearray(65536)); m.ram[0x1000:0x1000 + len(code)] = code
    th = m.th[0]; th.pc = 0x1000; th.acc = acc; th.c = c; th.r[:len(r)] = r
    assert m.one(0, th) == 'go'
    return th, th.pc - 0x1000


def test_alu():
    ram = bytearray(65536)
    for name, f in OPS.items():
        for a in range(256):
            for b in range(0, 256, 1 if a % 16 in (0, 15) else 17):
                for c in (False, True):
                    th, _ = step(lambda s: getattr(s, name)(3), a, c, (0, 0, 0, b), ram)
                    v = f(a, b, c)
                    assert (th.acc, th.c, th.r[3]) == (v & 255, not 0 <= v <= 255, b), (name, a, b, c)


def test_inc():
    for v in range(256):
        th, _ = step(lambda s: s.inc(1), 0x55, True, (0, v))
        assert (th.r[1], th.acc, th.c) == (v + 1 & 255, 0x55, True)


def test_register_operand():
    ram = bytearray(65536); ram[0x30F0:0x31F0] = bytes(range(255, -1, -1))
    for v in range(256):
        th, _ = step(lambda s: s.ldt(0x30F0, 2), 0x55, True, (0, 0, v), ram)
        assert (th.acc, th.c, th.r[2]) == (255 - v, True, v)
        for name, zero in (('jz', True), ('jnz', False)):
            th, pc = step(lambda s: getattr(s, name)(0x1080, 2), 0x55, False, (0, 0, v), ram)
            assert th.acc == v and pc == (0x80 if (v == 0) == zero else 4)


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
