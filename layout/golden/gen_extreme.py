"""Extreme-value scene generator: wraps gen_flex.py / gen_grid.py and rescales lengths by 1e10..3e38.

usage: gen_extreme.py SEED N MODE SCALES   (MODE: flex | mix | grid; SCALES: comma list such as 1e10,1e20,1e30)
Roughly 60% of the length properties of a node are multiplied by one scale chosen per node (10% of those
negated), and the scene's available space is scaled too.  Values above f32::MAX parse to inf on both sides.
"""
import os
import random
import re
import subprocess
import sys

seed, n, mode = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
scales = sys.argv[4].split(',')
r = random.Random(seed * 7 + 1)
here = os.path.dirname(os.path.abspath(__file__))
gen = os.path.join(here, 'gen_%s.py' % ('flex' if mode in ('flex', 'mix') else mode))
txt = subprocess.run([sys.executable, gen, str(seed), str(n), mode], capture_output=True, text=True, check=True).stdout
keys = {'w', 'h', 'minw', 'maxw', 'minh', 'maxh', 'mar', 'marl', 'marr', 'mart', 'marb', 'pad', 'padl', 'padr',
        'padt', 'padb', 'gap', 'msz', 'basis', 'border', 'inset', 'sbw'}
num = re.compile(r'^-?\d+(\.\d+)?$')
out = []
for line in txt.split('\n'):
    if line.startswith('node '):
        t = line.split(' ')
        sc = float(r.choice(scales))
        neg = r.random() < 0.1
        for i, tok in enumerate(t[3:], 3):
            if '=' not in tok:
                continue
            k, v = tok.split('=', 1)
            if k in keys and r.random() < 0.6:
                parts = [repr(float(p) * sc * (-1 if neg and r.random() < .3 else 1))
                         if num.match(p) and r.random() < .7 else p for p in v.split(',')]
                t[i] = k + '=' + ','.join(parts)
        line = ' '.join(t)
    elif line.startswith('scene '):
        t = line.split(' ')
        sc = float(r.choice(scales))
        for i in (2, 3):
            if num.match(t[i]) and r.random() < .6:
                t[i] = repr(float(t[i]) * sc)
        line = ' '.join(t)
    out.append(line)
print('\n'.join(out))
