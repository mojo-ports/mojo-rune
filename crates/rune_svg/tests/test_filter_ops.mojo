# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/ops_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import cos, inf, isfinite, nan, sin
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
    ColorMatrixOp,
    CompositeOp,
    fe_color_matrix,
    fe_color_matrix_in_place,
    fe_composite,
    fe_composite_in_place,
)
from rune_svg.filter_ops import fe_flood, fe_offset, fe_offset_in_place, Rgba8, source_alpha
from rune_svg.compile_defs import UNITS_USER_SPACE
from rune_svg.filter.mod import FilterExecState
from rune_svg.filter.ops import fe_offset_pixmap, source_alpha_pixmap
from rune_svg.filter.plan import (
    CI_LINEAR_RGB,
    CI_SRGB,
    ColorInterp,
    FI_NAMED,
    FI_PREVIOUS,
    FI_SOURCE_ALPHA,
    FI_SOURCE_GRAPHIC,
    FilterInput,
    FilterPlan,
    FilterPrim,
    FilterPrimKind,
)
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget


def assert_bytes(left: List[UInt8], right: List[UInt8]) raises:
    assert_equal(len(left), len(right))
    for i in range(len(left)):
        assert_equal(left[i], right[i])


def test_source_alpha_and_flood() raises:
    var source: List[UInt8] = [10, 20, 30, 40, 50, 60, 70, 0]
    assert_bytes(source_alpha(2, 1, source), [0, 0, 0, 40, 0, 0, 0, 0])
    assert_bytes(fe_flood(2, 1, Rgba8(255, 127, 1, 128)), [128, 64, 1, 128, 128, 64, 1, 128])
    assert_bytes(fe_flood(1, 1, Rgba8(255, 127, 1, 0)), [0, 0, 0, 0])


def test_offset_rounding_and_transparent_pixels() raises:
    var source: List[UInt8] = [1, 0, 0, 255, 2, 0, 0, 255, 3, 0, 0, 0]
    assert_bytes(fe_offset(3, 1, source, 0.5, 0), [0, 0, 0, 0, 1, 0, 0, 255, 2, 0, 0, 255])
    assert_bytes(fe_offset(3, 1, source, -0.5, 0), [2, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0])
    assert_bytes(fe_offset(3, 1, source, 0.49, 0), [1, 0, 0, 255, 2, 0, 0, 255, 0, 0, 0, 0])
    assert_bytes(fe_offset(3, 1, source, 1e30, 0), List[UInt8](length=12, fill=0))
    assert_bytes(fe_offset(3, 1, source, -1e30, 0), List[UInt8](length=12, fill=0))
    assert_bytes(fe_offset(3, 1, source, inf[DType.float32](), 0), source)
    assert_bytes(fe_offset(3, 1, source, 0, nan[DType.float32]()), source)


def test_offset_against_independent_coordinate_reference() raises:
    for h in range(1, 6):
        for w in range(1, 6):
            var source = List[UInt8](length=w * h * 4, fill=0)
            for pixel in range(w * h):
                source[pixel * 4] = UInt8(pixel + 1)
                source[pixel * 4 + 3] = 0 if pixel % 5 == 0 else 128
            for dy in range(-h - 1, h + 2):
                for dx in range(-w - 1, w + 2):
                    var expected = List[UInt8](length=len(source), fill=0)
                    for y in range(h):
                        for x in range(w):
                            var target_x = x + dx
                            var target_y = y + dy
                            var read_at = (y * w + x) * 4
                            if 0 <= target_x and target_x < w and 0 <= target_y and target_y < h and source[read_at + 3] != 0:
                                var write_at = (target_y * w + target_x) * 4
                                expected[write_at] = source[read_at]
                                expected[write_at + 3] = source[read_at + 3]
                    var in_place = source.copy()
                    fe_offset_in_place(UInt32(w), UInt32(h), in_place, Float32(dx), Float32(dy))
                    assert_bytes(in_place, expected)
                    assert_bytes(fe_offset(UInt32(w), UInt32(h), source, Float32(dx), Float32(dy)), expected)


