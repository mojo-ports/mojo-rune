# Golden driver for the part 140.6 shared types. Mirrors golden_rust.rs line for line: same
# generator, same draw order, same output format. Run by run.sh in this directory.
from rune_kit_core.math.shared_types_140_6 import (
    MathSrcKey, MathKey, BorrowedMathKey, math_key_eq, waiting_bytes, merge_waiting,
)


struct G(Movable):
    var s: UInt64

    def __init__(out self, s: UInt64):
        self.s = s

    def p(mut self, k: Int) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return Int(self.s % UInt64(k))


def _pad4(i: Int) -> String:
    var s = String(i)
    while s.byte_length() < 4:
        var t = String("0")
        t += s
        s = t^
    return s


def _xs(n: Int) -> String:
    var s = String("")
    for _ in range(n):
        s += "x"
    return s


def pool() -> List[MathSrcKey]:
    var v = List[MathSrcKey]()
    for i in range(1200):
        var src = "s" + _pad4(i) + _xs((i * 37) % 300)
        v.append(MathSrcKey(src, False))
        v.append(MathSrcKey(src, True))
    return v^


def subset(mut g: G, pool: List[MathSrcKey], pct: Int) -> List[Tuple[MathSrcKey, UInt64]]:
    var out = List[Tuple[MathSrcKey, UInt64]]()
    for k in range(len(pool)):
        if g.p(100) < pct:
            var key = pool[k].copy()
            out.append((key^, UInt64(g.p(50))))
    return out^


def _b(x: Bool) -> String:
    if x:
        return "1"
    return "0"


def _opt(x: Optional[UInt64]) -> String:
    if x:
        return String(x.value())
    return "-"


def main():
    var pl = pool()
    var g = G(2024)

    # Section A: ordering and equality of MathSrcKey.
    for i in range(1200):
        var a = pl[g.p(2400)].copy()
        var b = pl[g.p(2400)].copy()
        var lt = a.lt(b)
        var eq = a == b
        var cmp = 0 if a.lt(b) else (1 if a == b else 2)
        print("ord", i, _b(lt), _b(eq), cmp)

    # Section B: MathKey views, ratex_tex and the borrowed-key equality.
    var em_tab = List[UInt32]()
    for v in [0x4148_0000, 0x4000_0000, 0x42C8_0000, 0x3F80_0000]:
        em_tab.append(UInt32(v))
    var sc_tab = List[UInt32]()
    for v in [0x3F80_0000, 0x3C23_D70A, 0x4000_0000]:
        sc_tab.append(UInt32(v))
    for i in range(1200):
        var src = pl[g.p(2400)].src.copy()
        var display = g.p(2) == 1
        var em = em_tab[g.p(4)]
        var i0 = UInt8(g.p(256))
        var i1 = UInt8(g.p(256))
        var i2 = UInt8(g.p(256))
        var i3 = UInt8(g.p(256))
        var scale = sc_tab[g.p(3)]
        var k = MathKey(src, display, em, i0, i1, i2, i3, scale)
        var sk = k.src_key()
        var rt = k.ratex_tex()
        print(
            "mk", i, _b(display), em, String(i0) + "," + String(i1) + "," + String(i2) + "," + String(i3),
            scale, _b(sk.display), len(sk.src.as_bytes()), rt,
        )
        var c = g.p(3)
        var b_display = display
        var b_em = em
        if c == 0:
            b_display = not display
        elif c == 1:
            b_em = em ^ UInt32(1)
        var b = BorrowedMathKey(k.src, b_display, b_em, i0, i1, i2, i3, scale)
        print("bor", i, _b(math_key_eq(k, b)), _b(k == b.to_owned_key()))

    # Section C: waiting_bytes over random subsets.
    var pcts_c = List[Int]()
    for v in [0, 2, 10, 40, 90]:
        pcts_c.append(v)
    for i in range(1200):
        var pct = pcts_c[g.p(5)]
        var s = subset(g, pl, pct)
        print("bytes", i, len(s), waiting_bytes(s))

    # Section D: merge_waiting, with the caller's state threaded through each case.
    var pcts1 = List[Int]()
    for v in [0, 1, 6, 25]:
        pcts1.append(v)
    var pcts2 = List[Int]()
    for v in [0, 2, 10, 40, 90]:
        pcts2.append(v)
    for i in range(1200):
        var pct1 = pcts1[g.p(4)]
        var dst = subset(g, pl, pct1)
        var dst_bytes = waiting_bytes(dst)
        var waiting_gen = Optional[UInt64]()
        if g.p(3) != 0:
            waiting_gen = Optional[UInt64](UInt64(g.p(50)))
        var overflow_gen = Optional[UInt64]()
        if g.p(4) == 0:
            overflow_gen = Optional[UInt64](UInt64(g.p(50)))
        var pct2 = pcts2[g.p(5)]
        var incoming = subset(g, pl, pct2)
        var start_gen = UInt64(g.p(50))
        var r = merge_waiting(dst, dst_bytes, waiting_gen, overflow_gen, incoming^, start_gen)
        dst_bytes = r[0]
        waiting_gen = r[1]
        overflow_gen = r[2]
        print("merge", i, dst_bytes, _opt(waiting_gen), _opt(overflow_gen), len(dst))
        for j in range(len(dst)):
            var kk = dst[j][0].copy()
            print("  " + String(kk.src[byte=1:5]), len(kk.src.as_bytes()), _b(kk.display), dst[j][1])
