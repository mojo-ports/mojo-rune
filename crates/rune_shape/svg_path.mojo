# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/svg_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG 2 path data (`d`) lexer, parser, and arc-to-cubic conversion (Path::from_svg).

Follows the W3C SVG 2 path grammar and Blink's error handling: parsing stops at the first syntax
error or non-finite number and keeps every command parsed before it.

Deviations: the `SvgPathSink` trait is ported as a Mojo trait, and `parse_svg_path[S]` is generic
over the sink (monomorphised, not a trait object). The `PathSink` that builds a `Path` is the
`path_from_svg` sink; the tests use a recording and a counting sink. Upstream's `Lexer` methods are
`Lexer.scan_number` (Optional) and `Lexer.number` (raises). The SWAR byte-mask helpers and the
whitespace table are plain functions (`eq_byte_mask`, `non_ws_mask`, `skip_ws_len`, `svg_ws`); the
word-at-a-time path upstream uses for `skip_ws_len` is replaced by a byte loop with the same result.
Blink-exact decimal path (`parse_exact_f32` upstream) converts through Float64 and then rounds to
Float32, which can differ from a correctly rounded f32 parse by one ulp in rare cases.
"""
from std.math import abs, atan2, ceil, cos, inf, isfinite, sin, sqrt, tan
from rune_shape.path import Path, V2

comptime FRAC_PI_2_64: Float64 = 1.5707963267948966
comptime TAU_64: Float64 = 6.283185307179586
comptime RADS_PER_DEG_64: Float64 = 3.141592653589793 / 180.0
comptime F32_MAX_64: Float64 = 3.4028234663852886e38


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _is_ws(b: UInt8) -> Bool:
    # SVG 2 whitespace: tab, line feed, form feed, carriage return, space.
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _is_normal(x: Float32) -> Bool:
    """Rust `is_normal`: finite, non-zero and not subnormal."""
    return isfinite(x) and abs(x) >= Float32(1.1754944e-38)


def _powidf2(a: Float64, n: Int) -> Float64:
    """Repeated-squaring integer power, as compiler-rt's `__powidf2` (behind Rust `powi`)."""
    var recip = n < 0
    var b = n if n >= 0 else -n
    var r: Float64 = 1.0
    var x = a
    while True:
        if (b & 1) != 0:
            r *= x
        b = b >> 1
        if b == 0:
            break
        x *= x
    return 1.0 / r if recip else r


@fieldwise_init
struct _Scan(Copyable, ImplicitlyCopyable):
    var ok: Bool
    var value: Float32
    var end: Int


def _parse_long_integer(s: List[UInt8], a: Int, b: Int) -> Float32:
    """Sums 8 or more non-zero-leading integer digits right to left in f32 (Blink's order)."""
    var sum: Float32 = 0.0
    var mul: Float32 = 1.0
    var k = b - 1
    while k >= a:
        var c = s[k]
        if c != 48:
            sum = sum + mul * Float32(Int(c) - 48)
        mul = mul * 10.0
        k -= 1
    return sum


def _parse_exact(s: List[UInt8], start: Int, end: Int, neg: Bool, exp: Int) -> Float32:
    """Decimal value of the digits in s[start:end] times 10^exp, rounded to f32 (inf on failure)."""
    var digits = String()
    var frac_count = 0
    var seen_dot = False
    for k in range(start, end):
        var c = s[k]
        if c == 101 or c == 69:
            break
        if _is_digit(c):
            digits += chr(Int(c))
            if seen_dot:
                frac_count += 1
        elif c == 46:
            seen_dot = True
    if digits.byte_length() == 0:
        digits = String("0")
    var text = String("-") if neg else String()
    text += digits + "e" + String(exp - frac_count)
    try:
        return Float32(atof(text))
    except:
        return -inf[DType.float32]() if neg else inf[DType.float32]()


