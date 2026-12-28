# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/color_picker/hsv.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Hsv` / `Hsva` colour model for the colour picker: sRGB, 8-bit sRGB, `#rgb`/`#rgba`/`#rrggbb`/
`#rrggbbaa`, and linear `Color` conversions plus the unit/hue clamping and drag packing math.

Upstream's `From`/`Into` impls become explicit static constructors (`Hsv.from_color`, ...) and
methods (`to_color`). Upstream's `[f32; N]` arrays become the small structs `Rgb`, `Rgba`,
`Rgb8` and `Rgba8`. `round()` is Rust's half-away-from-zero (`round_away`), and `as u8` casts
saturate in Rust, so the port clamps before every integer cast.
"""
from std.math import floor, isnan, isfinite
from rune_core.color import Color
from rune_motion.math import round_away
from rune_motion.oklab import srgb_decode, srgb_encode

comptime COLOR_STEP: Float32 = 0.01


@fieldwise_init
struct Rgb(Copyable, ImplicitlyCopyable):
    var r: Float32
    var g: Float32
    var b: Float32


@fieldwise_init
struct Rgba(Copyable, ImplicitlyCopyable):
    var r: Float32
    var g: Float32
    var b: Float32
    var a: Float32


@fieldwise_init
struct Rgb8(Copyable, ImplicitlyCopyable, Equatable):
    var r: UInt8
    var g: UInt8
    var b: UInt8

    def __eq__(self, o: Rgb8) -> Bool:
        return self.r == o.r and self.g == o.g and self.b == o.b


@fieldwise_init
struct Rgba8(Copyable, ImplicitlyCopyable, Equatable):
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    def __eq__(self, o: Rgba8) -> Bool:
        return self.r == o.r and self.g == o.g and self.b == o.b and self.a == o.a


def clamp_unit(x: Float32) -> Float32:
    """Clamps `x` to `0.0..=1.0`, mapping NaN to `0.0`."""
    if isnan(x):
        return 0.0
    return min(max(x, 0.0), 1.0)


def clamp_hue(h: Float32) -> Float32:
    """Clamps `h` to `0.0..=360.0`, mapping NaN to `0.0`."""
    if isnan(h):
        return 0.0
    return min(max(h, 0.0), 360.0)


def snap_unit(x: Float32) -> Float32:
    """Rounds `x` to the keyboard's 1% grid within `0.0..=1.0`."""
    return clamp_unit(round_away(x / COLOR_STEP) * COLOR_STEP)


def percent_u8(x: Float32) -> UInt8:
    """A unit value (`0.0..=1.0`) as a rounded percentage (`0..=100`)."""
    return UInt8(round_away(clamp_unit(x) * 100.0))


def hue_degrees(h: Float32) -> UInt16:
    """A hue (`0.0..=360.0`) as rounded whole degrees (`0..=360`)."""
    return UInt16(round_away(clamp_hue(h)))


def clamp_channel_u8(v: Float64) -> UInt8:
    """Rounds and clamps an 8-bit channel value to `0..=255` (non-finite -> `0`)."""
    if not isfinite(v):
        return 0
    return UInt8(min(max(round_away(Float32(v)), 0.0), 255.0))


def pack_sv(s: Float32, v: Float32) -> Float32:
    """Packs a drag's starting `(s, v)` into one `f32` (`Drag::data`): 12 bits each."""
    var qs = round_away(clamp_unit(s) * 4095.0)
    var qv = round_away(clamp_unit(v) * 4095.0)
    return qs * 4096.0 + qv


