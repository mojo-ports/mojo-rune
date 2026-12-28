# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/color.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS Color 4 and SVG color/paint parsing.

Named colors use a plain sorted table instead of the Rust front-coded packing; the lookup
result is the same (ASCII case-insensitive name to RGB).
"""

from std.math import floor

from rune_svg.svg_bytes import sub, trim, eq_ignore_ascii_case, parse_decimal, to_ascii_lower, find_str, split_ascii_ws

comptime RGBA = SIMD[DType.uint8, 4]

# PaintValue kinds.
comptime PAINT_NONE = 0
comptime PAINT_CURRENT_COLOR = 1
comptime PAINT_COLOR = 2
comptime PAINT_URL = 3


@fieldwise_init
struct PaintValue(Copyable, ImplicitlyCopyable, Movable):
    """Parsed fill or stroke paint. Color is used for PAINT_COLOR and the url fallback."""

    var kind: Int
    var color: RGBA
    var url_id: String
    var has_fallback: Bool
    var fallback: RGBA


def _round_half_away(x: Float64) -> Float64:
    var f = floor(x)
    if x - f >= 0.5:
        return f + 1.0
    return f


def _to_u8(x: Float64) -> UInt8:
    """Rust `(x).round() as u8` for x already clamped to [0, 255]."""
    var v = _round_half_away(x)
    if v < 0.0:
        return 0
    if v > 255.0:
        return 255
    return UInt8(Int(v))


def _clamp(x: Float64, lo: Float64, hi: Float64) -> Float64:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def parse_url_ref_with_tail(s: String) -> Optional[Tuple[String, String]]:
    """url(#id) at the start of s, returning (id without '#', trimmed remainder)."""
    var b = s.as_bytes()
    if len(b) < 6:
        return None
    if not eq_ignore_ascii_case(sub(s, 0, 4), "url("):
        return None
    var close = find_str(s, ")", 4)
    if close < 0:
        return None
    var inner = trim(sub(s, 4, close))
    var tail = trim(sub(s, close + 1, len(b)))
    var ib = inner.as_bytes()
    var unquoted: String
    if len(ib) >= 2 and ib[0] == 34 and ib[len(ib) - 1] == 34:
        unquoted = trim(sub(inner, 1, len(ib) - 1))
    elif len(ib) >= 2 and ib[0] == 39 and ib[len(ib) - 1] == 39:
        unquoted = trim(sub(inner, 1, len(ib) - 1))
    else:
        unquoted = trim(inner)
    var ub = unquoted.as_bytes()
    if len(ub) == 0 or ub[0] != 35:
        return None
    var id = sub(unquoted, 1, len(ub))
    if id.byte_length() == 0:
        return None
    return Optional(Tuple[String, String](id, tail))


def parse_url_ref(raw: String) -> Optional[String]:
    var r = parse_url_ref_with_tail(trim(raw))
    if not r:
        return None
    return Optional(r.value()[0])


def parse_paint(raw: String, current_color: RGBA, symbolic_current: Bool) -> Optional[PaintValue]:
    var t = trim(raw)
    if t.byte_length() == 0:
        return None
    if eq_ignore_ascii_case(t, "none"):
        return Optional(PaintValue(PAINT_NONE, RGBA(0), String(""), False, RGBA(0)))
    if symbolic_current and eq_ignore_ascii_case(t, "currentColor"):
        return Optional(PaintValue(PAINT_CURRENT_COLOR, RGBA(0), String(""), False, RGBA(0)))
    var url = parse_url_ref_with_tail(t)
    if url:
        var id = url.value()[0]
        var rest = url.value()[1]
        var has_fb = False
        var fb = RGBA(0)
        if not (rest.byte_length() == 0 or eq_ignore_ascii_case(rest, "none")):
            var c = parse_color(rest, current_color)
            if c:
                has_fb = True
                fb = c.value()
        return Optional(PaintValue(PAINT_URL, RGBA(0), id, has_fb, fb))
    var c = parse_color(t, current_color)
    if c:
        return Optional(PaintValue(PAINT_COLOR, c.value(), String(""), False, RGBA(0)))
    return None


def parse_color(raw: String, current_color: RGBA) -> Optional[RGBA]:
    var t = trim(raw)
    if t.byte_length() == 0 or t.byte_length() > 128:
        return None
    if eq_ignore_ascii_case(t, "currentColor"):
        return Optional(current_color)
    if eq_ignore_ascii_case(t, "transparent"):
        return Optional(RGBA(0, 0, 0, 0))
    var tb = t.as_bytes()
    if tb[0] == 35:
        return _parse_hex(sub(t, 1, len(tb)))
    var inner = _strip_fn(t, "rgb")
    if not inner:
        inner = _strip_fn(t, "rgba")
    if inner:
        return _parse_rgb_fn(inner.value())
    inner = _strip_fn(t, "hsl")
    if not inner:
        inner = _strip_fn(t, "hsla")
    if inner:
        return _parse_hsl_fn(inner.value())
    inner = _strip_fn(t, "color")
    if inner:
        return _parse_color_fn(inner.value())
    var named = _parse_named_color(t)
    if named:
        var rgb = named.value()
        return Optional(RGBA(rgb[0], rgb[1], rgb[2], 255))
    return None


def display_p3_to_srgb(r: Float64, g: Float64, b: Float64) -> Tuple[UInt8, UInt8, UInt8]:
    var pr = _srgb_to_linear(r)
    var pg = _srgb_to_linear(g)
    var pb = _srgb_to_linear(b)
    var sr = pr + 0.2249401762805596 * (pr - pg)
    var sg = pg + 0.0420569547096881 * (pg - pr)
    var sb = pb + 0.0196375545903344 * (pb - pr) + 0.0786360455506318 * (pb - pg)
    return (_encode_srgb_u8(sr), _encode_srgb_u8(sg), _encode_srgb_u8(sb))


def _srgb_to_linear(c0: Float64) -> Float64:
    if c0 != c0:
        return 0.0
    var c = _clamp(c0, -1e6, 1e6)
    var sign: Float64 = -1.0 if c < 0.0 else 1.0
    var a = abs(c)
    var lin: Float64
    if a <= 0.04045:
        lin = a / 12.92
    else:
        lin = pow((a + 0.055) / 1.055, 2.4)
    return sign * lin


def _encode_srgb_u8(lin: Float64) -> UInt8:
    if lin != lin:
        return 0
    var c = _clamp(lin, 0.0, 1.0)
    var gamma: Float64
    if c <= 0.0031308:
        gamma = 12.92 * c
    else:
        gamma = 1.055 * pow(c, 1.0 / 2.4) - 0.055
    return _to_u8(_clamp(gamma, 0.0, 1.0) * 255.0)


def _strip_fn(s: String, name: String) -> Optional[String]:
    var b = s.as_bytes()
    var nlen = name.byte_length()
    if len(b) <= nlen + 1:
        return None
    if not eq_ignore_ascii_case(sub(s, 0, nlen), name):
        return None
    if b[nlen] != 40 or b[len(b) - 1] != 41:
        return None
    return Optional(trim(sub(s, nlen + 1, len(b) - 1)))


def _hex_val(c: UInt8) -> Int:
    if 48 <= c <= 57:
        return Int(c) - 48
    if 97 <= c <= 102:
        return Int(c) - 97 + 10
    if 65 <= c <= 70:
        return Int(c) - 65 + 10
    return -1


def _parse_hex(hex: String) -> Optional[RGBA]:
    var b = hex.as_bytes()
    var n = len(b)
    if n == 3 or n == 4 or n == 6 or n == 8:
        var v = List[Int]()
        for k in range(n):
            var h = _hex_val(b[k])
            if h < 0:
                return None
            v.append(h)
        if n == 3:
            return Optional(RGBA(UInt8(v[0] * 17), UInt8(v[1] * 17), UInt8(v[2] * 17), 255))
        if n == 4:
            return Optional(RGBA(UInt8(v[0] * 17), UInt8(v[1] * 17), UInt8(v[2] * 17), UInt8(v[3] * 17)))
        if n == 6:
            return Optional(RGBA(UInt8(v[0] * 16 + v[1]), UInt8(v[2] * 16 + v[3]), UInt8(v[4] * 16 + v[5]), 255))
        return Optional(
            RGBA(
                UInt8(v[0] * 16 + v[1]),
                UInt8(v[2] * 16 + v[3]),
                UInt8(v[4] * 16 + v[5]),
                UInt8(v[6] * 16 + v[7]),
            )
        )
    return None


def _split_channels(inner: String) -> Tuple[String, Optional[String]]:
    var slash = find_str(inner, "/", 0)
    if slash >= 0:
        return (trim(sub(inner, 0, slash)), Optional(trim(sub(inner, slash + 1, inner.byte_length()))))
    return (inner, Optional[String]())


def _split_parts(channels: String) -> List[String]:
    var out = List[String]()
    if find_str(channels, ",", 0) >= 0:
        var cur = 0
        var b = channels.as_bytes()
        for k in range(len(b) + 1):
            if k == len(b) or b[k] == 44:
                out.append(trim(sub(channels, cur, k)))
                cur = k + 1
        return out^
    return split_ascii_ws(channels)


def _parse_alpha_u8(s: String) -> Optional[UInt8]:
    if eq_ignore_ascii_case(s, "none"):
        return Optional(UInt8(0))
    var b = s.as_bytes()
    if len(b) > 0 and b[len(b) - 1] == 37:
        var v = parse_decimal(trim(sub(s, 0, len(b) - 1)))
        if not v:
            return None
        var x = v.value()
        if not _finite(x):
            return None
        return Optional(_to_u8(_clamp(x / 100.0, 0.0, 1.0) * 255.0))
    var v = parse_decimal(s)
    if not v:
        return None
    var x = v.value()
    if not _finite(x):
        return None
    return Optional(_to_u8(_clamp(x, 0.0, 1.0) * 255.0))


def _finite(x: Float64) -> Bool:
    return x == x and abs(x) < 1.7976931348623157e308


def _parse_channel_u8(s: String) -> Optional[UInt8]:
    if eq_ignore_ascii_case(s, "none"):
        return Optional(UInt8(0))
    var b = s.as_bytes()
    if len(b) > 0 and b[len(b) - 1] == 37:
        var v = parse_decimal(trim(sub(s, 0, len(b) - 1)))
        if not v:
            return None
        var x = v.value()
        if not _finite(x):
            return None
        return Optional(_to_u8(_clamp(x / 100.0, 0.0, 1.0) * 255.0))
    var v = parse_decimal(s)
    if not v:
        return None
    var x = v.value()
    if not _finite(x):
        return None
    return Optional(_to_u8(_clamp(x, 0.0, 255.0)))


def _parse_rgb_fn(inner: String) -> Optional[RGBA]:
    var sp = _split_channels(inner)
    var parts = _split_parts(sp[0])
    if len(parts) < 3 or len(parts) > 4:
        return None
    var r = _parse_channel_u8(parts[0])
    var g = _parse_channel_u8(parts[1])
    var b = _parse_channel_u8(parts[2])
    if not r or not g or not b:
        return None
    var a: UInt8 = 255
    var alpha_str: Optional[String] = sp[1]
    if not alpha_str and len(parts) == 4:
        alpha_str = Optional(parts[3])
    if alpha_str:
        var av = _parse_alpha_u8(alpha_str.value())
        if not av:
            return None
        a = av.value()
    return Optional(RGBA(r.value(), g.value(), b.value(), a))


def _parse_hue_deg(s: String) -> Optional[Float64]:
    if eq_ignore_ascii_case(s, "none"):
        return Optional(0.0)
    var num = s
    var scale: Float64 = 1.0
    var sb = s.byte_length()
    if sb >= 3 and sub(s, sb - 3, sb) == "deg":
        num = sub(s, 0, sb - 3)
        scale = 1.0
    elif sb >= 4 and sub(s, sb - 4, sb) == "grad":
        num = sub(s, 0, sb - 4)
        scale = 0.9
    elif sb >= 3 and sub(s, sb - 3, sb) == "rad":
        num = sub(s, 0, sb - 3)
        scale = 180.0 / 3.141592653589793
    elif sb >= 4 and sub(s, sb - 4, sb) == "turn":
        num = sub(s, 0, sb - 4)
        scale = 360.0
    var v = parse_decimal(trim(num))
    if not v:
        return None
    var deg = v.value() * scale
    if not _finite(deg):
        return None
    # Rust rem_euclid(360): Mojo's float % is floored, which gives the same result here.
    return Optional(deg % 360.0)


def _parse_unit_pct(s: String) -> Optional[Float64]:
    if eq_ignore_ascii_case(s, "none"):
        return Optional(0.0)
    var sb = s.byte_length()
    var body = s
    if sb > 0 and s.as_bytes()[sb - 1] == 37:
        body = sub(s, 0, sb - 1)
    var v = parse_decimal(trim(body))
    if not v:
        return None
    var x = v.value()
    if not _finite(x):
        return None
    return Optional(_clamp(x / 100.0, 0.0, 1.0))


def _hsl_to_rgb(h: Float64, s: Float64, l: Float64) -> Tuple[UInt8, UInt8, UInt8]:
    var c = (1.0 - abs(2.0 * l - 1.0)) * s
    var x = c * (1.0 - abs((h / 60.0) % 2.0 - 1.0))
    var m = l - c * 0.5
    var sector = Int(h) // 60
    var r1: Float64
    var g1: Float64
    var b1: Float64
    if sector == 0:
        r1 = c
        g1 = x
        b1 = 0.0
    elif sector == 1:
        r1 = x
        g1 = c
        b1 = 0.0
    elif sector == 2:
        r1 = 0.0
        g1 = c
        b1 = x
    elif sector == 3:
        r1 = 0.0
        g1 = x
        b1 = c
    elif sector == 4:
        r1 = x
        g1 = 0.0
        b1 = c
    else:
        r1 = c
        g1 = 0.0
        b1 = x
    return (
        _to_u8(_clamp(r1 + m, 0.0, 1.0) * 255.0),
        _to_u8(_clamp(g1 + m, 0.0, 1.0) * 255.0),
        _to_u8(_clamp(b1 + m, 0.0, 1.0) * 255.0),
    )


def _parse_hsl_fn(inner: String) -> Optional[RGBA]:
    var sp = _split_channels(inner)
    var parts = _split_parts(sp[0])
    if len(parts) < 3 or len(parts) > 4:
        return None
    var h = _parse_hue_deg(parts[0])
    var s = _parse_unit_pct(parts[1])
    var l = _parse_unit_pct(parts[2])
    if not h or not s or not l:
        return None
    var a: UInt8 = 255
    var alpha_str: Optional[String] = sp[1]
    if not alpha_str and len(parts) == 4:
        alpha_str = Optional(parts[3])
    if alpha_str:
        var av = _parse_alpha_u8(alpha_str.value())
        if not av:
            return None
        a = av.value()
    var rgb = _hsl_to_rgb(h.value(), s.value(), l.value())
    return Optional(RGBA(rgb[0], rgb[1], rgb[2], a))


def _parse_color_fn(inner: String) -> Optional[RGBA]:
    var sp = _split_channels(inner)
    var parts = split_ascii_ws(sp[0])
    if len(parts) != 4:
        return None
    var space = parts[0]
    var is_p3 = eq_ignore_ascii_case(space, "display-p3")
    if not is_p3 and not eq_ignore_ascii_case(space, "srgb"):
        return None
    var comps = List[Float64]()
    for k in range(1, 4):
        var s = parts[k]
        var val: Float64
        if eq_ignore_ascii_case(s, "none"):
            val = 0.0
        else:
            var sb = s.byte_length()
            if sb > 0 and s.as_bytes()[sb - 1] == 37:
                var v = parse_decimal(trim(sub(s, 0, sb - 1)))
                if not v or not _finite(v.value()):
                    return None
                val = v.value() / 100.0
            else:
                var v = parse_decimal(s)
                if not v or not _finite(v.value()):
                    return None
                val = v.value()
        comps.append(val)
    var a: UInt8 = 255
    if sp[1]:
        var av = _parse_alpha_u8(sp[1].value())
        if not av:
            return None
        a = av.value()
    if is_p3:
        var rgb = display_p3_to_srgb(comps[0], comps[1], comps[2])
        return Optional(RGBA(rgb[0], rgb[1], rgb[2], a))
    return Optional(
        RGBA(
            _to_u8(_clamp(comps[0], 0.0, 1.0) * 255.0),
            _to_u8(_clamp(comps[1], 0.0, 1.0) * 255.0),
            _to_u8(_clamp(comps[2], 0.0, 1.0) * 255.0),
            a,
        )
    )


@fieldwise_init
struct _Named(Copyable, ImplicitlyCopyable, Movable):
    var name: String
    var r: UInt8
    var g: UInt8
    var b: UInt8


def _named(name: String, r: Int, g: Int, b: Int) -> _Named:
    return _Named(name, UInt8(r), UInt8(g), UInt8(b))


def _named_table() -> List[_Named]:
    var t = List[_Named]()
    t.append(_named("aliceblue", 240, 248, 255))
    t.append(_named("antiquewhite", 250, 235, 215))
    t.append(_named("aqua", 0, 255, 255))
    t.append(_named("aquamarine", 127, 255, 212))
    t.append(_named("azure", 240, 255, 255))
    t.append(_named("beige", 245, 245, 220))
    t.append(_named("bisque", 255, 228, 196))
    t.append(_named("black", 0, 0, 0))
    t.append(_named("blanchedalmond", 255, 235, 205))
    t.append(_named("blue", 0, 0, 255))
    t.append(_named("blueviolet", 138, 43, 226))
    t.append(_named("brown", 165, 42, 42))
    t.append(_named("burlywood", 222, 184, 135))
    t.append(_named("cadetblue", 95, 158, 160))
    t.append(_named("chartreuse", 127, 255, 0))
    t.append(_named("chocolate", 210, 105, 30))
    t.append(_named("coral", 255, 127, 80))
    t.append(_named("cornflowerblue", 100, 149, 237))
    t.append(_named("cornsilk", 255, 248, 220))
    t.append(_named("crimson", 220, 20, 60))
    t.append(_named("cyan", 0, 255, 255))
    t.append(_named("darkblue", 0, 0, 139))
    t.append(_named("darkcyan", 0, 139, 139))
    t.append(_named("darkgoldenrod", 184, 134, 11))
    t.append(_named("darkgray", 169, 169, 169))
    t.append(_named("darkgreen", 0, 100, 0))
    t.append(_named("darkgrey", 169, 169, 169))
    t.append(_named("darkkhaki", 189, 183, 107))
    t.append(_named("darkmagenta", 139, 0, 139))
    t.append(_named("darkolivegreen", 85, 107, 47))
    t.append(_named("darkorange", 255, 140, 0))
    t.append(_named("darkorchid", 153, 50, 204))
    t.append(_named("darkred", 139, 0, 0))
    t.append(_named("darksalmon", 233, 150, 122))
    t.append(_named("darkseagreen", 143, 188, 143))
    t.append(_named("darkslateblue", 72, 61, 139))
    t.append(_named("darkslategray", 47, 79, 79))
    t.append(_named("darkslategrey", 47, 79, 79))
    t.append(_named("darkturquoise", 0, 206, 209))
    t.append(_named("darkviolet", 148, 0, 211))
    t.append(_named("deeppink", 255, 20, 147))
    t.append(_named("deepskyblue", 0, 191, 255))
    t.append(_named("dimgray", 105, 105, 105))
    t.append(_named("dimgrey", 105, 105, 105))
    t.append(_named("dodgerblue", 30, 144, 255))
    t.append(_named("firebrick", 178, 34, 34))
    t.append(_named("floralwhite", 255, 250, 240))
    t.append(_named("forestgreen", 34, 139, 34))
    t.append(_named("fuchsia", 255, 0, 255))
    t.append(_named("gainsboro", 220, 220, 220))
    t.append(_named("ghostwhite", 248, 248, 255))
    t.append(_named("gold", 255, 215, 0))
    t.append(_named("goldenrod", 218, 165, 32))
    t.append(_named("gray", 128, 128, 128))
    t.append(_named("green", 0, 128, 0))
    t.append(_named("greenyellow", 173, 255, 47))
    t.append(_named("grey", 128, 128, 128))
    t.append(_named("honeydew", 240, 255, 240))
    t.append(_named("hotpink", 255, 105, 180))
    t.append(_named("indianred", 205, 92, 92))
    t.append(_named("indigo", 75, 0, 130))
    t.append(_named("ivory", 255, 255, 240))
    t.append(_named("khaki", 240, 230, 140))
    t.append(_named("lavender", 230, 230, 250))
    t.append(_named("lavenderblush", 255, 240, 245))
    t.append(_named("lawngreen", 124, 252, 0))
    t.append(_named("lemonchiffon", 255, 250, 205))
    t.append(_named("lightblue", 173, 216, 230))
    t.append(_named("lightcoral", 240, 128, 128))
    t.append(_named("lightcyan", 224, 255, 255))
    t.append(_named("lightgoldenrodyellow", 250, 250, 210))
    t.append(_named("lightgray", 211, 211, 211))
    t.append(_named("lightgreen", 144, 238, 144))
    t.append(_named("lightgrey", 211, 211, 211))
    t.append(_named("lightpink", 255, 182, 193))
    t.append(_named("lightsalmon", 255, 160, 122))
    t.append(_named("lightseagreen", 32, 178, 170))
    t.append(_named("lightskyblue", 135, 206, 250))
    t.append(_named("lightslategray", 119, 136, 153))
    t.append(_named("lightslategrey", 119, 136, 153))
    t.append(_named("lightsteelblue", 176, 196, 222))
    t.append(_named("lightyellow", 255, 255, 224))
    t.append(_named("lime", 0, 255, 0))
    t.append(_named("limegreen", 50, 205, 50))
    t.append(_named("linen", 250, 240, 230))
    t.append(_named("magenta", 255, 0, 255))
    t.append(_named("maroon", 128, 0, 0))
    t.append(_named("mediumaquamarine", 102, 205, 170))
    t.append(_named("mediumblue", 0, 0, 205))
    t.append(_named("mediumorchid", 186, 85, 211))
    t.append(_named("mediumpurple", 147, 112, 219))
    t.append(_named("mediumseagreen", 60, 179, 113))
    t.append(_named("mediumslateblue", 123, 104, 238))
    t.append(_named("mediumspringgreen", 0, 250, 154))
    t.append(_named("mediumturquoise", 72, 209, 204))
    t.append(_named("mediumvioletred", 199, 21, 133))
    t.append(_named("midnightblue", 25, 25, 112))
    t.append(_named("mintcream", 245, 255, 250))
    t.append(_named("mistyrose", 255, 228, 225))
    t.append(_named("moccasin", 255, 228, 181))
    t.append(_named("navajowhite", 255, 222, 173))
    t.append(_named("navy", 0, 0, 128))
    t.append(_named("oldlace", 253, 245, 230))
    t.append(_named("olive", 128, 128, 0))
    t.append(_named("olivedrab", 107, 142, 35))
    t.append(_named("orange", 255, 165, 0))
    t.append(_named("orangered", 255, 69, 0))
    t.append(_named("orchid", 218, 112, 214))
    t.append(_named("palegoldenrod", 238, 232, 170))
    t.append(_named("palegreen", 152, 251, 152))
    t.append(_named("paleturquoise", 175, 238, 238))
    t.append(_named("palevioletred", 219, 112, 147))
    t.append(_named("papayawhip", 255, 239, 213))
    t.append(_named("peachpuff", 255, 218, 185))
    t.append(_named("peru", 205, 133, 63))
    t.append(_named("pink", 255, 192, 203))
    t.append(_named("plum", 221, 160, 221))
    t.append(_named("powderblue", 176, 224, 230))
    t.append(_named("purple", 128, 0, 128))
    t.append(_named("rebeccapurple", 102, 51, 153))
    t.append(_named("red", 255, 0, 0))
    t.append(_named("rosybrown", 188, 143, 143))
    t.append(_named("royalblue", 65, 105, 225))
    t.append(_named("saddlebrown", 139, 69, 19))
    t.append(_named("salmon", 250, 128, 114))
    t.append(_named("sandybrown", 244, 164, 96))
    t.append(_named("seagreen", 46, 139, 87))
    t.append(_named("seashell", 255, 245, 238))
    t.append(_named("sienna", 160, 82, 45))
    t.append(_named("silver", 192, 192, 192))
    t.append(_named("skyblue", 135, 206, 235))
    t.append(_named("slateblue", 106, 90, 205))
    t.append(_named("slategray", 112, 128, 144))
    t.append(_named("slategrey", 112, 128, 144))
    t.append(_named("snow", 255, 250, 250))
    t.append(_named("springgreen", 0, 255, 127))
    t.append(_named("steelblue", 70, 130, 180))
    t.append(_named("tan", 210, 180, 140))
    t.append(_named("teal", 0, 128, 128))
    t.append(_named("thistle", 216, 191, 216))
    t.append(_named("tomato", 255, 99, 71))
    t.append(_named("turquoise", 64, 224, 208))
    t.append(_named("violet", 238, 130, 238))
    t.append(_named("wheat", 245, 222, 179))
    t.append(_named("white", 255, 255, 255))
    t.append(_named("whitesmoke", 245, 245, 245))
    t.append(_named("yellow", 255, 255, 0))
    t.append(_named("yellowgreen", 154, 205, 50))
    return t^


def _parse_named_color(s: String) -> Optional[Tuple[UInt8, UInt8, UInt8]]:
    if s.byte_length() == 0 or s.byte_length() > 20:
        return None
    var lower = to_ascii_lower(s)
    for c in _named_table():
        if c.name == lower:
            return Optional((c.r, c.g, c.b))
    return None
