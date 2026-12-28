# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/patch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as the Rust scratch crate patch_golden for diffing."""
from rune_patch.apply import SliceReader, patch, patch_with_limit
from rune_patch.diff import default_diff_params, diff_with_params, new_diff_params


struct Gen(Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def nx(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return self.s

    def rng(mut self, n: Int) -> Int:
        return (self.nx() >> 8) % n


def hexs(b: List[UInt8]) -> String:
    var digits = "0123456789abcdef".as_bytes()
    if len(b) == 0:
        return "-"
    var out = List[UInt8]()
    for x in b:
        out.append(digits[Int(x) // 16])
        out.append(digits[Int(x) % 16])
    return String(unsafe_from_utf8=out)


def main() raises:
    var g = Gen(777)
    var cases = 300
    for i in range(cases):
        var olen = g.rng(4000)
        var kk = [2, 4, 16, 256]
        var k = kk[g.rng(4)]
        var old = List[UInt8]()
        for _ in range(olen):
            old.append(UInt8(g.rng(k)))
        var new = List[UInt8]()
        var ops = g.rng(7)
        for _ in range(ops):
            var t = g.rng(3)
            if t == 0:
                if olen > 0:
                    var s = g.rng(olen)
                    var n = g.rng(50)
                    var e = min(s + n, olen)
                    for j in range(s, e):
                        new.append(old[j])
            elif t == 1:
                var n = g.rng(20)
                for _ in range(n):
                    new.append(UInt8(g.rng(256)))
            else:
                var n = g.rng(30)
                for _ in range(n):
                    new.append(UInt8(122))
        if g.rng(5) == 0:
            new = old.copy()
        var chunk_mode = g.rng(3)
        var cdesc = String("-")
        var params = default_diff_params()
        if chunk_mode == 0:
            var c = 1 + g.rng(64)
            params = new_diff_params(1, True, c)
            cdesc = String(c)
        var d = diff_with_params(old, new, params)
        try:
            var back = patch(old, d)
            var same = len(back) == len(new)
            if same:
                for j in range(len(back)):
                    if back[j] != new[j]:
                        same = False
                        break
            var ok = "OK" if same else "MISMATCH"
            print("D", i, olen, len(new), cdesc, ok, hexs(d))
        except e:
            print("D", i, olen, len(new), cdesc, "ERR " + String(e), hexs(d))
        # mutated patch
        var m = d.copy()
        var mk = g.rng(4)
        if mk == 0:
            var n = g.rng(len(m) + 1)
            var kept = List[UInt8]()
            for j in range(n):
                kept.append(m[j])
            m = kept^
        elif mk == 1:
            if len(m) > 0:
                var p = g.rng(len(m))
                m[p] = UInt8(g.rng(256))
        elif mk == 2:
            var p = g.rng(len(m) + 1)
            var v = UInt8(g.rng(256))
            var grown = List[UInt8]()
            for j in range(p):
                grown.append(m[j])
            grown.append(v)
            for j in range(p, len(m)):
                grown.append(m[j])
            m = grown^
        var limit = g.rng(len(new) + 5)
        try:
            var r = patch_with_limit(old, m, UInt64(limit))
            print("X", i, "OK", hexs(r))
        except e:
            print("X", i, "ERR", String(e))
        var buf_sizes = g.rng(5) + 1
        try:
            var rd = SliceReader(m.copy(), old.copy(), UInt64(limit))
            var out = List[UInt8]()
            var end = String("EOF")
            while True:
                var buf = List[UInt8]()
                for _ in range(buf_sizes):
                    buf.append(0)
                try:
                    var n = rd.read(buf)
                    if n == 0:
                        break
                    for j in range(n):
                        out.append(buf[j])
                    buf_sizes = (buf_sizes % 7) + 1
                except e2:
                    end = "ERR " + String(e2)
                    break
            print("S", i, end, hexs(out))
        except e3:
            print("S", i, "HDR", String(e3))
