# The flash as SID_pair sees it, 32 bit words
import numpy as np
rom = np.zeros(65536, '<u4')
tables = np.fromfile('flash/init_0.bin', '<u4')
rom[:len(tables)] = tables
waves = np.fromfile('flash/sidwavedata.bin', '<u4')
rom[42496:42496 + len(waves)] = waves        # sid_wave_base
open('rom.hex', 'w').write('\n'.join('%08x' % x for x in rom) + '\n')
