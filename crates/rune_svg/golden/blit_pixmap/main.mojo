# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/pixmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Blit pixmap golden driver (step 69.2): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.blit.pixmap import (
    Pixmap,
    Rgba,
    blend_mode_pixel,
    mul255,
    premul_rgba,
    scale_premul,
    src_over_pixel,
)
from rune_svg.blit_stub import (
    BM_NORMAL,
    BM_MULTIPLY,
    BM_SCREEN,
    BM_OVERLAY,
    BM_DARKEN,
    BM_LIGHTEN,
    BM_COLOR_DODGE,
    BM_COLOR_BURN,
    BM_HARD_LIGHT,
    BM_SOFT_LIGHT,
    BM_DIFFERENCE,
    BM_EXCLUSION,
)

comptime W: UInt32 = 5
comptime H: UInt32 = 4


def _modes() -> List[Int]:
    var m = List[Int]()
    m.append(BM_NORMAL)
    m.append(BM_MULTIPLY)
    m.append(BM_SCREEN)
    m.append(BM_OVERLAY)
    m.append(BM_DARKEN)
    m.append(BM_LIGHTEN)
    m.append(BM_COLOR_DODGE)
    m.append(BM_COLOR_BURN)
    m.append(BM_HARD_LIGHT)
    m.append(BM_SOFT_LIGHT)
    m.append(BM_DIFFERENCE)
    m.append(BM_EXCLUSION)
    return m^


def _next(mut s: UInt64) -> UInt64:
    s ^= s << 13
    s ^= s >> 7
    s ^= s << 17
    return s


def _rnd(mut s: UInt64) -> UInt8:
    return UInt8(Int(_next(s) & 0xFF))


