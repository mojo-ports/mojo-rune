# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/ops.rs (inline tests).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.pixmap import Pixmap, Rgba, premul_rgba, round_half_away
from rune_svg.blit_stub import BM_NORMAL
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
    TRI_LUT_LEN,
    ColorMatrixOp,
    CompositeOp,
    build_opaque_lut,
    build_tri_lut,
    channel_fn,
    fe_blend,
    fe_blend_in_place,
    fe_color_matrix,
    fe_color_matrix_in_place,
    fe_composite,
    fe_composite_in_place,
    fe_flood,
    identity_color_matrix,
    inv_255_a,
    lin_to_srgb_f32,
    map_pixmap,
    map_pixmap_in_place,
    resolve_color_matrix,
    srgb_to_lin_f32,
    tri_lut_row,
)


def _clamp01_ref(v: Float32) -> Float32:
    # Rust clamp01 for the reference: NaN maps to 0, then clamp to [0, 1].
    if v != v:
        return Float32(0.0)
    return min(max(v, Float32(0.0)), Float32(1.0))


def assert_bytes(left: List[UInt8], right: List[UInt8]) raises:
    assert_equal(len(left), len(right))
    for i in range(len(left)):
        assert_equal(left[i], right[i])


def assert_pixmap_eq(left: Pixmap, right: Pixmap) raises:
    assert_equal(left.width, right.width)
    assert_equal(left.height, right.height)
    assert_bytes(left.data, right.data)


def _px(data: List[UInt8], off: Int) -> Rgba:
    return Rgba(data[off], data[off + 1], data[off + 2], data[off + 3])


def ref_convert_pixel(src: Rgba, to_linear: Bool) -> Rgba:
    """Rust ref_convert_pixel: unpremultiply in f32, transfer, premultiply, round."""
    var a = src[3]
    if a == 0:
        return Rgba(0, 0, 0, 0)
    var af = Float32(Int(a)) / Float32(255.0)
    var inv_a = Float32(1.0) / af
    var out = List[UInt8](length=4, fill=UInt8(0))
    out[3] = a
    for c in range(3):
        var unpremul = _clamp01_ref(Float32(Int(src[c])) / Float32(255.0) * inv_a)
        var mapped: Float32
        if to_linear:
            mapped = srgb_to_lin_f32(unpremul)
        else:
            mapped = lin_to_srgb_f32(unpremul)
        var v = _clamp01_ref(mapped * af) * Float32(255.0)
        out[c] = UInt8(Int(round_half_away(v)))
    return Rgba(out[0], out[1], out[2], out[3])


def assert_pixmap_matches_ref(w: UInt32, h: UInt32, raw: List[UInt8]) raises:
    var pm = Pixmap.from_premul_vec(w, h, raw.copy())
    var lin = map_pixmap(pm.value(), True)
    var srgb = map_pixmap(pm.value(), False)
    var n = len(raw) // 4
    for i in range(n):
        var px = _px(raw, 4 * i)
        var want_lin = ref_convert_pixel(px, True)
        var want_srgb = ref_convert_pixel(px, False)
        for c in range(4):
            assert_equal(lin.data[4 * i + c], want_lin[c])
            assert_equal(srgb.data[4 * i + c], want_srgb[c])