def test_invalid_dimensions_and_buffers() raises:
    var failures = 0
    try:
        _ = fe_flood(0, 1, Rgba8(0))
    except:
        failures += 1
    try:
        _ = fe_flood(0xFFFF_FFFF, 0xFFFF_FFFF, Rgba8(0))
    except:
        failures += 1
    var source: List[UInt8] = [1, 2, 3, 4]
    try:
        fe_offset_in_place(2, 1, source, 1, 0)
    except:
        failures += 1
    assert_equal(failures, 3)
    assert_bytes(source, [1, 2, 3, 4])


def _pm_premul(width: UInt32, height: UInt32, var data: List[UInt8]) raises -> Pixmap:
    var opt = Pixmap.from_premul_vec(width, height, data^)
    if not opt:
        raise Error("premul pixmap rejected")
    return opt.take()


def _pm_straight(width: UInt32, height: UInt32, straight: List[UInt8]) raises -> Pixmap:
    var opt = Pixmap.from_straight_rgba(width, height, straight)
    if not opt:
        raise Error("straight pixmap rejected")
    return opt.take()


def _pm_new(width: UInt32, height: UInt32) raises -> Pixmap:
    var opt = Pixmap.new(width, height)
    if not opt:
        raise Error("pixmap rejected")
    return opt.take()


def _round_i32(v: Float32) -> Int32:
    # Rust `v.round() as i32`: halfway cases away from zero, saturating cast.
    var r = Float64(round_half_away(v))
    if r >= 2147483647.0:
        return Int32(2147483647)
    if r <= -2147483648.0:
        return Int32(-2147483648)
    return Int32(Int(r))


def _sample_pattern(w: Int, h: Int) -> List[UInt8]:
    var raw = List[UInt8](capacity=w * h * 4)
    for idx in range(w * h):
        var k = idx % 256
        var px: Rgba
        var m = idx % 6
        if m == 0:
            px = Rgba(0, 0, 0, 0)
        elif m == 1:
            px = Rgba(UInt8((200 + k) % 256), 100, 50, 0)
        elif m == 2:
            px = Rgba(220, UInt8((180 - k + 256) % 256), 90, 64)
        elif m == 3:
            px = Rgba(UInt8((k * 17) % 256), UInt8((k * 31) % 256), UInt8((k * 53) % 256), 255)
        elif m == 4:
            px = premul_rgba((k * 73) % 256, 255 - k, (k * 29) % 256, 128)
        else:
            px = premul_rgba(255, (k * 41) % 256, 17, 1 + (k % 254))
        for c in range(4):
            raw.append(px[c])
    return raw^


def _assert_offset_preserves(w: Int, h: Int, raw: List[UInt8], dx: Float32, dy: Float32) raises:
    assert_bytes(fe_offset(UInt32(w), UInt32(h), raw, dx, dy), raw)
    var ip = raw.copy()
    fe_offset_in_place(UInt32(w), UInt32(h), ip, dx, dy)
    assert_bytes(ip, raw)


def test_fe_offset_in_place_and_shared_match_composite_reference() raises:
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var fmax = Float32(3.4028234663852886e38)
    var fmin = Float32(-3.4028234663852886e38)
    for dims in range(5):
        var sizes_w: List[Int] = [1, 1, 4, 5, 7]
        var sizes_h: List[Int] = [1, 4, 1, 4, 6]
        var w = sizes_w[dims]
        var h = sizes_h[dims]
        var raw = _sample_pattern(w, h)
        var wf = Float32(w)
        var hf = Float32(h)
        var xs: List[Float32] = [
            0.0, -0.0, 0.49, -0.49, 0.5, -0.5, 1.0, -1.0, 1.5, -1.5,
            wf - 1.0, -(wf - 1.0), wf, -wf, wf + 5.0, -(wf + 5.0), fmax, fmin,
        ]
        var ys: List[Float32] = [
            0.0, -0.0, 0.49, -0.49, 0.5, -0.5, 1.0, -1.0, 1.5, -1.5,
            hf - 1.0, -(hf - 1.0), hf, -hf, hf + 5.0, -(hf + 5.0), fmax, fmin,
        ]
        var src = Pixmap(UInt32(w), UInt32(h), raw.copy())
        for yi in range(len(ys)):
            for xi in range(len(xs)):
                var dx = xs[xi]
                var dy = ys[yi]
                var want = _pm_new(UInt32(w), UInt32(h))
                want.composite_pixmap(src, _round_i32(dx), _round_i32(dy), 1.0, BM_NORMAL)
                assert_bytes(fe_offset(UInt32(w), UInt32(h), raw, dx, dy), want.data)
                var ip = raw.copy()
                fe_offset_in_place(UInt32(w), UInt32(h), ip, dx, dy)
                assert_bytes(ip, want.data)
        # Non-finite offsets preserve pixels verbatim, including malformed transparent RGB.
        _assert_offset_preserves(w, h, raw, nan32, 0.0)
        _assert_offset_preserves(w, h, raw, 0.0, nan32)
        _assert_offset_preserves(w, h, raw, inf32, 1.0)
        _assert_offset_preserves(w, h, raw, 1.0, -inf32)


