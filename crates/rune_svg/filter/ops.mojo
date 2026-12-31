# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/ops.rs (sRGB <-> linearRGB part).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""sRGB <-> linearRGB conversion for premultiplied RGBA8 pixels (partial port, step 69.4).

Ported here: the per-channel transfer (`channel_fn`), the opaque 256-entry LUT, the packed
triangular premultiplied LUT (`c <= a`), the pixmap-level mapper and its in-place variant, and the
`INV_255_A` table.

Also ported (step 69.4, second part): `feFlood`, `feColorMatrix` (in place and allocating),
`feBlend`, `feComposite` (in place and allocating) and their pixel helpers.

Deviation: the Rust `ColorMatrixOp` and `CompositeOp` enums live in the compile module, which is
not ported. They are defined here as `ColorMatrixOp` and `CompositeOp` structs with `CM_*` and
`CO_*` kind ids, so the filter ops compile without the compile IR. `BlendMode` is the `BM_*` id
from `blit_stub`. The compile module must reuse these types when it is ported.

Also ported (step 69.4, third part): the Pixmap-level `source_alpha`, `fe_offset` (in place and
allocating), `clear_transparent_rgb` and the sRGB/linear pixmap converters that the filter graph
executor in `filter/mod.mojo` calls. The byte-buffer `feOffset` lives in `rune_svg.filter_ops`;
`feMerge` is `FilterExecState.run_merge` in `filter/mod.mojo`, as in the Rust source.
"""

from std.math import cos, isfinite, pow, sin

from rune_svg.blit.pixmap import Pixmap, Rgba, blend_mode_pixel, premul_rgba, round_half_away, src_over_pixel
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.filter_ops import fe_offset as filter_fe_offset
from rune_svg.filter_ops import fe_offset_in_place as filter_fe_offset_in_place
from rune_svg.filter_ops import source_alpha as filter_source_alpha

comptime TRI_LUT_LEN: Int = 256 * 257 // 2


def tri_lut_row(a: Int) -> Int:
    """Start index of row `a` in the packed triangular table (`c` in `0..=a`)."""
    return a * (a + 1) // 2


def _clamp01(v: Float32) -> Float32:
    return min(max(v, Float32(0.0)), Float32(1.0))


def srgb_to_lin_f32(c: Float32) -> Float32:
    if c <= Float32(0.04045):
        return c / Float32(12.92)
    return pow((c + Float32(0.055)) / Float32(1.055), Float32(2.4))


def lin_to_srgb_f32(c: Float32) -> Float32:
    if c <= Float32(0.0031308):
        return Float32(12.92) * c
    return Float32(1.055) * pow(c, Float32(1.0) / Float32(2.4)) - Float32(0.055)


def channel_fn(c: Int, a: Int, to_linear: Bool) -> UInt8:
    """Exact transfer of one premultiplied channel `c` with alpha `a` (`a >= 1`)."""
    var af = Float32(a) / Float32(255.0)
    var inv_a = Float32(1.0) / af
    var s = _clamp01(Float32(c) / Float32(255.0) * inv_a)
    var mapped: Float32
    if to_linear:
        mapped = srgb_to_lin_f32(s)
    else:
        mapped = lin_to_srgb_f32(s)
    return UInt8(Int(round_half_away(_clamp01(mapped * af) * Float32(255.0))))


def build_opaque_lut(to_linear: Bool) -> List[UInt8]:
    """Transfer of every channel value at full alpha (`a == 255`)."""
    var lut = List[UInt8](length=256, fill=UInt8(0))
    for c in range(256):
        lut[c] = channel_fn(c, 255, to_linear)
    return lut^


def build_tri_lut(to_linear: Bool) -> List[UInt8]:
    """Packed triangular table indexed by `tri_lut_row(a) + c` for `1 <= a <= 255`, `c <= a`."""
    var lut = List[UInt8](length=TRI_LUT_LEN, fill=UInt8(0))
    for a in range(1, 256):
        var row = tri_lut_row(a)
        for c in range(a + 1):
            lut[row + c] = channel_fn(c, a, to_linear)
    return lut^


def map_pixel(
    px: Rgba, opaque: List[UInt8], tri: List[UInt8], to_linear: Bool
) -> Rgba:
    var a = Int(px[3])
    if a == 255:
        return Rgba(opaque[Int(px[0])], opaque[Int(px[1])], opaque[Int(px[2])], UInt8(255))
    if a == 0:
        return Rgba(0, 0, 0, 0)
    var r = Int(px[0])
    var g = Int(px[1])
    var b = Int(px[2])
    if max(r, max(g, b)) <= a:
        var row = tri_lut_row(a)
        return Rgba(tri[row + r], tri[row + g], tri[row + b], UInt8(a))
    # Out-of-gamut premultiplied input (`c > a`): exact formula, as in the Rust fallback.
    return Rgba(
        channel_fn(r, a, to_linear),
        channel_fn(g, a, to_linear),
        channel_fn(b, a, to_linear),
        UInt8(a),
    )


def map_pixmap(pm: Pixmap, to_linear: Bool) -> Pixmap:
    """Out-of-place sRGB -> linear (`to_linear`) or linear -> sRGB conversion."""
    var opaque = build_opaque_lut(to_linear)
    var tri = build_tri_lut(to_linear)
    var data = List[UInt8](capacity=len(pm.data))
    var i = 0
    while i < len(pm.data):
        var px = Rgba(pm.data[i], pm.data[i + 1], pm.data[i + 2], pm.data[i + 3])
        var m = map_pixel(px, opaque, tri, to_linear)
        for c in range(4):
            data.append(m[c])
        i += 4
    return Pixmap(pm.width, pm.height, data^)


def map_pixmap_in_place(mut pm: Pixmap, to_linear: Bool):
    """In-place variant of `map_pixmap`; produces the same bytes."""
    var opaque = build_opaque_lut(to_linear)
    var tri = build_tri_lut(to_linear)
    var i = 0
    while i < len(pm.data):
        var px = Rgba(pm.data[i], pm.data[i + 1], pm.data[i + 2], pm.data[i + 3])
        var m = map_pixel(px, opaque, tri, to_linear)
        for c in range(4):
            pm.data[i + c] = m[c]
        i += 4


def inv_255_a(a: Int) -> Float32:
    """`1 / (255 * (a / 255))` in f32; entry 0 is defined as 0 (unused by callers)."""
    if a == 0:
        return Float32(0.0)
    var af = Float32(a) / Float32(255.0)
    return Float32(1.0) / (Float32(255.0) * af)


# feColorMatrix operator kinds (Rust compile::ColorMatrixOp variants).
comptime CM_MATRIX: Int = 0
comptime CM_SATURATE: Int = 1
comptime CM_HUE_ROTATE: Int = 2
comptime CM_LUMINANCE_TO_ALPHA: Int = 3

# feComposite operator kinds (Rust compile::CompositeOp variants).
comptime CO_OVER: Int = 0
comptime CO_IN: Int = 1
comptime CO_OUT: Int = 2
comptime CO_ATOP: Int = 3
comptime CO_XOR: Int = 4
comptime CO_LIGHTER: Int = 5
comptime CO_ARITHMETIC: Int = 6


@fieldwise_init
struct ColorMatrixOp(Copyable, Movable):
    """feColorMatrix operator. `matrix` is the 20 row-major entries for CM_MATRIX; `value` is the
    saturate amount or the hue angle in degrees (unused by the other kinds)."""

    var kind: Int
    var matrix: List[Float32]
    var value: Float32


@fieldwise_init
struct CompositeOp(Copyable, ImplicitlyCopyable, Movable):
    """feComposite operator. k1..k4 are used by CO_ARITHMETIC only."""

    var kind: Int
    var k1: Float32
    var k2: Float32
    var k3: Float32
    var k4: Float32


def identity_color_matrix() -> List[Float32]:
    var m: List[Float32] = [
        Float32(1.0), Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0),
        Float32(0.0), Float32(1.0), Float32(0.0), Float32(0.0), Float32(0.0),
        Float32(0.0), Float32(0.0), Float32(1.0), Float32(0.0), Float32(0.0),
        Float32(0.0), Float32(0.0), Float32(0.0), Float32(1.0), Float32(0.0),
    ]
    return m^


def _clamp01_nan0(v: Float32) -> Float32:
    """Rust `clamp01`: NaN maps to 0, everything else clamps to [0, 1]."""
    if v != v:
        return Float32(0.0)
    return min(max(v, Float32(0.0)), Float32(1.0))


def resolve_color_matrix(op: ColorMatrixOp) -> List[Float32]:
    """The 4x5 matrix an operator applies. Non-finite inputs fall back to the identity."""
    if op.kind == CM_MATRIX:
        for i in range(20):
            if not isfinite(op.matrix[i]):
                return identity_color_matrix()
        return op.matrix.copy()
    if op.kind == CM_SATURATE:
        if not isfinite(op.value):
            return identity_color_matrix()
        var s = op.value
        var m: List[Float32] = [
            Float32(0.213) + Float32(0.787) * s, Float32(0.715) - Float32(0.715) * s, Float32(0.072) - Float32(0.072) * s, Float32(0.0), Float32(0.0),
            Float32(0.213) - Float32(0.213) * s, Float32(0.715) + Float32(0.285) * s, Float32(0.072) - Float32(0.072) * s, Float32(0.0), Float32(0.0),
            Float32(0.213) - Float32(0.213) * s, Float32(0.715) - Float32(0.715) * s, Float32(0.072) + Float32(0.928) * s, Float32(0.0), Float32(0.0),
            Float32(0.0), Float32(0.0), Float32(0.0), Float32(1.0), Float32(0.0),
        ]
        return m^
    if op.kind == CM_HUE_ROTATE:
        if not isfinite(op.value):
            return identity_color_matrix()
        # Rust f32::to_radians: degrees * (PI / 180) in f32.
        var rad = op.value * (Float32(3.1415927410125732) / Float32(180.0))
        var sn = sin(rad)
        var cs = cos(rad)
        if not isfinite(rad) or not isfinite(sn) or not isfinite(cs):
            return identity_color_matrix()
        var m: List[Float32] = [
            Float32(0.213) + cs * Float32(0.787) - sn * Float32(0.213), Float32(0.715) - cs * Float32(0.715) - sn * Float32(0.715), Float32(0.072) - cs * Float32(0.072) + sn * Float32(0.928), Float32(0.0), Float32(0.0),
            Float32(0.213) - cs * Float32(0.213) + sn * Float32(0.143), Float32(0.715) + cs * Float32(0.285) + sn * Float32(0.140), Float32(0.072) - cs * Float32(0.072) - sn * Float32(0.283), Float32(0.0), Float32(0.0),
            Float32(0.213) - cs * Float32(0.213) - sn * Float32(0.787), Float32(0.715) - cs * Float32(0.715) + sn * Float32(0.715), Float32(0.072) + cs * Float32(0.928) + sn * Float32(0.072), Float32(0.0), Float32(0.0),
            Float32(0.0), Float32(0.0), Float32(0.0), Float32(1.0), Float32(0.0),
        ]
        return m^
    # CM_LUMINANCE_TO_ALPHA
    var lum: List[Float32] = [
        Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0),
        Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0),
        Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0),
        Float32(0.2126), Float32(0.7152), Float32(0.0722), Float32(0.0), Float32(0.0),
    ]
    return lum^


def _preserves_alpha(m: List[Float32]) -> Bool:
    return m[15] == 0.0 and m[16] == 0.0 and m[17] == 0.0 and m[18] == 1.0 and m[19] == 0.0


def luminance_to_alpha_pixel(s: Rgba) -> Rgba:
    var a_u8 = Int(s[3])
    if a_u8 == 0:
        return Rgba(0, 0, 0, 0)
    var inv = inv_255_a(a_u8)
    var r = Float32(Int(s[0])) * inv
    var g = Float32(Int(s[1])) * inv
    var b = Float32(Int(s[2])) * inv
    var na = _clamp01_nan0(Float32(0.2126) * r + Float32(0.7152) * g + Float32(0.0722) * b)
    return Rgba(0, 0, 0, UInt8(Int(round_half_away(na * Float32(255.0)))))


def color_matrix_opaque_pixel(s: Rgba, m: List[Float32]) -> Rgba:
    """Fast path for a fully opaque pixel under an alpha-preserving matrix."""
    var inv255 = Float32(1.0) / Float32(255.0)
    var r = Float32(Int(s[0])) * inv255
    var g = Float32(Int(s[1])) * inv255
    var b = Float32(Int(s[2])) * inv255
    var nr = _clamp01_nan0(m[0] * r + m[1] * g + m[2] * b + m[3] + m[4])
    var ng = _clamp01_nan0(m[5] * r + m[6] * g + m[7] * b + m[8] + m[9])
    var nb = _clamp01_nan0(m[10] * r + m[11] * g + m[12] * b + m[13] + m[14])
    return Rgba(
        UInt8(Int(round_half_away(nr * Float32(255.0)))),
        UInt8(Int(round_half_away(ng * Float32(255.0)))),
        UInt8(Int(round_half_away(nb * Float32(255.0)))),
        255,
    )


def color_matrix_pixel(s: Rgba, m: List[Float32]) -> Rgba:
    """General feColorMatrix on one premultiplied pixel: unpremultiply, apply, premultiply."""
    var a_u8 = Int(s[3])
    var a = Float32(a_u8) / Float32(255.0)
    var r = Float32(0.0)
    var g = Float32(0.0)
    var b = Float32(0.0)
    if a_u8 > 0:
        var inv = inv_255_a(a_u8)
        r = Float32(Int(s[0])) * inv
        g = Float32(Int(s[1])) * inv
        b = Float32(Int(s[2])) * inv
    var nr = _clamp01_nan0(m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4])
    var ng = _clamp01_nan0(m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9])
    var nb = _clamp01_nan0(m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14])
    var na = _clamp01_nan0(m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19])
    return Rgba(
        UInt8(Int(round_half_away((nr * na) * Float32(255.0)))),
        UInt8(Int(round_half_away((ng * na) * Float32(255.0)))),
        UInt8(Int(round_half_away((nb * na) * Float32(255.0)))),
        UInt8(Int(round_half_away(na * Float32(255.0)))),
    )


def _px(data: List[UInt8], off: Int) -> Rgba:
    return Rgba(data[off], data[off + 1], data[off + 2], data[off + 3])


def _put(mut data: List[UInt8], off: Int, px: Rgba):
    for c in range(4):
        data[off + c] = px[c]


def _cm_pixel(
    px: Rgba, m: List[Float32], kind: Int, preserves: Bool, zero_px: Rgba
) -> Rgba:
    """One pixel of feColorMatrix. Transparent pixels take `zero_px` (the matrix applied to 0)."""
    if px[3] == 0:
        return zero_px
    if kind == CM_LUMINANCE_TO_ALPHA:
        return luminance_to_alpha_pixel(px)
    if preserves and px[3] == 255:
        return color_matrix_opaque_pixel(px, m)
    return color_matrix_pixel(px, m)


def fe_color_matrix_in_place(mut pm: Pixmap, op: ColorMatrixOp):
    """feColorMatrix in place (Rust fe_color_matrix_in_place)."""
    var lum = op.kind == CM_LUMINANCE_TO_ALPHA
    var m = resolve_color_matrix(op)
    var zero_px = Rgba(0, 0, 0, 0)
    var preserves = False
    if not lum:
        zero_px = color_matrix_pixel(Rgba(0, 0, 0, 0), m)
        preserves = _preserves_alpha(m)
    var i = 0
    while i < len(pm.data):
        var out = _cm_pixel(_px(pm.data, i), m, op.kind, preserves, zero_px)
        _put(pm.data, i, out)
        i += 4


def fe_color_matrix(src: Pixmap, op: ColorMatrixOp) -> Pixmap:
    """feColorMatrix into a new pixmap. Same bytes as the in-place variant on a copy of `src`."""
    var out = Pixmap(src.width, src.height, src.data.copy())
    fe_color_matrix_in_place(out, op)
    return out^


def fe_flood(width: UInt32, height: UInt32, color: Rgba) raises -> Pixmap:
    """feFlood: the premultiplied colour in every pixel. Raises on an empty or overflowing size."""
    if width == 0 or height == 0:
        raise Error("SVG filter buffer is empty")
    if Int(width) > (0x7FFF_FFFF_FFFF_FFFF // 4) // Int(height):
        raise Error("SVG filter buffer size overflow")
    var p = premul_rgba(Int(color[0]), Int(color[1]), Int(color[2]), Int(color[3]))
    var data = List[UInt8](capacity=Int(width) * Int(height) * 4)
    for _ in range(Int(width) * Int(height)):
        for c in range(4):
            data.append(p[c])
    return Pixmap(width, height, data^)


def fe_blend_in_place(src: Pixmap, mut dst: Pixmap, mode: Int):
    """feBlend in place: `src` (in1) blended over `dst` (in2). Pixels beyond the shorter input
    are left alone."""
    var common = min(len(src.data), len(dst.data)) // 4
    for p in range(common):
        var off = 4 * p
        var sp = _px(src.data, off)
        if mode == BM_NORMAL:
            src_over_pixel(dst.data, off, sp)
        else:
            blend_mode_pixel(dst.data, off, sp, mode)


def fe_blend(in1: Pixmap, in2: Pixmap, mode: Int) -> Pixmap:
    var out = Pixmap(in2.width, in2.height, in2.data.copy())
    fe_blend_in_place(in1, out, mode)
    return out^


def _finite_or_zero(v: Float32) -> Float32:
    return v if isfinite(v) else Float32(0.0)


def _sanitize_composite(op: CompositeOp) -> CompositeOp:
    if op.kind != CO_ARITHMETIC:
        return op.copy()
    return CompositeOp(
        CO_ARITHMETIC,
        _finite_or_zero(op.k1),
        _finite_or_zero(op.k2),
        _finite_or_zero(op.k3),
        _finite_or_zero(op.k4),
    )


def _is_zero(p: Rgba) -> Bool:
    return Int(p[0]) == 0 and Int(p[1]) == 0 and Int(p[2]) == 0 and Int(p[3]) == 0


def _clamp_premul(px: Rgba) -> Rgba:
    """Keeps the premultiplied invariant rgb <= a."""
    var a = px[3]
    return Rgba(min(px[0], a), min(px[1], a), min(px[2], a), a)


def _composite_channel(
    c1: Float32, c2: Float32, a1: Float32, a2: Float32, op: CompositeOp
) -> Float32:
    if op.kind == CO_OVER:
        return c1 + c2 * (Float32(1.0) - a1)
    if op.kind == CO_IN:
        return c1 * a2
    if op.kind == CO_OUT:
        return c1 * (Float32(1.0) - a2)
    if op.kind == CO_ATOP:
        return c1 * a2 + c2 * (Float32(1.0) - a1)
    if op.kind == CO_XOR:
        return c1 * (Float32(1.0) - a2) + c2 * (Float32(1.0) - a1)
    if op.kind == CO_LIGHTER:
        return c1 + c2
    return op.k1 * c1 * c2 + op.k2 * c1 + op.k3 * c2 + op.k4


def composite_pixel(s1: Rgba, s2: Rgba, op: CompositeOp) -> Rgba:
    """General feComposite on one premultiplied pixel (float path)."""
    var a1 = Float32(Int(s1[3])) / Float32(255.0)
    var a2 = Float32(Int(s2[3])) / Float32(255.0)
    var px = Rgba(0, 0, 0, 0)
    for c in range(4):
        var c1 = Float32(Int(s1[c])) / Float32(255.0)
        var c2 = Float32(Int(s2[c])) / Float32(255.0)
        var v = _composite_channel(c1, c2, a1, a2, op)
        px[c] = UInt8(Int(round_half_away(_clamp01_nan0(v) * Float32(255.0))))
    return _clamp_premul(px)


def _composite_fast(s1: Rgba, s2: Rgba, op: CompositeOp, zero_arith: Rgba) -> Rgba:
    """Fast paths for transparent and opaque inputs, then the general path. Same bytes as
    `composite_pixel`."""
    var k = op.kind
    if k == CO_OVER:
        if s1[3] == 255:
            return s1
        if _is_zero(s2):
            return _clamp_premul(s1)
        if _is_zero(s1):
            return _clamp_premul(s2)
    elif k == CO_IN:
        if s1[3] == 0 or s2[3] == 0:
            return Rgba(0, 0, 0, 0)
        if s2[3] == 255:
            return _clamp_premul(s1)
    elif k == CO_OUT:
        if s1[3] == 0 or s2[3] == 255:
            return Rgba(0, 0, 0, 0)
        if s2[3] == 0:
            return _clamp_premul(s1)
    elif k == CO_ATOP:
        if s2[3] == 0:
            return Rgba(0, 0, 0, 0)
        if s1[3] == 255 and s2[3] == 255:
            return s1
        if _is_zero(s1):
            return _clamp_premul(s2)
    elif k == CO_XOR:
        if (s1[3] == 0 and s2[3] == 0) or (s1[3] == 255 and s2[3] == 255):
            return Rgba(0, 0, 0, 0)
        if _is_zero(s1):
            return _clamp_premul(s2)
        if _is_zero(s2):
            return _clamp_premul(s1)
    elif k == CO_LIGHTER:
        return _clamp_premul(
            Rgba(
                UInt8(min(Int(s1[0]) + Int(s2[0]), 255)),
                UInt8(min(Int(s1[1]) + Int(s2[1]), 255)),
                UInt8(min(Int(s1[2]) + Int(s2[2]), 255)),
                UInt8(min(Int(s1[3]) + Int(s2[3]), 255)),
            )
        )
    else:
        if _is_zero(s1) and _is_zero(s2):
            return zero_arith
    return composite_pixel(s1, s2, op)


def _zero_arith(op: CompositeOp) -> Rgba:
    """Value of an arithmetic result for two transparent inputs: k4 clamped and scaled."""
    var v = UInt8(Int(round_half_away(_clamp01_nan0(op.k4) * Float32(255.0))))
    return Rgba(v, v, v, v)


def fe_composite_in_place(mut in1: Pixmap, in2: Pixmap, op: CompositeOp):
    """feComposite in place: `in1` over `in2` written into `in1`. Bytes of `in1` past the end of
    `in2` are zeroed."""
    var o = _sanitize_composite(op)
    var zero_arith = _zero_arith(o)
    var common = min(len(in1.data), len(in2.data)) // 4
    for p in range(common):
        var off = 4 * p
        var px = _composite_fast(_px(in1.data, off), _px(in2.data, off), o, zero_arith)
        _put(in1.data, off, px)
    for i in range(common * 4, len(in1.data)):
        in1.data[i] = 0


def fe_composite(in1: Pixmap, in2: Pixmap, op: CompositeOp) -> Pixmap:
    """feComposite into a new pixmap shaped like `in1`."""
    var o = _sanitize_composite(op)
    var zero_arith = _zero_arith(o)
    var n = len(in1.data)
    var data = List[UInt8](length=n, fill=UInt8(0))
    var common = min(n, len(in2.data)) // 4
    for p in range(common):
        var off = 4 * p
        var px = _composite_fast(_px(in1.data, off), _px(in2.data, off), o, zero_arith)
        _put(data, off, px)
    return Pixmap(in1.width, in1.height, data^)


# Pixmap-level helpers read by the filter graph executor (`filter/mod.mojo`, step 69.4).


def clear_transparent_rgb(mut bytes: List[UInt8]):
    """Zeroes RGB bytes on every transparent (`alpha == 0`) premultiplied RGBA8 pixel."""
    var i = 0
    while i + 3 < len(bytes):
        if bytes[i + 3] == 0 and (bytes[i] | bytes[i + 1] | bytes[i + 2]) != 0:
            bytes[i] = 0
            bytes[i + 1] = 0
            bytes[i + 2] = 0
        i += 4


def source_alpha_pixmap(src: Pixmap) raises -> Pixmap:
    """`SourceAlpha` of a premultiplied pixmap (`[0, 0, 0, a]`)."""
    var data = filter_source_alpha(src.width, src.height, Span(src.data))
    return Pixmap(src.width, src.height, data^)


def fe_offset_pixmap(src: Pixmap, dx: Float32, dy: Float32) raises -> Pixmap:
    """`feOffset` into a new pixmap (rounded integer shift, transparent RGB cleared)."""
    var data = filter_fe_offset(src.width, src.height, Span(src.data), dx, dy)
    return Pixmap(src.width, src.height, data^)


def fe_offset_pixmap_in_place(mut pm: Pixmap, dx: Float32, dy: Float32) raises:
    """`feOffset` in place; same bytes as `fe_offset_pixmap`."""
    filter_fe_offset_in_place(pm.width, pm.height, pm.data, dx, dy)


def srgb_to_linear_pixmap(pm: Pixmap) -> Pixmap:
    return map_pixmap(pm, True)


def linear_to_srgb_pixmap(pm: Pixmap) -> Pixmap:
    return map_pixmap(pm, False)


def srgb_to_linear_in_place(mut pm: Pixmap):
    map_pixmap_in_place(pm, True)


def linear_to_srgb_in_place(mut pm: Pixmap):
    map_pixmap_in_place(pm, False)