def test_srgb_and_linear_luts_match_reference_for_all_pairs() raises:
    assert_equal(TRI_LUT_LEN, 32896)

    # Triangular index bijection over 0..=32895.
    var expected_idx = 0
    for a in range(256):
        var row = tri_lut_row(a)
        for c in range(a + 1):
            assert_equal(row + c, expected_idx)
            expected_idx += 1
    assert_equal(expected_idx, TRI_LUT_LEN)

    # Uniform RGB (fast triangular path for c <= a, opaque LUT for a == 255, zeroing for a == 0,
    # exact fallback for c > a) and mixed RGB within one pixel.
    var uniform = List[UInt8](capacity=256 * 256 * 4)
    var mixed = List[UInt8](capacity=256 * 256 * 4)
    for a in range(256):
        for c in range(256):
            var g = a - c if (a > 0 and c <= a) else c
            var b = c // 2 if (a > 0 and c <= a) else c
            uniform.extend([UInt8(c), UInt8(g), UInt8(b), UInt8(a)])
            mixed.extend([UInt8(c), UInt8(255 - c), UInt8((c + a) % 256), UInt8(a)])
    assert_pixmap_matches_ref(256, 256, uniform)
    assert_pixmap_matches_ref(256, 256, mixed)

    # Packed triangular tables and the opaque row must match channel_fn.
    var s2l_tri = build_tri_lut(True)
    var l2s_tri = build_tri_lut(False)
    var s2l_op = build_opaque_lut(True)
    var l2s_op = build_opaque_lut(False)
    for a in range(1, 256):
        var row = tri_lut_row(a)
        for c in range(a + 1):
            var idx = row + c
            assert_equal(s2l_tri[idx], channel_fn(c, a, True))
            assert_equal(l2s_tri[idx], channel_fn(c, a, False))
            if a == 255:
                assert_equal(s2l_op[c], s2l_tri[idx])
                assert_equal(l2s_op[c], l2s_tri[idx])


