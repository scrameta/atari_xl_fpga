#!/usr/bin/env python3
"""test_example.py - the note engine assembles by hand with the example instruments."""
import sys, os
ENGINE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
sys.path.insert(0, os.path.join(ENGINE, '..', '..', '..', '..', '..', 'common/rtl/pokeymax/sample/copper_tools'))
from copasm import assemble


def test_example():
    p = assemble(os.path.join(ENGINE, 'src', 'amycop.cop'), include=[os.path.join(ENGINE, 'example')])
    assert p.org == 0xE000 and p.org + len(p.code) == p.symbols['finished'] + 1
    e = p.symbols['e_on'] - p.org + 5 * 2                                 # instrument 2's note on
    assert p.code[e:e + 5] == bytes([0xC0, 2 * p.symbols['HPV'], 0xF0, p.symbols['revc::on'] & 255, p.symbols['revc::on'] >> 8])


if __name__ == '__main__':
    test_example(); print('test_example ok')
