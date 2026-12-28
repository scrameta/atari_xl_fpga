# WAVs at 44100Hz from raw/, how far exact and formula are from flash, and a page to compare them by ear
import base64
import json
import os
import numpy as np
from fractions import Fraction
from scipy.io import wavfile
from scipy.signal import butter, resample_poly, sosfilt

TICK = 58333333 / 57
ratio = Fraction(44100 / (TICK / 8)).limit_denominator(1500)
no_dc = butter(2, 25, 'hp', fs=44100, output='sos')
no_thump = butter(4, 45, 'hp', fs=44100, output='sos')

info = {}
wavs = {}


def rms(x):
    return np.sqrt((x ** 2).mean())


for sound in ('st', 'pt', 'ps', 'pst', 'tune'):
    raw = [np.fromfile('raw/%s-%d.raw' % (sound, v), '<f4').reshape(-1, 2).astype(float) for v in range(3)]
    for chip, name in enumerate(('8580', '6581')):
        audio = [resample_poly(resample_poly(r[:, chip], 1, 8), ratio.numerator, ratio.denominator) for r in raw]
        audio = [sosfilt(no_dc, a) for a in audio]
        gain = 0.89 * 32767 / max(1, max(np.abs(a).max() for a in audio))      # the same for all three
        for a, method in zip(audio, ('flash', 'exact', 'formula')):
            wav = '%s-%s-%s' % (name, sound, method)
            wavfile.write(wav + '.wav', 44100, np.round(a * gain).astype('<i2'))
            wavs[wav] = base64.b64encode(open(wav + '.wav', 'rb').read()).decode()
        a = [sosfilt(no_thump, x) for x in audio]
        diff = [100 * rms(x - a[0]) / max(rms(a[0]), 1e-9) for x in a]
        info['%s-%s' % (name, sound)] = {'d': [round(d, 1) for d in diff]}
        print('%s %-4s difference from flash: exact %.1f%%, formula %.1f%%' % (name, sound, diff[1], diff[2]))

page = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'player.html')).read()
page = page.replace('/*INFO*/', json.dumps(info)).replace('/*WAVS*/', json.dumps(wavs))
open('compare.html', 'w').write(page)
print('open compare.html in a browser to switch between the three while playing')
