# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/color.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Colour in linear sRGB with straight alpha. Authored in OKLCH, animated in Oklab.

Rust `[f32; 3]` / `[f32; 4]` are `SIMD[DType.float32, 4]` here (a 3-vector keeps lane 3 at 0).
`rune_motion::{srgb_decode, ...}` are in oklab.mojo (the motion port does not include them).
"""
from std.math import sin, cos, sqrt, isfinite, isnan, nan, inf
from std.memory import bitcast
from rune_motion.oklab import (
    linear_to_oklab,
    oklab_to_linear,
    premul_oklab_lanes,
    unpremul_oklab_lanes,
    srgb_decode,
    srgb_encode,
    clamp01,
)
from rune_motion.math import round_away

comptime V4 = SIMD[DType.float32, 4]
comptime PI_OVER_180: Float32 = Float32(3.14159274101257324) / Float32(180.0)

comptime GAMUT_MAP_JND: Float32 = 0.02
comptime GAMUT_MAP_EPSILON: Float32 = 0.0001
comptime GAMUT_MAP_MAX_CHROMA: Float32 = 1.0
comptime P3_IN_GAMUT_TOL: Float32 = 1e-6


@always_inline
def v3(a: Float32, b: Float32, c: Float32) -> V4:
    return V4(a, b, c, 0.0)


@always_inline
def to_radians(deg: Float32) -> Float32:
    return deg * PI_OVER_180


@fieldwise_init
struct Color(Copyable, ImplicitlyCopyable, Equatable, Writable):
    var r: Float32
    var g: Float32
    var b: Float32
    var a: Float32

    def __init__(out self):
        self.r = 0.0
        self.g = 0.0
        self.b = 0.0
        self.a = 0.0

    def __eq__(self, o: Color) -> Bool:
        return self.r == o.r and self.g == o.g and self.b == o.b and self.a == o.a

    def __ne__(self, o: Color) -> Bool:
        return not (self == o)

    def write_to[W: Writer](self, mut w: W):
        w.write("Color(", self.r, ", ", self.g, ", ", self.b, ", ", self.a, ")")

    @staticmethod
    def TRANSPARENT() -> Color:
        return Color(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def WHITE() -> Color:
        return Color(1.0, 1.0, 1.0, 1.0)

    @staticmethod
    def BLACK() -> Color:
        return Color(0.0, 0.0, 0.0, 1.0)

    @staticmethod
    def srgb(rgb: UInt32) -> Color:
        """Packed 24-bit sRGB `0xRRGGBB`, opaque. The top 8 bits are ignored."""
        return Color.srgb_u8(UInt8((rgb >> 16) & 0xFF), UInt8((rgb >> 8) & 0xFF), UInt8(rgb & 0xFF))

    @staticmethod
    def srgba(rgba: UInt32) -> Color:
        return Color.srgba_u8(
            UInt8((rgba >> 24) & 0xFF), UInt8((rgba >> 16) & 0xFF), UInt8((rgba >> 8) & 0xFF), UInt8(rgba & 0xFF)
        )

    @staticmethod
    def srgb_u8(r: UInt8, g: UInt8, b: UInt8) -> Color:
        return Color.srgba_u8(r, g, b, 255)

    @staticmethod
    def srgba_u8(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> Color:
        return Color(
            srgb_decode(Float32(r) / 255.0),
            srgb_decode(Float32(g) / 255.0),
            srgb_decode(Float32(b) / 255.0),
            Float32(a) / 255.0,
        )

    def alpha(self, a: Float32) -> Color:
        return Color(self.r, self.g, self.b, a)

    def mix(self, other: Color, t: Float32) -> Color:
        """`t` of the way from self to other, straight in linear light."""
        return Color(
            self.r + (other.r - self.r) * t,
            self.g + (other.g - self.g) * t,
            self.b + (other.b - self.b) * t,
            self.a + (other.a - self.a) * t,
        )

    def mix_premul(self, other: Color, t: Float32) -> Color:
        """Interpolates premultiplied alpha; a fully transparent mix is TRANSPARENT."""
        if t <= 0.0:
            return self
        if t >= 1.0:
            return other
        var a = self.a + (other.a - self.a) * t
        if a <= 1e-6:
            return Color.TRANSPARENT()
        return Color(
            (self.r * self.a + (other.r * other.a - self.r * self.a) * t) / a,
            (self.g * self.a + (other.g * other.a - self.g * self.a) * t) / a,
            (self.b * self.a + (other.b * other.a - self.b * self.a) * t) / a,
            a,
        )

    def to_oklab(self) -> V4:
        var lab = linear_to_oklab(self.r, self.g, self.b)
        return V4(lab[0], lab[1], lab[2], self.a)

    @staticmethod
    def p3(r: Float32, g: Float32, b: Float32) -> Color:
        return Color.p3a(r, g, b, 1.0)

    @staticmethod
    def p3a(r: Float32, g: Float32, b: Float32, a: Float32) -> Color:
        var s = linear_p3_to_srgb(v3(extended_srgb_decode(r), extended_srgb_decode(g), extended_srgb_decode(b)))
        return Color(s[0], s[1], s[2], clamp01(a))

    def to_p3(self) -> V4:
        var p = linear_srgb_to_p3(v3(self.r, self.g, self.b))
        return V4(extended_srgb_encode(p[0]), extended_srgb_encode(p[1]), extended_srgb_encode(p[2]), self.a)

    @staticmethod
    def from_oklab(lab: V4) -> Color:
        """OKLab `[L, a, b, alpha]` to linear sRGB, clamping out-of-gamut channels."""
        var c = oklab_to_linear(lab[0], lab[1], lab[2])
        return Color(clamp01(c[0]), clamp01(c[1]), clamp01(c[2]), clamp01(lab[3]))

    @staticmethod
    def from_oklab_mapped(lab: V4) -> Color:
        var c = map_oklab_to_gamut(v3(lab[0], lab[1], lab[2]), TargetGamut.Srgb)
        return Color(c[0], c[1], c[2], sanitize_alpha(lab[3]))

    @staticmethod
    def from_oklab_unclamped(lab: V4) -> Color:
        var c = oklab_to_linear(lab[0], lab[1], lab[2])
        return Color(c[0], c[1], c[2], clamp01(lab[3]))

    def map_gamut_srgb(self) -> Color:
        if in_unit_range(v3(self.r, self.g, self.b)):
            return self
        if not isfinite(self.r) or not isfinite(self.g) or not isfinite(self.b):
            return sanitize_non_finite_rgb(self)
        var lab = linear_to_oklab(self.r, self.g, self.b)
        if isnan(lab[0]):
            return sanitize_non_finite_rgb(self)
        var c = map_oklab_to_gamut_from(lab, Optional[V4](v3(self.r, self.g, self.b)), TargetGamut.Srgb)
        return Color(c[0], c[1], c[2], self.a)

    def map_gamut_p3(self) -> Color:
        if in_p3_range(linear_srgb_to_p3(v3(self.r, self.g, self.b))):
            return self
        if not isfinite(self.r) or not isfinite(self.g) or not isfinite(self.b):
            return sanitize_non_finite_rgb(self)
        var lab = linear_to_oklab(self.r, self.g, self.b)
        if isnan(lab[0]):
            return sanitize_non_finite_rgb(self)
        var c = map_oklab_to_gamut_from(lab, Optional[V4](v3(self.r, self.g, self.b)), TargetGamut.DisplayP3)
        return Color(c[0], c[1], c[2], self.a)

    def premul(self, opacity: Float32) -> V4:
        var a = self.a * opacity
        return V4(self.r * a, self.g * a, self.b * a, a)

    def premul_srgb(self, opacity: Float32) -> V4:
        var a = self.a * opacity
        return V4(
            extended_srgb_encode(self.r) * a, extended_srgb_encode(self.g) * a, extended_srgb_encode(self.b) * a, a
        )

    def brightness(self, factor: Float32) -> Color:
        if not isfinite(factor) or factor == 1.0:
            return self
        if factor <= 0.0:
            return Color(0.0, 0.0, 0.0, self.a)
        return Color(
            srgb_decode(clamp01(srgb_encode(self.r) * factor)),
            srgb_decode(clamp01(srgb_encode(self.g) * factor)),
            srgb_decode(clamp01(srgb_encode(self.b) * factor)),
            self.a,
        )

    def luminance(self) -> Float32:
        return 0.2126 * self.r + 0.7152 * self.g + 0.0722 * self.b

    def hex(self) -> String:
        """`#rrggbbaa` in sRGB."""
        var digits = "0123456789abcdef".as_bytes()
        var bytes = List[UInt8]()
        bytes.append(_enc_u8(srgb_encode(self.r) * 255.0))
        bytes.append(_enc_u8(srgb_encode(self.g) * 255.0))
        bytes.append(_enc_u8(srgb_encode(self.b) * 255.0))
        bytes.append(_enc_u8(self.a * 255.0))
        var out = String("#")
        for i in range(4):
            out += chr(Int(digits[Int(bytes[i] >> 4)]))
            out += chr(Int(digits[Int(bytes[i] & 0x0F)]))
        return out


def _enc_u8(x: Float32) -> UInt8:
    """Rust `x.round() as u8` (round half away, saturating, NaN -> 0)."""
    if isnan(x):
        return 0
    var r = round_away(x)
    if r <= 0.0:
        return 0
    if r >= 255.0:
        return 255
    return UInt8(r)


def oklch(l: Float32, c: Float32, h: Float32) -> Color:
    return oklcha(l, c, h, 1.0)


def oklcha(l: Float32, c: Float32, h: Float32, a: Float32) -> Color:
    if c == 0.0:
        return Color.from_oklab(V4(l, 0.0, 0.0, a))
    var rad = to_radians(h)
    var s = sin(rad)
    var co = cos(rad)
    return Color.from_oklab(V4(l, c * co, c * s, a))


def oklch_mapped(l: Float32, c: Float32, h: Float32) -> Color:
    return oklcha_mapped(l, c, h, 1.0)


def oklcha_mapped(l: Float32, c: Float32, h: Float32, a: Float32) -> Color:
    var alpha = sanitize_alpha(a)
    if isnan(l):
        return Color(0.0, 0.0, 0.0, alpha)
    if l >= 1.0:
        return Color(1.0, 1.0, 1.0, alpha)
    if l <= 0.0:
        return Color(0.0, 0.0, 0.0, alpha)
    if isnan(c) or c <= 0.0 or not isfinite(h):
        var x = oklab_to_linear(l, 0.0, 0.0)
        return Color(clamp01(x[0]), clamp01(x[1]), clamp01(x[2]), alpha)
    var rad = to_radians(h)
    var s = sin(rad)
    var co = cos(rad)
    var cc = min(c, GAMUT_MAP_MAX_CHROMA)
    var rgb = map_oklab_to_gamut(v3(l, cc * co, cc * s), TargetGamut.Srgb)
    return Color(rgb[0], rgb[1], rgb[2], alpha)


def oklch_wide(l: Float32, c: Float32, h: Float32) -> Color:
    return oklcha_wide(l, c, h, 1.0)


def oklcha_wide(l: Float32, c: Float32, h: Float32, a: Float32) -> Color:
    if c == 0.0:
        return Color.from_oklab_unclamped(V4(l, 0.0, 0.0, a))
    var rad = to_radians(h)
    var s = sin(rad)
    var co = cos(rad)
    return Color.from_oklab_unclamped(V4(l, c * co, c * s, a))


def extended_srgb_decode(c: Float32) -> Float32:
    if c < 0.0:
        return -srgb_decode(-c)
    return srgb_decode(c)


def extended_srgb_encode(c: Float32) -> Float32:
    if c < 0.0:
        return -srgb_encode(-c)
    return srgb_encode(c)


def linear_p3_to_srgb(x: V4) -> V4:
    var r = x[0]
    var g = x[1]
    var b = x[2]
    return v3(
        1.2249402 * r - 0.22494018 * g,
        -0.042056955 * r + 1.042057 * g,
        -0.019637555 * r - 0.07863605 * g + 1.0982736 * b,
    )


def linear_bt2020_to_srgb(x: V4) -> V4:
    var r = x[0]
    var g = x[1]
    var b = x[2]
    return v3(
        1.660491 * r - 0.5876411 * g - 0.07284986 * b,
        -0.12455048 * r + 1.1328999 * g - 0.008349422 * b,
        -0.018150764 * r - 0.1005789 * g + 1.1187297 * b,
    )


def linear_srgb_to_bt2020(x: V4) -> V4:
    var r = x[0]
    var g = x[1]
    var b = x[2]
    return v3(
        0.6274039 * r + 0.32928303 * g + 0.043313067 * b,
        0.06909729 * r + 0.9195404 * g + 0.011362315 * b,
        0.01639144 * r + 0.08801331 * g + 0.89559525 * b,
    )


def linear_srgb_to_p3(x: V4) -> V4:
    var r = x[0]
    var g = x[1]
    var b = x[2]
    return v3(
        0.82246196 * r + 0.17753804 * g,
        0.0331942 * r + 0.9668058 * g,
        0.01708263 * r + 0.07239744 * g + 0.9105199 * b,
    )


enum TargetGamut(Copyable, ImplicitlyCopyable):
    case Srgb
    case DisplayP3


def target_contains_strict(t: TargetGamut, rgb: V4) -> Bool:
    match t:
        case TargetGamut.Srgb:
            return in_unit_range(rgb)
        case TargetGamut.DisplayP3:
            return in_unit_range(linear_srgb_to_p3(rgb))


def target_clip(t: TargetGamut, rgb: V4) -> V4:
    match t:
        case TargetGamut.Srgb:
            return v3(clamp01(rgb[0]), clamp01(rgb[1]), clamp01(rgb[2]))
        case TargetGamut.DisplayP3:
            var p = linear_srgb_to_p3(rgb)
            return linear_p3_to_srgb(v3(clamp01(p[0]), clamp01(p[1]), clamp01(p[2])))


def in_unit_range(x: V4) -> Bool:
    return (
        x[0] >= 0.0 and x[0] <= 1.0 and x[1] >= 0.0 and x[1] <= 1.0 and x[2] >= 0.0 and x[2] <= 1.0
    )


def in_p3_range(x: V4) -> Bool:
    var lo = -P3_IN_GAMUT_TOL
    var hi = 1.0 + P3_IN_GAMUT_TOL
    return x[0] >= lo and x[0] <= hi and x[1] >= lo and x[1] <= hi and x[2] >= lo and x[2] <= hi


def delta_e_ok(a: V4, b: V4) -> Float32:
    var dl = a[0] - b[0]
    var da = a[1] - b[1]
    var db = a[2] - b[2]
    return sqrt(dl * dl + da * da + db * db)


def sanitize_alpha(alpha: Float32) -> Float32:
    if isnan(alpha):
        return 0.0
    return clamp01(alpha)


def _clean(x: Float32) -> Float32:
    if isnan(x):
        return 0.0
    return clamp01(x)


def sanitize_non_finite_rgb(c: Color) -> Color:
    return Color(_clean(c.r), _clean(c.g), _clean(c.b), c.a)


def _achromatic(l: Float32) -> V4:
    var x = oklab_to_linear(l, 0.0, 0.0)
    return v3(clamp01(x[0]), clamp01(x[1]), clamp01(x[2]))


def map_oklab_to_gamut(lab: V4, target: TargetGamut) -> V4:
    return map_oklab_to_gamut_from(lab, None, target)


def map_oklab_to_gamut_from(lab: V4, source: Optional[V4], target: TargetGamut) -> V4:
    """CSS Color 4 section 13.2 binary-search OKLCH chroma-reduction gamut mapping."""
    var l = lab[0]
    var a = lab[1]
    var b = lab[2]
    if isnan(l):
        return v3(0.0, 0.0, 0.0)
    if l >= 1.0:
        return v3(1.0, 1.0, 1.0)
    if l <= 0.0:
        return v3(0.0, 0.0, 0.0)
    if not isfinite(a) or not isfinite(b):
        return _achromatic(l)
    var scale = max(abs(a), abs(b))
    if scale == 0.0:
        return _achromatic(l)
    var na = a / scale
    var nb = b / scale
    var norm = sqrt(na * na + nb * nb)
    var ua = na / norm
    var ub = nb / norm
    var chroma = scale * norm

    if chroma <= GAMUT_MAP_MAX_CHROMA:
        var rgb: V4
        if source:
            rgb = source.value()
        else:
            rgb = oklab_to_linear(l, a, b)
        if target_contains_strict(target, rgb):
            return rgb
        var clipped = target_clip(target, rgb)
        var lc = linear_to_oklab(clipped[0], clipped[1], clipped[2])
        if delta_e_ok(lc, v3(l, a, b)) < GAMUT_MAP_JND:
            return clipped

    var low: Float32 = 0.0
    var high = min(chroma, GAMUT_MAP_MAX_CHROMA)
    var low_in_gamut = True
    var best = _achromatic(l)

    while high - low > GAMUT_MAP_EPSILON:
        var mid = (low + high) * 0.5
        if mid == low or mid == high:
            break
        var current = v3(l, mid * ua, mid * ub)
        var rgb = oklab_to_linear(current[0], current[1], current[2])
        if low_in_gamut and target_contains_strict(target, rgb):
            low = mid
            best = rgb
            continue
        var clipped = target_clip(target, rgb)
        var e = delta_e_ok(linear_to_oklab(clipped[0], clipped[1], clipped[2]), current)
        if e < GAMUT_MAP_JND:
            best = clipped
            if GAMUT_MAP_JND - e < GAMUT_MAP_EPSILON:
                return clipped
            low_in_gamut = False
            low = mid
        else:
            high = mid
    return best


def hash_bits(x: Float32) -> UInt32:
    """Bits for hashing a float compared with `==`: -0.0 hashes as 0.0, every NaN alike."""
    if x == 0.0:
        return 0
    if isnan(x):
        return bitcast[DType.uint32](nan[DType.float32]())
    return bitcast[DType.uint32](x)


def _hexval(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    return -1


def parse_hex(s: String) -> Optional[Color]:
    """`#rgb`, `#rrggbb` or `#rrggbbaa` (sRGB) to linear Color."""
    var bs = s.as_bytes()
    var n = len(bs)
    if n == 0 or bs[0] != 35:
        return None
    var h = List[Int]()
    for i in range(1, n):
        var v = _hexval(bs[i])
        if v < 0:
            return None
        h.append(v)
    var k = len(h)
    if k == 3:
        return Color.srgb_u8(UInt8(h[0] * 17), UInt8(h[1] * 17), UInt8(h[2] * 17))
    if k == 6:
        return Color.srgb_u8(UInt8(h[0] * 16 + h[1]), UInt8(h[2] * 16 + h[3]), UInt8(h[4] * 16 + h[5]))
    if k == 8:
        return Color.srgba_u8(
            UInt8(h[0] * 16 + h[1]), UInt8(h[2] * 16 + h[3]), UInt8(h[4] * 16 + h[5]), UInt8(h[6] * 16 + h[7])
        )
    return None


def over(top: V4, bottom: V4) -> V4:
    """Source-over of premultiplied top onto premultiplied bottom."""
    var k = 1.0 - top[3]
    return V4(top[0] + bottom[0] * k, top[1] + bottom[1] * k, top[2] + bottom[2] * k, top[3] + bottom[3] * k)


def color_write_lanes(c: Color) -> V4:
    """Animatable::write_lanes: premultiplied OKLab lanes."""
    var lab = c.to_oklab()
    return premul_oklab_lanes(lab[0], lab[1], lab[2], lab[3])


def color_read_lanes(x: V4) -> Color:
    """Animatable::read_lanes."""
    var r = unpremul_oklab_lanes(x)
    if r:
        return Color.from_oklab(r.value())
    return Color.TRANSPARENT()