def test_source_alpha_and_from_straight_rgba_match_across_tile_boundaries() raises:
    var empty = List[UInt8]()
    assert_true(not Pixmap.from_straight_rgba(0, 1, empty.copy()))
    assert_true(not Pixmap.from_straight_rgba(1, 0, empty.copy()))
    assert_true(not Pixmap.from_straight_rgba(2, 2, List[UInt8](length=12, fill=0)))
    assert_true(not Pixmap.from_straight_rgba(2, 2, List[UInt8](length=20, fill=0)))
    assert_true(not Pixmap.from_straight_rgba(0xFFFF_FFFF, 0xFFFF_FFFF, empty.copy()))

    # Span below, equal to, and above the 1024-byte (256-pixel) stack tile size.
    var dims_w: List[Int] = [1, 17, 16, 257, 23, 33]
    var dims_h: List[Int] = [1, 15, 16, 1, 23, 32]
    for d in range(6):
        var w = dims_w[d]
        var h = dims_h[d]
        var count = w * h
        var straight = List[UInt8](capacity=count * 4)
        var want_premul = List[UInt8](capacity=count * 4)
        var want_alpha = List[UInt8](capacity=count * 4)
        for i in range(count):
            var r = (i * 37 + 11) % 256
            var g = (i * 73 + 29) % 256
            var b = (i * 131 + 53) % 256
            var m = i % 5
            var a: Int
            if m == 0:
                a = 0
            elif m == 1:
                a = 255
            elif m == 2:
                a = 1
            elif m == 3:
                a = 128
            else:
                a = (i % 254) + 1
            straight.append(UInt8(r))
            straight.append(UInt8(g))
            straight.append(UInt8(b))
            straight.append(UInt8(a))
            var pm = premul_rgba(r, g, b, a)
            for c in range(4):
                want_premul.append(pm[c])
            want_alpha.append(0)
            want_alpha.append(0)
            want_alpha.append(0)
            want_alpha.append(UInt8(a))
        var pm_out = _pm_straight(UInt32(w), UInt32(h), straight.copy())
        assert_bytes(pm_out.data, want_premul)

        var raw_src = _pm_premul(UInt32(w), UInt32(h), straight^)
        assert_bytes(source_alpha(UInt32(w), UInt32(h), raw_src.data), want_alpha)


def _ref_identity() -> List[Float32]:
    var m: List[Float32] = [
        1.0, 0.0, 0.0, 0.0, 0.0,
        0.0, 1.0, 0.0, 0.0, 0.0,
        0.0, 0.0, 1.0, 0.0, 0.0,
        0.0, 0.0, 0.0, 1.0, 0.0,
    ]
    return m^


def _ref_clamp01(v: Float32) -> Float32:
    if v != v:
        return 0.0
    return min(max(v, 0.0), 1.0)


def _ref_u8(v: Float32) -> UInt8:
    # Rust `(v * 255.0).round() as u8` for v in [0, 1].
    return UInt8(Int(round_half_away(v * 255.0)))


