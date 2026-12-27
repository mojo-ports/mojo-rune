# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/color.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chroma upsampling and fixed-point color conversion.

Deviations: the fused 4:2:x YCbCr conversion and the tiled `append_*` helpers are not ported
(they are performance paths whose output equals upsample followed by `convert_row`). Rows are
passed as `(List[UInt8], offset)` pairs; planes handed to `convert_row` are four row buffers.
"""

from std.memory import bitcast

from rune_jpeg.info import ColorSpace


enum UpsampleFilter(Copyable, ImplicitlyCopyable, Equatable):
    case Triangle
    case Nearest


enum OutputFormat(Copyable, ImplicitlyCopyable, Equatable):
    case Rgba8
    case Rgb8
    case Raw

    def channels(self, color_space: ColorSpace) -> Int:
        match self:
            case OutputFormat.Rgba8:
                return 4
            case OutputFormat.Rgb8:
                return 3
            case OutputFormat.Raw:
                return color_space.channels()


@always_inline
def mul_div_255(a: Int, b: Int) -> UInt8:
    var t = a * b + 128
    return UInt8((t + (t >> 8)) >> 8)


@always_inline
def clamp_u8(v: Int) -> Int:
    if v <= 0:
        return 0
    if v >= 255:
        return 255
    return v


@always_inline
def ycbcr_to_rgb(y: Int, cb_in: Int, cr_in: Int) -> Tuple[Int, Int, Int]:
    var cb = cb_in - 128
    var cr = cr_in - 128
    var dr = (91881 * cr + 32768) >> 16
    var dg = (-22554 * cb - 46802 * cr + 32768) >> 16
    var db = (116130 * cb + 32768) >> 16
    return (clamp_u8(y + dr), clamp_u8(y + dg), clamp_u8(y + db))


comptime CW = 16  # SIMD chunk width in pixels
comptime VI = SIMD[DType.int32, CW]
comptime VB = SIMD[DType.uint8, CW]


@always_inline
def store_rgba(mut dst: List[UInt8], off: Int, r: VB, g: VB, b: VB):
    var a = VB(255)
    var rg = bitcast[DType.uint16, CW](r.interleave(g))
    var ba = bitcast[DType.uint16, CW](b.interleave(a))
    var px = bitcast[DType.uint8, 4 * CW](rg.interleave(ba))
    dst.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin]().unsafe_store(off, px)


@always_inline
def store_rgb(mut dst: List[UInt8], off: Int, r: VB, g: VB, b: VB):
    var rg = bitcast[DType.uint16, CW](r.interleave(g))
    var ba = bitcast[DType.uint16, CW](b.interleave(VB(255)))
    var px = bitcast[DType.uint8, 4 * CW](rg.interleave(ba))
    var rgb = px.shuffle[0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, 16, 17, 18, 20, 21, 22, 24, 25, 26, 28, 29, 30, 32, 33, 34, 36, 37, 38, 40, 41, 42, 44, 45, 46, 48, 49, 50, 52, 53, 54, 56, 57, 58, 60, 61, 62, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]()
    var p = dst.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin]()
    p.unsafe_store(off, rgb.slice[32, offset=0]())
    p.unsafe_store(off + 32, rgb.slice[16, offset=32]())


@always_inline
def clamp_vb(v: VI) -> VB:
    return min(max(v, VI(0)), VI(255)).cast[DType.uint8]()


@always_inline
def load_vi(p: List[UInt8], off: Int) -> VI:
    return p.unsafe_ptr().unsafe_load[width=CW](off).cast[DType.int32]()


def copy_bytes(src: List[UInt8], so: Int, mut dst: List[UInt8], d_off: Int, n: Int):
    """`dst[d_off:d_off+n] = src[so:so+n]` in 32-byte SIMD chunks."""
    debug_assert(so + n <= len(src) and d_off + n <= len(dst), "copy_bytes bounds")
    var sp = src.unsafe_ptr()
    var dp = dst.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin]()
    var i = 0
    while i + 32 <= n:
        dp.unsafe_store(d_off + i, sp.unsafe_load[width=32](so + i))
        i += 32
    while i < n:
        dp.unsafe_store(d_off + i, sp.unsafe_load(so + i))
        i += 1


def convert_row(
    color_space: ColorSpace,
    format: OutputFormat,
    planes: List[List[UInt8]],
    w: Int,
    mut dst: List[UInt8],
    doff: Int,
):
    """Converts upsampled planar component rows (`w` samples each) into `dst[doff:]`."""
    convert_row_at(color_space, format, planes[0], 0, planes[1], 0, planes[2], 0, planes[3], 0, w, dst, doff)


def convert_row_at(
    color_space: ColorSpace,
    format: OutputFormat,
    p0: List[UInt8], o0: Int,
    p1: List[UInt8], o1: Int,
    p2: List[UInt8], o2: Int,
    p3: List[UInt8], o3: Int,
    w: Int,
    mut dst: List[UInt8],
    doff: Int,
):
    """Converts component rows `pK[oK:oK+w]` into `dst[doff:]` (SIMD for the common 3-channel
    outputs, scalar tails and rare CMYK/YCCK paths)."""
    var start = 0
    if format != OutputFormat.Raw:
        var rgba = format == OutputFormat.Rgba8
        var bpp = 4 if rgba else 3
        if color_space == ColorSpace.YCbCr:
            while start + CW <= w:
                var y = load_vi(p0, o0 + start)
                var cb = load_vi(p1, o1 + start) - VI(128)
                var cr = load_vi(p2, o2 + start) - VI(128)
                var dr = (cr * VI(91881) + VI(32768)) >> VI(16)
                var dg = (cb * VI(-22554) + cr * VI(-46802) + VI(32768)) >> VI(16)
                var db = (cb * VI(116130) + VI(32768)) >> VI(16)
                var off = doff + start * bpp
                if rgba:
                    store_rgba(dst, off, clamp_vb(y + dr), clamp_vb(y + dg), clamp_vb(y + db))
                else:
                    store_rgb(dst, off, clamp_vb(y + dr), clamp_vb(y + dg), clamp_vb(y + db))
                start += CW
        elif color_space == ColorSpace.Rgb:
            while start + CW <= w:
                var r = p0.unsafe_ptr().unsafe_load[width=CW](o0 + start)
                var g = p1.unsafe_ptr().unsafe_load[width=CW](o1 + start)
                var b = p2.unsafe_ptr().unsafe_load[width=CW](o2 + start)
                var off = doff + start * bpp
                if rgba:
                    store_rgba(dst, off, r, g, b)
                else:
                    store_rgb(dst, off, r, g, b)
                start += CW
        elif color_space == ColorSpace.Gray:
            while start + CW <= w:
                var g = p0.unsafe_ptr().unsafe_load[width=CW](o0 + start)
                var off = doff + start * bpp
                if rgba:
                    store_rgba(dst, off, g, g, g)
                else:
                    store_rgb(dst, off, g, g, g)
                start += CW
    convert_row_scalar(color_space, format, p0, o0, p1, o1, p2, o2, p3, o3, start, w, dst, doff)


def convert_row_scalar(
    color_space: ColorSpace,
    format: OutputFormat,
    p0: List[UInt8], o0: Int,
    p1: List[UInt8], o1: Int,
    p2: List[UInt8], o2: Int,
    p3: List[UInt8], o3: Int,
    start: Int,
    w: Int,
    mut dst: List[UInt8],
    doff: Int,
):
    if color_space == ColorSpace.Gray:
        if format == OutputFormat.Raw:
            for i in range(start, w):
                dst[doff + i] = p0[o0 + i]
        elif format == OutputFormat.Rgb8:
            for i in range(start, w):
                var o = doff + i * 3
                dst[o] = p0[o0 + i]
                dst[o + 1] = p0[o0 + i]
                dst[o + 2] = p0[o0 + i]
        else:
            for i in range(start, w):
                var o = doff + i * 4
                dst[o] = p0[o0 + i]
                dst[o + 1] = p0[o0 + i]
                dst[o + 2] = p0[o0 + i]
                dst[o + 3] = 255
    elif color_space == ColorSpace.Rgb or (color_space == ColorSpace.YCbCr and format == OutputFormat.Raw):
        if format == OutputFormat.Rgba8:
            for i in range(start, w):
                var o = doff + i * 4
                dst[o] = p0[o0 + i]
                dst[o + 1] = p1[o1 + i]
                dst[o + 2] = p2[o2 + i]
                dst[o + 3] = 255
        else:
            for i in range(start, w):
                var o = doff + i * 3
                dst[o] = p0[o0 + i]
                dst[o + 1] = p1[o1 + i]
                dst[o + 2] = p2[o2 + i]
    elif color_space == ColorSpace.YCbCr:
        if format == OutputFormat.Rgb8:
            for i in range(start, w):
                var t = ycbcr_to_rgb(Int(p0[o0 + i]), Int(p1[o1 + i]), Int(p2[o2 + i]))
                var o = doff + i * 3
                dst[o] = UInt8(t[0])
                dst[o + 1] = UInt8(t[1])
                dst[o + 2] = UInt8(t[2])
        else:
            for i in range(start, w):
                var t = ycbcr_to_rgb(Int(p0[o0 + i]), Int(p1[o1 + i]), Int(p2[o2 + i]))
                var o = doff + i * 4
                dst[o] = UInt8(t[0])
                dst[o + 1] = UInt8(t[1])
                dst[o + 2] = UInt8(t[2])
                dst[o + 3] = 255
    elif color_space == ColorSpace.Cmyk:
        if format == OutputFormat.Raw:
            for i in range(start, w):
                var o = doff + i * 4
                dst[o] = p0[o0 + i]
                dst[o + 1] = p1[o1 + i]
                dst[o + 2] = p2[o2 + i]
                dst[o + 3] = p3[o3 + i]
        elif format == OutputFormat.Rgb8:
            for i in range(start, w):
                var k = Int(p3[o3 + i])
                var o = doff + i * 3
                dst[o] = mul_div_255(Int(p0[o0 + i]), k)
                dst[o + 1] = mul_div_255(Int(p1[o1 + i]), k)
                dst[o + 2] = mul_div_255(Int(p2[o2 + i]), k)
        else:
            for i in range(start, w):
                var k = Int(p3[o3 + i])
                var o = doff + i * 4
                dst[o] = mul_div_255(Int(p0[o0 + i]), k)
                dst[o + 1] = mul_div_255(Int(p1[o1 + i]), k)
                dst[o + 2] = mul_div_255(Int(p2[o2 + i]), k)
                dst[o + 3] = 255
    else:  # Ycck
        for i in range(start, w):
            var t = ycbcr_to_rgb(Int(p0[o0 + i]), Int(p1[o1 + i]), Int(p2[o2 + i]))
            var k = Int(p3[o3 + i])
            if format == OutputFormat.Raw:
                var o = doff + i * 4
                dst[o] = UInt8(255 - t[0])
                dst[o + 1] = UInt8(255 - t[1])
                dst[o + 2] = UInt8(255 - t[2])
                dst[o + 3] = UInt8(k)
            elif format == OutputFormat.Rgb8:
                var o = doff + i * 3
                dst[o] = mul_div_255(255 - t[0], k)
                dst[o + 1] = mul_div_255(255 - t[1], k)
                dst[o + 2] = mul_div_255(255 - t[2], k)
            else:
                var o = doff + i * 4
                dst[o] = mul_div_255(255 - t[0], k)
                dst[o + 1] = mul_div_255(255 - t[1], k)
                dst[o + 2] = mul_div_255(255 - t[2], k)
                dst[o + 3] = 255


def vertical_pair_integer(y: Int, ratio_y: Int, comp_h: Int) -> Tuple[Int, Int]:
    """Returns `(cy, near_cy)` in `0..comp_h` for vertical integer upsampling ratio `ratio_y`."""
    var last = comp_h - 1
    var cy = min(y // ratio_y, last)
    if ratio_y <= 1:
        return (cy, cy)
    var phase = y % ratio_y
    var near: Int
    if phase * 2 < ratio_y:
        near = max(cy - 1, 0)
    else:
        near = min(cy + 1, last)
    return (cy, near)


def upsample_h2_nearest(cur: List[UInt8], co: Int, comp_w: Int, w: Int, mut out: List[UInt8]):
    var last = comp_w - 1
    var pairs = w // 2
    for i in range(pairs):
        var v = cur[co + min(i, last)]
        out[i * 2] = v
        out[i * 2 + 1] = v
    if w & 1 == 1:
        out[w - 1] = cur[co + min(pairs, last)]


def upsample_hx_nearest(cur: List[UInt8], co: Int, comp_w: Int, w: Int, rx: Int, mut out: List[UInt8]):
    var last = comp_w - 1
    for x in range(w):
        out[x] = cur[co + min(x // rx, last)]


def upsample_h2v1_fancy(cur: List[UInt8], co: Int, comp_w: Int, w: Int, mut out: List[UInt8]):
    """libjpeg `h2v1_fancy_upsample` (3:1 horizontal filter)."""
    if comp_w == 1:
        for i in range(w):
            out[i] = cur[co]
        return
    out[0] = cur[co]
    if w > 1:
        out[1] = UInt8((Int(cur[co]) * 3 + Int(cur[co + 1]) + 2) >> 2)
    for i in range(1, comp_w - 1):
        var x = i * 2
        if x >= w:
            return
        var c3 = Int(cur[co + i]) * 3
        out[x] = UInt8((c3 + Int(cur[co + i - 1]) + 1) >> 2)
        if x + 1 < w:
            out[x + 1] = UInt8((c3 + Int(cur[co + i + 1]) + 2) >> 2)
    var last = comp_w - 1
    var x = last * 2
    if x < w:
        out[x] = UInt8((Int(cur[co + last]) * 3 + Int(cur[co + last - 1]) + 1) >> 2)
    if x + 1 < w:
        out[x + 1] = cur[co + last]


def upsample_h1v2_fancy(
    cur: List[UInt8], co: Int, near: List[UInt8], no: Int, w: Int, is_odd: Bool, mut out: List[UInt8]
):
    var bias = 2 if is_odd else 1
    for x in range(w):
        out[x] = UInt8((Int(cur[co + x]) * 3 + Int(near[no + x]) + bias) >> 2)


def upsample_h2v2_fancy(
    cur: List[UInt8], co: Int, near: List[UInt8], no: Int, comp_w: Int, w: Int, mut out: List[UInt8]
):
    """libjpeg `h2v2_fancy_upsample` (9:3:3:1)."""
    var v0 = Int(cur[co]) * 3 + Int(near[no])
    if comp_w == 1:
        var px = UInt8((v0 * 4 + 8) >> 4)
        for i in range(w):
            out[i] = px
        return
    var last_sum = v0
    var this_sum = Int(cur[co + 1]) * 3 + Int(near[no + 1])
    out[0] = UInt8((v0 * 4 + 8) >> 4)
    if w > 1:
        out[1] = UInt8((v0 * 3 + this_sum + 7) >> 4)
    for i in range(1, comp_w - 1):
        var next_sum = Int(cur[co + i + 1]) * 3 + Int(near[no + i + 1])
        var x = i * 2
        if x >= w:
            return
        out[x] = UInt8((this_sum * 3 + last_sum + 8) >> 4)
        if x + 1 < w:
            out[x + 1] = UInt8((this_sum * 3 + next_sum + 7) >> 4)
        last_sum = this_sum
        this_sum = next_sum
    var x = (comp_w - 1) * 2
    if x < w:
        out[x] = UInt8((this_sum * 3 + last_sum + 8) >> 4)
    if x + 1 < w:
        out[x + 1] = UInt8((this_sum * 4 + 7) >> 4)


@always_inline
def recip_u32(d: Int) -> Int:
    """`ceil(2^32 / d)` (Rust `RECIP_U32` table)."""
    return ((1 << 32) + d - 1) // d


@always_inline
def step_frac(mut i0: Int, mut frac: Int, den: Int):
    while frac >= den:
        frac -= den
        i0 += 1


def upsample_integer_general_fancy(
    cur: List[UInt8],
    co: Int,
    near: List[UInt8],
    no: Int,
    comp_w: Int,
    w: Int,
    rx: Int,
    ry: Int,
    y: Int,
    mut out: List[UInt8],
):
    """Half-pixel-centered bilinear upsampling for integer ratios `(rx, ry)`."""
    var den_y = 2 * ry
    var w_near = 0
    if ry > 1:
        var phase = y % ry
        var a = 2 * phase + 1
        w_near = a - ry if a >= ry else ry - a
    var w_cur = den_y - w_near

    var last_x = comp_w - 1
    var den_x = 2 * rx
    var denom = den_y * den_x
    var half = denom // 2
    var recip = recip_u32(denom)
    var v0 = Int(cur[co]) * w_cur + Int(near[no]) * w_near
    var left_px = UInt8((((v0 * den_x) + half) * recip) >> 32)
    var num = 1 - rx
    var x = 0
    while x < w and num <= 0:
        out[x] = left_px
        num += 2
        x += 1
    if x < w:
        var i0 = 0
        var frac = num
        step_frac(i0, frac, den_x)
        for xi in range(x, w):
            var x0 = min(i0, last_x)
            var x1 = min(i0 + 1, last_x)
            var vs0 = Int(cur[co + x0]) * w_cur + Int(near[no + x0]) * w_near
            var vs1 = Int(cur[co + x1]) * w_cur + Int(near[no + x1]) * w_near
            var acc = vs0 * (den_x - frac) + vs1 * frac
            out[xi] = UInt8(((acc + half) * recip) >> 32)
            frac += 2
            step_frac(i0, frac, den_x)


def upsample_row_integer(
    cur: List[UInt8],
    co: Int,
    near: List[UInt8],
    no: Int,
    comp_w: Int,
    w: Int,
    ratio_x: Int,
    ratio_y: Int,
    y: Int,
    filter: UpsampleFilter,
    mut out: List[UInt8],
):
    """Upsamples one component row with integer ratios into `out[..w]`."""
    if ratio_x == 1 and ratio_y == 1:
        for i in range(w):
            out[i] = cur[co + i]
    elif filter == UpsampleFilter.Nearest:
        if ratio_x == 1:
            for i in range(w):
                out[i] = cur[co + i]
        elif ratio_x == 2:
            upsample_h2_nearest(cur, co, comp_w, w, out)
        else:
            upsample_hx_nearest(cur, co, comp_w, w, ratio_x, out)
    elif ratio_x == 2 and ratio_y == 1:
        upsample_h2v1_fancy(cur, co, comp_w, w, out)
    elif ratio_x == 1 and ratio_y == 2:
        upsample_h1v2_fancy(cur, co, near, no, w, y & 1 == 1, out)
    elif ratio_x == 2 and ratio_y == 2:
        upsample_h2v2_fancy(cur, co, near, no, comp_w, w, out)
    else:
        upsample_integer_general_fancy(cur, co, near, no, comp_w, w, ratio_x, ratio_y, y, out)


def general_vertical_tap(
    y: Int, v_samp: Int, max_v: Int, comp_h: Int, filter: UpsampleFilter
) -> Tuple[Int, Int, Int]:
    """Returns `(y0, y1, fy)` for general-ratio resampling of output row `y`."""
    var last_y = comp_h - 1
    if filter == UpsampleFilter.Nearest:
        var sy = min(y * v_samp // max_v, last_y)
        return (sy, sy, 0)
    var den_y = 2 * max_v
    var num_y = (2 * y + 1) * v_samp - max_v
    if num_y <= 0:
        return (0, 0, 0)
    var i0 = num_y // den_y
    return (min(i0, last_y), min(i0 + 1, last_y), num_y % den_y)


def sample_general_row(
    r0: List[UInt8],
    o0: Int,
    r1: List[UInt8],
    o1: Int,
    fy: Int,
    comp_w: Int,
    h_samp: Int,
    max_h: Int,
    max_v: Int,
    w: Int,
    filter: UpsampleFilter,
    mut out: List[UInt8],
):
    """Samples one output row from two component rows for non-dividing sampling factors."""
    var last_x = comp_w - 1
    if filter == UpsampleFilter.Nearest:
        var i0 = 0
        var rem = 0
        for x in range(w):
            out[x] = r0[o0 + min(i0, last_x)]
            rem += h_samp
            step_frac(i0, rem, max_h)
        return

    var den_x = 2 * max_h
    var step_x = 2 * h_samp
    var den_y = 2 * max_v
    var wy0 = den_y - fy
    var denom = den_x * den_y
    var half = denom // 2
    var recip = recip_u32(denom)
    var left_v = Int(r0[o0]) * wy0 + Int(r1[o1]) * fy
    var left_px = UInt8((((left_v * den_x) + half) * recip) >> 32)
    var num_x = h_samp - max_h
    var x = 0
    while x < w and num_x <= 0:
        out[x] = left_px
        num_x += step_x
        x += 1
    if x < w:
        var i0 = 0
        var frac = num_x
        step_frac(i0, frac, den_x)
        for xi in range(x, w):
            var x0 = min(i0, last_x)
            var x1 = min(i0 + 1, last_x)
            var wx0 = den_x - frac
            var fx = frac
            var top = Int(r0[o0 + x0]) * wx0 + Int(r0[o0 + x1]) * fx
            var bot = Int(r1[o1 + x0]) * wx0 + Int(r1[o1 + x1]) * fx
            out[xi] = UInt8(((top * wy0 + bot * fy + half) * recip) >> 32)
            frac += step_x
            step_frac(i0, frac, den_x)
