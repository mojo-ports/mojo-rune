# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8l/transform.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""VP8L inverse transforms. A pixel is a `UInt32` packed as `r | g << 8 | b << 16 | a << 24`
(the little-endian load of Rust's `[r, g, b, a]`). The 2-pixel and 4-pixel SIMD-in-a-word helpers are
replaced by their scalar equivalents (same results)."""

comptime OPAQUE_BLACK: UInt32 = 0xFF000000

comptime TRANSFORM_PREDICTOR: Int = 0
comptime TRANSFORM_CROSS_COLOR: Int = 1
comptime TRANSFORM_SUBTRACT_GREEN: Int = 2
comptime TRANSFORM_COLOR_INDEXING: Int = 3


struct Transform(Copyable):
    var kind: Int
    var width: Int  # Predictor, CrossColor, SubtractGreen
    var size_bits: Int
    var block_w: Int
    var data: List[UInt32]  # Predictor, CrossColor
    var unpacked_width: Int  # ColorIndexing
    var packed_width: Int
    var width_bits: Int
    var palette: List[UInt32]

    def __init__(out self, kind: Int):
        self.kind = kind
        self.width = 0
        self.size_bits = 0
        self.block_w = 0
        self.data = List[UInt32]()
        self.unpacked_width = 0
        self.packed_width = 0
        self.width_bits = 0
        self.palette = List[UInt32]()

    def apply_inverse(self, mut pixels: List[UInt32], height: Int) raises:
        if self.kind == TRANSFORM_PREDICTOR:
            inverse_predictor(
                pixels, self.width, height, self.size_bits, self.block_w, self.data
            )
        elif self.kind == TRANSFORM_CROSS_COLOR:
            inverse_cross_color(
                pixels, self.width, height, self.size_bits, self.block_w, self.data
            )
        elif self.kind == TRANSFORM_SUBTRACT_GREEN:
            inverse_subtract_green(pixels, self.width * height)
        else:
            inverse_color_indexing(
                pixels,
                self.unpacked_width,
                self.packed_width,
                height,
                self.width_bits,
                self.palette,
            )


@always_inline
def subsample_size(size: Int, bits: Int) -> Int:
    var add = (1 << bits) - 1
    return ((size + add) & 0xFFFFFFFF) >> bits


@always_inline
def add_pixels(a: UInt32, b: UInt32) -> UInt32:
    var hi = (a & 0xFF00FF00) + (b & 0xFF00FF00)
    var lo = (a & 0x00FF00FF) + (b & 0x00FF00FF)
    return (hi & 0xFF00FF00) | (lo & 0x00FF00FF)


@always_inline
def average2(a: UInt32, b: UInt32) -> UInt32:
    return (((a ^ b) & 0xFEFEFEFE) >> 1) + (a & b)


@always_inline
def chan(p: UInt32, i: Int) -> Int:
    return Int((p >> UInt32(8 * i)) & 0xFF)


@always_inline
def clamp_u8(v: Int) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


@always_inline
def abs_i(v: Int) -> Int:
    if v < 0:
        return -v
    return v


def select_predictor(left: UInt32, top: UInt32, top_left: UInt32) -> UInt32:
    var pa_minus_pb = 0
    for i in range(4):
        var l = chan(left, i)
        var t = chan(top, i)
        var tl = chan(top_left, i)
        pa_minus_pb += abs_i(t - tl) - abs_i(l - tl)
    if pa_minus_pb < 0:
        return left
    return top


def clamp_add_subtract_full(left: UInt32, top: UInt32, top_left: UInt32) -> UInt32:
    var out: UInt32 = 0
    for i in range(4):
        var v = clamp_u8(chan(left, i) + chan(top, i) - chan(top_left, i))
        out |= UInt32(v) << UInt32(8 * i)
    return out


@always_inline
def trunc_half(d: Int) -> Int:
    """`d / 2` with Rust's truncation toward zero."""
    if d < 0:
        return -((-d) >> 1)
    return d >> 1


def clamp_add_subtract_half(a: UInt32, b: UInt32) -> UInt32:
    var out: UInt32 = 0
    for i in range(4):
        var ca = chan(a, i)
        var cb = chan(b, i)
        var v = clamp_u8(ca + trunc_half(ca - cb))
        out |= UInt32(v) << UInt32(8 * i)
    return out


@always_inline
def s8(v: Int) -> Int:
    """Reinterpret a byte as i8."""
    if v >= 128:
        return v - 256
    return v


@always_inline
def color_transform_delta(t: Int, c: Int) -> Int:
    return ((t * c) >> 5) & 0xFF


@always_inline
def tile_end(bx: Int, size_bits: Int, width: Int) -> Int:
    if size_bits >= 64 or bx >= (width >> size_bits):
        return width
    return (bx + 1) << size_bits


def inverse_predictor(
    mut pixels: List[UInt32],
    width: Int,
    height: Int,
    size_bits: Int,
    block_w: Int,
    data: List[UInt32],
) raises:
    if width == 0 or height == 0:
        return
    pixels[0] = add_pixels(pixels[0], OPAQUE_BLACK)
    for x in range(1, width):
        pixels[x] = add_pixels(pixels[x], pixels[x - 1])
    var last = width - 1
    for y in range(1, height):
        var row = y * width
        var top = row - width
        var wrap_tr = add_pixels(pixels[row], pixels[top])
        pixels[row] = wrap_tr
        if width == 1:
            continue
        var mode_row = (y >> size_bits) * block_w
        var x0 = 1
        while x0 < width:
            var bx = x0 >> size_bits
            var x1 = tile_end(bx, size_bits, width)
            var mode = chan(data[mode_row + bx], 1)
            var body_end = x1 if x1 < last else last
            if mode == 0:
                for x in range(x0, x1):
                    pixels[row + x] = add_pixels(pixels[row + x], OPAQUE_BLACK)
            elif mode == 1:
                var left = pixels[row + x0 - 1]
                for x in range(x0, x1):
                    left = add_pixels(pixels[row + x], left)
                    pixels[row + x] = left
            elif mode == 2:
                for x in range(x0, x1):
                    pixels[row + x] = add_pixels(pixels[row + x], pixels[top + x])
            elif mode == 3:
                for x in range(x0, body_end):
                    pixels[row + x] = add_pixels(pixels[row + x], pixels[top + x + 1])
                if x1 == width:
                    pixels[row + last] = add_pixels(pixels[row + last], wrap_tr)
            elif mode == 4:
                for x in range(x0, x1):
                    pixels[row + x] = add_pixels(pixels[row + x], pixels[top + x - 1])
            elif mode == 5:
                var left = pixels[row + x0 - 1]
                for x in range(x0, body_end):
                    left = add_pixels(
                        pixels[row + x],
                        average2(average2(left, pixels[top + x + 1]), pixels[top + x]),
                    )
                    pixels[row + x] = left
                if x1 == width:
                    pixels[row + last] = add_pixels(
                        pixels[row + last],
                        average2(average2(left, wrap_tr), pixels[top + last]),
                    )
            elif mode == 6:
                var left = pixels[row + x0 - 1]
                for x in range(x0, x1):
                    left = add_pixels(pixels[row + x], average2(left, pixels[top + x - 1]))
                    pixels[row + x] = left
            elif mode == 7:
                var left = pixels[row + x0 - 1]
                for x in range(x0, x1):
                    left = add_pixels(pixels[row + x], average2(left, pixels[top + x]))
                    pixels[row + x] = left
            elif mode == 8:
                for x in range(x0, x1):
                    pixels[row + x] = add_pixels(
                        pixels[row + x], average2(pixels[top + x - 1], pixels[top + x])
                    )
            elif mode == 9:
                for x in range(x0, body_end):
                    pixels[row + x] = add_pixels(
                        pixels[row + x], average2(pixels[top + x], pixels[top + x + 1])
                    )
                if x1 == width:
                    pixels[row + last] = add_pixels(
                        pixels[row + last], average2(pixels[top + last], wrap_tr)
                    )
            elif mode == 10:
                var left = pixels[row + x0 - 1]
                var top_left = pixels[top + x0 - 1]
                for x in range(x0, body_end):
                    var t = pixels[top + x]
                    left = add_pixels(
                        pixels[row + x],
                        average2(
                            average2(left, top_left),
                            average2(t, pixels[top + x + 1]),
                        ),
                    )
                    pixels[row + x] = left
                    top_left = t
                if x1 == width:
                    var pred = average2(
                        average2(left, top_left),
                        average2(pixels[top + last], wrap_tr),
                    )
                    pixels[row + last] = add_pixels(pixels[row + last], pred)
            elif mode == 11:
                var left = pixels[row + x0 - 1]
                var top_left = pixels[top + x0 - 1]
                for x in range(x0, x1):
                    var t = pixels[top + x]
                    left = add_pixels(pixels[row + x], select_predictor(left, t, top_left))
                    pixels[row + x] = left
                    top_left = t
            elif mode == 12:
                var left = pixels[row + x0 - 1]
                var top_left = pixels[top + x0 - 1]
                for x in range(x0, x1):
                    var t = pixels[top + x]
                    left = add_pixels(
                        pixels[row + x], clamp_add_subtract_full(left, t, top_left)
                    )
                    pixels[row + x] = left
                    top_left = t
            elif mode == 13:
                var left = pixels[row + x0 - 1]
                var top_left = pixels[top + x0 - 1]
                for x in range(x0, x1):
                    var t = pixels[top + x]
                    left = add_pixels(
                        pixels[row + x],
                        clamp_add_subtract_half(average2(left, t), top_left),
                    )
                    pixels[row + x] = left
                    top_left = t
            else:
                raise Error("InvalidBitstream")
            x0 = x1


def inverse_cross_color(
    mut pixels: List[UInt32],
    width: Int,
    height: Int,
    size_bits: Int,
    block_w: Int,
    data: List[UInt32],
):
    if width == 0 or height == 0:
        return
    for y in range(height):
        var rowbase = y * width
        var tile_row = (y >> size_bits) * block_w
        var x0 = 0
        while x0 < width:
            var bx = x0 >> size_bits
            var x1 = tile_end(bx, size_bits, width)
            var cte = data[tile_row + bx]
            if (cte & 0x00FFFFFF) == 0:
                x0 = x1
                continue
            var g_to_r = s8(chan(cte, 2))
            var g_to_b = s8(chan(cte, 1))
            var r_to_b = s8(chan(cte, 0))
            for x in range(x0, x1):
                var px = pixels[rowbase + x]
                var gs = s8(chan(px, 1))
                var r = (chan(px, 0) + color_transform_delta(g_to_r, gs)) & 0xFF
                var b = chan(px, 2) + color_transform_delta(g_to_b, gs)
                if r_to_b != 0:
                    b += color_transform_delta(r_to_b, s8(r))
                b &= 0xFF
                pixels[rowbase + x] = (
                    (px & 0xFF00FF00) | UInt32(r) | (UInt32(b) << 16)
                )
            x0 = x1


def inverse_subtract_green(mut pixels: List[UInt32], count: Int):
    for i in range(count):
        var px = pixels[i]
        var g = (px >> 8) & 0xFF
        var rb = ((px & 0x00FF00FF) + (g | (g << 16))) & 0x00FF00FF
        pixels[i] = (px & 0xFF00FF00) | rb


def inverse_color_indexing(
    mut pixels: List[UInt32],
    unpacked_width: Int,
    packed_width: Int,
    height: Int,
    width_bits: Int,
    palette: List[UInt32],
):
    if unpacked_width == 0 or height == 0:
        return
    var lut = List[UInt32](length=256, fill=0)
    var pal_len = len(palette)
    if pal_len > 256:
        pal_len = 256
    for i in range(pal_len):
        lut[i] = palette[i]

    if width_bits == 0:
        for i in range(unpacked_width * height):
            pixels[i] = lut[chan(pixels[i], 1)]
        return
    var bpp = 8 >> width_bits
    var mask = (1 << bpp) - 1
    var sub_mask = (1 << width_bits) - 1
    for yy in range(height):
        var y = height - 1 - yy
        var dst_row = y * unpacked_width
        var src_row = y * packed_width
        for xx in range(unpacked_width):
            var x = unpacked_width - 1 - xx
            var packed = chan(pixels[src_row + (x >> width_bits)], 1)
            var shift = (x & sub_mask) * bpp
            pixels[dst_row + x] = lut[(packed >> shift) & mask]
