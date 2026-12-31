# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/ops.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Filter ops golden driver (step 69.4): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.blit.pixmap import Pixmap, Rgba
from rune_svg.filter.ops import (
    CM_HUE_ROTATE,
    CM_LUMINANCE_TO_ALPHA,
    CM_MATRIX,
    CM_SATURATE,
    CO_ARITHMETIC,
    CO_ATOP,
    CO_IN,
    CO_LIGHTER,
    CO_OUT,
    CO_OVER,
    CO_XOR,
    ColorMatrixOp,
    CompositeOp,
    fe_color_matrix,
    fe_composite,
    fe_flood,
    fe_offset_pixmap,
    source_alpha_pixmap,
    srgb_to_linear_pixmap,
)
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


def _line(name: String, ok: Bool, data: List[UInt8]):
    if ok:
        print(name + ": " + _hx(data))
    else:
        print(name + ": err")


def main() raises:
    var ws: List[Int] = [1, 1, 4, 5, 7, 3, 9, 16]
    var hs: List[Int] = [1, 4, 1, 4, 6, 3, 2, 4]
    var offs_x: List[Float32] = [1.0, -2.0, 0.4]
    var offs_y: List[Float32] = [1.0, 0.0, -0.6]
    var ident: List[Float32] = [
        1.0, 0.0, 0.0, 0.0, 0.0,
        0.0, 1.0, 0.0, 0.0, 0.0,
        0.0, 0.0, 1.0, 0.0, 0.0,
        0.0, 0.0, 0.0, 1.0, 0.0,
    ]

    var s: UInt64 = 88172645463325252
    for rnd_i in range(4):
        for si in range(len(ws)):
            var w = ws[si]
            var h = hs[si]
            var tag = String(rnd_i) + "_" + String(si)
            var raw_a = _make_premul(s, w, h)
            var a_opt = Pixmap.from_premul_vec(UInt32(w), UInt32(h), raw_a^)
            var a = a_opt.take()
            var raw_b = _make_premul(s, w, h)
            var b_opt = Pixmap.from_premul_vec(UInt32(w), UInt32(h), raw_b^)
            var b = b_opt.take()

            var m = List[Float32](capacity=20)
            for _ in range(20):
                m.append(_gen_f32(s))
            var sat = _gen_f32(s)
            var hue = _gen_f32(s)
            var k1 = _gen_f32(s)
            var k2 = _gen_f32(s)
            var k3 = _gen_f32(s)
            var k4 = _gen_f32(s)
            var c0 = _rnd(s)
            var c1 = _rnd(s)
            var c2 = _rnd(s)
            var c3 = _rnd(s)
            var col = Rgba(c0, c1, c2, c3)

            var lin = srgb_to_linear_pixmap(a)
            _line("tolin_" + tag, True, lin.data)
            try:
                var sa = source_alpha_pixmap(a)
                _line("srcalpha_" + tag, True, sa.data)
            except:
                _line("srcalpha_" + tag, False, List[UInt8]())

            try:
                var fl = fe_flood(UInt32(w), UInt32(h), col)
                _line("flood_" + tag, True, fl.data)
            except:
                _line("flood_" + tag, False, List[UInt8]())
            try:
                var fl = fe_flood(UInt32(w), UInt32(h), Rgba(40, 80, 160, 200))
                _line("flood_fixed_" + tag, True, fl.data)
            except:
                _line("flood_fixed_" + tag, False, List[UInt8]())

            for oi in range(3):
                var name = "offset_" + tag + "_" + String(oi)
                try:
                    var out = fe_offset_pixmap(a, offs_x[oi], offs_y[oi])
                    _line(name, True, out.data)
                except:
                    _line(name, False, List[UInt8]())
            var gx = _gen_f32(s)
            var gy = _gen_f32(s)
            try:
                var out = fe_offset_pixmap(a, gx, gy)
                _line("offset_gen_" + tag, True, out.data)
            except:
                _line("offset_gen_" + tag, False, List[UInt8]())

            var cms = List[ColorMatrixOp]()
            cms.append(ColorMatrixOp(CM_MATRIX, m.copy(), Float32(0.0)))
            cms.append(ColorMatrixOp(CM_MATRIX, ident.copy(), Float32(0.0)))
            cms.append(ColorMatrixOp(CM_SATURATE, List[Float32](), Float32(0.5)))
            cms.append(ColorMatrixOp(CM_SATURATE, List[Float32](), sat))
            cms.append(ColorMatrixOp(CM_HUE_ROTATE, List[Float32](), Float32(90.0)))
            cms.append(ColorMatrixOp(CM_HUE_ROTATE, List[Float32](), hue))
            cms.append(ColorMatrixOp(CM_LUMINANCE_TO_ALPHA, List[Float32](), Float32(0.0)))
            for ci in range(len(cms)):
                var cm = fe_color_matrix(a, cms[ci])
                _line("cmatrix_" + tag + "_" + String(ci), True, cm.data)

            var cos = List[CompositeOp]()
            cos.append(CompositeOp(CO_OVER, 0.0, 0.0, 0.0, 0.0))
            cos.append(CompositeOp(CO_IN, 0.0, 0.0, 0.0, 0.0))
            cos.append(CompositeOp(CO_OUT, 0.0, 0.0, 0.0, 0.0))
            cos.append(CompositeOp(CO_ATOP, 0.0, 0.0, 0.0, 0.0))
            cos.append(CompositeOp(CO_XOR, 0.0, 0.0, 0.0, 0.0))
            cos.append(CompositeOp(CO_LIGHTER, 0.0, 0.0, 0.0, 0.0))
            cos.append(CompositeOp(CO_ARITHMETIC, 0.5, 0.5, 0.5, 0.0))
            cos.append(CompositeOp(CO_ARITHMETIC, k1, k2, k3, k4))
            for oi in range(len(cos)):
                var co = fe_composite(a, b, cos[oi])
                _line("composite_" + tag + "_" + String(oi), True, co.data)
