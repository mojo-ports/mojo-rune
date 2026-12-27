# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/color_matrix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Composable 5x4 colour-matrix filters evaluated in straight sRGB (W3C Filter Effects Level 1).

Row-major 20 coefficients (4 rows by 5 columns); the implied fifth row is `[0, 0, 0, 0, 1]`.
Storage is a `List[Float32]` of length 20 (InlineArray is not importable in Mojo 1.3).
"""
from std.math import isfinite, isnan, sin, cos
from rune_core.color import Color, V4, extended_srgb_encode, to_radians
from rune_motion.oklab import srgb_decode
from rune_motion.math import round_away

comptime LUMA_R: Float32 = 0.2126
comptime LUMA_G: Float32 = 0.7152
comptime LUMA_B: Float32 = 0.0722


def canon(v: Float32) -> Float32:
    if v == 0.0:
        return 0.0
    return v


def clamp_unit(v: Float32) -> Float32:
    if isnan(v):
        return 0.0
    return min(max(v, Float32(0.0)), Float32(1.0))


def _clamp(v: Float32, lo: Float32, hi: Float32) -> Float32:
    return min(max(v, lo), hi)


def _to_u8(x: Float32) -> UInt8:
    if isnan(x):
        return 0
    var r = round_away(x)
    if r <= 0.0:
        return 0
    if r >= 255.0:
        return 255
    return UInt8(r)


struct ColorMatrix(Copyable, Equatable):
    var m: List[Float32]

    def __init__(out self):
        """Default is IDENTITY."""
        self = ColorMatrix.IDENTITY()

    def __init__(out self, var m: List[Float32]):
        self.m = m^

    def __eq__(self, o: ColorMatrix) -> Bool:
        for i in range(20):
            if self.m[i] != o.m[i]:
                return False
        return True

    def __ne__(self, o: ColorMatrix) -> Bool:
        return not (self == o)

    @staticmethod
    def IDENTITY() -> ColorMatrix:
        return ColorMatrix([
            1.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ])

    @staticmethod
    def from_array(m: List[Float32]) -> ColorMatrix:
        return ColorMatrix(m.copy())

    @staticmethod
    def from_rows(rows: List[List[Float32]]) -> ColorMatrix:
        var m = List[Float32]()
        for r in range(4):
            for c in range(5):
                m.append(rows[r][c])
        return ColorMatrix(m^)

    def to_array(self) -> List[Float32]:
        return self.m.copy()

    def to_rows(self) -> List[List[Float32]]:
        var rows = List[List[Float32]]()
        for r in range(4):
            var row = List[Float32]()
            for c in range(5):
                row.append(self.m[r * 5 + c])
            rows.append(row^)
        return rows^

    def to_columns_4x4_and_offset(self) -> Tuple[List[V4], V4]:
        """Column-major 4x4 (a list of 4 column vectors) and 4-channel offset."""
        var cols = List[V4]()
        for c in range(4):
            cols.append(V4(self.m[c], self.m[5 + c], self.m[10 + c], self.m[15 + c]))
        return (cols^, V4(self.m[4], self.m[9], self.m[14], self.m[19]))

    def is_identity(self) -> Bool:
        return self == ColorMatrix.IDENTITY()

    def is_finite(self) -> Bool:
        for i in range(20):
            if not isfinite(self.m[i]):
                return False
        return True

    def canonicalize(self) -> ColorMatrix:
        var o = List[Float32]()
        for i in range(20):
            o.append(canon(self.m[i]))
        return ColorMatrix(o^)

    @staticmethod
    def brightness(amount: Float32) -> ColorMatrix:
        if not isfinite(amount) or amount == 1.0:
            return ColorMatrix.IDENTITY()
        var b = canon(max(amount, Float32(0.0)))
        return ColorMatrix([
            b, 0.0, 0.0, 0.0, 0.0,
            0.0, b, 0.0, 0.0, 0.0,
            0.0, 0.0, b, 0.0, 0.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ])

    @staticmethod
    def contrast(amount: Float32) -> ColorMatrix:
        if not isfinite(amount) or amount == 1.0:
            return ColorMatrix.IDENTITY()
        var c = canon(max(amount, Float32(0.0)))
        var t = canon(0.5 * (1.0 - c))
        return ColorMatrix([
            c, 0.0, 0.0, 0.0, t,
            0.0, c, 0.0, 0.0, t,
            0.0, 0.0, c, 0.0, t,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ])

    @staticmethod
    def saturate(amount: Float32) -> ColorMatrix:
        if not isfinite(amount) or amount == 1.0:
            return ColorMatrix.IDENTITY()
        var s = max(amount, Float32(0.0))
        var inv = 1.0 - s
        var r = canon(LUMA_R * inv)
        var g = canon(LUMA_G * inv)
        var b = canon(LUMA_B * inv)
        return ColorMatrix([
            canon(r + s), g, b, 0.0, 0.0,
            r, canon(g + s), b, 0.0, 0.0,
            r, g, canon(b + s), 0.0, 0.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ])

    @staticmethod
    def grayscale(amount: Float32) -> ColorMatrix:
        if not isfinite(amount):
            return ColorMatrix.IDENTITY()
        var g = _clamp(amount, 0.0, 1.0)
        if g == 0.0:
            return ColorMatrix.IDENTITY()
        return ColorMatrix.saturate(1.0 - g)

    @staticmethod
    def sepia(amount: Float32) -> ColorMatrix:
        if not isfinite(amount):
            return ColorMatrix.IDENTITY()
        var t = _clamp(amount, 0.0, 1.0)
        if t == 0.0:
            return ColorMatrix.IDENTITY()
        var inv = 1.0 - t
        return ColorMatrix([
            canon(0.393 + 0.607 * inv), canon(0.769 * t), canon(0.189 * t), 0.0, 0.0,
            canon(0.349 * t), canon(0.686 + 0.314 * inv), canon(0.168 * t), 0.0, 0.0,
            canon(0.272 * t), canon(0.534 * t), canon(0.131 + 0.869 * inv), 0.0, 0.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ])

    @staticmethod
    def invert(amount: Float32) -> ColorMatrix:
        if not isfinite(amount):
            return ColorMatrix.IDENTITY()
        var t = _clamp(amount, 0.0, 1.0)
        if t == 0.0:
            return ColorMatrix.IDENTITY()
        var k = canon(1.0 - 2.0 * t)
        return ColorMatrix([
            k, 0.0, 0.0, 0.0, t,
            0.0, k, 0.0, 0.0, t,
            0.0, 0.0, k, 0.0, t,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ])

    @staticmethod
    def hue_rotate(radians: Float32) -> ColorMatrix:
        if not isfinite(radians) or radians == 0.0:
            return ColorMatrix.IDENTITY()
        var s = sin(radians)
        var c = cos(radians)
        return ColorMatrix([
            canon(0.213 + c * 0.787 - s * 0.213),
            canon(0.715 - c * 0.715 - s * 0.715),
            canon(0.072 - c * 0.072 + s * 0.928),
            0.0,
            0.0,
            canon(0.213 - c * 0.213 + s * 0.143),
            canon(0.715 + c * 0.285 + s * 0.140),
            canon(0.072 - c * 0.072 - s * 0.283),
            0.0,
            0.0,
            canon(0.213 - c * 0.213 - s * 0.787),
            canon(0.715 - c * 0.715 + s * 0.715),
            canon(0.072 + c * 0.928 + s * 0.072),
            0.0,
            0.0,
            0.0,
            0.0,
            0.0,
            1.0,
            0.0,
        ])

    @staticmethod
    def hue_rotate_deg(degrees: Float32) -> ColorMatrix:
        if not isfinite(degrees) or degrees == 0.0:
            return ColorMatrix.IDENTITY()
        return ColorMatrix.hue_rotate(to_radians(degrees))

    @staticmethod
    def opacity(amount: Float32) -> ColorMatrix:
        if not isfinite(amount):
            return ColorMatrix.IDENTITY()
        var a = canon(_clamp(amount, 0.0, 1.0))
        if a == 1.0:
            return ColorMatrix.IDENTITY()
        return ColorMatrix([
            1.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 0.0, a, 0.0,
        ])

    @staticmethod
    def luminance_to_alpha() -> ColorMatrix:
        return ColorMatrix([
            0.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0.0,
            LUMA_R, LUMA_G, LUMA_B, 0.0, 0.0,
        ])

    def then(self, next: ColorMatrix) -> ColorMatrix:
        """`self` followed by `next` (affine product `next * self`)."""
        if self.is_identity():
            return next.copy()
        if next.is_identity():
            return self.copy()
        var out = List[Float32]()
        for _ in range(20):
            out.append(0.0)
        for r in range(4):
            var ro = r * 5
            for c in range(4):
                out[ro + c] = canon(
                    next.m[ro] * self.m[c]
                    + next.m[ro + 1] * self.m[5 + c]
                    + next.m[ro + 2] * self.m[10 + c]
                    + next.m[ro + 3] * self.m[15 + c]
                )
            out[ro + 4] = canon(
                next.m[ro] * self.m[4]
                + next.m[ro + 1] * self.m[9]
                + next.m[ro + 2] * self.m[14]
                + next.m[ro + 3] * self.m[19]
                + next.m[ro + 4]
            )
        return ColorMatrix(out^)

    def mix(self, other: ColorMatrix, t: Float32) -> ColorMatrix:
        if not isfinite(t) or t == 0.0:
            return self.copy()
        if t == 1.0:
            return other.copy()
        var out = List[Float32]()
        for i in range(20):
            out.append(canon(self.m[i] + (other.m[i] - self.m[i]) * t))
        return ColorMatrix(out^)

    def apply_srgb_unclamped(self, x: V4) -> V4:
        var r = x[0]
        var g = x[1]
        var b = x[2]
        var a = x[3]
        ref m = self.m
        return V4(
            m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4],
            m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9],
            m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14],
            m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19],
        )

    def apply_srgb(self, rgba: V4) -> V4:
        if self.is_identity():
            return V4(clamp_unit(rgba[0]), clamp_unit(rgba[1]), clamp_unit(rgba[2]), clamp_unit(rgba[3]))
        var o = self.apply_srgb_unclamped(rgba)
        return V4(clamp_unit(o[0]), clamp_unit(o[1]), clamp_unit(o[2]), clamp_unit(o[3]))

    def apply(self, color: Color) -> Color:
        if self.is_identity():
            return color
        var encoded = V4(
            extended_srgb_encode(color.r),
            extended_srgb_encode(color.g),
            extended_srgb_encode(color.b),
            clamp_unit(color.a),
        )
        var out = self.apply_srgb(encoded)
        return Color(srgb_decode(out[0]), srgb_decode(out[1]), srgb_decode(out[2]), out[3])

    def apply_premul(self, c: V4, srgb: Bool) -> V4:
        if self.is_identity():
            return c
        var a = c[3]
        if isnan(a) or a <= 1e-6:
            if self.m[19] <= 0.0 or isnan(self.m[19]):
                return V4(0.0)
            var out = self.apply_srgb(V4(0.0))
            var oa = out[3]
            if srgb:
                return V4(out[0] * oa, out[1] * oa, out[2] * oa, oa)
            return V4(srgb_decode(out[0]) * oa, srgb_decode(out[1]) * oa, srgb_decode(out[2]) * oa, oa)
        var inv_a = 1.0 / a
        var straight: V4
        if srgb:
            straight = V4(c[0] * inv_a, c[1] * inv_a, c[2] * inv_a, clamp_unit(a))
        else:
            straight = V4(
                extended_srgb_encode(c[0] * inv_a),
                extended_srgb_encode(c[1] * inv_a),
                extended_srgb_encode(c[2] * inv_a),
                clamp_unit(a),
            )
        var out = self.apply_srgb(straight)
        var oa = out[3]
        if srgb:
            return V4(out[0] * oa, out[1] * oa, out[2] * oa, oa)
        return V4(srgb_decode(out[0]) * oa, srgb_decode(out[1]) * oa, srgb_decode(out[2]) * oa, oa)

    def apply_rgba_u8(self, mut pixels: List[UInt8]):
        """In-place pass over straight-alpha sRGB RGBA8; trailing partial pixels untouched."""
        if self.is_identity():
            return
        var inv: Float32 = 1.0 / 255.0
        var n = len(pixels) // 4
        for i in range(n):
            var o = i * 4
            var out = self.apply_srgb(
                V4(Float32(pixels[o]) * inv, Float32(pixels[o + 1]) * inv, Float32(pixels[o + 2]) * inv, Float32(pixels[o + 3]) * inv)
            )
            pixels[o] = _to_u8(out[0] * 255.0)
            pixels[o + 1] = _to_u8(out[1] * 255.0)
            pixels[o + 2] = _to_u8(out[2] * 255.0)
            pixels[o + 3] = _to_u8(out[3] * 255.0)

    def apply_bgra_premul_u8(self, mut pixels: List[UInt8]):
        """In-place pass over premultiplied sRGB BGRA8 pixels; trailing partial pixels untouched."""
        if self.is_identity():
            return
        var inv: Float32 = 1.0 / 255.0
        var n = len(pixels) // 4
        for i in range(n):
            var o = i * 4
            var out = self.apply_premul(
                V4(Float32(pixels[o + 2]) * inv, Float32(pixels[o + 1]) * inv, Float32(pixels[o]) * inv, Float32(pixels[o + 3]) * inv),
                True,
            )
            pixels[o] = _to_u8(out[2] * 255.0)
            pixels[o + 1] = _to_u8(out[1] * 255.0)
            pixels[o + 2] = _to_u8(out[0] * 255.0)
            pixels[o + 3] = _to_u8(out[3] * 255.0)

    def apply_premul_f32(self, mut pixels: List[V4], srgb: Bool):
        if self.is_identity():
            return
        for i in range(len(pixels)):
            pixels[i] = self.apply_premul(pixels[i], srgb)
