# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/color.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Deviations from upstream (results are identical; golden in golden/golden_rich_corpus):
# - The front-coded NAMED_COLOR_* packing is replaced by a plain name/RGB table that is scanned
#   linearly with ASCII case-insensitive comparison. Upstream binary-searches the same 148 names.
# - Strings are handled as bytes. Trimming uses ASCII whitespace only (upstream uses Unicode
#   White_Space); the inputs the golden covers are ASCII apart from a few multi-byte tokens that
#   are rejected in both implementations.
# - f32 remainder (`%`) is computed as x - y * trunc(x / y) in Float64, which is exact for float32
#   inputs of the magnitudes CSS colour values reach.
# - "No colour" is returned as the empty String (no valid colour string is empty).
# - Upstream `#[cfg(test)]` accessors (NAMED_COLOR_COUNT, named_color_at) are `named_color_count()`
#   and `named_color_at(i)` here, always available.

from std.math import isfinite


def named_color_table() -> List[Tuple[String, Int]]:
    """All 148 CSS named colours, sorted by name, as (name, 0xRRGGBB)."""
    var t = List[Tuple[String, Int]]()
    t.append(("aliceblue", 0xf0f8ff))
    t.append(("antiquewhite", 0xfaebd7))
    t.append(("aqua", 0x00ffff))
    t.append(("aquamarine", 0x7fffd4))
    t.append(("azure", 0xf0ffff))
    t.append(("beige", 0xf5f5dc))
    t.append(("bisque", 0xffe4c4))
    t.append(("black", 0x000000))
    t.append(("blanchedalmond", 0xffebcd))
    t.append(("blue", 0x0000ff))
    t.append(("blueviolet", 0x8a2be2))
    t.append(("brown", 0xa52a2a))
    t.append(("burlywood", 0xdeb887))
    t.append(("cadetblue", 0x5f9ea0))
    t.append(("chartreuse", 0x7fff00))
    t.append(("chocolate", 0xd2691e))
    t.append(("coral", 0xff7f50))
    t.append(("cornflowerblue", 0x6495ed))
    t.append(("cornsilk", 0xfff8dc))
    t.append(("crimson", 0xdc143c))
    t.append(("cyan", 0x00ffff))
    t.append(("darkblue", 0x00008b))
    t.append(("darkcyan", 0x008b8b))
    t.append(("darkgoldenrod", 0xb8860b))
    t.append(("darkgray", 0xa9a9a9))
    t.append(("darkgreen", 0x006400))
    t.append(("darkgrey", 0xa9a9a9))
    t.append(("darkkhaki", 0xbdb76b))
    t.append(("darkmagenta", 0x8b008b))
    t.append(("darkolivegreen", 0x556b2f))
    t.append(("darkorange", 0xff8c00))
    t.append(("darkorchid", 0x9932cc))
    t.append(("darkred", 0x8b0000))
    t.append(("darksalmon", 0xe9967a))
    t.append(("darkseagreen", 0x8fbc8f))
    t.append(("darkslateblue", 0x483d8b))
    t.append(("darkslategray", 0x2f4f4f))
    t.append(("darkslategrey", 0x2f4f4f))
    t.append(("darkturquoise", 0x00ced1))
    t.append(("darkviolet", 0x9400d3))
    t.append(("deeppink", 0xff1493))
    t.append(("deepskyblue", 0x00bfff))
    t.append(("dimgray", 0x696969))
    t.append(("dimgrey", 0x696969))
    t.append(("dodgerblue", 0x1e90ff))
    t.append(("firebrick", 0xb22222))
    t.append(("floralwhite", 0xfffaf0))
    t.append(("forestgreen", 0x228b22))
    t.append(("fuchsia", 0xff00ff))
    t.append(("gainsboro", 0xdcdcdc))
    t.append(("ghostwhite", 0xf8f8ff))
    t.append(("gold", 0xffd700))
    t.append(("goldenrod", 0xdaa520))
    t.append(("gray", 0x808080))
    t.append(("green", 0x008000))
    t.append(("greenyellow", 0xadff2f))
    t.append(("grey", 0x808080))
    t.append(("honeydew", 0xf0fff0))
    t.append(("hotpink", 0xff69b4))
    t.append(("indianred", 0xcd5c5c))
    t.append(("indigo", 0x4b0082))
    t.append(("ivory", 0xfffff0))
    t.append(("khaki", 0xf0e68c))
    t.append(("lavender", 0xe6e6fa))
    t.append(("lavenderblush", 0xfff0f5))
    t.append(("lawngreen", 0x7cfc00))
    t.append(("lemonchiffon", 0xfffacd))
    t.append(("lightblue", 0xadd8e6))
    t.append(("lightcoral", 0xf08080))
    t.append(("lightcyan", 0xe0ffff))
    t.append(("lightgoldenrodyellow", 0xfafad2))
    t.append(("lightgray", 0xd3d3d3))
    t.append(("lightgreen", 0x90ee90))
    t.append(("lightgrey", 0xd3d3d3))
    t.append(("lightpink", 0xffb6c1))
    t.append(("lightsalmon", 0xffa07a))
    t.append(("lightseagreen", 0x20b2aa))
    t.append(("lightskyblue", 0x87cefa))
    t.append(("lightslategray", 0x778899))
    t.append(("lightslategrey", 0x778899))
    t.append(("lightsteelblue", 0xb0c4de))
    t.append(("lightyellow", 0xffffe0))
    t.append(("lime", 0x00ff00))
    t.append(("limegreen", 0x32cd32))
    t.append(("linen", 0xfaf0e6))
    t.append(("magenta", 0xff00ff))
    t.append(("maroon", 0x800000))
    t.append(("mediumaquamarine", 0x66cdaa))
    t.append(("mediumblue", 0x0000cd))
    t.append(("mediumorchid", 0xba55d3))
    t.append(("mediumpurple", 0x9370db))
    t.append(("mediumseagreen", 0x3cb371))
    t.append(("mediumslateblue", 0x7b68ee))
    t.append(("mediumspringgreen", 0x00fa9a))
    t.append(("mediumturquoise", 0x48d1cc))
    t.append(("mediumvioletred", 0xc71585))
    t.append(("midnightblue", 0x191970))
    t.append(("mintcream", 0xf5fffa))
    t.append(("mistyrose", 0xffe4e1))
    t.append(("moccasin", 0xffe4b5))
    t.append(("navajowhite", 0xffdead))
    t.append(("navy", 0x000080))
    t.append(("oldlace", 0xfdf5e6))
    t.append(("olive", 0x808000))
    t.append(("olivedrab", 0x6b8e23))
    t.append(("orange", 0xffa500))
    t.append(("orangered", 0xff4500))
    t.append(("orchid", 0xda70d6))
    t.append(("palegoldenrod", 0xeee8aa))
    t.append(("palegreen", 0x98fb98))
    t.append(("paleturquoise", 0xafeeee))
    t.append(("palevioletred", 0xdb7093))
    t.append(("papayawhip", 0xffefd5))
    t.append(("peachpuff", 0xffdab9))
    t.append(("peru", 0xcd853f))
    t.append(("pink", 0xffc0cb))
    t.append(("plum", 0xdda0dd))
    t.append(("powderblue", 0xb0e0e6))
    t.append(("purple", 0x800080))
    t.append(("rebeccapurple", 0x663399))
    t.append(("red", 0xff0000))
    t.append(("rosybrown", 0xbc8f8f))
    t.append(("royalblue", 0x4169e1))
    t.append(("saddlebrown", 0x8b4513))
    t.append(("salmon", 0xfa8072))
    t.append(("sandybrown", 0xf4a460))
    t.append(("seagreen", 0x2e8b57))
    t.append(("seashell", 0xfff5ee))
    t.append(("sienna", 0xa0522d))
    t.append(("silver", 0xc0c0c0))
    t.append(("skyblue", 0x87ceeb))
    t.append(("slateblue", 0x6a5acd))
    t.append(("slategray", 0x708090))
    t.append(("slategrey", 0x708090))
    t.append(("snow", 0xfffafa))
    t.append(("springgreen", 0x00ff7f))
    t.append(("steelblue", 0x4682b4))
    t.append(("tan", 0xd2b48c))
    t.append(("teal", 0x008080))
    t.append(("thistle", 0xd8bfd8))
    t.append(("tomato", 0xff6347))
    t.append(("turquoise", 0x40e0d0))
    t.append(("violet", 0xee82ee))
    t.append(("wheat", 0xf5deb3))
    t.append(("white", 0xffffff))
    t.append(("whitesmoke", 0xf5f5f5))
    t.append(("yellow", 0xffff00))
    t.append(("yellowgreen", 0x9acd32))
    return t^


