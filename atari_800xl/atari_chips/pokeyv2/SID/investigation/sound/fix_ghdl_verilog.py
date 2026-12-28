# Problems in the Verilog that GHDL 4.1 writes: usage fix_ghdl_verilog.py in.v out.v
#  - some wires are declared twice, and assigned to themselves
#  - an arithmetic shift right is written as a logical one. This makes the 6581 filter oscillate!
import re
import sys
out = []
for line in open(sys.argv[1]):
    if line.startswith('module'):
        seen = set()
    m = re.match(r'\s+(?:wire|reg)\s+(?:\[[^\]]*\]\s*)?(\w+);', line)
    if m:
        if m[1] in seen:
            continue
        seen.add(m[1])
    if re.match(r'\s*assign (\w+) = \1;', line):
        continue
    out.append(re.sub(r'(\$signed\([^)]*\)) >> ', r'\1 >>> ', line))
open(sys.argv[2], 'w').writelines(out)