def _ref_resolve_matrix(op: ColorMatrixOp) -> List[Float32]:
    if op.kind == CM_MATRIX:
        for v in op.matrix:
            if not isfinite(v):
                return _ref_identity()
        return op.matrix.copy()
    if op.kind == CM_SATURATE:
        var s = op.value
        if not isfinite(s):
            return _ref_identity()
        var m: List[Float32] = [
            0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0.0, 0.0,
            0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0.0, 0.0,
            0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0.0, 0.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ]
        return m^
    if op.kind == CM_HUE_ROTATE:
        var deg = op.value
        if not isfinite(deg):
            return _ref_identity()
        var rad = deg * (Float32(3.14159265358979323846) / Float32(180.0))
        var sn = sin(rad)
        var cs = cos(rad)
        if not isfinite(rad) or not isfinite(sn) or not isfinite(cs):
            return _ref_identity()
        var m: List[Float32] = [
            0.213 + cs * 0.787 - sn * 0.213, 0.715 - cs * 0.715 - sn * 0.715, 0.072 - cs * 0.072 + sn * 0.928, 0.0, 0.0,
            0.213 - cs * 0.213 + sn * 0.143, 0.715 + cs * 0.285 + sn * 0.140, 0.072 - cs * 0.072 - sn * 0.283, 0.0, 0.0,
            0.213 - cs * 0.213 - sn * 0.787, 0.715 - cs * 0.715 + sn * 0.715, 0.072 + cs * 0.928 + sn * 0.072, 0.0, 0.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ]
        return m^
    var lum: List[Float32] = [
        0.0, 0.0, 0.0, 0.0, 0.0,
        0.0, 0.0, 0.0, 0.0, 0.0,
        0.0, 0.0, 0.0, 0.0, 0.0,
        0.2126, 0.7152, 0.0722, 0.0, 0.0,
    ]
    return lum^


def _ref_color_matrix_pixel(s: Rgba, m: List[Float32]) -> Rgba:
    var a = Float32(Int(s[3])) / 255.0
    var r: Float32 = 0.0
    var g: Float32 = 0.0
    var b: Float32 = 0.0
    if s[3] > 0:
        var inv = 1.0 / (255.0 * a)
        r = Float32(Int(s[0])) * inv
        g = Float32(Int(s[1])) * inv
        b = Float32(Int(s[2])) * inv
    var nr = _ref_clamp01(m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4])
    var ng = _ref_clamp01(m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9])
    var nb = _ref_clamp01(m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14])
    var na = _ref_clamp01(m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19])
    return Rgba(_ref_u8(nr * na), _ref_u8(ng * na), _ref_u8(nb * na), _ref_u8(na))


def _fin(v: Float32) -> Float32:
    return v if isfinite(v) else 0.0


def _ref_composite_pixel(s1: Rgba, s2: Rgba, op: CompositeOp) -> Rgba:
    var a1 = Float32(Int(s1[3])) / 255.0
    var a2 = Float32(Int(s2[3])) / 255.0
    var px = List[UInt8](length=4, fill=0)
    for c in range(4):
        var c1 = Float32(Int(s1[c])) / 255.0
        var c2 = Float32(Int(s2[c])) / 255.0
        var v: Float32
        if op.kind == CO_OVER:
            v = c1 + c2 * (1.0 - a1)
        elif op.kind == CO_IN:
            v = c1 * a2
        elif op.kind == CO_OUT:
            v = c1 * (1.0 - a2)
        elif op.kind == CO_ATOP:
            v = c1 * a2 + c2 * (1.0 - a1)
        elif op.kind == CO_XOR:
            v = c1 * (1.0 - a2) + c2 * (1.0 - a1)
        elif op.kind == CO_LIGHTER:
            v = c1 + c2
        else:
            v = _fin(op.k1) * c1 * c2 + _fin(op.k2) * c1 + _fin(op.k3) * c2 + _fin(op.k4)
        px[c] = _ref_u8(_ref_clamp01(v))
    var a = px[3]
    return Rgba(min(px[0], a), min(px[1], a), min(px[2], a), a)


def _cm(kind: Int, var matrix: List[Float32], value: Float32) -> ColorMatrixOp:
    return ColorMatrixOp(kind, matrix^, value)