def unpack_sv(data: Float32) -> Tuple[Float32, Float32]:
    """Unpacks `(saturation, value)` previously stored by `pack_sv`."""
    var n = UInt32(max(data, 0.0))
    return (Float32(n // 4096) / 4095.0, Float32(n % 4096) / 4095.0)


def _rem_euclid(x: Float64, m: Float64) -> Float64:
    var r = x - m * floor(x / m)
    if r < 0.0:
        r += m
    return r


def _hexval(c: UInt8) -> Int:
    """The value of one ASCII hex digit, or -1."""
    if c >= 48 and c <= 57:
        return Int(c) - 48
    if c >= 97 and c <= 102:
        return Int(c) - 87
    if c >= 65 and c <= 70:
        return Int(c) - 55
    return -1


def _is_space(c: UInt8) -> Bool:
    return c == 32 or c == 9 or c == 10 or c == 13 or c == 11 or c == 12


def _parse_hex(code: String, allow_alpha: Bool) -> Optional[Rgba8]:
    var b = code.as_bytes()
    var lo = 0
    var hi = len(b)
    while lo < hi and _is_space(b[lo]):
        lo += 1
    while hi > lo and _is_space(b[hi - 1]):
        hi -= 1
    if hi > lo and b[lo] == 35:  # '#'
        lo += 1
    var n = hi - lo
    var vals = List[Int]()
    for i in range(lo, hi):
        var d = _hexval(b[i])
        if d < 0:
            return None
        vals.append(d)
    if n == 3:
        return Rgba8(UInt8(vals[0] * 17), UInt8(vals[1] * 17), UInt8(vals[2] * 17), 255)
    if n == 4 and allow_alpha:
        return Rgba8(UInt8(vals[0] * 17), UInt8(vals[1] * 17), UInt8(vals[2] * 17), UInt8(vals[3] * 17))
    if n == 6:
        return Rgba8(
            UInt8(vals[0] * 16 + vals[1]), UInt8(vals[2] * 16 + vals[3]), UInt8(vals[4] * 16 + vals[5]), 255
        )
    if n == 8 and allow_alpha:
        return Rgba8(
            UInt8(vals[0] * 16 + vals[1]),
            UInt8(vals[2] * 16 + vals[3]),
            UInt8(vals[4] * 16 + vals[5]),
            UInt8(vals[6] * 16 + vals[7]),
        )
    return None


def _hex2(v: UInt8) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    out.append(digits[Int(v >> 4)])
    out.append(digits[Int(v & 15)])
    return String(unsafe_from_utf8=out)


struct Hsv(Copyable, ImplicitlyCopyable, Equatable):
    """A colour as hue (degrees, `0.0..=360.0`), saturation and value (`0.0..=1.0`) of its
    sRGB-encoded channels, with exact `#rrggbb` round-trips."""

    var h: Float32
    var s: Float32
    var v: Float32

    def __init__(out self):
        self.h = 0.0
        self.s = 0.0
        self.v = 0.0

    def __init__(out self, h: Float32, s: Float32, v: Float32):
        """Raw fields, no clamping (upstream's struct literal)."""
        self.h = h
        self.s = s
        self.v = v

    def __eq__(self, o: Hsv) -> Bool:
        return self.h == o.h and self.s == o.s and self.v == o.v

    @staticmethod
    def new(h: Float32, s: Float32, v: Float32) -> Hsv:
        """`h` wraps into `0.0..360.0`; `s` and `v` clamp to `0.0..=1.0`. NaN becomes `0.0`."""
        var hh = Float32(0.0)
        if isfinite(h):
            hh = Float32(_rem_euclid(Float64(h), 360.0))
        return Hsv(hh, clamp_unit(s), clamp_unit(v))

    @staticmethod
    def from_srgb(r: Float32, g: Float32, b: Float32) -> Hsv:
        """From sRGB-encoded channels in `0.0..=1.0`. Grays get hue `0.0`, black saturation `0.0`."""
        var rr = Float64(clamp_unit(r))
        var gg = Float64(clamp_unit(g))
        var bb = Float64(clamp_unit(b))
        var mx = max(max(rr, gg), bb)
        var mn = min(min(rr, gg), bb)
        var d = mx - mn
        var sat = d / mx if mx > 0.0 else 0.0
        var hue: Float64
        if d <= 0.0:
            hue = 0.0
        elif mx == rr:
            hue = 60.0 * _rem_euclid((gg - bb) / d, 6.0)
        elif mx == gg:
            hue = 60.0 * ((bb - rr) / d + 2.0)
        else:
            hue = 60.0 * ((rr - gg) / d + 4.0)
        return Hsv(Float32(hue), Float32(sat), Float32(mx))

    @staticmethod
    def from_srgb_arr(rgb: Rgb) -> Hsv:
        return Hsv.from_srgb(rgb.r, rgb.g, rgb.b)

    def to_srgb(self) -> Rgb:
        """The sRGB-encoded channels in `0.0..=1.0`."""
        var hh = Float64(0.0)
        if isfinite(self.h):
            hh = _rem_euclid(Float64(self.h), 360.0) / 60.0
        var sv = Float64(clamp_unit(self.s))
        var vv = Float64(clamp_unit(self.v))
        var c = vv * sv
        var x = c * (1.0 - abs(_rem_euclid(hh, 2.0) - 1.0))
        var m = vv - c
        var sector = Int(hh)
        var r: Float64
        var g: Float64
        var b: Float64
        if sector == 0:
            r = c
            g = x
            b = 0.0
        elif sector == 1:
            r = x
            g = c
            b = 0.0
        elif sector == 2:
            r = 0.0
            g = c
            b = x
        elif sector == 3:
            r = 0.0
            g = x
            b = c
        elif sector == 4:
            r = x
            g = 0.0
            b = c
        else:
            r = c
            g = 0.0
            b = x
        return Rgb(
            Float32(min(max(r + m, 0.0), 1.0)),
            Float32(min(max(g + m, 0.0), 1.0)),
            Float32(min(max(b + m, 0.0), 1.0)),
        )

    @staticmethod
    def from_srgb8(r: UInt8, g: UInt8, b: UInt8) -> Hsv:
        return Hsv.from_srgb(Float32(r) / 255.0, Float32(g) / 255.0, Float32(b) / 255.0)

    def to_srgb8(self) -> Rgb8:
        """Nearest 8-bit sRGB channels (exact for values produced by `from_srgb8`)."""
        var c = self.to_srgb()
        return Rgb8(
            UInt8(round_away(c.r * 255.0)),
            UInt8(round_away(c.g * 255.0)),
            UInt8(round_away(c.b * 255.0)),
        )

    @staticmethod
    def from_hex(code: String) -> Optional[Hsv]:
        """`#rgb` or `#rrggbb` (`#` optional, case-insensitive, outer spaces ignored). Rejects alpha."""
        var p = _parse_hex(code, False)
        if not p:
            return None
        var c = p.value()
        return Optional[Hsv](Hsv.from_srgb8(c.r, c.g, c.b))

    def hex(self) -> String:
        """Lowercase `#rrggbb` code."""
        var c = self.to_srgb8()
        return "#" + _hex2(c.r) + _hex2(c.g) + _hex2(c.b)

    @staticmethod
    def from_color(c: Color) -> Hsv:
        """From a linear `Color`; alpha is dropped."""
        return Hsv.from_srgb(
            srgb_encode(clamp_unit(c.r)), srgb_encode(clamp_unit(c.g)), srgb_encode(clamp_unit(c.b))
        )

    def to_color(self) -> Color:
        """Opaque linear `Color`."""
        var c = self.to_srgb()
        return Color(srgb_decode(c.r), srgb_decode(c.g), srgb_decode(c.b), 1.0)

    def with_alpha(self, a: Float32) -> Hsva:
        """Pairs this `Hsv` with straight alpha `a` (clamped to `0.0..=1.0`)."""
        return Hsva.from_hsv(self, a)

    def keep_hue(self, frm: Hsv) -> Hsv:
        """`self` with `frm`'s hue on grays/black and `frm`'s saturation on black."""
        var out = self
        if self.s <= 0.0 or self.v <= 0.0:
            out.h = frm.h
        if self.v <= 0.0:
            out.s = frm.s
        return out


struct Hsva(Copyable, ImplicitlyCopyable, Equatable):
    """`Hsv` paired with straight alpha (`0.0` transparent to `1.0` opaque), with exact
    `#rrggbbaa` round-trips."""

    var h: Float32
    var s: Float32
    var v: Float32
    var a: Float32

    def __init__(out self):
        """Upstream's `Default`: black, opaque."""
        self.h = 0.0
        self.s = 0.0
        self.v = 0.0
        self.a = 1.0

    def __init__(out self, h: Float32, s: Float32, v: Float32, a: Float32):
        """Raw fields, no clamping (upstream's struct literal)."""
        self.h = h
        self.s = s
        self.v = v
        self.a = a

    def __eq__(self, o: Hsva) -> Bool:
        return self.h == o.h and self.s == o.s and self.v == o.v and self.a == o.a

    @staticmethod
    def new(h: Float32, s: Float32, v: Float32, a: Float32) -> Hsva:
        """`h` wraps into `0.0..360.0`; `s`, `v`, and `a` clamp to `0.0..=1.0`. NaN becomes `0.0`."""
        var hsv = Hsv.new(h, s, v)
        return Hsva(hsv.h, hsv.s, hsv.v, clamp_unit(a))

    @staticmethod
    def from_hsv(hsv: Hsv, a: Float32) -> Hsva:
        """Builds an `Hsva` from `Hsv` and straight alpha `a` (clamped to `0.0..=1.0`)."""
        return Hsva(clamp_hue(hsv.h), clamp_unit(hsv.s), clamp_unit(hsv.v), clamp_unit(a))

    def hsv(self) -> Hsv:
        """The opaque `Hsv` channels, dropping alpha."""
        return Hsv(self.h, self.s, self.v)

    @staticmethod
    def from_srgba(r: Float32, g: Float32, b: Float32, a: Float32) -> Hsva:
        """From sRGB-encoded RGB plus straight alpha (`0.0..=1.0`)."""
        var hsv = Hsv.from_srgb(r, g, b)
        return Hsva(hsv.h, hsv.s, hsv.v, clamp_unit(a))

    def to_srgba(self) -> Rgba:
        """To sRGB-encoded RGB plus straight alpha (`0.0..=1.0`)."""
        var c = self.hsv().to_srgb()
        return Rgba(c.r, c.g, c.b, clamp_unit(self.a))

    @staticmethod
    def from_srgba8(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> Hsva:
        """From 8-bit sRGB channels plus 8-bit alpha."""
        return Hsva.from_srgba(Float32(r) / 255.0, Float32(g) / 255.0, Float32(b) / 255.0, Float32(a) / 255.0)

    def to_srgba8(self) -> Rgba8:
        """Nearest 8-bit sRGB channels plus 8-bit alpha."""
        var c = self.to_srgba()
        return Rgba8(
            UInt8(round_away(c.r * 255.0)),
            UInt8(round_away(c.g * 255.0)),
            UInt8(round_away(c.b * 255.0)),
            UInt8(round_away(c.a * 255.0)),
        )

    @staticmethod
    def from_hex(code: String) -> Optional[Hsva]:
        """Parses `#rgb`, `#rgba`, `#rrggbb`, or `#rrggbbaa` (`#` optional, case-insensitive)."""
        var p = _parse_hex(code, True)
        if not p:
            return None
        var c = p.value()
        return Optional[Hsva](Hsva.from_srgba8(c.r, c.g, c.b, c.a))

    def hex(self) -> String:
        """Lowercase `#rrggbbaa` code."""
        var c = self.to_srgba8()
        return "#" + _hex2(c.r) + _hex2(c.g) + _hex2(c.b) + _hex2(c.a)

    def hex_rgb(self) -> String:
        """Lowercase `#rrggbb` code, omitting alpha."""
        return self.hsv().hex()

    @staticmethod
    def from_color(c: Color) -> Hsva:
        """From a linear `Color`, preserving straight alpha."""
        return Hsva.from_hsv(Hsv.from_color(c), c.a)

    def to_color(self) -> Color:
        """Linear `Color` preserving straight alpha."""
        var c = self.hsv().to_color()
        return Color(c.r, c.g, c.b, clamp_unit(self.a))

    def keep_hue(self, frm: Hsva) -> Hsva:
        """Preserves `frm`'s hue on grays/black and saturation on black, keeping `self.a`."""
        var hsv = self.hsv().keep_hue(frm.hsv())
        return Hsva(hsv.h, hsv.s, hsv.v, self.a)
