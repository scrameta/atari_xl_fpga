#!/usr/bin/env python3
"""test_call.py - calls (CSTART bit 7) and LDA TICK in the copper model: the same programs and
results as the VHDL's tests (tb_sio_fifo/tb_copper_call.vhd, tb_copper_tick.vhd)."""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
from copper import Model
from copasm import assemble


PROGS = assemble(text="""
        .org $1000
looper: LDA #$F0                ; base $A0; keeps something in all of its state
        ADD #$20
        REF in, 3
        MOVA 3
        JNC bad
        MOVE 4, $44
        STOP
bad:    MOVE 5, $55
        STOP
in:     MOVA 0
        REF in2, 2
        MOVE 2, $22
in2:    WAIT 2
        MOVA 1

        .org $1100
vib:    JC set2                 ; 19 writes and more than 16 instructions; changes ACC and C
        LDA R0
        MOVA 1
        ADD #$FF
        SUB #$FF
        LDA #0
        CALL set2
        REF many, 17
        STOP
set2:   MOVE 2, $77
        RET
many:   .repeat 17, I
        MOVE 3, I
        .endrepeat

        .org $1300
taker:  MOVE 0, $51
        WAIT 2
        MOVE 1, $52
        STOP

        .org $1400
forker: FORK 1, taker

        .org $1500
staller:
        MOVE 0, $61
        WAITCLR 1, 1
        MOVE 2, $63
        STOP

        .org $1600
forkvib:
        FORK 1, vib

        .org $1700
waiter: WAIT 64
        MOVE 0, $71
        STOP

        .org $1800
ticker: LDA TICK
        MOVA 0
        WAIT 1
        JUMP ticker

        .org $1900
fork3:  FORK 3, taker
        STOP
""")


def run(events, ticks):
    ram = bytearray(65536)
    ram[PROGS.org:PROGS.org + len(PROGS.code)] = PROGS.code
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