def _scan_number(s: List[UInt8], start: Int) -> _Scan:
    """One SVG number at `start`: `sign? (digits ('.' digits?)? | '.' digits) exponent?`.

    Mirrors Blink's `GenericParseNumber` as the upstream scanner does: integer digits summed
    from the right, decimal digits times a running power of 0.1, and exact conversion for the
    extreme cases. Returns `ok` false when no digit is present; `end` is the first unread byte.
    """
    var n = len(s)
    var i = start
    var sign: Float32 = 1.0
    if i < n and s[i] == 45:
        sign = -1.0
        i += 1
    elif i < n and s[i] == 43:
        i += 1
    var int_start = i
    while i < n and s[i] == 48:
        i += 1
    var nz_start = i
    # Up to 7 non-zero-leading digits fit exactly in u32 (below 2^24 in f32).
    var acc: UInt32 = 0
    var fast_end = min(nz_start + 7, n)
    while i < fast_end:
        var b = s[i]
        if not _is_digit(b):
            break
        acc = acc * 10 + UInt32(Int(b) - 48)
        i += 1
    var integer: Float32
    if i == fast_end and i < n and _is_digit(s[i]):
        while i < n and _is_digit(s[i]):
            i += 1
        integer = _parse_long_integer(s, nz_start, i)
    else:
        integer = Float32(acc)
    var int_end = i
    var had_nonzero = nz_start < int_end
    var saw_digit = int_start < int_end
    var dec_sum: Float32 = 0.0
    if i < n and s[i] == 46:
        i += 1
        var frac_start = i
        var frac: Float32 = 1.0
        while i < n:
            var b = s[i]
            if not _is_digit(b):
                break
            var d = Int(b) - 48
            frac = frac * 0.1
            dec_sum = dec_sum + Float32(d) * frac
            had_nonzero = had_nonzero or d != 0
            i += 1
        saw_digit = saw_digit or i > frac_start
    if not saw_digit:
        return _Scan(False, 0.0, start)
    var number = (integer + dec_sum) * sign
    if i < n and (s[i] == 101 or s[i] == 69):
        var mark = i
        i += 1
        var exp_neg = False
        if i < n and s[i] == 45:
            exp_neg = True
            i += 1
        elif i < n and s[i] == 43:
            i += 1
        var exp_start = i
        # Exponent as i32 with checked arithmetic; overflow leaves it unknown.
        var exp = 0
        var exp_ok = True
        while i < n and _is_digit(s[i]):
            var d = Int(s[i]) - 48
            if exp_ok:
                var scaled = exp * 10
                var nxt = scaled - d if exp_neg else scaled + d
                if scaled < -2147483648 or scaled > 2147483647 or nxt < -2147483648 or nxt > 2147483647:
                    exp_ok = False
                else:
                    exp = nxt
            i += 1
        if i > exp_start:
            if not had_nonzero:
                return _Scan(True, 0.0 * sign, i)
            if not exp_ok:
                return _Scan(True, 0.0 * sign if exp_neg else sign * inf[DType.float32](), i)
            if not isfinite(integer) or not _is_normal(number) or exp < -37 or exp > 38:
                return _Scan(True, _parse_exact(s, start, i, sign < 0.0, exp), i)
            var scale = _powidf2(10.0, exp)
            return _Scan(True, number if exp == 0 else number * Float32(scale), i)
        i = mark
    if not isfinite(integer) or (not _is_normal(number) and had_nonzero):
        return _Scan(True, _parse_exact(s, start, i, sign < 0.0, 0), i)
    return _Scan(True, number, i)


@fieldwise_init
struct Lexer(Movable):
    var s: List[UInt8]
    var i: Int

    def peek(self) -> Int:
        if self.i < len(self.s):
            return Int(self.s[self.i])
        return -1

    def skip_ws(mut self):
        while self.i < len(self.s) and _is_ws(self.s[self.i]):
            self.i += 1

    def skip_comma_ws(mut self):
        self.skip_ws()
        if self.peek() == 44:
            self.i += 1
            self.skip_ws()

    def at_number(self) -> Bool:
        var c = self.peek()
        return (c >= 48 and c <= 57) or c == 46 or c == 45 or c == 43

    def scan_number(mut self) -> Optional[Float32]:
        """One number at the cursor, without a trailing separator (upstream `scan_number`).

        Returns None and leaves the cursor unchanged when no digit is present.
        """
        var r = _scan_number(self.s, self.i)
        if not r.ok:
            return None
        self.i = r.end
        return r.value

    def number(mut self) raises -> Float32:
        """A number plus an optional separator; raises on no number or a non-finite one.

        The cursor moves past the number and separator before the finite check (upstream).
        """
        var r = _scan_number(self.s, self.i)
        if not r.ok:
            raise Error("svg: expected number")
        self.i = r.end
        self.skip_comma_ws()
        if not isfinite(r.value):
            raise Error("svg: non-finite number")
        return r.value

    def flag(mut self) raises -> Bool:
        var c = self.peek()
        var v: Bool
        if c == 48:
            v = False
        elif c == 49:
            v = True
        else:
            raise Error("svg: expected arc flag")
        self.i += 1
        self.skip_comma_ws()
        return v

    def pair(mut self) raises -> V2:
        var x = self.number()
        var y = self.number()
        return V2(x, y)


