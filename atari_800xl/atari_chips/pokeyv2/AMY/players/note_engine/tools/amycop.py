#!/usr/bin/env python3
"""amycop.py - assembles the AMY note engine (amycop.cop, amyvoice.cop) with a player's instruments.

The program is the same for every player. Its instruments come from the engine words that the
player used to upload to AMY's own note engine (AMY_REV_C_SPECIFICATION.md 6.5 and 6.8): this turns
them into instruments.cop, the tables that amycop.cop includes."""
import sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'src')
sys.path.insert(0, os.path.join(HERE, '..', '..', '..', '..', '..', '..', 'common/rtl/pokeymax/sample/copper_tools'))
import copasm

OPS = ('sel', 'on', 'off')                      # the entries per instrument, as labels e_... in amycop.cop
COMBOS = ('selon', 'onoff', 'on2', 'offon')
FIXED = ('vinit', 'cut', 'vib')

# the tables, in the order they are in memory; amycop.cop says what they mean
PER_HARMONIC = ('h_offset', 'h_attack', 'h_decay', 'h_sustain', 'h_attack_b', 'h_decay_b', 'h_detune', 'h_diffusion')
PER_INSTRUMENT = ('i_release', 'i_decays', 'i_drop', 'i_type', 'i_atten', 'i_glide_up', 'i_glide_down', 'i_bend_rate',
                  'i_has_bend', 'i_bend_lo', 'i_bend_hi', 'i_retrigs', 'i_period')


def sx8(x): return x - 256 if x & 128 else x


def instrument(ram, xram, hpv, i):
    """instrument i's table entries, from its engine words: {name: a value, or a list per harmonic}"""
    hdr = ram.get(48 + i, 0); ext = xram.get(i, 0); bend = 16 * sx8(ext >> 16 & 255)
    d = dict(i_release=hdr, i_glide_up=hdr >> 8, i_drop=hdr >> 16 & 31, i_decays=hdr >> 23 & 1, i_glide_down=hdr >> 24,
             i_type=ext & 3, i_period=ext >> 2 & 3, i_retrigs=ext >> 4 & 15, i_atten=ext >> 8,
             i_has_bend=int(bend != 0), i_bend_lo=bend, i_bend_hi=bend >> 8, i_bend_rate=ext >> 24)
    d.update({name: [] for name in PER_HARMONIC})
    for k in range(hpv):
        w = ram.get(((i + 4) & 15) * 16 + k, 0)
        x = xram.get(32 + 8 * i + (k >> 1), 0) >> 16 * (k & 1)
        for name, v in zip(PER_HARMONIC, (w, w >> 8, w >> 16, min(255, (w & 255) + (w >> 24 & 255)),
                                          (x >> 14 & 1) << 7, (x >> 15 & 1) << 7, x & 63, x >> 8 & 63)):
            d[name].append(v & 255)
    return {k: v if isinstance(v, list) else v & 255 for k, v in d.items()}


def instruments_cop(ram, xram, hpv, ninst, source='the engine words'):
    """the text of instruments.cop"""
    ins = [instrument(ram, xram, hpv, i) for i in range(ninst)]
    row = lambda v: '          .byte ' + ', '.join('%3d' % x for x in v)
    out = ['; instruments.cop - tables for amycop.cop, which describes them. Made by copgen.py from %s.' % source, '',
           'PITCH0    = $%04X' % ram.get(40, 0), 'HPV       = %d' % hpv, 'NINST     = %d' % ninst, '',
           '; ---- per instrument and harmonic: a row per instrument, a column per harmonic']
    for name in PER_HARMONIC:
        out += ['', name + ':'] + ['%s   ; %d' % (row(d[name]), i) for i, d in enumerate(ins)]
    out += ['', '; ---- per instrument: a row per instrument. The index is the instrument x HPV, so there are HPV',
            '; different tables side by side, one per column, and each label is the top of its column.']
    for b in range(0, len(PER_INSTRUMENT), hpv):
        names = PER_INSTRUMENT[b:b + hpv]
        out += [''] + ['%-13s = * + %d' % (name, c) for c, name in enumerate(names)]
        out += ['%s   ; %d' % (row([d[n] for n in names] + [0] * (hpv - len(names))), i) for i, d in enumerate(ins)]
    return '\n'.join(out) + '\n'


class CopperAmy:
    """the assembled engine: org, code (all its bytes), entry {(event, instrument, rev c) or
    (event, rev c): address}, symbols, listing"""
    def __init__(self, ram, xram, hpv=8, ninst=12, source='the engine words'):
        self.hpv, self.ninst = hpv, ninst
        self.instruments = instruments_cop(ram, xram, hpv, ninst, source)
        p = copasm.assemble(os.path.join(SRC, 'amycop.cop'), files={'instruments.cop': self.instruments})
        self.org, self.code, self.symbols, self.listing = p.org, p.code, p.symbols, p.listing
        plain = self.symbols['STUBS_PLAIN'] - self.symbols['STUBS']
        size = self.symbols['ENTRY_SIZE']
        self.entry = {}
        for xen, off in ((True, 0), (False, plain)):
            for name in FIXED: self.entry[(name, xen)] = self.symbols['e_' + name] + off
            for name in OPS + COMBOS:
                for i in range(ninst): self.entry[(name, i, xen)] = self.symbols['e_' + name] + off + size * i

    def image(self):
        """(address, bytes): one block, the entries up to the end of the code"""
        return self.org, self.code
