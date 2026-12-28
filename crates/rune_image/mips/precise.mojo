# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/precise.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact f64 separable area resampling for extreme downscale ratios (part 72.6).

Used when a source/destination ratio exceeds 16384x on either axis, where the 24-bit fixed-point
tap weights of `mips/area/mod.mojo` would quantize unevenly. Interior integer taps accumulate in
`UInt64`, fractional boundary taps in `Float64`, with O(dst_width) scratch memory.

Entry points: `downsample_opaque_f64` (ignores alpha, emits alpha 255) and
`downsample_rgba_f64[PREMUL]` (straight or premultiplied alpha). Both take straight RGBA8 bytes
(4 per pixel), the same layout as `mips/area/mod.mojo`, and return RGBA8 bytes.

Deviations:
- The Rust `alive: &dyn Fn() -> bool` cancellation hooks are omitted (Mojo 1.3 has no closures),
  so the Rust `Option` return is always `Some`. Same convention as `mips/area/mod.mojo`.
- The Rust `SourcePixel` trait is replaced by the RGBA8 byte layout; `fill_row` closures are
  inlined as `horiz_opaque_f64` / `horiz_rgba_f64` calls.
- `alloc_rgba_out` / `try_vec_zeroed` fallible allocation is not emulated (Mojo `List` allocation
  aborts rather than returning an error); the RGBA output length is computed directly.
- Rust `.round() as u16` / `as u8` saturate and map NaN to 0; `_round_clamped` does the same.
- The sRGB tables come from `rune_image.mips.srgb.srgb_table()` (the Rust `SRGB` static).

Upstream has no `#[test]` functions in precise.rs, so no tests are ported here. Golden diff
for golden/mips_precise/ is not produced yet (needs a Rust driver built from precise.rs).
"""

from std.math import floor, ceil
from rune_image.mips.dims import round64
from rune_image.mips.srgb import Srgb, srgb_table

comptime ALIVE_EPS: Float64 = 2.220446049250313e-16


@fieldwise_init
struct AxisSpanF64(Copyable, ImplicitlyCopyable):
    """Rust `axis_span_f64` result: exact source span `[s0, s1]`, tap bounds `[start, end)`,
    and the span length (clamped to `f64::EPSILON`)."""

    var s0: Float64
    var s1: Float64
    var start: Int
    var end: Int
    var span_len: Float64


def axis_span_f64(src_len: Int, dst_len: Int, d: Int) -> AxisSpanF64:
    """Exact f64 source span and integer tap bounds for destination index `d`."""
    var src_f = Float64(src_len)
    var dst_f = Float64(dst_len)
    var s0 = min(Float64(d) * src_f / dst_f, src_f)
    var s1: Float64
    if d + 1 == dst_len:
        s1 = src_f
    else:
        s1 = min(Float64(d + 1) * src_f / dst_f, src_f)
    var start = min(Int(floor(s0)), max(src_len - 1, 0))
    var end = min(max(Int(ceil(s1)), start + 1), src_len)
    var span_len = max(s1 - s0, ALIVE_EPS)
    return AxisSpanF64(s0, s1, start, end, span_len)


def _round_clamped(x: Float64, hi: Float64) -> Float64:
    """Rust `x.round().clamp(0.0, hi)`, with NaN mapped to 0 as `as` casts do."""
    var r = round64(x)
    if not (r > 0.0):
        return 0.0
    if r > hi:
        return hi
    return r


def _dec(dec: List[UInt16], v: UInt8) -> Float64:
    return Float64(dec[Int(v)])


def horiz_opaque_f64(
    src: List[UInt8],
    row_off: Int,
    w: Int,
    nw: Int,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.float64, 4]],
):
    """Horizontal exact f64 linear-light filter for one opaque row (alpha ignored).

    `row_off` is the index of the row's first pixel. Lane 3 of each output is 0."""
    for d in range(nw):
        var sp = axis_span_f64(w, nw, d)
        var start = sp.start
        var end = sp.end
        if start + 1 == end:
            var i = (row_off + start) * 4
            horiz[d] = SIMD[DType.float64, 4](
                _dec(dec, src[i]), _dec(dec, src[i + 1]), _dec(dec, src[i + 2]), 0.0
            )
            continue
        var w0 = max(Float64(start + 1) - sp.s0, 0.0)
        var w1 = max(sp.s1 - Float64(end - 1), 0.0)
        var i0 = (row_off + start) * 4
        var i1 = (row_off + end - 1) * 4
        var ir = UInt64(0)
        var ig = UInt64(0)
        var ib = UInt64(0)
        for p in range(start + 1, end - 1):
            var j = (row_off + p) * 4
            ir += UInt64(dec[Int(src[j])])
            ig += UInt64(dec[Int(src[j + 1])])
            ib += UInt64(dec[Int(src[j + 2])])
        var inv = 1.0 / sp.span_len
        horiz[d] = SIMD[DType.float64, 4](
            (_dec(dec, src[i0]) * w0 + Float64(ir) + _dec(dec, src[i1]) * w1) * inv,
            (_dec(dec, src[i0 + 1]) * w0 + Float64(ig) + _dec(dec, src[i1 + 1]) * w1) * inv,
            (_dec(dec, src[i0 + 2]) * w0 + Float64(ib) + _dec(dec, src[i1 + 2]) * w1) * inv,
            0.0,
        )