def _reflect(about: V2, of: V2) -> V2:
    return V2(2.0 * about[0] - of[0], 2.0 * about[1] - of[1])


def _map_pt(cx: Float64, cy: Float64, rx: Float64, ry: Float64, cos_phi: Float64, sin_phi: Float64, x: Float64, y: Float64) -> V2:
    return V2(
        Float32(cx + cos_phi * rx * x - sin_phi * ry * y),
        Float32(cy + sin_phi * rx * x + cos_phi * ry * y),
    )


def _arc_to_cubics(
    mut path: Path,
    from_pt: V2,
    rx0: Float32,
    ry0: Float32,
    angle_deg: Float32,
    large_arc: Bool,
    sweep: Bool,
    to: V2,
):
    """Converts an SVG 2 elliptical arc (endpoint form, Appendix B.2.4 and B.2.5) to cubic
    segments of at most 90 degrees and appends them to `path`."""
    var rx = abs(Float64(rx0))
    var ry = abs(Float64(ry0))
    if not isfinite(rx) or not isfinite(ry) or rx == 0.0 or ry == 0.0:
        path._push_line_to(to)
        return
    var phi = Float64(angle_deg) * RADS_PER_DEG_64
    var sin_phi = sin(phi)
    var cos_phi = cos(phi)

    # B.2.4 step 1: half-chord in the ellipse frame.
    var dx2 = (Float64(from_pt[0]) - Float64(to[0])) * 0.5
    var dy2 = (Float64(from_pt[1]) - Float64(to[1])) * 0.5
    var x1p = cos_phi * dx2 + sin_phi * dy2
    var y1p = -sin_phi * dx2 + cos_phi * dy2

    # B.2.5: scale radii up when they cannot reach between the endpoints.
    var rx2 = rx * rx
    var ry2 = ry * ry
    if rx2 == 0.0 or ry2 == 0.0:
        path._push_line_to(to)
        return
    var x1p2 = x1p * x1p
    var y1p2 = y1p * y1p
    var lam = x1p2 / rx2 + y1p2 / ry2
    if not isfinite(lam):
        path._push_line_to(to)
        return
    if lam > 1.0:
        var s = sqrt(lam)
        rx *= s
        ry *= s
        rx2 = rx * rx
        ry2 = ry * ry

    # B.2.4 step 2: centre in the rotated frame.
    var denom = rx2 * y1p2 + ry2 * x1p2
    var prod = rx2 * ry2
    if not isfinite(prod) or denom <= 0.0 or not isfinite(denom):
        path._push_line_to(to)
        return
    var num = prod - denom
    if num < 0.0:
        num = 0.0
    var sgn = -1.0 if large_arc == sweep else 1.0
    var coef = sqrt(num / denom) * sgn
    var cxp = coef * (rx * y1p / ry)
    var cyp = coef * -(ry * x1p / rx)

    # B.2.4 step 3: centre in the original frame.
    var mid_x = (Float64(from_pt[0]) + Float64(to[0])) * 0.5
    var mid_y = (Float64(from_pt[1]) + Float64(to[1])) * 0.5
    var cx = cos_phi * cxp - sin_phi * cyp + mid_x
    var cy = sin_phi * cxp + cos_phi * cyp + mid_y
    var mx = F32_MAX_64 * 0.25
    if not isfinite(cx) or not isfinite(cy) or rx > mx or ry > mx or abs(cx) > mx or abs(cy) > mx:
        path._push_line_to(to)
        return

    # B.2.4 step 4: start and sweep angles on the unit circle.
    var ux = (x1p - cxp) / rx
    var uy = (y1p - cyp) / ry
    var vx = (-x1p - cxp) / rx
    var vy = (-y1p - cyp) / ry
    var theta1 = atan2(uy, ux)
    var dtheta = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
    if not sweep and dtheta > 0.0:
        dtheta -= TAU_64
    elif sweep and dtheta < 0.0:
        dtheta += TAU_64
    if abs(dtheta) < 1e-9 or not isfinite(dtheta):
        path._push_line_to(to)
        return

    var segs_f = ceil(abs(dtheta) / FRAC_PI_2_64)
    if segs_f < 1.0:
        segs_f = 1.0
    var segs = Int(segs_f)
    var delta = dtheta / Float64(segs)
    var alpha = (4.0 / 3.0) * tan(delta * 0.25)

    for i in range(segs):
        var t0 = theta1 + Float64(i) * delta
        var t1 = t0 + delta
        var s0 = sin(t0)
        var c0 = cos(t0)
        var s1 = sin(t1)
        var c1 = cos(t1)
        var cp1 = _map_pt(cx, cy, rx, ry, cos_phi, sin_phi, c0 - alpha * s0, s0 + alpha * c0)
        var cp2 = _map_pt(cx, cy, rx, ry, cos_phi, sin_phi, c1 + alpha * s1, s1 - alpha * c1)
        var end = to if i + 1 == segs else _map_pt(cx, cy, rx, ry, cos_phi, sin_phi, c1, s1)
        if (
            isfinite(cp1[0]) and isfinite(cp1[1]) and isfinite(cp2[0]) and isfinite(cp2[1])
            and isfinite(end[0]) and isfinite(end[1])
        ):
            path._push_cubic_to(cp1, cp2, end)
        else:
            path._push_line_to(to)
            return