def named_color_count() -> Int:
    return 148


def named_color_at(i: Int) -> Tuple[String, Int]:
    return named_color_table()[i]


def _is_ws(c: UInt8) -> Bool:
    return c == 32 or (c >= 9 and c <= 13)


def _trim(s: String) -> String:
    var b = s.as_bytes()
    var lo = 0
    var hi = len(b)
    while lo < hi and _is_ws(b[lo]):
        lo += 1
    while hi > lo and _is_ws(b[hi - 1]):
        hi -= 1
    return _slice(s, lo, hi)


def _trim_end(s: String) -> String:
    var b = s.as_bytes()
    var hi = len(b)
    while hi > 0 and _is_ws(b[hi - 1]):
        hi -= 1
    return _slice(s, 0, hi)


def _slice(s: String, lo: Int, hi: Int) -> String:
    return String(s[byte=lo:hi])


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _eq_ci(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        if _lower(x[i]) != _lower(y[i]):
            return False
    return True


def _is_hex(c: UInt8) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70)


def _is_digit(c: UInt8) -> Bool:
    return c >= 48 and c <= 57


def _hex_char(v: Int) -> String:
    var digits = String("0123456789abcdef")
    return _slice(digits, v, v + 1)


def _hex2(v: Int) -> String:
    return _hex_char(v // 16) + _hex_char(v % 16)


def _format_rgb(r: Int, g: Int, b: Int) -> String:
    return "#" + _hex2(r) + _hex2(g) + _hex2(b)


def _normalize_digits(hex: String) -> String:
    """`#rgb`/`rrggbb` digits (no leading `#`) to lowercase `#rrggbb`, or "" when invalid."""
    var b = hex.as_bytes()
    for c in b:
        if not _is_hex(c):
            return String("")
    var repeat: Int
    if len(b) == 3:
        repeat = 2
    elif len(b) == 6:
        repeat = 1
    else:
        return String("")
    var out = String("#")
    for c in b:
        var lc = Int(_lower(c))
        var v = lc - 48 if lc <= 57 else lc - 97 + 10
        var ch = _hex_char(v)
        for _ in range(repeat):
            out += ch
    return out^


def normalize_hex(raw: String) -> String:
    var s = _trim(raw)
    var b = s.as_bytes()
    if len(b) == 0 or b[0] != 35:
        return String("")
    return _normalize_digits(_slice(s, 1, len(b)))


def _find_byte(s: String, ch: UInt8) -> Int:
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == ch:
            return i
    return -1


def _rfind_byte(s: String, ch: UInt8) -> Int:
    var b = s.as_bytes()
    var i = len(b) - 1
    while i >= 0:
        if b[i] == ch:
            return i
        i -= 1
    return -1


def _ends_with_byte(s: String, ch: UInt8) -> Bool:
    var b = s.as_bytes()
    return len(b) > 0 and b[len(b) - 1] == ch


def _strip_important(s: String) -> String:
    var bang = _rfind_byte(s, 33)
    if bang < 0:
        return s
    var rest = _trim(_slice(s, bang + 1, s.byte_length()))
    if _eq_ci(rest, "important"):
        return _trim_end(_slice(s, 0, bang))
    return s


def _split_on(s: String, sep: UInt8) -> List[String]:
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == sep:
            out.append(_trim(_slice(s, start, i)))
            start = i + 1
    out.append(_trim(_slice(s, start, len(b))))
    return out^


def _split_ws(s: String) -> List[String]:
    var out = List[String]()
    var b = s.as_bytes()
    var i = 0
    while i < len(b):
        while i < len(b) and _is_ws(b[i]):
            i += 1
        var start = i
        while i < len(b) and not _is_ws(b[i]):
            i += 1
        if i > start:
            out.append(_slice(s, start, i))
    return out^


def _is_f32_syntax(tok: String) -> Bool:
    """Accepts the f32::from_str grammar for finite decimal numbers (no inf/nan)."""
    var b = tok.as_bytes()
    var n = len(b)
    var i = 0
    if i < n and (b[i] == 43 or b[i] == 45):
        i += 1
    var mant = 0
    while i < n and _is_digit(b[i]):
        i += 1
        mant += 1
    if i < n and b[i] == 46:
        i += 1
        while i < n and _is_digit(b[i]):
            i += 1
            mant += 1
    if mant == 0:
        return False
    if i < n and (b[i] == 101 or b[i] == 69):
        i += 1
        if i < n and (b[i] == 43 or b[i] == 45):
            i += 1
        var ed = 0
        while i < n and _is_digit(b[i]):
            i += 1
            ed += 1
        if ed == 0:
            return False
    return i == n


def _parse_f32(tok: String) -> Tuple[Bool, Float32]:
    """f32::from_str for a plain token; fails for syntax errors and non-finite results."""
    if not _is_f32_syntax(tok):
        return (False, Float32(0))
    try:
        var v = Float32(Float64(tok))
        if not isfinite(v):
            return (False, Float32(0))
        return (True, v)
    except:
        return (False, Float32(0))


def _parse_number(tok: String) -> Tuple[Bool, Float32, Bool]:
    """Finite CSS number with its `%` flag; a `%` suffix is stripped before the number parse."""
    var b = tok.as_bytes()
    var n = len(b)
    var pct = n > 0 and b[n - 1] == 37
    var num = _slice(tok, 0, n - 1) if pct else tok
    var r = _parse_f32(num)
    return (r[0], r[1], pct)


def _clamp(v: Float32, lo: Float32, hi: Float32) -> Float32:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def _round_clamped(v: Float32) -> Int:
    """`v.round() as u8` for v already clamped to 0..=255 (round half away from zero)."""
    var t = Int(v)
    if v - Float32(t) >= Float32(0.5):
        t += 1
    return t


def _parse_alpha(tok: String) -> Tuple[Bool, Float32]:
    var r = _parse_number(tok)
    if not r[0]:
        return (False, Float32(0))
    var v = r[1] / Float32(100.0) if r[2] else r[1]
    return (True, _clamp(v, Float32(0.0), Float32(1.0)))


def _parse_rgb_channel(tok: String) -> Tuple[Bool, Int]:
    var r = _parse_number(tok)
    if not r[0]:
        return (False, 0)
    var v = r[1] * Float32(2.55) if r[2] else r[1]
    return (True, _round_clamped(_clamp(v, Float32(0.0), Float32(255.0))))


def _fmod(x: Float32, y: Float32) -> Float32:
    var q = Float64(x) / Float64(y)
    var t = Float64(Int(q))
    return Float32(Float64(x) - Float64(y) * t)


def _rem_euclid(x: Float32, y: Float32) -> Float32:
    var r = _fmod(x, y)
    if r < Float32(0.0):
        return r + y
    return r


def _parse_hue_deg(tok: String) -> Tuple[Bool, Float32]:
    # Suffix order mirrors UNITS: deg, grad, rad, turn (ASCII case-insensitive, first match wins).
    var num = tok
    var scale = 0
    if _ends_ci(tok, "deg"):
        num = _slice(tok, 0, len(tok.as_bytes()) - 3)
    elif _ends_ci(tok, "grad"):
        num = _slice(tok, 0, len(tok.as_bytes()) - 4)
        scale = 1
    elif _ends_ci(tok, "rad"):
        num = _slice(tok, 0, len(tok.as_bytes()) - 3)
        scale = 2
    elif _ends_ci(tok, "turn"):
        num = _slice(tok, 0, len(tok.as_bytes()) - 4)
        scale = 3
    var r = _parse_f32(num)
    if not r[0]:
        return (False, Float32(0))
    var v = r[1]
    var deg: Float32
    if scale == 0:
        deg = v
    elif scale == 1:
        deg = v * Float32(0.9)
    elif scale == 2:
        deg = v * Float32(57.2957795130823208767981548141051703)
    else:
        deg = v * Float32(360.0)
    if not isfinite(deg):
        return (False, Float32(0))
    return (True, _rem_euclid(deg, Float32(360.0)))


def _parse_percent_unit(tok: String) -> Tuple[Bool, Float32]:
    var b = tok.as_bytes()
    if len(b) == 0 or b[len(b) - 1] != 37:
        return (False, Float32(0))
    return _parse_alpha(tok)


def _split_color_args(inner: String) -> Tuple[Bool, List[String]]:
    """Three channel tokens of a functional colour, or (False, []) for invalid syntax or a
    fully transparent alpha."""
    var none = List[String]()
    var args = List[String]()
    var alpha = String("")
    var has_alpha = False
    if _find_byte(inner, 44) >= 0:
        if _find_byte(inner, 47) >= 0:
            return (False, none^)
        var parts = _split_on(inner, 44)
        if len(parts) < 3:
            return (False, none^)
        for k in range(3):
            if parts[k].byte_length() == 0:
                return (False, none^)
            args.append(parts[k])
        if len(parts) == 4:
            if parts[3].byte_length() == 0:
                return (False, none^)
            alpha = parts[3]
            has_alpha = True
        elif len(parts) != 3:
            return (False, none^)
    else:
        var slash = _find_byte(inner, 47)
        var rgb_part = inner
        if slash >= 0:
            var right = _trim(_slice(inner, slash + 1, inner.byte_length()))
            if _find_byte(right, 47) >= 0 or right.byte_length() == 0:
                return (False, none^)
            rgb_part = _trim(_slice(inner, 0, slash))
            alpha = right
            has_alpha = True
        var toks = _split_ws(rgb_part)
        if len(toks) != 3:
            return (False, none^)
        args = toks^
    if has_alpha:
        var a = _parse_alpha(alpha)
        if not a[0] or a[1] <= Float32(0.0):
            return (False, none^)
    return (True, args^)


def _parse_rgb_fn(inner: String) -> String:
    var sp = _split_color_args(inner)
    if not sp[0]:
        return String("")
    var args = sp[1].copy()
    var r = _parse_rgb_channel(args[0])
    if not r[0]:
        return String("")
    var g = _parse_rgb_channel(args[1])
    if not g[0]:
        return String("")
    var b = _parse_rgb_channel(args[2])
    if not b[0]:
        return String("")
    return _format_rgb(r[1], g[1], b[1])


def _parse_hsl_fn(inner: String) -> String:
    var sp = _split_color_args(inner)
    if not sp[0]:
        return String("")
    var args = sp[1].copy()
    var hr = _parse_hue_deg(args[0])
    if not hr[0]:
        return String("")
    var sr = _parse_percent_unit(args[1])
    if not sr[0]:
        return String("")
    var lr = _parse_percent_unit(args[2])
    if not lr[0]:
        return String("")
    var h = hr[1]
    var s = sr[1]
    var l = lr[1]
    # CSS Color Module Level 4 hslToRgb; h / 30 and a do not depend on n.
    var h30 = h / Float32(30.0)
    var one_minus_l = Float32(1.0) - l
    var a = s * (l if l < one_minus_l else one_minus_l)
    var rr = _hsl_channel(l, a, h30, Float32(0.0))
    var gg = _hsl_channel(l, a, h30, Float32(8.0))
    var bb = _hsl_channel(l, a, h30, Float32(4.0))
    return _format_rgb(rr, gg, bb)


def _hsl_channel(l: Float32, a: Float32, h30: Float32, n: Float32) -> Int:
    var k = _fmod(n + h30, Float32(12.0))
    var m1 = k - Float32(3.0)
    var m2 = Float32(9.0) - k
    var m = m1 if m1 < m2 else m2
    var c = l - a * _clamp(m, Float32(-1.0), Float32(1.0))
    return _round_clamped(_clamp(c * Float32(255.0), Float32(0.0), Float32(255.0)))


def _ends_ci(s: String, suffix: String) -> Bool:
    var b = s.as_bytes()
    var t = suffix.as_bytes()
    if len(b) < len(t):
        return False
    var off = len(b) - len(t)
    for i in range(len(t)):
        if _lower(b[off + i]) != _lower(t[i]):
            return False
    return True


def _lookup_named(name: String) -> Int:
    """RGB of a CSS named colour (ASCII case-insensitive), or -1."""
    var nb = name.as_bytes()
    if len(nb) == 0 or len(nb) > 20:
        return -1
    for c in nb:
        if c >= 128:
            return -1
    for entry in named_color_table():
        if _eq_ci(entry[0], name):
            return entry[1]
    return -1


def parse_css_color(raw: String) -> String:
    """Normalized lowercase `#rrggbb` for a CSS colour value, or "" when unsupported."""
    var s = _strip_important(_trim(raw))
    var b = s.as_bytes()
    if len(b) == 0:
        return String("")
    if b[0] == 35:
        var hex = _slice(s, 1, len(b))
        var hb = hex.as_bytes()
        for c in hb:
            if not _is_hex(c):
                return String("")
        var n = len(hb)
        if (n == 4 and hb[3] == 48) or (n == 8 and hb[6] == 48 and hb[7] == 48):
            return String("")
        var rgb = hex
        if n == 4:
            rgb = _slice(hex, 0, 3)
        elif n == 8:
            rgb = _slice(hex, 0, 6)
        return _normalize_digits(rgb)

    var paren = _find_byte(s, 40)
    if paren >= 0:
        var func = _trim(_slice(s, 0, paren))
        var rest = _slice(s, paren + 1, len(b))
        if not _ends_with_byte(rest, 41):
            return String("")
        var inner = _trim(_slice(rest, 0, len(rest.as_bytes()) - 1))
        if inner.byte_length() == 0 or _find_byte(inner, 40) >= 0 or _find_byte(inner, 41) >= 0:
            return String("")
        if _eq_ci(func, "rgb") or _eq_ci(func, "rgba"):
            return _parse_rgb_fn(inner)
        if _eq_ci(func, "hsl") or _eq_ci(func, "hsla"):
            return _parse_hsl_fn(inner)
        return String("")

    var rgb = _lookup_named(s)
    if rgb < 0:
        return String("")
    return _format_rgb(rgb // 65536, (rgb // 256) % 256, rgb % 256)


def parse_font_color(raw: String) -> String:
    """Legacy `<font color>` value: CSS colours plus bare 3- or 6-digit hex."""
    var s = _trim(raw)
    var css = parse_css_color(s)
    if len(css.as_bytes()) > 0:
        return css
    return _normalize_digits(s)
