"""Exact comparison of two golden outputs (raw f32 bits as hex, written by golden.mojo and driver_main.rs).

usage: cmp.py rust.out mojo.out
A scene is bad when any token differs bit for bit.  Exception: any two NaNs count as equal, because the sign
and payload of a NaN are unspecified (IEEE 754, and the Rust reference) and Mojo's optimiser sometimes flips
the sign of a NaN produced by an inf - inf chain.  Counted separately as `nan-sign-only`.
Exit status 1 when a scene is bad or missing.
"""
import sys


def parse(p):
    d = {}
    cur = None
    for l in open(p):
        t = l.split()
        if not t:
            continue
        if t[0] == 'scene':
            cur = t[1]
            d[cur] = []
        elif cur is not None:
            d[cur].append(t)
    return d


def canon(rows):
    out = []
    for r in rows:
        o = []
        for x in r:
            try:
                if len(x) == 8 and (int(x, 16) & 0x7fffffff) > 0x7f800000:
                    x = '7fc00000'
            except ValueError:
                pass
            o.append(x)
        out.append(o)
    return out


g = parse(sys.argv[1])
m = parse(sys.argv[2])
bad = []
exact = 0
nan_only = 0
for k in g:
    if k not in m or len(g[k]) != len(m[k]):
        bad.append(k)
    elif g[k] == m[k]:
        exact += 1
    elif canon(g[k]) == canon(m[k]):
        nan_only += 1
    else:
        bad.append(k)
print('scenes', len(g), 'exact', exact, 'nan-sign-only', nan_only, 'bad', len(bad))
for b in bad[:20]:
    print(' ', b)
sys.exit(1 if bad else 0)