trait SvgPathSink:
    """Receiver for parsed SVG 2 path commands (upstream `SvgPathSink`).

    Mojo has no trait objects, so the parser is generic over the sink: `parse_svg_path[S]` is
    the monomorphised form of upstream's `&mut impl SvgPathSink`.
    """

    def is_empty(self) -> Bool: ...
    def move_to(mut self, p: V2): ...
    def line_to(mut self, p: V2): ...
    def quad_to(mut self, c: V2, p: V2): ...
    def curve_to(mut self, c1: V2, c2: V2, p: V2): ...
    def arc_to(mut self, from_pt: V2, rx: Float32, ry: Float32, angle: Float32, large: Bool, sweep: Bool, to: V2): ...
    def close(mut self): ...


struct PathSink(SvgPathSink, Movable):
    """Writes parsed commands into a Path (upstream PathSink)."""

    var path: Path
    var subpath_start: V2
    var after_close: Bool

    def __init__(out self):
        self.path = Path()
        self.subpath_start = V2(0.0)
        self.after_close = False

    def is_empty(self) -> Bool:
        return len(self.path.subpaths) == 0

    def ensure_open(mut self):
        # SVG 2: a drawing command after Z starts from the closed subpath's initial point.
        if self.after_close:
            self.path._push_move_to(self.subpath_start)
            self.after_close = False

    def move_to(mut self, p: V2):
        self.path._push_move_to(p)
        self.subpath_start = p
        self.after_close = False

    def line_to(mut self, p: V2):
        self.ensure_open()
        self.path._push_line_to(p)

    def quad_to(mut self, c: V2, p: V2):
        self.ensure_open()
        self.path._push_quad_to(c, p)

    def curve_to(mut self, c1: V2, c2: V2, p: V2):
        self.ensure_open()
        self.path._push_cubic_to(c1, c2, p)

    def arc_to(mut self, from_pt: V2, rx: Float32, ry: Float32, angle: Float32, large: Bool, sweep: Bool, to: V2):
        self.ensure_open()
        _arc_to_cubics(self.path, from_pt, rx, ry, angle, large, sweep, to)

    def close(mut self):
        self.path._push_close()
        self.after_close = True


def parse_svg_path[S: SvgPathSink](d: String, mut out: S) -> Bool:
    """Parses SVG 2 path data `d` into `out`. Returns True if the whole string was valid, or False
    after stopping at the first syntax error or non-finite number (commands before it are kept).
    """
    try:
        _parse_into(d, out)
        return True
    except:
        return False