def horiz_rgba_f64[PREMUL: Bool](
    src: List[UInt8],
    row_off: Int,
    w: Int,
    nw: Int,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.float64, 4]],
):
    """Horizontal exact f64 filter for one straight-alpha RGBA8 row.

    Output lanes are `[colour, colour, colour, alpha]`; with PREMUL the colour term uses 255 in
    place of alpha. Transparent interior taps are skipped, as in the Rust code."""
    for d in range(nw):
        var sp = axis_span_f64(w, nw, d)
        var start = sp.start
        var end = sp.end
        if start + 1 == end:
            var j = (row_off + start) * 4
            var pa = UInt64(src[j + 3])
            if pa == 0:
                horiz[d] = SIMD[DType.float64, 4](0.0)
            else:
                var af = Float64(pa)
                var rf = 255.0 if PREMUL else af
                horiz[d] = SIMD[DType.float64, 4](
                    _dec(dec, src[j]) * rf,
                    _dec(dec, src[j + 1]) * rf,
                    _dec(dec, src[j + 2]) * rf,
                    af,
                )
            continue
        var w0 = max(Float64(start + 1) - sp.s0, 0.0)
        var w1 = max(sp.s1 - Float64(end - 1), 0.0)
        var i0 = (row_off + start) * 4
        var i1 = (row_off + end - 1) * 4
        var p0a = src[i0 + 3]
        var p1a = src[i1 + 3]
        var a0 = Float64(p0a) * w0
        var a1 = Float64(p1a) * w1
        var rw0 = 255.0 * w0 if (PREMUL and p0a != 0) else a0
        var rw1 = 255.0 * w1 if (PREMUL and p1a != 0) else a1
        var ir = UInt64(0)
        var ig = UInt64(0)
        var ib = UInt64(0)
        var ia = UInt64(0)
        for p in range(start + 1, end - 1):
            var j = (row_off + p) * 4
            var pa = UInt64(src[j + 3])
            if pa == 0:
                continue
            var rw = UInt64(255) if PREMUL else pa
            ir += UInt64(dec[Int(src[j])]) * rw
            ig += UInt64(dec[Int(src[j + 1])]) * rw
            ib += UInt64(dec[Int(src[j + 2])]) * rw
            ia += pa
        var inv = 1.0 / sp.span_len
        horiz[d] = SIMD[DType.float64, 4](
            (_dec(dec, src[i0]) * rw0 + Float64(ir) + _dec(dec, src[i1]) * rw1) * inv,
            (_dec(dec, src[i0 + 1]) * rw0 + Float64(ig) + _dec(dec, src[i1 + 1]) * rw1) * inv,
            (_dec(dec, src[i0 + 2]) * rw0 + Float64(ib) + _dec(dec, src[i1 + 2]) * rw1) * inv,
            (a0 + Float64(ia) + a1) * inv,
        )


