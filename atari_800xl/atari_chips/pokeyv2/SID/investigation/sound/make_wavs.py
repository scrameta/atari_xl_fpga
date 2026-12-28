# WAVs at 44100Hz from raw/, and how far exact and formula are from flash
import numpy as np
from fractions import Fraction
from scipy.io import wavfile
from scipy.signal import butter, resample_poly, sosfilt

TICK = 58333333 / 57
ratio = Fraction(44100 / (TICK / 8)).limit_denominator(1500)
no_dc = butter(2, 25, 'hp', fs=44100, output='sos')
no_thump = butter(4, 45, 'hp', fs=44100, output='sos')


def rms(x):
    return np.sqrt((x ** 2).mean())


for sound in ('st', 'pt', 'ps', 'pst', 'tune'):
    raw = [np.fromfile('raw/%s-%d.raw' % (sound, v), '<f4').reshape(-1, 2).astype(float) for v in range(3)]
    for chip, name in enumerate(('8580', '6581')):
        audio = [resample_poly(resample_poly(r[:, chip], 1, 8), ratio.numerator, ratio.denominator) for r in raw]
        audio = [sosfilt(no_dc, a) for a in audio]
        gain = 0.89 * 32767 / max(1, max(np.abs(a).max() for a in audio))      # the same for all three
        for a, method in zip(audio, ('flash', 'exact', 'formula')):
            wavfile.write('%s-%s-%s.wav' % (name, sound, method), 44100, np.round(a * gain).astype('<i2'))
        a = [sosfilt(no_thump, x) for x in audio]
        print('%s %-4s difference from flash: exact %.1f%%, formula %.1f%%' % (
            name, sound, *(100 * rms(x - a[0]) / max(rms(a[0]), 1e-9) for x in a[1:])))
