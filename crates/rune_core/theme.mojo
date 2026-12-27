# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/theme.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Themes as data: a palette plus per-appearance semantic tokens that point at palette entries
(or literal colours) plus plain numbers.

Differences from upstream: `rune-json` is a separate crate and is not ported, so `Theme.from_json`
and `from_value` are replaced by `build_theme`, which takes the already-extracted palette / token /
number entries (`None` marks a value of the wrong JSON type, which removes an earlier duplicate
exactly as upstream's `collect_last_wins` does). The thread-local blend-mode scope is an explicit
`srgb: Bool` argument (default True, as upstream outside any runtime). Panics become `raises`.
"""
from std.collections import Dict
from rune_core.color import Color, parse_hex
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_core.strutil import split_any


def for_blend(c: Color, bg: Color, srgb: Bool) -> Color:
    """`c`, authored for sRGB blending, as it should be painted over opaque `bg`."""
    if srgb:
        return c
    return srgb_equivalent(c, bg)


def srgb_equivalent(c: Color, bg: Color) -> Color:
    """Re-solves a translucent colour's alpha so that, composited in linear light over the opaque
    `bg`, it matches sRGB-space source-over (luminance-weighted least squares per channel)."""
    if c.a >= 0.999 or c.a <= 0.0:
        return c
    var cv = [c.r, c.g, c.b]
    var bv = [bg.r, bg.g, bg.b]
    var w: List[Float32] = [0.2126, 0.7152, 0.0722]
    var num: Float32 = 0.0
    var den: Float32 = 0.0
    for i in range(3):
        var t = srgb_decode(c.a * srgb_encode(cv[i]) + (1.0 - c.a) * srgb_encode(bv[i]))
        var d = cv[i] - bv[i]
        num += w[i] * d * (t - bv[i])
        den += w[i] * d * d
    var a = c.a
    if den > 1e-9:
        a = min(max(num / den, Float32(0.0)), Float32(1.0))
    return Color(c.r, c.g, c.b, a)


@fieldwise_init
struct StrEntry(Copyable):
    """A JSON object member whose value is a string (`value` set) or something else (`None`)."""
    var key: String
    var value: Optional[String]


@fieldwise_init
struct NumEntry(Copyable):
    """A JSON object member whose value is a number (`value` set) or something else (`None`)."""
    var key: String
    var value: Optional[Float64]


def _last_wins_str(entries: List[StrEntry]) raises -> Dict[String, String]:
    var m = Dict[String, String]()
    for i in range(len(entries)):
        if entries[i].value:
            m[entries[i].key] = entries[i].value.value()
        else:
            if entries[i].key in m:
                _ = m.pop(entries[i].key)
    return m^


def _last_wins_num(entries: List[NumEntry]) raises -> Dict[String, Float64]:
    var m = Dict[String, Float64]()
    for i in range(len(entries)):
        if entries[i].value:
            m[entries[i].key] = entries[i].value.value()
        else:
            if entries[i].key in m:
                _ = m.pop(entries[i].key)
    return m^


struct Theme(Copyable):
    var name: String
    var dark: Bool
    var blend_bg: Optional[Color]
    var colors: Dict[String, Color]  # as authored; translucent ones resolve per blend mode when read
    var numbers: Dict[String, Float32]

    def __init__(out self):
        self.name = String("theme")
        self.dark = False
        self.blend_bg = None
        self.colors = Dict[String, Color]()
        self.numbers = Dict[String, Float32]()

    def authored(self, name: String) -> Optional[Color]:
        """A colour token as the theme authors it, never re-solved for the blend mode."""
        var c = self.colors.get(name)
        if c:
            return Optional[Color](c.value())
        return None

    def try_color(self, name: String, srgb: Bool = True) -> Optional[Color]:
        var c = self.colors.get(name)
        if c:
            return Optional[Color](self._blended(c.value(), srgb))
        return None

    def color(self, name: String, srgb: Bool = True) raises -> Color:
        """A colour token for the blend mode; raises naming the closest tokens when missing."""
        var c = self.try_color(name, srgb)
        if c:
            return c.value()
        # similar tokens: those containing the part after the last '-', sorted, at most 6
        var parts = split_any(name, "-")
        var tail = parts[len(parts) - 1] if len(parts) > 1 else name
        var near = List[String]()
        for item in self.colors.items():
            if tail in item.key:
                near.append(item.key)
        for i in range(1, len(near)):
            var k = near[i]
            var j = i
            while j > 0 and near[j - 1] > k:
                near[j] = near[j - 1]
                j -= 1
            near[j] = k
        var msg = String("theme ") + self.name + " has no colour " + name + "; similar: ["
        for i in range(min(len(near), 6)):
            if i > 0:
                msg += ", "
            msg += near[i]
        raise Error(msg + "]")

    def alpha(self, c: Color, a: Float32, srgb: Bool = True) -> Color:
        return self._blended(c.alpha(a), srgb)

    def _blended(self, c: Color, srgb: Bool) -> Color:
        if self.blend_bg:
            return for_blend(c, self.blend_bg.value(), srgb)
        return c

    def num(self, name: String) raises -> Float32:
        var n = self.numbers.get(name)
        if n:
            return n.value()
        raise Error(String("theme ") + self.name + " has no number " + name)


def build_theme(
    name: Optional[String],
    blend_mode: Optional[String],
    blend_over: Optional[String],
    palette: Optional[List[StrEntry]],
    tokens: List[StrEntry],
    numbers: Optional[List[NumEntry]],
    dark: Bool,
) raises -> Theme:
    var palette_strs = Dict[String, String]()
    if palette:
        palette_strs = _last_wins_str(palette.value())
    var token_strs = _last_wins_str(tokens)
    var colors = Dict[String, Color]()
    for item in palette_strs.items():
        var c = parse_hex(item.value)
        if c:
            colors[item.key] = c.value()
    for item in token_strs.items():
        var val = item.value
        var resolved = parse_hex(val)
        if not resolved:
            var p = palette_strs.get(val)
            if not p:
                raise Error(String('theme: unknown colour "') + val + '" (token ' + item.key + ")")
            var ph = parse_hex(p.value())
            if not ph:
                raise Error(
                    String('theme: bad hex "') + p.value() + '" for "' + val + '" (token ' + item.key + ")"
                )
            resolved = ph
        colors[item.key] = resolved.value()
    var blend_bg = Optional[Color]()
    if blend_mode and blend_mode.value() == "srgb":
        var over = blend_over.value() if blend_over else String("")
        var o = colors.get(over)
        if o:
            blend_bg = Optional[Color](o.value())
    var nums = Dict[String, Float32]()
    if numbers:
        var deduped = _last_wins_num(numbers.value())
        for item in deduped.items():
            nums[item.key] = Float32(item.value)
    var t = Theme()
    t.name = name.value() if name else String("theme")
    t.dark = dark
    t.blend_bg = blend_bg
    t.colors = colors^
    t.numbers = nums^
    return t^