def test_flood_color_matrix_and_composite_without_zero_init() raises:
    for dims in [(1, 1), (2, 1), (3, 1), (4, 1), (5, 7)]:
        var w = UInt32(dims[0])
        var h = UInt32(dims[1])
        var color = Rgba(200, 100, 50, 128)
        var expected_px = premul_rgba(200, 100, 50, 128)
        var pm = fe_flood(w, h, color)
        for i in range(Int(w) * Int(h)):
            for c in range(4):
                assert_equal(pm.data[4 * i + c], expected_px[c])

    var raised = False
    try:
        _ = fe_flood(UInt32(0), UInt32(1), Rgba(0, 0, 0, 0))
    except:
        raised = True
    assert_true(raised)
    raised = False
    try:
        _ = fe_flood(UInt32(0xFFFF_FFFF), UInt32(0xFFFF_FFFF), Rgba(0, 0, 0, 0))
    except:
        raised = True
    assert_true(raised)

    var src = Pixmap.from_premul_vec(
        UInt32(3), UInt32(1),
        [0, 0, 0, 0, 50, 100, 25, 128, 255, 0, 128, 255],
    ).value().copy()
    var ident = fe_color_matrix(src, ColorMatrixOp(CM_MATRIX, identity_color_matrix(), Float32(0.0)))
    assert_bytes(ident.data, src.data)

    var in2 = Pixmap.from_premul_vec(
        UInt32(3), UInt32(1),
        [10, 20, 30, 255, 60, 40, 20, 200, 200, 200, 200, 255],
    ).value().copy()
    var lighter = fe_composite(src, in2, CompositeOp(CO_LIGHTER, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    for i in range(3):
        assert_true(lighter.data[4 * i] <= lighter.data[4 * i + 3])
        assert_true(lighter.data[4 * i + 1] <= lighter.data[4 * i + 3])
        assert_true(lighter.data[4 * i + 2] <= lighter.data[4 * i + 3])
    var first4 = List[UInt8](length=4, fill=UInt8(0))
    for c in range(4):
        first4[c] = lighter.data[c]
    assert_bytes(first4, [10, 20, 30, 255])

    var short = Pixmap.from_premul_vec(UInt32(1), UInt32(1), [10, 20, 30, 255]).value().copy()
    var padded = fe_composite(src, short, CompositeOp(CO_OVER, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    assert_equal(len(padded.data), len(src.data))
    for i in range(4, 12):
        assert_equal(padded.data[i], UInt8(0))


def test_inv_255_a_matches_f32_division() raises:
    assert_equal(inv_255_a(0), Float32(0.0))
    for a in range(1, 256):
        var af = Float32(a) / Float32(255.0)
        var expected = Float32(1.0) / (Float32(255.0) * af)
        assert_true(inv_255_a(a) == expected)


def test_srgb_and_linear_in_place_match_out_of_place_for_all_pairs() raises:
    var raw = List[UInt8](capacity=256 * 256 * 4)
    for a in range(256):
        for c in range(256):
            var b = 0 if (a == 0 and c == 0) else 255 - c
            raw.extend([UInt8(c), UInt8((c * 3 + a) % 256), UInt8(b), UInt8(a)])
    var pm = Pixmap.from_premul_vec(UInt32(256), UInt32(256), raw.copy()).value().copy()
    var expected_lin = map_pixmap(pm, True)
    var expected_srgb = map_pixmap(pm, False)

    var in_place_lin = pm.copy()
    map_pixmap_in_place(in_place_lin, True)
    assert_pixmap_eq(in_place_lin, expected_lin)
    for c in range(4):
        assert_equal(in_place_lin.data[c], UInt8(0))
        assert_equal(in_place_lin.data[255 * 4 + c], UInt8(0))

    var in_place_srgb = pm.copy()
    map_pixmap_in_place(in_place_srgb, False)
    assert_pixmap_eq(in_place_srgb, expected_srgb)
    for c in range(4):
        assert_equal(in_place_srgb.data[c], UInt8(0))
        assert_equal(in_place_srgb.data[255 * 4 + c], UInt8(0))


def test_color_matrix_in_place_matches_out_of_place_and_reference() raises:
    var src = Pixmap.from_premul_vec(
        UInt32(7), UInt32(1),
        [
            0, 0, 0, 0, 255, 0, 0, 0, 0, 128, 255, 0, 1, 0, 1, 1,
            50, 100, 25, 128, 200, 150, 100, 50, 255, 128, 64, 255,
        ],
    ).value().copy()
    var zero_off_custom: List[Float32] = [
        0.5, 0.25, 0.0, 0.1, 0.0, 0.0, 0.75, 0.2, 0.0, -0.0,
        0.1, 0.0, 0.8, 0.2, 0.0, 0.0, 0.0, 0.0, 1.0, -0.0,
    ]
    var nonzero_off: List[Float32] = [
        0.5, 0.0, 0.0, 0.0, 0.25, 0.0, 0.5, 0.0, 0.0, 0.1,
        0.0, 0.0, 0.5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.5, 0.5,
    ]
    var nan_matrix = List[Float32](length=20, fill=nan[DType.float32]())
    var ops = List[ColorMatrixOp]()
    ops.append(ColorMatrixOp(CM_MATRIX, identity_color_matrix(), Float32(0.0)))
    ops.append(ColorMatrixOp(CM_MATRIX, zero_off_custom.copy(), Float32(0.0)))
    ops.append(ColorMatrixOp(CM_MATRIX, nonzero_off.copy(), Float32(0.0)))
    ops.append(ColorMatrixOp(CM_MATRIX, nan_matrix^, Float32(0.0)))
    ops.append(ColorMatrixOp(CM_SATURATE, List[Float32](), Float32(0.35)))
    ops.append(ColorMatrixOp(CM_HUE_ROTATE, List[Float32](), Float32(90.0)))
    ops.append(ColorMatrixOp(CM_LUMINANCE_TO_ALPHA, List[Float32](), Float32(0.0)))

    for oi in range(len(ops)):
        var op = ops[oi].copy()
        var expected = fe_color_matrix(src, op.copy())
        var actual = src.copy()
        fe_color_matrix_in_place(actual, op.copy())
        assert_pixmap_eq(actual, expected)

        var m = resolve_color_matrix(op.copy())
        for i in range(7):
            var s = _px(src.data, 4 * i)
            var got = _px(actual.data, 4 * i)
            var a = Float32(Int(s[3])) / Float32(255.0)
            var r: Float32 = 0.0
            var g: Float32 = 0.0
            var b: Float32 = 0.0
            if a > 0.0:
                var inv = Float32(1.0) / (Float32(255.0) * a)
                r = Float32(Int(s[0])) * inv
                g = Float32(Int(s[1])) * inv
                b = Float32(Int(s[2])) * inv
            var nr = _clamp01_ref(m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4])
            var ng = _clamp01_ref(m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9])
            var nb = _clamp01_ref(m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14])
            var na = _clamp01_ref(m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19])
            assert_equal(got[0], UInt8(Int(round_half_away(nr * na * Float32(255.0)))))
            assert_equal(got[1], UInt8(Int(round_half_away(ng * na * Float32(255.0)))))
            assert_equal(got[2], UInt8(Int(round_half_away(nb * na * Float32(255.0)))))
            assert_equal(got[3], UInt8(Int(round_half_away(na * Float32(255.0)))))

    # Malformed [255, 0, 0, 0] is cleared under a zero-offset matrix; non-zero offsets still
    # transform transparent pixels.
    var cleared = Pixmap.from_premul_vec(UInt32(1), UInt32(1), [255, 0, 0, 0]).value().copy()
    fe_color_matrix_in_place(cleared, ColorMatrixOp(CM_MATRIX, identity_color_matrix(), Float32(0.0)))
    assert_bytes(cleared.data, [0, 0, 0, 0])
    var offset = Pixmap.from_premul_vec(UInt32(1), UInt32(1), [0, 0, 0, 0]).value().copy()
    fe_color_matrix_in_place(offset, ColorMatrixOp(CM_MATRIX, nonzero_off.copy(), Float32(0.0)))
    assert_equal(offset.data[3], UInt8(128))