def test_fe_color_matrix_fast_paths_match_reference() raises:
    var inv_const = Float32(1.0) / Float32(255.0)
    var inv_opaque = Float32(1.0) / (Float32(255.0) * (Float32(255.0) / Float32(255.0)))
    assert_true(inv_const == inv_opaque)

    var alphas: List[Int] = [0, 1, 64, 128, 254, 255]
    var raw = List[UInt8](capacity=256 * 6 * 4)
    for ai in range(len(alphas)):
        var a = alphas[ai]
        for c in range(256):
            raw.append(UInt8(c))
            raw.append(UInt8(255 - c))
            raw.append(UInt8((c * 3 + a) % 256))
            raw.append(UInt8(a))
    var src = _pm_premul(256, UInt32(len(alphas)), raw^)

    var opaque_preserves_with_offsets: List[Float32] = [
        0.3, 0.59, 0.11, 0.3, 0.7,
        -0.2, 0.9, 0.15, 0.1, -0.05,
        0.1, -0.1, 1.1, -0.2, 0.25,
        -0.0, 0.0, -0.0, 1.0, -0.0,
    ]
    var nonzero_alpha_offset: List[Float32] = [
        0.6, 0.2, 0.1, 0.05, 0.2,
        0.1, 0.5, 0.2, 0.0, 0.3,
        0.0, 0.1, 0.4, 0.1, 0.4,
        0.1, -0.05, 0.05, 0.5, 0.35,
    ]
    var alpha_row_changes: List[Float32] = [
        0.8, 0.1, 0.1, 0.0, 0.0,
        0.1, 0.8, 0.1, 0.0, 0.0,
        0.1, 0.1, 0.8, 0.0, 0.0,
        0.2, 0.3, 0.1, 0.4, 0.0,
    ]
    var all_inf = List[Float32](length=20, fill=inf[DType.float32]())
    var cm_ops: List[ColorMatrixOp] = [
        _cm(CM_LUMINANCE_TO_ALPHA, List[Float32](), 0.0),
        _cm(CM_MATRIX, _ref_identity(), 0.0),
        _cm(CM_MATRIX, opaque_preserves_with_offsets.copy(), 0.0),
        _cm(CM_MATRIX, nonzero_alpha_offset.copy(), 0.0),
        _cm(CM_MATRIX, alpha_row_changes.copy(), 0.0),
        _cm(CM_MATRIX, all_inf.copy(), 0.0),
        _cm(CM_SATURATE, List[Float32](), 0.0),
        _cm(CM_SATURATE, List[Float32](), 0.35),
        _cm(CM_SATURATE, List[Float32](), 1.0),
        _cm(CM_SATURATE, List[Float32](), 2.5),
        _cm(CM_SATURATE, List[Float32](), nan[DType.float32]()),
        _cm(CM_HUE_ROTATE, List[Float32](), 0.0),
        _cm(CM_HUE_ROTATE, List[Float32](), 45.0),
        _cm(CM_HUE_ROTATE, List[Float32](), 180.0),
        _cm(CM_HUE_ROTATE, List[Float32](), 270.0),
        _cm(CM_HUE_ROTATE, List[Float32](), -33.5),
        _cm(CM_HUE_ROTATE, List[Float32](), inf[DType.float32]()),
    ]

    for oi in range(len(cm_ops)):
        var op = cm_ops[oi].copy()
        var m = _ref_resolve_matrix(op)
        var out = fe_color_matrix(src, op)
        var in_place = src.copy()
        fe_color_matrix_in_place(in_place, op)
        assert_bytes(in_place.data, out.data)
        for p in range(256 * 6):
            var s = Rgba(src.data[p * 4], src.data[p * 4 + 1], src.data[p * 4 + 2], src.data[p * 4 + 3])
            var want = _ref_color_matrix_pixel(s, m)
            for c in range(4):
                assert_equal(out.data[p * 4 + c], want[c])


