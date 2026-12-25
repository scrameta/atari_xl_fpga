#!/usr/bin/env python3
"""test_call.py - calls (CSTART bit 7) and LDA TICK in the copper model: the same programs and
results as the VHDL's tests (tb_sio_fifo/tb_copper_call.vhd, tb_copper_tick.vhd)."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from copper import Model, Asm


def looper(a):                      # base $A0; keeps something in all of its state
    a.lda(0xF0); a.add(0x20); a.ref('in', 3); a.mova(3); a.jnc('bad'); a.move(4, 0x44); a.stop()
    a.label('bad'); a.move(5, 0x55); a.stop()
    a.label('in'); a.mova(0); a.ref('in2', 2); a.move(2, 0x22)
    a.label('in2'); a.wait(2); a.mova(1)


def vib(a):                         # 19 writes and more than 16 instructions; changes ACC and C
    a.jc('sub'); a.ldr(0); a.mova(1); a.add(0xFF); a.sub(0xFF); a.lda(0); a.call('sub'); a.ref('many', 17); a.stop()
    a.label('sub'); a.move(2, 0x77); a.ret()
    a.label('many')
    for i in range(17): a.move(3, i)


def taker(a): a.move(0, 0x51); a.wait(2); a.move(1, 0x52); a.stop()
def waiter(a): a.wait(64); a.move(0, 0x71); a.stop()
def forker(a): a.fork(1, 0x1300)
def forkvib(a): a.fork(1, 0x1100)
def fork3(a): a.fork(3, 0x1300); a.stop()
def staller(a): a.move(0, 0x61); a.waitclr(1, 1); a.move(2, 0x63); a.stop()


def ticker(a): a.label('t'); a.ldtick(); a.mova(0); a.wait(1); a.jump('t')


PROGS = {0x1000: looper, 0x1100: vib, 0x1300: taker, 0x1400: forker, 0x1500: staller,
         0x1600: forkvib, 0x1700: waiter, 0x1800: ticker, 0x1900: fork3}


def run(events, ticks):
    ram = bytearray(65536)
    for org, build in PROGS.items():
        a = Asm(org); build(a); code = a.bytes(); ram[org:org + len(code)] = code
    m = Model(ram)
    return m, m.run(events, ticks)


LOOP = ('start', 1, 0x1000, 0xA0)
WAIT = ('start', 1, 0x1700, 0xA0)


def on(writes, hi): return [w for w in writes if w[1] >> 4 == hi]


def test_resume():
    """LOOPER writes the same values in the same ticks with calls as without"""
    ref = run({0: [LOOP]}, 5)[1]
    assert [w[0] for w in ref] == [0, 2, 2, 2, 2] and ref[-1][1:] == (0xA4, 0x44)
    for k in (0, 1):
        vibs = [('call', 1, 0x1100, 0xC0, (0x99,))] * 2
        m, w = run({0: [LOOP] + (vibs if k == 0 else []), 1: vibs if k == 1 else []}, 5)
        assert on(w, 0xA) == ref and len(on(w, 0xC)) == 38 and not m.running and not m.err
        assert on(w, 0xC)[0] == (k, 0xC1, 0x99)


def test_start_replaces():
    m, w = run({0: [LOOP, ('start', 1, 0x1100, 0xC0)]}, 5)
    assert len(on(w, 0xA)) == 1 and len(on(w, 0xC)) == 19 and not m.running


def test_stopped():
    """a call to a stopped thread is an ordinary start"""
    m, w = run({0: [('call', 3, 0x1300, 0xC0)]}, 5)
    assert w == [(0, 0xC0, 0x51), (2, 0xC1, 0x52)] and not m.running


def test_frozen():
    ev = {0: [LOOP], 1: [('ctrl', 0), ('call', 1, 0x1100, 0xC0)], 2: [('ctrl', 1)]}
    m, w = run(ev, 6)
    assert on(w, 0xC)[0][0] == 2 and len(on(w, 0xC)) == 19 and len(on(w, 0xA)) == 5


def test_take_over():
    for entry in (0x1300, 0x1400):              # a WAIT, a FORK of its own thread
        m, w = run({0: [WAIT, ('call', 1, entry, 0xC0)]}, 70)
        assert w == [(0, 0xC0, 0x51), (2, 0xC1, 0x52)] and not m.running
    m, w = run({0: [WAIT, ('call', 1, 0x1600, 0xC0)]}, 70)
    assert len(w) == 19 and not m.running
    m, w = run({0: [WAIT, ('call', 1, 0x1500, 0xC0)]}, 3)      # a stall
    assert len(w) == 1 and m.running == m.ready == 2
    m.regs[0xC1] = 1; m.run_pass()
    assert len(w) == 2 and not m.running


def test_fork_other():
    m, w = run({0: [('start', 3, 0x1700, 0xA0), WAIT, ('call', 1, 0x1900, 0xC0)]}, 5)
    assert w == [(0, 0xC0, 0x51), (2, 0xC1, 0x52)] and m.running == 2


def test_tick():
    m, w = run({0: [('start', 1, 0x1800, 0)]}, 300)
    assert [d for k, a, d in w] == [k & 255 for k in range(300)]
    m, w = run({0: [('start', 1, 0x1800, 0)], 5: [('ctrl', 0)], 9: [('ctrl', 1)]}, 12)
    assert [(k, d) for k, a, d in w][5:] == [(5, 5), (9, 6), (10, 7), (11, 8)]


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
