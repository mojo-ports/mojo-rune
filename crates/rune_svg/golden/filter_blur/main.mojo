# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/blur.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Filter blur golden driver (step 69.3): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.blit.pixmap import Pixmap, Rgba
from rune_svg.filter.blur import (
    drop_shadow,
    drop_shadow_no_acc,
    gaussian_blur,
    gaussian_blur_no_acc,
    gaussian_blur_owned,
    gaussian_blur_owned_no_acc,
)
from rune_svg.limits import CompileBudget
from std.memory import bitcast


def _next(mut s: UInt64) -> UInt64:
    s ^= s << 13
    s ^= s >> 7
    s ^= s << 17
    return s


def _rnd(mut s: UInt64) -> UInt8:
    return UInt8(Int(_next(s) & 0xFF))


def _gen_f32(mut s: UInt64) -> Float32:
    # Float by bit pattern: sign and mantissa random, exponent drawn from 2^-7..2^8.
    var e = UInt32(120 + Int(_next(s) % 16))
    var raw = UInt32(_next(s) & 0xFFFF_FFFF)
    var bits = (raw & 0x807F_FFFF) | (e << 23)
    return bitcast[DType.float32](bits)


def _hx(d: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var bytes = digits.as_bytes()
    for i in range(len(d)):
        var v = Int(d[i])
        out += chr(Int(bytes[v >> 4]))
        out += chr(Int(bytes[v & 15]))
    return out


def _make_premul(mut s: UInt64, w: Int, h: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=w * h * 4)
    for _ in range(w * h):
        var k = _next(s) % 4
        var a: UInt8
        if k == 0:
            a = 0
        elif k == 1:
            a = 255
        elif k == 2:
            a = 128
        else:
            a = _rnd(s)
        var r = _rnd(s)
        var g = _rnd(s)
        var b = _rnd(s)
        out.append(min(r, a))
        out.append(min(g, a))
        out.append(min(b, a))
        out.append(a)
    return out^


def _budget(plane: UInt64, mode: Int) -> CompileBudget:
    var b = CompileBudget.root()
    if mode == 1:
        b.max_alloc_bytes = plane * 2
    return b^


def _line(name: String, ok: Bool, data: List[UInt8], b: CompileBudget):
    var head = name + ": "
    if ok:
        head += _hx(data)
    else:
        head += "err"
    print(
        head,
        b.live_alloc_bytes,
        b.peak_alloc_bytes,
        b.alloc_bytes_used,
    )


def main() raises:
    var ws: List[Int] = [1, 1, 8, 5, 7, 12, 9, 3, 16, 6]
    var hs: List[Int] = [1, 8, 1, 4, 5, 3, 2, 11, 4, 6]
    var fixed_x: List[Float32] = [0.0, 0.0, 1.5, 0.5, 1.0, 1.2, 4.0, 10.0]
    var fixed_y: List[Float32] = [0.0, 1.5, 0.0, 2.0, 1.0, 3.7, 0.8, 2.5]
    var dxs: List[Float32] = [1.0, -2.0, 0.4]
    var dys: List[Float32] = [1.0, 0.0, -0.6]
    var color = Rgba(40, 80, 160, 200)

    var s: UInt64 = 88172645463325252
    for si in range(len(ws)):
        var w = ws[si]
        var h = hs[si]
        var plane = UInt64(w * h * 4)
        var raw = _make_premul(s, w, h)
        var pm_opt = Pixmap.from_premul_vec(UInt32(w), UInt32(h), raw^)
        var pm = pm_opt.take()
        var sxs = fixed_x.copy()
        var sys = fixed_y.copy()
        for _ in range(8):
            sxs.append(_gen_f32(s))
            sys.append(_gen_f32(s))

        for gi in range(len(sxs)):
            var sx = sxs[gi]
            var sy = sys[gi]
            for mode in range(2):
                var b = _budget(plane, mode)
                var tag = "_" + String(si) + "_" + String(gi) + "_" + String(mode)
                try:
                    var out = gaussian_blur(pm, sx, sy, b)
                    _line("blur" + tag, True, out.data, b)
                except:
                    _line("blur" + tag, False, List[UInt8](), b)

                b = _budget(plane, mode)
                try:
                    var out = gaussian_blur_no_acc(pm, sx, sy, b)
                    _line("noacc" + tag, True, out.data, b)
                except:
                    _line("noacc" + tag, False, List[UInt8](), b)

                b = _budget(plane, mode)
                try:
                    var out = gaussian_blur_owned(pm.copy(), sx, sy, b)
                    _line("owned" + tag, True, out.data, b)
                except:
                    _line("owned" + tag, False, List[UInt8](), b)

                b = _budget(plane, mode)
                try:
                    var out = gaussian_blur_owned_no_acc(pm.copy(), sx, sy, b)
                    _line("ownednoacc" + tag, True, out.data, b)
                except:
                    _line("ownednoacc" + tag, False, List[UInt8](), b)

        for oi in range(len(dxs)):
            for gi in range(len(sxs)):
                var sx = sxs[gi]
                var sy = sys[gi]
                var tag = "_" + String(si) + "_" + String(oi) + "_" + String(gi)
                var b = CompileBudget.root()
                try:
                    var out = drop_shadow(pm, dxs[oi], dys[oi], sx, sy, color, b)
                    _line("shadow" + tag, True, out.data, b)
                except:
                    _line("shadow" + tag, False, List[UInt8](), b)

                b = CompileBudget.root()
                try:
                    var out = drop_shadow_no_acc(pm, dxs[oi], dys[oi], sx, sy, color, b)
                    _line("shadownoacc" + tag, True, out.data, b)
                except:
                    _line("shadownoacc" + tag, False, List[UInt8](), b)
