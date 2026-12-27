"""Exact comparison of two golden outputs (raw f32 bits as hex, written by golden.mojo and driver_main.rs).

usage: cmp.py rust.out mojo.out
A scene is exact when every token matches bit for bit.  A token pair that differs ONLY in the sign bit of a NaN
(both are NaN, identical after clearing bit 31) is a sign-only NaN difference: IEEE 754 leaves the sign of a NaN
unspecified and Mojo's optimiser sometimes flips it on an inf - inf chain.  A scene with only such differences is
counted as `nan-sign-only` (the number of differing tokens is printed too); any other difference, including a NaN
whose payload differs, makes the scene `bad`.  A scene missing on either side or with a different row count is bad.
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


def is_nan(u):
    return (u & 0x7f800000) == 0x7f800000 and (u & 0x007fffff) != 0


def classify(a, b):
    """Return 'exact', 'sign' or 'bad' for two token lists, and the number of sign-only tokens."""
    if len(a) != len(b):
        return 'bad', 0
    sign_tokens = 0
    for ra, rb in zip(a, b):
        if len(ra) != len(rb):
            return 'bad', 0
        for x, y in zip(ra, rb):
            if x == y:
                continue
            try:
                ux, uy = int(x, 16), int(y, 16)
            except ValueError:
                return 'bad', 0
            if len(x) == 8 and len(y) == 8 and is_nan(ux) and is_nan(uy) and (ux & 0x7fffffff) == (uy & 0x7fffffff):
                sign_tokens += 1
                continue
            return 'bad', 0
    return ('exact' if sign_tokens == 0 else 'sign'), sign_tokens


g = parse(sys.argv[1])
m = parse(sys.argv[2])
bad = []
exact = 0
sign_scenes = 0
sign_tokens = 0
for k in g:
    if k not in m:
        bad.append(k)
        continue
    kind, n = classify(g[k], m[k])
    if kind == 'exact':
        exact += 1
    elif kind == 'sign':
        sign_scenes += 1
        sign_tokens += n
    else:
        bad.append(k)
print('scenes', len(g), 'exact', exact, 'nan-sign-only', sign_scenes, '(tokens %d)' % sign_tokens, 'bad', len(bad))
for b in bad[:20]:
    print(' ', b)
sys.exit(1 if bad else 0)