def _parse_into[S: SvgPathSink](d: String, mut sink: S) raises:
    """Parses `d` into `sink`; raises at the first syntax error (commands before it are kept)."""
    var bytes = List[UInt8](capacity=d.byte_length())
    for b in d.as_bytes():
        bytes.append(b)
    var p = Lexer(bytes^, 0)
    var cur = V2(0.0)
    var start = V2(0.0)
    # The previous segment's second control point: kind 1 cubic, 2 quad, 0 none.
    var control_kind = 0
    var control_pt = V2(0.0)
    var cmd = 0
    p.skip_ws()
    while p.i < len(p.s):
        var c = Int(p.s[p.i])
        if (c >= 65 and c <= 90) or (c >= 97 and c <= 122):
            if sink.is_empty() and not (c == 77 or c == 109):
                raise Error("svg: path must start with moveto")
            cmd = c
            p.i += 1
            p.skip_ws()
        elif not p.at_number() or cmd == 0 or cmd == 90 or cmd == 122:
            raise Error("svg: unexpected character")
        var rel = cmd >= 97 and cmd <= 122
        var origin = cur if rel else V2(0.0)
        var upper = cmd - 32 if rel else cmd
        var next_kind = 0
        var next_ctrl = V2(0.0)
        if upper == 77:
            cur = p.pair() + origin
            start = cur
            sink.move_to(cur)
            # Further coordinate pairs after a moveto are implicit linetos.
            cmd = 108 if rel else 76
        elif upper == 90:
            sink.close()
            cur = start
        elif upper == 76:
            cur = p.pair() + origin
            sink.line_to(cur)
        elif upper == 72:
            var x = p.number() + origin[0]
            cur = V2(x, cur[1])
            sink.line_to(cur)
        elif upper == 86:
            var y = p.number() + origin[1]
            cur = V2(cur[0], y)
            sink.line_to(cur)
        elif upper == 67:
            var c1 = p.pair() + origin
            var c2 = p.pair() + origin
            var to = p.pair() + origin
            sink.curve_to(c1, c2, to)
            next_kind = 1
            next_ctrl = c2
            cur = to
        elif upper == 83:
            var c1 = cur
            if control_kind == 1:
                c1 = _reflect(cur, control_pt)
            var c2 = p.pair() + origin
            var to = p.pair() + origin
            sink.curve_to(c1, c2, to)
            next_kind = 1
            next_ctrl = c2
            cur = to
        elif upper == 81:
            var c = p.pair() + origin
            var to = p.pair() + origin
            sink.quad_to(c, to)
            next_kind = 2
            next_ctrl = c
            cur = to
        elif upper == 84:
            var c = cur
            if control_kind == 2:
                c = _reflect(cur, control_pt)
            var to = p.pair() + origin
            sink.quad_to(c, to)
            next_kind = 2
            next_ctrl = c
            cur = to
        elif upper == 65:
            var rx = p.number()
            var ry = p.number()
            var angle = p.number()
            var large = p.flag()
            var sweep = p.flag()
            var to = p.pair() + origin
            if rx == 0.0 or ry == 0.0:
                sink.line_to(to)
            elif to[0] != cur[0] or to[1] != cur[1]:
                sink.arc_to(cur, rx, ry, angle, large, sweep, to)
            cur = to
        else:
            raise Error("svg: unknown command")
        control_kind = next_kind
        control_pt = next_ctrl
        p.skip_comma_ws()


def powi_f64(a: Float64, n: Int) -> Float64:
    """`a` raised to the integer `n` by repeated squaring (what `powi` lowers to)."""
    return _powidf2(a, n)


comptime SWAR_LO: UInt64 = 0x0101010101010101
comptime SWAR_LO7: UInt64 = 0x7F7F7F7F7F7F7F7F
comptime SWAR_HI: UInt64 = 0x8080808080808080


def svg_ws(b: UInt8) -> Bool:
    """SVG 2 whitespace (`0x09`, `0x0A`, `0x0C`, `0x0D`, `0x20`), the table upstream `WS_LUT` holds."""
    return _is_ws(b)


def eq_byte_mask(word: UInt64, needle: UInt8) -> UInt64:
    """Sets bit 7 of each byte lane iff that lane equals `needle` (carry-free across lanes)."""
    var x = word ^ (UInt64(needle) * SWAR_LO)
    # Each lane of (x & SWAR_LO7) + SWAR_LO7 is at most 0xFE, so a plain add never carries across lanes.
    return ~(((x & SWAR_LO7) + SWAR_LO7) | x) & SWAR_HI


def non_ws_mask(word: UInt64) -> UInt64:
    """Sets bit 7 of each byte lane iff that lane is not SVG 2 whitespace."""
    var ws = (
        eq_byte_mask(word, 32)
        | eq_byte_mask(word, 9)
        | eq_byte_mask(word, 10)
        | eq_byte_mask(word, 13)
        | eq_byte_mask(word, 12)
    )
    return ~ws & SWAR_HI


def skip_ws_len(bytes: List[UInt8]) -> Int:
    """Count of leading SVG 2 whitespace bytes in `bytes`."""
    var i = 0
    while i < len(bytes) and svg_ws(bytes[i]):
        i += 1
    return i


def path_from_svg(d: String) -> Path:
    """Parses SVG 2 path data into a flattened Path (upstream Path::from_svg).

    Stops at the first syntax error; everything parsed before it is kept.
    """
    var sink = PathSink()
    try:
        _parse_into(d, sink)
    except:
        pass
    return sink.path.copy()
