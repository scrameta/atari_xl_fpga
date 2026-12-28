#!/usr/bin/env python3
"""The SID's combined waves from shifts, adds and one compare: usage sid_simple.py <folder with WAVE3,5,6,7.CSV>

Every zero in the source wave pulls on the bits around it, less with distance. An output bit is 1 if
its source bit is 1 and the pull on it is not over a limit:
  pull(i) = low(i) + high(i)
  low(i)  = fade(low(i-1)  + 16 if source bit i-1 is 0)     high(i) = the same from bit i+1
Sawtooth+triangle has no pulse line, and there only the nearest zero on each side counts.
"""
import sys
import numpy as np

FADES = {'1': lambda x: x, '15/16': lambda x: x - (x >> 4), '31/32': lambda x: x - (x >> 5), '7/8': lambda x: x - (x >> 3),
         '3/4': lambda x: x - (x >> 2), '5/8': lambda x: (x >> 1) + (x >> 3), '1/2': lambda x: x - (x >> 1)}
# fade from below, fade from above, slope of the limit over the bits, limit, nearest zero only
PARAMS = {
    '6581': {'ST': ('5/8', '1/2', 0, 4, 1), 'PT': ('7/8', '31/32', 0, 40, 0), 'PS': ('15/16', '15/16', 0, 52, 0), 'PST': ('7/8', '15/16', -1, 24, 0)},
    '8580': {'ST': ('5/8', '3/4', -1, 6, 1), 'PT': ('3/4', '1', 0, 26, 0), 'PS': ('3/4', '31/32', -2, 30, 0), 'PST': ('3/4', '3/4', 0, 6, 1)},
}
WAVES = {'ST': 3, 'PT': 5, 'PS': 6, 'PST': 7}


def wave(chip, name):
    osc = np.arange(4096)
    source = osc
    if name == 'PT':
        source = np.where(osc < 2048, 2 * osc, 2 * (4095 - osc)) & 0xffe
    elif chip == '6581':
        source = osc & 2047                     # the top bit is pulled low
    below, above, slope, limit, nearest = PARAMS[chip][name]
    zero = [1 - (source >> i & 1) for i in range(12)]

    def step(x, z, fade):
        return FADES[fade](np.where(z == 1, 16 if nearest else x + 16, x))

    low, high = [0 * osc] * 12, [0 * osc] * 12
    for i in range(1, 12):
        low[i] = step(low[i - 1], zero[i - 1], below)
    for i in range(10, -1, -1):
        high[i] = step(high[i + 1], zero[i + 1], above)
    out = 0 * osc
    for i in range(4, 12):
        out |= ((zero[i] == 0) & (low[i] + high[i] - int(np.rint(slope * (i - 7.5))) <= limit)) << (i - 4)
    return out


if __name__ == '__main__':
    for chip, col in (('6581', 20), ('8580', 21)):
        for name, number in WAVES.items():
            t = np.genfromtxt('%s/WAVE%X.CSV' % (sys.argv[1], number), delimiter=',', dtype=int)[:4096, col]
            print('%s %-3s error %.1f%% of the wave' % (chip, name, 100 * np.abs(wave(chip, name) - t).sum() / t.sum()))