def test_fe_composite_fast_paths_match_reference() raises:
    var palette: List[Rgba] = [
        Rgba(0, 0, 0, 0),
        Rgba(255, 0, 128, 0),
        Rgba(0, 1, 0, 0),
        Rgba(255, 128, 64, 100),
        Rgba(1, 1, 1, 1),
        Rgba(64, 128, 32, 128),
        Rgba(127, 254, 128, 254),
        Rgba(10, 20, 30, 255),
        Rgba(200, 150, 100, 255),
        Rgba(255, 255, 255, 255),
    ]
    var n = len(palette)
    var raw1 = List[UInt8](capacity=n * n * 4)
    var raw2 = List[UInt8](capacity=n * n * 4)
    for i in range(n):
        for j in range(n):
            for c in range(4):
                raw1.append(palette[i][c])
                raw2.append(palette[j][c])
    var pm1 = _pm_premul(UInt32(n), UInt32(n), raw1^)
    var pm2 = _pm_premul(UInt32(n), UInt32(n), raw2^)
    var short_raw: List[UInt8] = [0, 0, 0, 0, 50, 100, 150, 200]
    var short = _pm_premul(2, 1, short_raw^)

    var comp_ops: List[CompositeOp] = [
        CompositeOp(CO_OVER, 0.0, 0.0, 0.0, 0.0),
        CompositeOp(CO_IN, 0.0, 0.0, 0.0, 0.0),
        CompositeOp(CO_OUT, 0.0, 0.0, 0.0, 0.0),
        CompositeOp(CO_ATOP, 0.0, 0.0, 0.0, 0.0),
        CompositeOp(CO_XOR, 0.0, 0.0, 0.0, 0.0),
        CompositeOp(CO_LIGHTER, 0.0, 0.0, 0.0, 0.0),
        CompositeOp(CO_ARITHMETIC, 0.5, 0.25, 0.25, 0.0),
        CompositeOp(CO_ARITHMETIC, 0.2, 0.3, 0.4, 0.3),
        CompositeOp(CO_ARITHMETIC, 1.0, -0.5, -0.5, -0.5),
        CompositeOp(CO_ARITHMETIC, 0.0, 0.0, 0.0, 1.5),
        CompositeOp(
            CO_ARITHMETIC,
            nan[DType.float32](),
            inf[DType.float32](),
            -inf[DType.float32](),
            nan[DType.float32](),
        ),
    ]
    # Pairs: (pm1, pm2), (pm1, short), (short, pm2).
    for pair in range(3):
        var a = short.copy() if pair == 2 else pm1.copy()
        var b = short.copy() if pair == 1 else pm2.copy()
        for oi in range(len(comp_ops)):
            var op = comp_ops[oi].copy()
            var out = fe_composite(a, b, op)
            var in_place = a.copy()
            fe_composite_in_place(in_place, b, op)
            assert_bytes(in_place.data, out.data)
            var common = min(len(a.data), len(b.data))
            for p in range(common // 4):
                var s1 = Rgba(a.data[p * 4], a.data[p * 4 + 1], a.data[p * 4 + 2], a.data[p * 4 + 3])
                var s2 = Rgba(b.data[p * 4], b.data[p * 4 + 1], b.data[p * 4 + 2], b.data[p * 4 + 3])
                var want = _ref_composite_pixel(s1, s2, op)
                for c in range(4):
                    assert_equal(out.data[p * 4 + c], want[c])
            for k in range(common, len(out.data)):
                assert_equal(out.data[k], 0)

    # Exhaustive 256 x 256 sweep for the `Lighter` saturating-add fast path.
    var l1 = List[UInt8](capacity=256 * 256 * 4)
    var l2 = List[UInt8](capacity=256 * 256 * 4)
    for c1 in range(256):
        for c2 in range(256):
            l1.append(UInt8(c1))
            l1.append(UInt8(255 - c1))
            l1.append(UInt8(c1 // 2))
            l1.append(255)
            l2.append(UInt8(c2))
            l2.append(UInt8(c2 // 2))
            l2.append(UInt8(255 - c2))
            l2.append(UInt8(c2))
    var lp1 = _pm_premul(256, 256, l1^)
    var lp2 = _pm_premul(256, 256, l2^)
    var lout = fe_composite(lp1, lp2, CompositeOp(CO_LIGHTER, 0.0, 0.0, 0.0, 0.0))
    for p in range(256 * 256):
        var s1 = Rgba(lp1.data[p * 4], lp1.data[p * 4 + 1], lp1.data[p * 4 + 2], lp1.data[p * 4 + 3])
        var s2 = Rgba(lp2.data[p * 4], lp2.data[p * 4 + 1], lp2.data[p * 4 + 2], lp2.data[p * 4 + 3])
        var want = _ref_composite_pixel(s1, s2, CompositeOp(CO_LIGHTER, 0.0, 0.0, 0.0, 0.0))
        for c in range(4):
            assert_equal(lout.data[p * 4 + c], want[c])


def _make_plan(var prims: List[FilterPrim]) -> FilterPlan:
    return FilterPlan(None, Transform.identity(), UNITS_USER_SPACE, None, prims^)


def _run_plan(src: Pixmap, plan: FilterPlan, mut b: CompileBudget) raises -> Pixmap:
    var st = FilterExecState(src.copy(), plan, Transform.identity(), SIMD[DType.float32, 2](3.0, 3.0))
    var outcome = st.step(b)
    assert_true(outcome.done)
    return outcome.pixmap.take()


def _assert_budget(b: CompileBudget, peak: UInt64, used: UInt64, live: UInt64) raises:
    assert_equal(b.peak_alloc_bytes, peak)
    assert_equal(b.alloc_bytes_used, used)
    assert_equal(b.live_alloc_bytes, live)


def test_filter_exec_offset_reuses_dead_plane_and_preserves_shared() raises:
    var src = Pixmap(3, 3, _sample_pattern(3, 3))
    var plane = UInt64(len(src.data))

    # Dead `Previous` plane (cloned verbatim by identity blur, keeping malformed alpha=0 RGB) is
    # shifted in place with zero extra allocation and cleared transparent RGB.
    var reuse_prims = List[FilterPrim]()
    reuse_prims.append(
        FilterPrim(
            FilterPrimKind.gaussian_blur(FilterInput(FI_SOURCE_GRAPHIC), 0.0, 0.0),
            None,
            ColorInterp(CI_SRGB),
        )
    )
    reuse_prims.append(
        FilterPrim(
            FilterPrimKind.offset(FilterInput(FI_PREVIOUS), 1.0, -1.0),
            None,
            ColorInterp(CI_LINEAR_RGB),
        )
    )
    var b = CompileBudget.root()
    b.max_alloc_bytes = plane
    var out = _run_plan(src, _make_plan(reuse_prims^), b)
    var want = fe_offset_pixmap(src, 1.0, -1.0)
    assert_equal(out.width, want.width)
    assert_equal(out.height, want.height)
    assert_bytes(out.data, want.data)
    _assert_budget(b, plane, plane, 0)

    # Single-use `SourceAlpha` is also reused in place by `Offset` (1 plane total).
    var sa_prims = List[FilterPrim]()
    sa_prims.append(
        FilterPrim(
            FilterPrimKind.offset(FilterInput(FI_SOURCE_ALPHA), -1.0, 1.0),
            None,
            ColorInterp(CI_SRGB),
        )
    )
    var b_sa = CompileBudget.root()
    b_sa.max_alloc_bytes = plane
    var sa_out = _run_plan(src, _make_plan(sa_prims^), b_sa)
    assert_bytes(sa_out.data, fe_offset_pixmap(source_alpha_pixmap(src), -1.0, 1.0).data)
    _assert_budget(b_sa, plane, plane, 0)

    # Shared `Named("s")` stays intact when shifted into a discarded branch, then is reused.
    var sh_prims = List[FilterPrim]()
    sh_prims.append(
        FilterPrim(
            FilterPrimKind.flood(Rgba(20, 40, 60, 255)), Optional[String]("s"), ColorInterp(CI_SRGB)
        )
    )
    sh_prims.append(
        FilterPrim(
            FilterPrimKind.offset(FilterInput(FI_PREVIOUS), 2.0, 2.0), None, ColorInterp(CI_SRGB)
        )
    )
    sh_prims.append(
        FilterPrim(
            FilterPrimKind.offset(FilterInput(FI_NAMED, "s"), 0.0, 0.0), None, ColorInterp(CI_SRGB)
        )
    )
    var b_sh = CompileBudget.root()
    b_sh.max_alloc_bytes = plane * 2
    var sh_out = _run_plan(src, _make_plan(sh_prims^), b_sh)
    var want_sh = List[UInt8]()
    for _ in range(9):
        want_sh.append(20)
        want_sh.append(40)
        want_sh.append(60)
        want_sh.append(255)
    assert_bytes(sh_out.data, want_sh)
    _assert_budget(b_sh, plane * 2, plane * 2, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