def _hx(d: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var bytes = digits.as_bytes()
    for i in range(len(d)):
        var v = Int(d[i])
        out += chr(Int(bytes[v >> 4]))
        out += chr(Int(bytes[v & 15]))
    return out


def _take(var o: Optional[Pixmap]) -> Pixmap:
    return o.take()


def _hx4(p: Rgba) -> String:
    var l = List[UInt8]()
    for c in range(4):
        l.append(p[c])
    return _hx(l)


def _one_straight(mut s: UInt64) -> List[UInt8]:
    var k = Int(_next(s) % 4)
    var px = List[UInt8]()
    for _ in range(3):
        px.append(_rnd(s))
    var a: UInt8
    if k == 0:
        a = 0
    elif k == 1:
        a = 255
    elif k == 2:
        a = 128
    else:
        a = _rnd(s)
    px.append(a)
    return px^


def _one_premul(mut s: UInt64) -> List[UInt8]:
    var k = Int(_next(s) % 4)
    var px = List[UInt8]()
    px.append(_rnd(s))
    px.append(_rnd(s))
    px.append(_rnd(s))
    px.append(0)
    var a: UInt8
    if k == 0:
        a = 0
    elif k == 1:
        a = 255
    elif k == 2:
        a = 128
    else:
        a = _rnd(s)
    for c in range(3):
        px[c] = min(px[c], a)
    px[3] = a
    return px^


def _make_straight(mut s: UInt64, n: Int) -> List[UInt8]:
    var v = List[UInt8]()
    for _ in range(n):
        var p = _one_straight(s)
        for c in range(4):
            v.append(p[c])
    return v^


def _make_premul(mut s: UInt64, n: Int) -> List[UInt8]:
    var v = List[UInt8]()
    for _ in range(n):
        var p = _one_premul(s)
        for c in range(4):
            v.append(p[c])
    return v^


def main() raises:
    var s: UInt64 = 88172645463325252
    var n = Int(W) * Int(H)
    var modes = _modes()
    for rnd_i in range(6):
        var straight = _make_straight(s, n)
        var pm = _take(Pixmap.from_straight_rgba(W, H, straight))
        print("straight" + String(rnd_i) + ": " + _hx(pm.data) + " " + _hx(pm.to_straight_rgba()))
        var dst = List[UInt8](length=n * 4, fill=UInt8(0))
        var has = pm.to_linear_premul_into(dst)
        print("lin_into" + String(rnd_i) + ": " + String(1 if has else 0) + " " + _hx(dst))
        var owned = pm.copy()
        var lin = owned.into_linear_premul()
        print("lin_own" + String(rnd_i) + ": " + String(1 if lin[1] else 0) + " " + _hx(lin[0]))

        var prem = _make_premul(s, n)
        var pm2 = _take(Pixmap.from_premul_vec(W, H, prem^))
        var st_owned = pm2.copy()
        print("premul" + String(rnd_i) + ": " + _hx(pm2.data) + " " + _hx(st_owned.into_straight_rgba()))

        var src_bytes = _make_premul(s, n)
        var src = _take(Pixmap.from_premul_vec(W, H, src_bytes^))
        var offsets_x = List[Int]()
        var offsets_y = List[Int]()
        offsets_x.append(1)
        offsets_y.append(-1)
        offsets_x.append(0)
        offsets_y.append(0)
        offsets_x.append(-2)
        offsets_y.append(2)
        var opacities = List[Float32]()
        opacities.append(1.0)
        opacities.append(0.5)
        opacities.append(0.0)
        opacities.append(0.3)
        for mi in range(len(modes)):
            for oi_xy in range(len(offsets_x)):
                var ox = offsets_x[oi_xy]
                var oy = offsets_y[oi_xy]
                for oi in range(len(opacities)):
                    var d = pm2.copy()
                    d.composite_pixmap(src, Int32(ox), Int32(oy), opacities[oi], modes[mi])
                    print(
                        "comp" + String(rnd_i) + "_" + String(mi) + "_" + String(ox) + "_"
                        + String(oy) + "_" + String(oi) + ": " + _hx(d.data)
                    )

        var mask = List[UInt8]()
        for _ in range(n):
            var k = Int(_next(s) % 3)
            if k == 0:
                mask.append(0)
            elif k == 1:
                mask.append(255)
            else:
                mask.append(_rnd(s))
        var pm3 = pm2.copy()
        pm3.apply_alpha_mask(mask)
        print("mask" + String(rnd_i) + ": " + _hx(pm3.data))

        var pm4 = pm2.copy()
        for _ in range(n + 3):
            var x = UInt32(Int(_next(s) % UInt64(Int(W) + 2)))
            var y = UInt32(Int(_next(s) % UInt64(Int(H) + 2)))
            var sp = Rgba(_rnd(s), _rnd(s), _rnd(s), _rnd(s))
            pm4.blend_pixel_over(x, y, sp)
        print("over" + String(rnd_i) + ": " + _hx(pm4.data))

        for i in range(24):
            var xk = Int(_next(s) % 800)
            var yk = Int(_next(s) % 800)
            var x = Float32(xk) / Float32(100.0) - 2.0
            var y = Float32(yk) / Float32(100.0) - 2.0
            var p = pm2.sample_bilinear(x, y)
            print("samp" + String(rnd_i) + "_" + String(i) + ": " + _hx4(p))

        for pair in range(8):
            var dst0 = _one_premul(s)
            var src0 = _one_premul(s)
            var src_px = Rgba(src0[0], src0[1], src0[2], src0[3])
            for mi in range(len(modes)):
                var d = dst0.copy()
                blend_mode_pixel(d, 0, src_px, modes[mi])
                print("bm" + String(rnd_i) + "_" + String(pair) + "_" + String(mi) + ": " + _hx(d))
            var d2 = dst0.copy()
            src_over_pixel(d2, 0, src_px)
            print("so" + String(rnd_i) + "_" + String(pair) + ": " + _hx(d2))
            var st = _one_straight(s)
            var pr = premul_rgba(Int(st[0]), Int(st[1]), Int(st[2]), Int(st[3]))
            print("prem" + String(rnd_i) + "_" + String(pair) + ": " + _hx4(pr))
            var cov = Int(_rnd(s))
            var sc = scale_premul(src_px, cov)
            print("scale" + String(rnd_i) + "_" + String(pair) + ": " + _hx4(sc))
            var a = Int(_rnd(s))
            var b = Int(_next(s) % 256)
            print("mul" + String(rnd_i) + "_" + String(pair) + ": " + String(mul255(a, b)))
    print("DONE")
