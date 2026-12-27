"""Compares Rust and Mojo raw BGRA renders: `python3 -I compare.py ref.bgra mojo.bgra width`."""
import sys

a = open(sys.argv[1], "rb").read()
b = open(sys.argv[2], "rb").read()
w = int(sys.argv[3])
if len(a) != len(b):
    print("SIZE MISMATCH", len(a), len(b))
    sys.exit(1)
mx = 0
nd = 0
worst = None
for k in range(len(a)):
    d = abs(a[k] - b[k])
    if d:
        nd += 1
        if d > mx:
            mx = d
            px = k // 4
            worst = (px % w, px // w, "BGRA"[k % 4], a[k], b[k])
print("max_diff=%d differing_channels=%d/%d worst=%s" % (mx, nd, len(a), worst))
