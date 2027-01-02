# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/pixmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Premultiplied sRGB RGBA8 pixel buffer, straight-alpha conversion, blend modes, and bilinear
image compositing. Pixels are 4 consecutive bytes in a flat List[UInt8], row-major."""

from std.math import floor, sqrt, trunc

from rune_motion.oklab import srgb_decode, srgb_encode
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

comptime Rgba = SIMD[DType.uint8, 4]
comptime LUT_STEPS: Int = 4096
comptime _MAX_INT: Int = 0x7FFF_FFFF_FFFF_FFFF


def round_half_away(x: Float32) -> Float32:
    """Rust f32::round: nearest integer, ties away from zero (std.math.round ties to even)."""
    var t = trunc(x)
    var d = x - t
    if d >= 0.5:
        return t + 1.0
    if d <= -0.5:
        return t - 1.0
    return t


def round_half_away64(x: Float64) -> Float64:
    """Rust f64::round: nearest integer, ties away from zero."""
    var t = trunc(x)
    var d = x - t
    if d >= 0.5:
        return t + 1.0
    if d <= -0.5:
        return t - 1.0
    return t


def mul255(a: Int, b: Int) -> Int:
    """Rust mul255: round_half_away(a * b / 255) for 8-bit a and b (b up to 255)."""
    return (a * b + 127) // 255


def premul_rgba(r: Int, g: Int, b: Int, a: Int) -> Rgba:
    """Premultiplies straight RGBA8 [r, g, b, a] into premultiplied RGBA8."""
    if a == 255:
        return Rgba(UInt8(r), UInt8(g), UInt8(b), 255)
    if a == 0:
        return Rgba(0, 0, 0, 0)
    return Rgba(UInt8(mul255(r, a)), UInt8(mul255(g, a)), UInt8(mul255(b, a)), UInt8(a))


def scale_premul(p: Rgba, cov: Int) -> Rgba:
    """Scales a premultiplied pixel by an 8-bit coverage/alpha factor."""
    if cov == 255:
        return p
    if cov == 0:
        return Rgba(0, 0, 0, 0)
    return Rgba(
        UInt8(mul255(Int(p[0]), cov)),
        UInt8(mul255(Int(p[1]), cov)),
        UInt8(mul255(Int(p[2]), cov)),
        UInt8(mul255(Int(p[3]), cov)),
    )


def src_over_pixel(mut dst: List[UInt8], off: Int, src: Rgba):
    """SrcOver compositing of premultiplied `src` onto the premultiplied pixel at dst[off..off+4]."""
    var sa = Int(src[3])
    if sa == 0:
        return
    if sa == 255 or dst[off + 3] == 0:
        dst[off] = src[0]
        dst[off + 1] = src[1]
        dst[off + 2] = src[2]
        dst[off + 3] = src[3]
        return
    var inv = 255 - sa
    dst[off] = UInt8(min(Int(src[0]) + mul255(Int(dst[off]), inv), 255))
    dst[off + 1] = UInt8(min(Int(src[1]) + mul255(Int(dst[off + 1]), inv), 255))
    dst[off + 2] = UInt8(min(Int(src[2]) + mul255(Int(dst[off + 2]), inv), 255))
    dst[off + 3] = UInt8(min(sa + mul255(Int(dst[off + 3]), inv), 255))


def _norm_255(i: Int) -> Float32:
    if i == 0:
        return 0.0
    return Float32(i) / Float32(255.0)


def _inv_alpha(i: Int) -> Float32:
    if i == 0:
        return 0.0
    # 1.0 / (i / 255.0), not 255.0 / i, to stay bit-exact with the upstream table.
    return Float32(1.0) / (Float32(i) / Float32(255.0))


def _hard_light(cb: Float32, cs: Float32) -> Float32:
    if cs <= 0.5:
        return cb * (2.0 * cs)
    var s = 2.0 * cs - 1.0
    return cb + s - cb * s


def _blend_channel(cb: Float32, cs: Float32, mode: Int) -> Float32:
    if mode == BM_NORMAL:
        return cs
    if mode == BM_MULTIPLY:
        return cb * cs
    if mode == BM_SCREEN:
        return cb + cs - cb * cs
    if mode == BM_OVERLAY:
        return _hard_light(cs, cb)
    if mode == BM_DARKEN:
        return min(cb, cs)
    if mode == BM_LIGHTEN:
        return max(cb, cs)
    if mode == BM_COLOR_DODGE:
        if cb <= 0.0:
            return 0.0
        if cs >= 1.0:
            return 1.0
        return min(cb / (1.0 - cs), 1.0)
    if mode == BM_COLOR_BURN:
        if cb >= 1.0:
            return 1.0
        if cs <= 0.0:
            return 0.0
        return 1.0 - min((1.0 - cb) / cs, 1.0)
    if mode == BM_HARD_LIGHT:
        return _hard_light(cb, cs)
    if mode == BM_SOFT_LIGHT:
        if cs <= 0.5:
            return cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb)
        var d: Float32
        if cb <= 0.25:
            d = ((16.0 * cb - 12.0) * cb + 4.0) * cb
        else:
            d = sqrt(cb)
        return cb + (2.0 * cs - 1.0) * (d - cb)
    if mode == BM_DIFFERENCE:
        return abs(cb - cs)
    # BM_EXCLUSION
    return cb + cs - 2.0 * cb * cs


def _clamp01(x: Float32) -> Float32:
    return min(max(x, 0.0), 1.0)


def _round_u8(x: Float32) -> UInt8:
    """Rust `(x).round() as u8` for x already clamped into [0, 255]."""
    return UInt8(Int(round_half_away(x)))


def blend_mode_pixel(mut dst: List[UInt8], off: Int, src: Rgba, mode: Int):
    """Porter-Duff + W3C Compositing and Blending Level 1 separable blend modes on premultiplied RGBA8."""
    var s_a = Int(src[3])
    if s_a == 0:
        return
    var d_a = Int(dst[off + 3])
    if d_a == 0:
        dst[off] = src[0]
        dst[off + 1] = src[1]
        dst[off + 2] = src[2]
        dst[off + 3] = UInt8(s_a)
        return
    if s_a == 255 and d_a == 255:
        for c in range(3):
            var b = _blend_channel(_norm_255(Int(dst[off + c])), _norm_255(Int(src[c])), mode)
            dst[off + c] = _round_u8(_clamp01(b) * 255.0)
        dst[off + 3] = 255
        return
    var sa = _norm_255(s_a)
    var da = _norm_255(d_a)
    var out_a = sa + da - sa * da
    var inv_sa = _inv_alpha(s_a)
    var inv_da = _inv_alpha(d_a)
    var one_minus_da = 1.0 - da
    var one_minus_sa = 1.0 - sa
    var sa_da = sa * da
    for c in range(3):
        var sp = _norm_255(Int(src[c]))
        var dp = _norm_255(Int(dst[off + c]))
        var cs = _clamp01(sp * inv_sa)
        var cd = _clamp01(dp * inv_da)
        var b = _blend_channel(cd, cs, mode)
        var out_p = one_minus_da * sp + one_minus_sa * dp + sa_da * b
        dst[off + c] = _round_u8(min(max(out_p, 0.0), out_a) * 255.0)
    dst[off + 3] = _round_u8(_clamp01(out_a) * 255.0)


def _unpremul_recip_q16(a: Int) -> Int:
    """Q16 ceiling reciprocal ceil(255 * 2^16 / a); 0 for a == 0 (unused)."""
    if a == 0:
        return 0
    var num = 255 << 16
    return (num + a - 1) // a


def _unpremul_u8(c: Int, recip: Int) -> Int:
    var v = (c * recip + 32_768) >> 16
    if v > 255:
        return 255
    return v


struct LinearSrgbLut(Copyable, Movable):
    """sRGB decode/encode tables (Rust LinearSrgbLut), built once per conversion call."""

    var decode_u16: List[Int]
    var up_u16: List[Int]
    var coarse_u16: List[Int]

    def __init__(out self):
        self.decode_u16 = List[Int]()
        for i in range(256):
            var v = srgb_decode(Float32(i) / Float32(255.0)) * 65535.0
            self.decode_u16.append(Int(round_half_away(v)))
        self.up_u16 = List[Int]()
        for _ in range(256):
            self.up_u16.append(65535)
        for k in range(255):
            var up = srgb_decode((Float32(k) + 0.5) / Float32(255.0))
            var t = Int(floor(up * 65535.0))
            t = min(max(t, 0), 65535)
            while t < 65535:
                var e = Int(round_half_away(_clamp01(srgb_encode(Float32(t) / Float32(65535.0))) * 255.0))
                if e > k:
                    break
                t += 1
            self.up_u16[k] = t
        self.coarse_u16 = List[Int]()
        for b in range(LUT_STEPS):
            var low = b << 4
            var cnt = 0
            for j in range(256):
                if self.up_u16[j] <= low:
                    cnt += 1
            self.coarse_u16.append(min(cnt, 254))

    def encode_u16(self, v0: Int, a: Int) -> Int:
        var v = min(v0, a * 257)
        var b = self.coarse_u16[v >> 4]
        return b + (1 if v >= self.up_u16[b] else 0)


def _linear_premul_pixel(
    src: List[UInt8], s_off: Int, mut dst: List[UInt8], d_off: Int, lut: LinearSrgbLut
) -> Bool:
    """Converts one sRGB-premultiplied pixel to linear-light premultiplied; returns has_alpha."""
    var a = Int(src[s_off + 3])
    if a == 255:
        for c in range(4):
            dst[d_off + c] = src[s_off + c]
        return False
    if a == 0:
        for c in range(4):
            dst[d_off + c] = 0
        return True
    var recip = _unpremul_recip_q16(a)
    for c in range(3):
        var straight = _unpremul_u8(Int(src[s_off + c]), recip)
        var lin = (lut.decode_u16[straight] * a + 127) // 255
        dst[d_off + c] = UInt8(lut.encode_u16(lin, a))
    dst[d_off + 3] = UInt8(a)
    return True


def _unpremul_pixel(mut bytes: List[UInt8], off: Int):
    var a = Int(bytes[off + 3])
    if a == 255:
        return
    if a == 0:
        for c in range(4):
            bytes[off + c] = 0
        return
    var recip = _unpremul_recip_q16(a)
    for c in range(3):
        bytes[off + c] = UInt8(_unpremul_u8(Int(bytes[off + c]), recip))


struct Pixmap(Copyable, Movable):
    """Premultiplied RGBA8 pixel surface (`width * height * 4` bytes, row-major)."""

    var width: UInt32
    var height: UInt32
    var data: List[UInt8]

    def __init__(out self, width: UInt32, height: UInt32, var data: List[UInt8]):
        self.width = width
        self.height = height
        self.data = data^

    @staticmethod
    def _expected_len(width: UInt32, height: UInt32) -> Optional[Int]:
        if width == 0 or height == 0:
            return None
        var w = Int(width)
        var h = Int(height)
        if w > _MAX_INT // 4 // h:
            return None
        return w * h * 4

    @staticmethod
    def new(width: UInt32, height: UInt32) -> Optional[Pixmap]:
        """Allocates a transparent width x height premultiplied RGBA8 pixmap."""
        var exp = Pixmap._expected_len(width, height)
        if not exp:
            return None
        var data = List[UInt8](length=exp.value(), fill=UInt8(0))
        return Optional(Pixmap(width, height, data^))

    @staticmethod
    def from_straight_rgba(width: UInt32, height: UInt32, straight: List[UInt8]) -> Optional[Pixmap]:
        """Creates a premultiplied pixmap from straight-alpha RGBA8 bytes."""
        var exp = Pixmap._expected_len(width, height)
        if not exp:
            return None
        if len(straight) != exp.value():
            return None
        var data = List[UInt8](length=exp.value(), fill=UInt8(0))
        var i = 0
        while i < exp.value():
            var a = Int(straight[i + 3])
            if a == 255:
                for c in range(4):
                    data[i + c] = straight[i + c]
            elif a == 0:
                pass
            else:
                for c in range(3):
                    data[i + c] = UInt8(mul255(Int(straight[i + c]), a))
                data[i + 3] = straight[i + 3]
            i += 4
        return Optional(Pixmap(width, height, data^))

    @staticmethod
    def from_premul_vec(width: UInt32, height: UInt32, var data: List[UInt8]) -> Optional[Pixmap]:
        """Creates a premultiplied pixmap directly from already-premultiplied RGBA8 bytes."""
        var exp = Pixmap._expected_len(width, height)
        if not exp:
            return None
        if len(data) != exp.value():
            return None
        return Optional(Pixmap(width, height, data^))

    def clear(mut self):
        """Clears all pixels to transparent black."""
        for i in range(len(self.data)):
            self.data[i] = 0

    def to_straight_rgba(self) -> List[UInt8]:
        """Converts premultiplied RGBA8 pixels into straight-alpha RGBA8 bytes."""
        var out = self.data.copy()
        var i = 0
        while i < len(out):
            _unpremul_pixel(out, i)
            i += 4
        return out^

    def into_straight_rgba(self) -> List[UInt8]:
        """Consumes the pixmap and converts its pixels to straight-alpha RGBA8 in place."""
        var out = self.data.copy()
        var i = 0
        while i < len(out):
            _unpremul_pixel(out, i)
            i += 4
        return out^

    def to_linear_premul_into(self, mut dst: List[UInt8]) -> Bool:
        """Converts sRGB-premultiplied pixels into linear-light premultiplied sRGB-encoded RGBA8 in
        `dst` across the overlapping whole-pixel prefix. Returns true if any pixel has alpha < 255."""
        var lut = LinearSrgbLut()
        var has_alpha = False
        var n = min(len(dst), len(self.data)) // 4
        for p in range(n):
            if _linear_premul_pixel(self.data, p * 4, dst, p * 4, lut):
                has_alpha = True
        return has_alpha

    def into_linear_premul(self) -> Tuple[List[UInt8], Bool]:
        """Converts sRGB-premultiplied pixels to linear-light premultiplied sRGB-encoded RGBA8 in
        place, returning (bytes, has_alpha)."""
        var lut = LinearSrgbLut()
        var has_alpha = False
        var out = self.data.copy()
        var n = len(out) // 4
        for p in range(n):
            var a = Int(out[p * 4 + 3])
            if a == 255:
                continue
            has_alpha = True
            if a == 0:
                for c in range(4):
                    out[p * 4 + c] = 0
                continue
            var recip = _unpremul_recip_q16(a)
            for c in range(3):
                var straight = _unpremul_u8(Int(out[p * 4 + c]), recip)
                var lin = (lut.decode_u16[straight] * a + 127) // 255
                out[p * 4 + c] = UInt8(lut.encode_u16(lin, a))
        return (out^, has_alpha)

    def blend_pixel_over(mut self, x: UInt32, y: UInt32, src: Rgba):
        """Composites premultiplied pixel `src` over pixel at (x, y) using SrcOver."""
        if x >= self.width or y >= self.height or src[3] == 0:
            return
        var idx = (Int(y) * Int(self.width) + Int(x)) * 4
        src_over_pixel(self.data, idx, src)

    def composite_pixmap(
        mut self, src: Pixmap, offset_x: Int32, offset_y: Int32, opacity: Float32, mode: Int
    ):
        """Composites `src` placed at (offset_x, offset_y) onto self with `opacity` and `mode`."""
        var alpha_scale = Int(round_half_away(min(max(opacity, 0.0), 1.0) * 255.0))
        if alpha_scale == 0:
            return
        var dw = Int(self.width)
        var dh = Int(self.height)
        var sw = Int(src.width)
        var sh = Int(src.height)
        var ox = Int(offset_x)
        var oy = Int(offset_y)

        var x0 = max(ox, 0)
        var y0 = max(oy, 0)
        var x1 = min(ox + sw, dw)
        var y1 = min(oy + sh, dh)
        if x0 >= x1 or y0 >= y1:
            return

        var dst_stride = dw * 4
        var src_stride = sw * 4
        var dx0_bytes = x0 * 4
        var sx0_bytes = (x0 - ox) * 4
        var dy0 = y0
        var sy0 = y0 - oy
        var rows = y1 - y0
        var span_px = x1 - x0

        for row in range(rows):
            var d_off = (dy0 + row) * dst_stride + dx0_bytes
            var s_off = (sy0 + row) * src_stride + sx0_bytes
            for p in range(span_px):
                var dp = d_off + p * 4
                var sp = s_off + p * 4
                var sv = Rgba(src.data[sp], src.data[sp + 1], src.data[sp + 2], src.data[sp + 3])
                if mode == BM_NORMAL:
                    if alpha_scale == 255:
                        if sv[3] == 255:
                            for c in range(4):
                                self.data[dp + c] = sv[c]
                        elif sv[3] != 0:
                            src_over_pixel(self.data, dp, sv)
                    else:
                        var scaled = _scale_nonzero_alpha(sv, alpha_scale)
                        if scaled[1]:
                            src_over_pixel(self.data, dp, scaled[0])
                else:
                    if alpha_scale == 255:
                        if sv[3] != 0:
                            blend_mode_pixel(self.data, dp, sv, mode)
                    else:
                        var scaled = _scale_nonzero_alpha(sv, alpha_scale)
                        if scaled[1]:
                            blend_mode_pixel(self.data, dp, scaled[0], mode)

    def apply_alpha_mask(mut self, mask: List[UInt8]):
        """Applies an alpha coverage mask (one byte per pixel) to every pixel."""
        var n = min(len(mask), len(self.data) // 4)
        for p in range(n):
            var m = Int(mask[p])
            var o = p * 4
            if m == 0:
                for c in range(4):
                    self.data[o + c] = 0
            elif m < 255:
                for c in range(4):
                    self.data[o + c] = UInt8(mul255(Int(self.data[o + c]), m))

    def _pixel_clamped(self, x: Int, y: Int) -> Rgba:
        var max_x = min(Int(self.width), 0x7FFF_FFFF) - 1
        var max_y = min(Int(self.height), 0x7FFF_FFFF) - 1
        var cx = min(max(x, 0), max_x)
        var cy = min(max(y, 0), max_y)
        var idx = (cy * Int(self.width) + cx) * 4
        return Rgba(self.data[idx], self.data[idx + 1], self.data[idx + 2], self.data[idx + 3])

    def sample_bilinear(self, x: Float32, y: Float32) -> Rgba:
        """Samples a premultiplied pixel by bilinear interpolation in pixel-center space."""
        if self.width == 0 or self.height == 0 or not (isfinite_f32(x) and isfinite_f32(y)):
            return Rgba(0, 0, 0, 0)
        var max_x = Float32(min(Int(self.width), 0x7FFF_FFFE))
        var max_y = Float32(min(Int(self.height), 0x7FFF_FFFE))
        var sx = min(max(x - 0.5, -1.0), max_x)
        var sy = min(max(y - 0.5, -1.0), max_y)
        var x0 = Int(floor(sx))
        var y0 = Int(floor(sy))
        var x1 = x0 + 1
        var y1 = y0 + 1
        var fx = _clamp01(sx - Float32(x0))
        var fy = _clamp01(sy - Float32(y0))
        var p00 = self._pixel_clamped(x0, y0)
        var p10 = self._pixel_clamped(x1, y0)
        var p01 = self._pixel_clamped(x0, y1)
        var p11 = self._pixel_clamped(x1, y1)
        var w00 = (1.0 - fx) * (1.0 - fy)
        var w10 = fx * (1.0 - fy)
        var w01 = (1.0 - fx) * fy
        var w11 = fx * fy
        var out = Rgba(0, 0, 0, 0)
        for c in range(4):
            var v = (
                Float32(p00[c]) * w00
                + Float32(p10[c]) * w10
                + Float32(p01[c]) * w01
                + Float32(p11[c]) * w11
            )
            out[c] = _round_u8(min(max(round_half_away(v), 0.0), 255.0))
        return out


def isfinite_f32(v: Float32) -> Bool:
    return v == v and abs(v) <= 3.4028234663852886e38


def _scale_nonzero_alpha(sp: Rgba, alpha_scale: Int) -> Tuple[Rgba, Bool]:
    """Rust scale_nonzero_alpha: (scaled pixel, True) or (zero, False) when it vanishes."""
    if sp[3] == 0:
        return (Rgba(0, 0, 0, 0), False)
    var sa = mul255(Int(sp[3]), alpha_scale)
    if sa == 0:
        return (Rgba(0, 0, 0, 0), False)
    return (
        Rgba(
            UInt8(mul255(Int(sp[0]), alpha_scale)),
            UInt8(mul255(Int(sp[1]), alpha_scale)),
            UInt8(mul255(Int(sp[2]), alpha_scale)),
            UInt8(sa),
        ),
        True,
    )
