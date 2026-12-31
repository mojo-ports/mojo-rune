# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/area.rs (+ area/horiz.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear-light area-average downsampling of straight RGBA8 (`downsample_rgba`).

Covered paths: opaque dyadic halving (shifts > 0), opaque generic separable filter, and the
straight-alpha RGBA generic filter. Deviation: the f64 "precise" path (used when a source/dest
ratio exceeds 16384) is not ported and raises `NotPorted`. The `alive` cancellation hooks are
omitted (always alive). Fixed-point arithmetic is kept exact (UInt64 / UInt128 as in Rust).
"""

from std.math import floor, ceil
from rune_image.lib import ImageError, MAX_ALLOC, MAX_PIXELS, MAX_SIDE, not_ported
from rune_image.mips.srgb import Srgb, srgb_table
from rune_image.mips.dims import round64
from rune_image.mips.precise import downsample_rgba_f64

comptime WEIGHT_BITS: Int = 24
comptime WEIGHT_SUM: Int = 1 << 24
comptime WEIGHT_HALF: UInt64 = UInt64(1) << UInt64(23)
comptime MAX_DYADIC_STRIP_BYTES: Int = 48000
comptime MAX_FIXED_POINT_RATIO: Int = 16384


@fieldwise_init
struct AxisSpan(Copyable, ImplicitlyCopyable):
    var start: Int
    var offset: Int
    var len: Int


@fieldwise_init
struct AxisWeights(Copyable, Movable):
    var spans: List[AxisSpan]
    var weights: List[Int]

    def span(self, dst_idx: Int) -> AxisSpan:
        return self.spans[dst_idx]

    def weight_at(self, span: AxisSpan, k: Int) -> Int:
        return self.weights[span.offset + k]


def axis_weights_new(src_len: Int, dst_len: Int) -> AxisWeights:
    var src_f = Float64(src_len)
    var dst_f = Float64(dst_len)
    var spans = List[AxisSpan]()
    var weights = List[Int]()
    for d in range(dst_len):
        var s0 = Float64(d) * src_f / dst_f
        if s0 > src_f:
            s0 = src_f
        var s1: Float64
        if d + 1 == dst_len:
            s1 = src_f
        else:
            s1 = Float64(d + 1) * src_f / dst_f
            if s1 > src_f:
                s1 = src_f
        var st = Int(floor(s0))
        if st > src_len - 1:
            st = src_len - 1 if src_len > 0 else 0
        var en = Int(ceil(s1))
        if en < st + 1:
            en = st + 1
        if en > src_len:
            en = src_len
        var span_len = s1 - s0
        if span_len < 2.220446049250313e-16:
            span_len = 2.220446049250313e-16
        var offset = len(weights)
        var cum = Float64(0.0)
        var prev_q = 0
        for s in range(st, en):
            var hi = Float64(s + 1)
            if hi > s1:
                hi = s1
            var lo = Float64(s)
            if lo < s0:
                lo = s0
            var raw = hi - lo
            if raw < 0.0:
                raw = 0.0
            cum += raw / span_len
            var next_q: Int
            if s + 1 == en:
                next_q = WEIGHT_SUM
            else:
                var q = Int(round64(cum * Float64(WEIGHT_SUM)))
                if q < prev_q:
                    q = prev_q
                if q > WEIGHT_SUM:
                    q = WEIGHT_SUM
                next_q = q
            weights.append(next_q - prev_q)
            prev_q = next_q
        spans.append(AxisSpan(st, offset, en - st))
    return AxisWeights(spans^, weights^)


def accum_vert_opaque(horiz: List[SIMD[DType.uint64, 4]], wy: UInt64, mut vert: List[SIMD[DType.uint64, 4]]):
    for k in range(len(vert)):
        vert[k][0] += horiz[k][0] * wy
        vert[k][1] += horiz[k][1] * wy
        vert[k][2] += horiz[k][2] * wy


def finish_opaque_rgb(r: UInt64, g: UInt64, b: UInt64) -> SIMD[DType.uint64, 4]:
    return SIMD[DType.uint64, 4]((r + WEIGHT_HALF) >> UInt64(WEIGHT_BITS), (g + WEIGHT_HALF) >> UInt64(WEIGHT_BITS), (b + WEIGHT_HALF) >> UInt64(WEIGHT_BITS), 0)


def horiz_opaque_linear_u16(row_r: List[UInt16], row_g: List[UInt16], row_b: List[UInt16], xw: AxisWeights, nw: Int) -> List[SIMD[DType.uint64, 4]]:
    """Filters one linear-light row (planar channels) into `nw` outputs."""
    var out = List[SIMD[DType.uint64, 4]]()
    for i in range(nw):
        var sp = xw.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        for k in range(sp.len):
            var wx = UInt64(xw.weights[sp.offset + k])
            var px = sp.start + k
            r += UInt64(row_r[px]) * wx
            g += UInt64(row_g[px]) * wx
            b += UInt64(row_b[px]) * wx
        out.append(finish_opaque_rgb(r, g, b))
    return out^


def horiz_opaque_rgba_row(src: List[UInt8], row_off: Int, xw: AxisWeights, nw: Int, dec: List[UInt16]) -> List[SIMD[DType.uint64, 4]]:
    var out = List[SIMD[DType.uint64, 4]]()
    for i in range(nw):
        var sp = xw.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        for k in range(sp.len):
            var wx = UInt64(xw.weights[sp.offset + k])
            var p = (row_off + sp.start + k) * 4
            r += UInt64(dec[Int(src[p])]) * wx
            g += UInt64(dec[Int(src[p + 1])]) * wx
            b += UInt64(dec[Int(src[p + 2])]) * wx
        out.append(finish_opaque_rgb(r, g, b))
    return out^


def horiz_rgba_row[PREMUL: Bool](src: List[UInt8], row_off: Int, xw: AxisWeights, nw: Int, dec: List[UInt16]) -> List[SIMD[DType.uint64, 4]]:
    """Rust `horiz_rgba_pixel::<PREMUL>`: lanes are `(r, g, b, a)` as the Rust `[u32; 4]`.

    Straight input (PREMUL False) weights colour by alpha; premultiplied input (PREMUL True)
    weights colour by 255, the alpha lane is the same in both modes."""
    var out = List[SIMD[DType.uint64, 4]]()
    for i in range(nw):
        var sp = xw.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        var a = UInt64(0)
        for k in range(sp.len):
            var wx = UInt64(xw.weights[sp.offset + k])
            var p = (row_off + sp.start + k) * 4
            var pa = UInt64(src[p + 3])
            if pa == 0:
                continue
            var aw = pa * wx
            var rw = (UInt64(255) * wx) if PREMUL else aw
            r += UInt64(dec[Int(src[p])]) * rw
            g += UInt64(dec[Int(src[p + 1])]) * rw
            b += UInt64(dec[Int(src[p + 2])]) * rw
            a += aw
        out.append(SIMD[DType.uint64, 4](
            (r + (UInt64(1) << UInt64(16))) >> UInt64(17),
            (g + (UInt64(1) << UInt64(16))) >> UInt64(17),
            (b + (UInt64(1) << UInt64(16))) >> UInt64(17),
            a,
        ))
    return out^


def emit_opaque_row(vert: List[SIMD[DType.uint64, 4]], srgb: Srgb, mut out: List[UInt8]):
    for k in range(len(vert)):
        var r = (vert[k][0] + WEIGHT_HALF) >> UInt64(WEIGHT_BITS)
        var g = (vert[k][1] + WEIGHT_HALF) >> UInt64(WEIGHT_BITS)
        var b = (vert[k][2] + WEIGHT_HALF) >> UInt64(WEIGHT_BITS)
        r = min(r, UInt64(65535))
        g = min(g, UInt64(65535))
        b = min(b, UInt64(65535))
        out.append(srgb.encode_u16_opaque(UInt16(r)))
        out.append(srgb.encode_u16_opaque(UInt16(g)))
        out.append(srgb.encode_u16_opaque(UInt16(b)))
        out.append(UInt8(255))


def emit_rgba_row(vert: List[SIMD[DType.uint64, 4]], srgb: Srgb, mut out: List[UInt8]):
    comptime ALPHA_SHIFT: UInt64 = 48
    comptime ALPHA_HALF: UInt64 = UInt64(1) << 47
    comptime FULL_VA: UInt64 = UInt64(255) << 48
    comptime FULL_RGB_SHIFT: UInt64 = 31
    comptime FULL_BIAS: UInt64 = UInt64(255) << 30
    comptime FULL_MAX_RGB: UInt64 = (UInt64(65535) * UInt64(255)) << 31
    for k in range(len(vert)):
        var va = vert[k][3]
        if va == FULL_VA:
            for c in range(3):
                var cc = vert[k][c]
                if cc > FULL_MAX_RGB:
                    cc = FULL_MAX_RGB
                var q = UInt32((cc + FULL_BIAS) >> FULL_RGB_SHIFT)
                var u = UInt16(q // 255)
                out.append(srgb.encode_u16_opaque(u))
            out.append(UInt8(255))
            continue
        var a64 = (va + ALPHA_HALF) >> ALPHA_SHIFT
        if a64 > 255:
            a64 = 255
        var a = UInt8(a64)
        if a == 0 or va == 0:
            out.append(0)
            out.append(0)
            out.append(0)
            out.append(0)
        else:
            var va128 = UInt128(va)
            var half = va128 >> UInt128(1)
            for c in range(3):
                var num = (UInt128(vert[k][c]) << UInt128(17)) + half
                var q = num // va128
                if q > UInt128(65535):
                    q = UInt128(65535)
                out.append(srgb.encode_u16_opaque(UInt16(Int(q))))
            out.append(a)


def halve_source_strip_linear_u16(
    w: Int, strip: List[SIMD[DType.uint8, 4]], out_rows: Int, dec: List[UInt16]
) -> List[SIMD[DType.uint16, 4]]:
    """Averages 2x2 blocks of gamma-encoded RGB8 pixels into linear u16 (`[r, g, b, 0]` lanes)."""
    var nw = w // 2
    var out = List[SIMD[DType.uint16, 4]]()
    for y in range(out_rows):
        var r0 = 2 * y * w
        var r1 = (2 * y + 1) * w
        for x in range(nw):
            var a0 = r0 + 2 * x
            var a1 = r1 + 2 * x
            var lanes = SIMD[DType.uint16, 4](0)
            for c in range(3):
                var s = (
                    UInt32(dec[Int(strip[a0][c])])
                    + UInt32(dec[Int(strip[a0 + 1][c])])
                    + UInt32(dec[Int(strip[a1][c])])
                    + UInt32(dec[Int(strip[a1 + 1][c])])
                    + UInt32(2)
                ) >> UInt32(2)
                lanes[c] = UInt16(s)
            out.append(lanes)
    return out^


def halve_linear_u16_rows(sw: Int, sh: Int, src: List[SIMD[DType.uint16, 4]]) -> List[SIMD[DType.uint16, 4]]:
    var w = sw
    var nw = w // 2
    var nh = sh // 2
    var out = List[SIMD[DType.uint16, 4]]()
    for y in range(nh):
        var r0 = 2 * y * w
        var r1 = (2 * y + 1) * w
        for x in range(nw):
            var a0 = r0 + 2 * x
            var a1 = r1 + 2 * x
            var lanes = SIMD[DType.uint16, 4](0)
            for c in range(3):
                var s = (
                    UInt32(src[a0][c]) + UInt32(src[a0 + 1][c]) + UInt32(src[a1][c]) + UInt32(src[a1 + 1][c]) + UInt32(2)
                ) >> UInt32(2)
                lanes[c] = UInt16(s)
            out.append(lanes)
    return out^


def halve_strip_remaining(src_w: Int, shifts: Int, var cur: List[SIMD[DType.uint16, 4]]) -> List[SIMD[DType.uint16, 4]]:
    var sw = src_w >> 1
    var sh = 1 << (shifts - 1)
    for _ in range(1, shifts):
        cur = halve_linear_u16_rows(sw, sh, cur)
        sw >>= 1
        sh >>= 1
    return cur^


def compute_dyadic_shifts(w: Int, h: Int, nw: Int, nh: Int) -> Tuple[Int, Int, Int]:
    var shifts = 0
    var cw = w
    var ch = h
    while cw >= nw * 2 and ch >= nh * 2 and cw % (nw * 2) == 0 and ch % (nh * 2) == 0:
        var next_shifts = shifts + 1
        var bytes = (w * 3) << (next_shifts - 1)
        if bytes > MAX_DYADIC_STRIP_BYTES:
            break
        cw >>= 1
        ch >>= 1
        shifts = next_shifts
    return (cw, ch, shifts)


def exceeds_fixed_point_ratio(w: Int, h: Int, nw: Int, nh: Int) -> Bool:
    return w > nw * MAX_FIXED_POINT_RATIO or h > nh * MAX_FIXED_POINT_RATIO


def downsample_rgba_area[PREMUL: Bool](w: Int, h: Int, src: List[UInt8], nw: Int, nh: Int) raises -> List[UInt8]:
    """Non-identity area downscale of RGBA8 (the body of `downsample_rgba_alive`, or of
    `downsample_premul_rgba_alive` when PREMUL: `src` is linear-premultiplied Mip0 bytes)."""
    if exceeds_fixed_point_ratio(w, h, nw, nh):
        return downsample_rgba_f64[PREMUL](w, h, src, nw, nh)
    var srgb = srgb_table()
    var dec = srgb.decode_u16.copy()
    var opaque = True
    for p in range(w * h):
        if src[p * 4 + 3] != 255:
            opaque = False
            break
    var xw = axis_weights_new(w, nw)
    var yw = axis_weights_new(h, nh)
    var out = List[UInt8]()
    if opaque:
        var shifts_info = compute_dyadic_shifts(w, h, nw, nh)
        var cw = shifts_info[0]
        var ch = shifts_info[1]
        var shifts = shifts_info[2]
        if shifts > 0:
            var strip_pixels = (1 << shifts) * w
            var first_rows = 1 << (shifts - 1)
            if cw == nw and ch == nh:
                for y in range(nh):
                    var strip = _strip(src, y * strip_pixels, strip_pixels)
                    var cur = halve_source_strip_linear_u16(w, strip, first_rows, dec)
                    cur = halve_strip_remaining(w, shifts, cur^)
                    for p in range(len(cur)):
                        out.append(srgb.encode_u16_opaque(cur[p][0]))
                        out.append(srgb.encode_u16_opaque(cur[p][1]))
                        out.append(srgb.encode_u16_opaque(cur[p][2]))
                        out.append(UInt8(255))
                return out^
            # Coarse rows (cw x ch) then the generic filter to nw x nh.
            var coarse_xw = axis_weights_new(cw, nw)
            var coarse_yw = axis_weights_new(ch, nh)
            # Each coarse row is one strip of 2^shifts source rows (built on demand).
            for y in range(nh):
                var ys = coarse_yw.spans[y]
                var acc = List[SIMD[DType.uint64, 4]]()
                for _ in range(nw):
                    acc.append(SIMD[DType.uint64, 4](0))
                for yi in range(ys.len):
                    var wy = coarse_yw.weights[ys.offset + yi]
                    if wy == 0:
                        continue
                    var hy = ys.start + yi
                    var strip = _strip(src, hy * strip_pixels, strip_pixels)
                    var cur = halve_source_strip_linear_u16(w, strip, first_rows, dec)
                    cur = halve_strip_remaining(w, shifts, cur^)
                    var rr = List[UInt16](capacity=len(cur))
                    var gg = List[UInt16](capacity=len(cur))
                    var bb = List[UInt16](capacity=len(cur))
                    for p in range(len(cur)):
                        rr.append(cur[p][0])
                        gg.append(cur[p][1])
                        bb.append(cur[p][2])
                    var hr = horiz_opaque_linear_u16(rr, gg, bb, coarse_xw, nw)
                    accum_vert_opaque(hr, UInt64(wy), acc)
                emit_opaque_row(acc, srgb, out)
            return out^
        # shifts == 0: generic opaque filter directly from RGB8 rows.
        for y in range(nh):
            var ys = yw.spans[y]
            var acc = List[SIMD[DType.uint64, 4]]()
            for _ in range(nw):
                acc.append(SIMD[DType.uint64, 4](0))
            for yi in range(ys.len):
                var wy = yw.weights[ys.offset + yi]
                if wy == 0:
                    continue
                var hr = horiz_opaque_rgba_row(src, (ys.start + yi) * w, xw, nw, dec)
                accum_vert_opaque(hr, UInt64(wy), acc)
            emit_opaque_row(acc, srgb, out)
        return out^
    for y in range(nh):
        var ys = yw.spans[y]
        var acc = List[SIMD[DType.uint64, 4]]()
        for _ in range(nw):
            acc.append(SIMD[DType.uint64, 4](0))
        for yi in range(ys.len):
            var wy = yw.weights[ys.offset + yi]
            if wy == 0:
                continue
            var hr = horiz_rgba_row[PREMUL](src, (ys.start + yi) * w, xw, nw, dec)
            for k in range(nw):
                acc[k][0] += hr[k][0] * UInt64(wy)
                acc[k][1] += hr[k][1] * UInt64(wy)
                acc[k][2] += hr[k][2] * UInt64(wy)
                acc[k][3] += hr[k][3] * UInt64(wy)
        emit_rgba_row(acc, srgb, out)
    return out^


def _strip(src: List[UInt8], start_px: Int, n_px: Int) -> List[SIMD[DType.uint8, 4]]:
    var out = List[SIMD[DType.uint8, 4]](capacity=n_px)
    for p in range(n_px):
        var i = (start_px + p) * 4
        out.append(SIMD[DType.uint8, 4](src[i], src[i + 1], src[i + 2], src[i + 3]))
    return out^


def validate_downsample_rgba(w: Int, h: Int, byte_len: Int, dw: Int, dh: Int) raises:
    if w == 0 or h == 0 or dw == 0 or dh == 0:
        raise Error("ImageError(\"RGBA image dimensions must be non-zero\")")
    if dw > w or dh > h:
        raise Error("ImageError(\"downsample_rgba only supports downscaling (destination exceeds source dimensions)\")")
    if dw > MAX_SIDE or dh > MAX_SIDE or dw * dh * 4 > MAX_ALLOC:
        raise Error("ImageError(\"RGBA destination dimensions exceed maximum raster limits\")")
    if w * h * 4 != byte_len:
        raise Error("ImageError(\"RGBA buffer length does not match width * height * 4\")")
    if w + 2 * dw > MAX_PIXELS or h + 2 * dh > MAX_PIXELS:
        raise Error("ImageError(\"RGBA source dimensions exceed maximum filter table budget\")")


def downsample_rgba(w: Int, h: Int, src: List[UInt8], dw: Int, dh: Int) raises -> List[UInt8]:
    """Public `downsample_rgba`: validates, copies when the size is unchanged, else filters."""
    validate_downsample_rgba(w, h, len(src), dw, dh)
    if dw == w and dh == h:
        return src.copy()
    return downsample_rgba_area[False](w, h, src, dw, dh)


def downsample_rgba_to_with_max_source(w: Int, h: Int, var bytes: List[UInt8], nw: Int, nh: Int, max_source_side: Int) raises -> Tuple[Int, Int, List[UInt8]]:
    """Rust `downsample_rgba_to_with_max_source`: source-side cap, then area downscale (or identity)."""
    if w == 0 or h == 0 or nw == 0 or nh == 0 or w > max_source_side or h > max_source_side or nw > MAX_SIDE or nh > MAX_SIDE or len(bytes) != w * h * 4:
        raise Error("ImageError(\"RGBA image dimensions or byte length are invalid\")")
    if nw == w and nh == h:
        return (w, h, bytes^)
    return (nw, nh, downsample_rgba_area[False](w, h, bytes, nw, nh))