def downsample_opaque_f64(w: Int, h: Int, src: List[UInt8], nw: Int, nh: Int) raises -> List[UInt8]:
    """Rust `downsample_opaque_f64_alive` without the alive hook: opaque exact f64 area resample.

    `src` is straight RGBA8 (alpha ignored). Output is RGBA8 with alpha 255."""
    if w == 0 or h == 0 or nw == 0 or nh == 0:
        raise Error("ImageError(\"RGBA image dimensions must be non-zero\")")
    if len(src) != w * h * 4:
        raise Error("ImageError(\"RGBA buffer length does not match width * height * 4\")")
    var srgb: Srgb = srgb_table()
    var dec = srgb.decode_u16.copy()
    var horiz = List[SIMD[DType.float64, 4]]()
    var vert = List[SIMD[DType.float64, 4]]()
    for _ in range(nw):
        horiz.append(SIMD[DType.float64, 4](0.0))
        vert.append(SIMD[DType.float64, 4](0.0))
    var out = List[UInt8](capacity=nw * nh * 4)
    for y in range(nh):
        for k in range(nw):
            vert[k] = SIMD[DType.float64, 4](0.0)
        var ys = axis_span_f64(h, nh, y)
        for sy in range(ys.start, ys.end):
            var wy = min(Float64(sy + 1), ys.s1) - max(Float64(sy), ys.s0)
            if wy <= 0.0:
                continue
            horiz_opaque_f64(src, sy * w, w, nw, dec, horiz)
            for k in range(nw):
                vert[k] += horiz[k] * wy
        var inv_y = 1.0 / ys.span_len
        for k in range(nw):
            var v = vert[k]
            var r = UInt16(_round_clamped(v[0] * inv_y, 65535.0))
            var g = UInt16(_round_clamped(v[1] * inv_y, 65535.0))
            var b = UInt16(_round_clamped(v[2] * inv_y, 65535.0))
            out.append(srgb.encode_u16_opaque(r))
            out.append(srgb.encode_u16_opaque(g))
            out.append(srgb.encode_u16_opaque(b))
            out.append(UInt8(255))
    return out^


def downsample_rgba_f64[PREMUL: Bool](w: Int, h: Int, src: List[UInt8], nw: Int, nh: Int) raises -> List[UInt8]:
    """Rust `downsample_rgba_f64_alive` without the alive hook: straight-alpha exact f64 resample.

    `src` and the output are straight RGBA8. With PREMUL the colour sums use 255 weights, and
    the output colour is un-premultiplied by the summed alpha."""
    if w == 0 or h == 0 or nw == 0 or nh == 0:
        raise Error("ImageError(\"RGBA image dimensions must be non-zero\")")
    if len(src) != w * h * 4:
        raise Error("ImageError(\"RGBA buffer length does not match width * height * 4\")")
    var srgb: Srgb = srgb_table()
    var dec = srgb.decode_u16.copy()
    var horiz = List[SIMD[DType.float64, 4]]()
    var vert = List[SIMD[DType.float64, 4]]()
    for _ in range(nw):
        horiz.append(SIMD[DType.float64, 4](0.0))
        vert.append(SIMD[DType.float64, 4](0.0))
    var out = List[UInt8](capacity=nw * nh * 4)
    for y in range(nh):
        for k in range(nw):
            vert[k] = SIMD[DType.float64, 4](0.0)
        var ys = axis_span_f64(h, nh, y)
        for sy in range(ys.start, ys.end):
            var wy = min(Float64(sy + 1), ys.s1) - max(Float64(sy), ys.s0)
            if wy <= 0.0:
                continue
            horiz_rgba_f64[PREMUL](src, sy * w, w, nw, dec, horiz)
            for k in range(nw):
                vert[k] += horiz[k] * wy
        var inv_y = 1.0 / ys.span_len
        for k in range(nw):
            var v = vert[k]
            var va = v[3]
            var a = UInt8(_round_clamped(va * inv_y, 255.0))
            if a == 0 or va <= 0.0:
                out.append(0)
                out.append(0)
                out.append(0)
                out.append(0)
            else:
                var inv_a = 1.0 / va
                var r = UInt16(_round_clamped(v[0] * inv_a, 65535.0))
                var g = UInt16(_round_clamped(v[1] * inv_a, 65535.0))
                var b = UInt16(_round_clamped(v[2] * inv_a, 65535.0))
                out.append(srgb.encode_u16_opaque(r))
                out.append(srgb.encode_u16_opaque(g))
                out.append(srgb.encode_u16_opaque(b))
                out.append(a)
    return out^
