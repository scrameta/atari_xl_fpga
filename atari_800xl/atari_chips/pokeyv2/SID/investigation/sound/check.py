# Verilator's result against GHDL's. GHDL's is cut off to an integer, and one tick earlier.
import sys
import numpy as np
bad = False
for v in range(3):
    ghdl = np.loadtxt('v%d/check.txt' % v)
    sim = np.fromfile('v%d/check.raw' % v, '<f4').reshape(-1, 2)
    error = np.abs(ghdl[:-1] - sim[1:len(ghdl)]).max()
    print('wave_logic=%d: largest difference %.2f, over %d ticks' % (v, error, len(ghdl)))
    bad |= error >= 1
print('FAILED' if bad else 'PASSED')
sys.exit(int(bad))
