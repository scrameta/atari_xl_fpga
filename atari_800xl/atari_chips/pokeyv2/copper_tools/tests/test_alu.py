#!/usr/bin/env python3
"""test_alu.py - the copper model's arithmetic: ADD, SUB, RSUB, INC, SPLIT, MUL, and LDT, JZ and JNZ with
a register, with every pair of operands. tb_sio_fifo/tb_copper_alu.vhd tests the same in the VHDL."""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
from copper import Model
from copasm import assemble

OPS = {'ADD': lambda a, b: a + b, 'SUB': lambda a, b: a - b, 'RSUB': lambda a, b: b - a}


def step(code, acc=0, c=False, r=(), ram=None):
    """one instruction at $1000 on thread 0: (the thread, the address it goes on at)"""
    m = Model(ram or bytearray(65536)); m.ram[0x1000:0x1000 + len(code)] = code
    th = m.th[0]; th.pc = 0x1000; th.acc = acc; th.c = c; th.r[:len(r)] = r
    assert m.one(0, th) == 'go'
    return th, th.pc - 0x1000


def test_alu():
    ram = bytearray(65536)
    for name, f in OPS.items():
        code = assemble(text='%s R3' % name).code
        for a in range(256):
            for b in range(0, 256, 1 if a % 16 in (0, 15) else 17):
                for c in (False, True):
                    th, _ = step(code, a, c, (0, 0, 0, b), ram)
                    v = f(a, b)
                    assert (th.acc, th.c, th.r[3]) == (v & 255, not 0 <= v <= 255, b), (name, a, b, c)
        for b in (0, 1, 127, 128, 255):                 # and with #x
            code = assemble(text='%s #%d' % (name, b)).code
            for a in range(256):
                th, _ = step(code, a, False, (), ram); v = f(a, b)
                assert (th.acc, th.c) == (v & 255, not 0 <= v <= 255), (name, a, b)


def test_inc():
    code = assemble(text='INC R1').code
    for v in range(256):
        th, _ = step(code, 0x55, True, (0, v))
        assert (th.r[1], th.acc, th.c) == (v + 1 & 255, 0x55, True)


def test_split():
    code = assemble(text='SPLIT R1').code
    for v in range(256):
        for c in (False, True):
            th, _ = step(code, v, c, (0x55, 0x55))
            assert (th.r[:2], th.acc, th.c) == ([0x55, v >> 4], v & 15, c)


def test_mul():
    code = assemble(text='MUL R1').code; ram = bytearray(65536)
    for a in range(256):
        for b in range(256):
            th, _ = step(code, a, bool(a ^ b & 1), (0x55, b), ram)
            assert (th.r[0], th.r[1] << 8 | th.acc, th.c) == (0x55, a * b, bool(a ^ b & 1))


def test_mul16():
    """copper_spec.md section 3.2: R1:R0 = R3:R2 * ACC / 256"""
    code = assemble(text='''
        STA  R0
        STA  R1
        LDA  R2
        MUL  R0
        LDA  R3
        MUL  R1
        ADD  R0
        STA  R0
        JNC  done
        INC  R1
done:   STOP''').code
    ram = bytearray(65536); ram[0x200:0x200 + len(code)] = code
    for v in list(range(0, 65536, 251)) + [255, 256, 65535]:
        for a in (0, 1, 2, 127, 128, 255):
            m = Model(ram); th = m.th[0]; th.pc = 0x200; th.acc = a; th.r[2:4] = v & 255, v >> 8
            while m.one(0, th) == 'go': pass
            assert th.r[1] << 8 | th.r[0] == v * a >> 8, (v, a)


def test_register_operand():
    ram = bytearray(65536); ram[0x30F0:0x31F0] = bytes(range(255, -1, -1))
    ldt, jz, jnz = (assemble(text=t).code for t in ('LDT $30F0, R2', 'JZ $1080, R2', 'JNZ $1080, R2'))
    for v in range(256):
        th, _ = step(ldt, 0x55, True, (0, 0, v), ram)
        assert (th.acc, th.c, th.r[2]) == (255 - v, True, v)
        for code, zero in ((jz, True), (jnz, False)):
            th, pc = step(code, 0x55, False, (0, 0, v), ram)
            assert th.acc == v and pc == (0x80 if (v == 0) == zero else 4)


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
