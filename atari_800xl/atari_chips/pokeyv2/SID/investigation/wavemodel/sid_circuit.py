#!/usr/bin/env python3
"""The SID's combined waves from a circuit: usage sid_circuit.py <folder with WAVE3,5,6,7.CSV>

Each accumulator bit has a driver that pulls down hard (1.0) and up weakly (gu). Combined waves
connect drivers together through the selector transistors:
  sawtooth: driver i -> DAC input i          triangle: driver i-1 -> DAC input i
  pulse: every DAC input -> one line, which has resistance and is driven at the bit 11 end
A DAC input reads as 1 above a threshold. On the 6581 the MSB driver is wired straight to the
selector and loses to the others, so bit 11 is 0 when sawtooth is in the mix.
All values are conductances relative to a driver's pull down; the supply is 1 V. Linear parts only.
"""
import sys
import numpy as np

PARAMS = {  # fitted to kevtris' captures, 6581 = column 21, 8580 = column 22 (counting from 1)
    '6581': dict(gu=.100, gu11=.100, gd11=1.26, saw=1.338, tri=1.165, tri_low=.578, pulse=.645,
                 line=6.26, pulse_up=.176, vt=.542, vt_slope=-.085),
    '8580': dict(gu=.063, gu11=.038, gd11=1.445, saw=1.276, tri=1.088, tri_low=.613, pulse=.815,
                 line=1.785, pulse_up=.186, vt=.492, vt_slope=-.074),
}
WAVES = {'ST': 3, 'PT': 5, 'PS': 6, 'PST': 7}


def wave(chip, name, **change):
    """4096 values, 8 bits, with the pulse high"""
    p = dict(PARAMS[chip], **change)
    osc = np.arange(4096)
    if name == 'PT':
        osc = np.where(osc < 2048, osc, 4095 - osc)
    elif chip == '6581':
        osc = osc & 2047
    G = np.zeros((4096, 36, 36))          # driver, DAC input, pulse line of bit i at i, 12+i, 24+i
    I = np.zeros((4096, 36))
    G[:, range(36), range(36)] = 1e-9

    def link(a, b, g):
        G[:, a, a] += g
        G[:, b, b] += g
        G[:, a, b] -= g
        G[:, b, a] -= g

    for i in range(12):
        high = (osc >> i) & 1
        up, down = (p['gu11'], p['gd11']) if i == 11 else (p['gu'], 1.0)
        G[:, i, i] += np.where(high, up, down)
        I[:, i] += high * up
        if 'S' in name:
            link(i, 12 + i, p['saw'])
        if 'T' in name:
            g = p['tri_low'] if i < 4 else p['tri']
            if i:
                link(i - 1, 12 + i, g)
            else:
                G[:, 12, 12] += g         # triangle bit 0 is grounded
        if 'P' in name:
            link(12 + i, 24 + i, p['pulse'])
        if i < 11:
            link(24 + i, 25 + i, p['line'])
    G[:, 35, 35] += p['pulse_up']
    I[:, 35] += p['pulse_up']
    v = np.linalg.solve(G, I[:, :, None])[:, 16:24, 0]
    on = v > p['vt'] + p['vt_slope'] * (np.arange(4, 12) - 7.5) / 8
    return (on << np.arange(8)).sum(1)


if __name__ == '__main__':
    for chip, col in (('6581', 20), ('8580', 21)):
        for name, number in WAVES.items():
            t = np.genfromtxt('%s/WAVE%X.CSV' % (sys.argv[1], number), delimiter=',', dtype=int)[:4096, col]
            m = wave(chip, name)
            print('%s %-3s average error %.2f%%, %.1f%% of points exact' % (
                chip, name, 100 * np.abs(m - t).mean() / 255, 100 * (m == t).mean()))
