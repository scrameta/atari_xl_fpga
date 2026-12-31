#!/usr/bin/env python3
"""test_vib.py - the note engine's vib entry as a call: a frequency jump at any moment of a voice's
retriggers, or of its ceiling's decay after a note off, adds its own AMY command and changes no other
write. No tune of the players has both vibrato and retriggers, so their checks don't cover this."""
import sys, os
ENGINE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
sys.path.insert(0, os.path.join(ENGINE, 'tools')); sys.path.insert(0, os.path.join(ENGINE, '..', '..', '..', '..', '..', 'common/rtl/pokeymax/sample/copper_tools'))
from copper import Model
from amycop import CopperAmy

HPV, V = 8, 3
REL, DROP, ATK, DEC, SUS = 0xE0, 5, 0x68, 0xF0, 40


def engine():
    """instrument 0: 3 retriggers, 24 ms apart; every harmonic with its own level offset"""
    ram = {40: 306, 48: REL | DROP << 16 | 1 << 23}
    for k in range(HPV): ram[4 * 16 + k] = 6 * k | ATK << 8 | DEC << 16 | SUS << 24
    return CopperAmy(ram, {0: 2 << 2 | 3 << 4}, HPV, 1)


C = engine()


def play(events, ticks=120):
    mem = bytearray(65536); base, img = C.image(); mem[base:base + len(img)] = img
    m = Model(mem)
    ev = {0: [('start', V, C.entry[('vinit', True)], 0xC0, (HPV * V, V))]}
    for k, kind, entry, params in events:
        ev.setdefault(k, []).append((kind, V, C.entry[entry], 0xC0, params))
    w = m.run(ev, ticks)
    assert not m.err and not m.queue
    return w


def cmds(writes):
    """whole AMY commands: (tick, command, A, B, C)"""
    r = {}; out = []
    for t, a, v in writes:
        r[a & 15] = v
        if a == 0xC0: out.append((t, v, r.get(1), r.get(2), r.get(3)))
    return out


def check(notes, last, kind='call'):
    """a vib at each tick up to `last`: do the other commands stay as they are without it?"""
    ref = cmds(play(notes)); ok = []
    for k in range(1, last):
        got = cmds(play(notes + [(k, kind, ('vib', True), (0xA5, 0x13))]))
        vib = (k, 0x08 + V, 0, 0x13, 0xA5)
        ok.append(vib in got and [c for c in got if c != vib] == ref)
    return ref, ok


SEL = (0, 'start', ('sel', 0, True), ())
ON = (60, 200, 8)


def test_retriggers():
    for e, par in (('on', ON), ('selon', ON), ('offon', ON), ('on2', ON + (64, 180))):
        ref, ok = check([SEL, (1, 'start', (e, 0, True), par)], 79)
        assert sorted({c[0] for c in ref}) == [0, 1, 25, 49, 73], e     # select, note, 3 retriggers
        assert all(ok), e


def test_ceiling():
    """the note after a release has the attack that the decayed ceiling gives it"""
    notes = [SEL, (1, 'start', ('on', 0, True), ON), (2, 'start', ('off', 0, True), ()),
             (35, 'start', ('on', 0, True), ON)]
    ref, ok = check(notes, 35)
    assert [c for c in ref if c[0] == 35 and c[2] == ATK]              # it rises: the ceiling had decayed
    assert all(ok)


def test_start_cancels():
    """what the call is for: as an ordinary start, a vib before the last retrigger loses the rest"""
    ref, ok = check([SEL, (1, 'start', ('on', 0, True), ON)], 73, 'start')
    assert not any(ok[1:])


if __name__ == '__main__':
    for name, f in sorted(globals().items()):
        if name.startswith('test_'):
            f(); print(name, 'ok')