def test_blend_and_composite_in_place_match_out_of_place_including_short_tails() raises:
    var wide_a = Pixmap.from_premul_vec(
        UInt32(3), UInt32(1), [0, 0, 0, 0, 90, 40, 20, 128, 200, 100, 50, 255]
    ).value().copy()
    var wide_b = Pixmap.from_premul_vec(
        UInt32(3), UInt32(1), [10, 20, 30, 255, 255, 0, 0, 0, 60, 120, 180, 200]
    ).value().copy()
    var short = Pixmap.from_premul_vec(UInt32(1), UInt32(1), [40, 80, 120, 160]).value().copy()

    for mode in range(12):
        # Blend modes BM_NORMAL (0) through BM_EXCLUSION (11).
        for pi in range(3):
            var in1 = wide_a.copy() if pi != 1 else short.copy()
            var in2 = short.copy() if pi == 1 else wide_b.copy()
            var expected = fe_blend(in1.copy(), in2.copy(), mode)
            var actual = in2.copy()
            fe_blend_in_place(in1, actual, mode)
            assert_pixmap_eq(actual, expected)

    var comp_ops = List[CompositeOp]()
    comp_ops.append(CompositeOp(CO_OVER, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    comp_ops.append(CompositeOp(CO_IN, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    comp_ops.append(CompositeOp(CO_OUT, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    comp_ops.append(CompositeOp(CO_ATOP, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    comp_ops.append(CompositeOp(CO_XOR, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    comp_ops.append(CompositeOp(CO_LIGHTER, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    comp_ops.append(CompositeOp(CO_ARITHMETIC, Float32(0.5), Float32(0.25), Float32(0.25), Float32(0.1)))
    comp_ops.append(CompositeOp(CO_ARITHMETIC, nan[DType.float32](), Float32(1.0), inf[DType.float32](), -inf[DType.float32]()))

    for ci in range(len(comp_ops)):
        var op = comp_ops[ci].copy()
        for pi in range(3):
            var in1 = wide_a.copy() if pi != 2 else short.copy()
            var in2 = wide_b.copy() if pi != 1 else short.copy()
            var expected = fe_composite(in1.copy(), in2.copy(), op.copy())
            var actual = in1.copy()
            fe_composite_in_place(actual, in2, op.copy())
            assert_pixmap_eq(actual, expected)

    var padded = wide_a.copy()
    fe_composite_in_place(padded, short, CompositeOp(CO_OVER, Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0)))
    for i in range(4, 12):
        assert_equal(padded.data[i], UInt8(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
