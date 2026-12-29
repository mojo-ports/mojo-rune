# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strict SVG path `d` grammar, segment-count, and coordinate-bound validator.

Parses explicit and implicit repeated commands (`M -> L`, `m -> l`), compact arc flags
(`a 5 5 0 015 5`), scientific notation, and adjacent sign/decimal runs (`1-2`, `.5.5`),
rejecting non-finite numbers, raw coordinates or accumulated relative positions outside
`+-limits.max_coord`, and total segments (including implicit repeats) above
`limits.max_path_commands`.

Replacement notes:
- Upstream `SanitizeResult<T>` (`Result<T, Box<SvgDiagnostic>>`) becomes a pair of
  `(value, Optional[SvgDiagnostic])`; the error side is `None` on success.
- Upstream `PATH_LUT: [u8; 256]` is a function `path_lut(b)` (Mojo 1.3 has no InlineArray
  for a const table); the flags and the 40 / 20 count asserts are the same.
- Upstream `POW10_F64` is a function table `_pow10_f64(idx)`.
- Upstream `str::parse::<f64>()` fallback is `Float64(String)`, which Mojo does not guarantee to
  be correctly rounded for every input; the fast paths are exact, so only the fallback is affected.
"""

from std.collections import List
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


comptime MAX_ARC_ROT_DEG: Float64 = 36_000.0
comptime MAX_FAST_F64_SIG: Int = 15
comptime MAX_FAST_F32_SIG: Int = 7
# Strictly below `core::num::dec2flt`'s 0x10000 exponent cap so huge exponents defer to `str::parse`.
comptime MAX_EXP_BEFORE_MUL: Int = 0x1000
comptime POW10_F32_MAX: Int = 10
comptime POW10_F64_MAX: Int = 22
comptime POW10_F64_LEN: Int = POW10_F64_MAX + 1

comptime PATH_VALID: UInt8 = 1
comptime PATH_CMD: UInt8 = 2
comptime PATH_WS: UInt8 = 4


def _pow10_f64(idx: Int) -> Float64:
    """Exact IEEE-754 binary64 powers of ten (`5^22 < 2^53 < 5^23`), index 0..=22."""
    var table: List[Float64] = [
        1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
        1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
    ]
    return table[idx]


def debug_str(s: String) -> String:
    """Rust `{:?}` on a `&str` (the quote, backslash and control escapes; other bytes as-is)."""
    var out = String("\"")
    var b = s.as_bytes()
    for k in range(len(b)):
        var c = Int(b[k])
        if c == 34:
            out += "\\\""
        elif c == 92:
            out += "\\\\"
        elif c == 10:
            out += "\\n"
        elif c == 13:
            out += "\\r"
        elif c == 9:
            out += "\\t"
        else:
            out += String(unsafe_from_utf8=b[k : k + 1])
    out += "\""
    return out^


def display_f32(v: Float32) -> String:
    """Rust `{}` on an `f32` for the bounds and channel values in messages (integers without `.0`)."""
    if abs(v) < 1e15 and Float32(Int(v)) == v:
        return String(Int(v))
    return String(v)


def _is_finite64(v: Float64) -> Bool:
    return v == v and v <= 1.7976931348623157e308 and v >= -1.7976931348623157e308


def _is_finite32(v: Float64) -> Bool:
    # Rust `(v as f32).is_finite()`: a finite f64 whose f32 rounding stays below the f32 max.
    var f = Float32(v)
    return f == f and f <= 3.4028234663852886e38 and f >= -3.4028234663852886e38


def path_lut(b: UInt8) -> UInt8:
    """Rust `PATH_LUT[b]`: character-class flags of one byte (0 for every byte >= 0x80)."""
    var flags: UInt8 = 0
    var c = Int(b)
    if (
        c == 77 or c == 109 or c == 76 or c == 108 or c == 72 or c == 104 or c == 86 or c == 118
        or c == 67 or c == 99 or c == 83 or c == 115 or c == 81 or c == 113 or c == 84 or c == 116
        or c == 65 or c == 97 or c == 90 or c == 122
    ):
        flags |= PATH_CMD | PATH_VALID
    elif (
        (c >= 48 and c <= 57) or c == 101 or c == 69 or c == 46 or c == 43 or c == 45 or c == 44
        or c == 32 or c == 9 or c == 13 or c == 10
    ):
        flags |= PATH_VALID
    if is_ascii_whitespace(c):
        flags |= PATH_WS
    return flags


def is_ascii_whitespace(c: Int) -> Bool:
    """Rust `u8::is_ascii_whitespace`: space, tab, LF, form feed, CR."""
    return c == 32 or c == 9 or c == 10 or c == 12 or c == 13


def _is_command(b: Int) -> Bool:
    return (path_lut(UInt8(b)) & PATH_CMD) != 0


def _path_invalid(msg: String) -> Optional[SvgDiagnostic]:
    return Optional[SvgDiagnostic](
        SvgDiagnostic.on_attribute(SvgDiagnosticKind.InvalidValue, "path", "d", msg)
    )


def _path_limit(msg: String) -> Optional[SvgDiagnostic]:
    return Optional[SvgDiagnostic](
        SvgDiagnostic.on_attribute(SvgDiagnosticKind.LimitExceeded, "path", "d", msg)
    )


def scan_digits(
    bytes: Span[UInt8, _],
    mut pos: Int,
    mut mantissa: UInt64,
    mut sig: Int,
    max_sig: Int,
) -> Int:
    """Scans contiguous ASCII digits from `pos`, folding up to `max_sig` significant digits
    (ignoring leading zeros) into `mantissa`. Returns the total digits consumed."""
    var start = pos
    var n = len(bytes)
    while pos < n:
        var d = Int(bytes[pos]) - 48
        if d < 0 or d > 9:
            break
        if mantissa != 0 or d != 0:
            if sig < max_sig:
                mantissa = mantissa * 10 + UInt64(d)
            sig += 1
        pos += 1
    return pos - start


def scan_exponent(bytes: Span[UInt8, _], mut pos: Int) -> Tuple[Bool, Int, Bool, Bool]:
    """Scans an optional exponent sign and at least one digit. Returns
    `(found, value, negative, overflow)`; `found` is False when no digits follow."""
    var neg = False
    var n = len(bytes)
    if pos < n and (bytes[pos] == 45 or bytes[pos] == 43):
        neg = bytes[pos] == 45
        pos += 1
    var dstart = pos
    var val = 0
    var overflow = False
    while pos < n:
        var d = Int(bytes[pos]) - 48
        if d < 0 or d > 9:
            break
        if val < MAX_EXP_BEFORE_MUL:
            val = val * 10 + d
        else:
            overflow = True
        pos += 1
    return (pos > dstart, val, neg, overflow)


def parse_fast_f32(s: String) -> Optional[Float32]:
    """Parses a trimmed short decimal literal (`[-]d*[.d*][e[+-]d+]`) into the bit-exact nearest
    finite `Float32`, or returns None to defer to the slow parser.

    Restricted to `<= 7` significant digits and `|exp10| <= 10` so both operands are exact in
    binary32 and one `Float32` multiply or divide avoids double rounding.
    """
    var bytes = s.as_bytes()
    var length = len(bytes)
    if length == 0:
        return None
    var i = 0
    var neg = False
    if bytes[0] == 45 or bytes[0] == 43:
        i = 1
        neg = bytes[0] == 45
    var mantissa: UInt64 = 0
    var sig = 0
    var int_len = scan_digits(bytes, i, mantissa, sig, MAX_FAST_F32_SIG)
    var frac_len = 0
    if i < length and bytes[i] == 46:
        i += 1
        frac_len = scan_digits(bytes, i, mantissa, sig, MAX_FAST_F32_SIG)
    if int_len == 0 and frac_len == 0:
        return None
    var exp_val = 0
    var exp_neg = False
    var exp_overflow = False
    if i < length and (bytes[i] == 101 or bytes[i] == 69):
        i += 1
        var ex = scan_exponent(bytes, i)
        if not ex[0]:
            return None
        exp_val = ex[1]
        exp_neg = ex[2]
        exp_overflow = ex[3]
    if i != length or exp_overflow:
        return None
    if mantissa == 0:
        return Float32(-0.0) if neg else Float32(0.0)
    if sig > MAX_FAST_F32_SIG:
        return None
    var signed_exp = -exp_val if exp_neg else exp_val
    var exp10 = signed_exp - frac_len
    var pow_idx = abs(exp10)
    if pow_idx > POW10_F32_MAX:
        return None
    var p = Float32(_pow10_f64(pow_idx))
    var mag: Float32
    if exp10 >= 0:
        mag = Float32(mantissa) * p
    else:
        mag = Float32(mantissa) / p
    return -mag if neg else mag


struct PathParser(Movable):
    var src: String
    var pos: Int
    var max_c: Float64

    def __init__(out self, var src: String, max_c: Float64):
        self.src = src^
        self.pos = 0
        self.max_c = max_c

    def skip_wsp(mut self):
        var bytes = self.src.as_bytes()
        while self.pos < len(bytes) and (path_lut(bytes[self.pos]) & PATH_WS) != 0:
            self.pos += 1

    def skip_sep(mut self, allow_comma: Bool):
        self.skip_wsp()
        var bytes = self.src.as_bytes()
        if allow_comma and self.pos < len(bytes) and bytes[self.pos] == 44:
            self.pos += 1
            self.skip_wsp()

    def read_flag(mut self) -> Tuple[Int, Optional[SvgDiagnostic]]:
        self.skip_sep(True)
        var bytes = self.src.as_bytes()
        if self.pos < len(bytes) and (bytes[self.pos] == 48 or bytes[self.pos] == 49):
            var v = Int(bytes[self.pos]) - 48
            self.pos += 1
            return (v, None)
        return (0, _path_invalid("invalid arc flag in SVG path d attribute"))

    def read_number(mut self, allow_comma: Bool) -> Tuple[Float64, Optional[SvgDiagnostic]]:
        self.skip_sep(allow_comma)
        var start = self.pos
        var bytes = self.src.as_bytes()
        var n = len(bytes)
        var i = start
        var neg = False
        if i < n and (bytes[i] == 43 or bytes[i] == 45):
            neg = bytes[i] == 45
            i += 1
        var mantissa: UInt64 = 0
        var sig = 0
        var int_len = scan_digits(bytes, i, mantissa, sig, MAX_FAST_F64_SIG)
        var frac_len = 0
        if i < n and bytes[i] == 46:
            i += 1
            frac_len = scan_digits(bytes, i, mantissa, sig, MAX_FAST_F64_SIG)
        if int_len == 0 and frac_len == 0:
            self.pos = i
            return (0.0, _path_invalid("malformed number in SVG path d attribute"))
        var exp_val = 0
        var exp_neg = False
        var exp_overflow = False
        if i < n and (bytes[i] == 101 or bytes[i] == 69):
            i += 1
            var ex = scan_exponent(bytes, i)
            if not ex[0]:
                self.pos = i
                return (0.0, _path_invalid("malformed exponent in SVG path d attribute"))
            exp_val = ex[1]
            exp_neg = ex[2]
            exp_overflow = ex[3]
        self.pos = i
        if not exp_overflow:
            if mantissa == 0:
                return (-0.0 if neg else 0.0, None)
            # `mantissa < 10^15 < 2^53` and the powers of ten up to 10^22 are exact in binary64,
            # so one IEEE-754 multiply or divide rounds once and stays finite in `f32`.
            if sig <= MAX_FAST_F64_SIG:
                var signed_exp = -exp_val if exp_neg else exp_val
                var exp10 = signed_exp - frac_len
                var pow_idx = abs(exp10)
                if pow_idx <= POW10_F64_MAX:
                    var p = _pow10_f64(pow_idx)
                    var mag: Float64
                    if exp10 >= 0:
                        mag = Float64(mantissa) * p
                    else:
                        mag = Float64(mantissa) / p
                    return (-mag if neg else mag, None)
        var raw = String(unsafe_from_utf8=bytes[start : self.pos])
        try:
            var v = Float64(raw)
            if not _is_finite64(v) or not _is_finite32(v):
                return (
                    0.0,
                    _path_limit("non-finite number " + debug_str(raw) + " in SVG path d attribute"),
                )
            return (v, None)
        except:
            return (
                0.0,
                _path_invalid("invalid number " + debug_str(raw) + " in SVG path d attribute"),
            )

    def check_coord(self, v: Float64) -> Optional[SvgDiagnostic]:
        if not _is_finite64(v) or not _is_finite32(v) or abs(v) > self.max_c:
            return _path_limit(
                "SVG path coordinate exceeds ±" + display_f32(Float32(self.max_c)) + " limit"
            )
        return None

    def read_coord(mut self, allow_comma: Bool) -> Tuple[Float64, Optional[SvgDiagnostic]]:
        var (v, e) = self.read_number(allow_comma)
        if e:
            return (v, e^)
        var ce = self.check_coord(v)
        return (v, ce^)

    def read_pair(mut self, allow_comma: Bool) -> Tuple[Float64, Float64, Optional[SvgDiagnostic]]:
        var (x0, e0) = self.read_coord(allow_comma)
        if e0:
            return (0.0, 0.0, e0^)
        var (y0, e1) = self.read_coord(True)
        if e1:
            return (0.0, 0.0, e1^)
        return (x0, y0, None)

    def step_point(
        self, cx: Float64, cy: Float64, x: Float64, y: Float64, rel: Bool
    ) -> Tuple[Float64, Float64, Optional[SvgDiagnostic]]:
        var nx = cx + x if rel else x
        var ny = cy + y if rel else y
        var e = self.check_coord(nx)
        if e:
            return (0.0, 0.0, e^)
        e = self.check_coord(ny)
        if e:
            return (0.0, 0.0, e^)
        return (nx, ny, None)


def validate_path_data(d: String, limits: SvgLimits) -> Tuple[String, Optional[SvgDiagnostic]]:
    """Rust `validate_path_data`: returns the trimmed `d` on success, or an error."""
    if UInt(d.byte_length()) > limits.max_path_bytes:
        return (
            String(""),
            _path_limit(
                "SVG path data exceeds " + String(Int(limits.max_path_bytes)) + " byte limit"
            ),
        )
    var raw = d.as_bytes()
    for k in range(len(raw)):
        if (path_lut(raw[k]) & PATH_VALID) == 0:
            return (String(""), _path_invalid("invalid character in SVG path d attribute"))

    var p = PathParser(d.copy(), Float64(limits.max_coord))
    var cur_x = 0.0
    var cur_y = 0.0
    var sub_x = 0.0
    var sub_y = 0.0
    var has_q = False
    var qx = 0.0
    var qy = 0.0
    var segments = 0
    var cmd = -1
    var bytes = d.as_bytes()

    while True:
        p.skip_wsp()
        if p.pos >= len(bytes):
            break
        var b = Int(bytes[p.pos])
        var explicit = _is_command(b)
        var active: Int
        if explicit:
            if segments == 0 and b != 77 and b != 109:
                return (String(""), _path_invalid("SVG path d attribute must start with M or m"))
            p.pos += 1
            active = b
        else:
            if cmd >= 0 and cmd != 90 and cmd != 122:
                active = cmd
            else:
                return (String(""), _path_invalid("unexpected coordinate in SVG path d attribute"))

        segments += 1
        if UInt(segments) > limits.max_path_commands:
            return (
                String(""),
                _path_limit(
                    "SVG path exceeds " + String(Int(limits.max_path_commands)) + " command limit"
                ),
            )

        var first_comma = not explicit
        var rel = active >= 97
        var u = active - 32 if rel else active
        cmd = active
        # `last_quad_ctrl` is per command: only T and Q keep one for the next command.
        var prev_has_q = has_q
        var prev_qx = qx
        var prev_qy = qy
        has_q = False

        if u == 90:  # Z
            cur_x = sub_x
            cur_y = sub_y
        elif u == 77:  # M
            var (pr_0, pr_1, pr_2) = p.read_pair(first_comma)
            if pr_2:
                return (String(""), pr_2^)
            var (sp_0, sp_1, sp_2) = p.step_point(cur_x, cur_y, pr_0, pr_1, rel)
            if sp_2:
                return (String(""), sp_2^)
            cur_x = sp_0
            cur_y = sp_1
            sub_x = cur_x
            sub_y = cur_y
            cmd = 108 if rel else 76
        elif u == 76:  # L
            var (pr_0, pr_1, pr_2) = p.read_pair(first_comma)
            if pr_2:
                return (String(""), pr_2^)
            var (sp_0, sp_1, sp_2) = p.step_point(cur_x, cur_y, pr_0, pr_1, rel)
            if sp_2:
                return (String(""), sp_2^)
            cur_x = sp_0
            cur_y = sp_1
        elif u == 84:  # T
            var cpx = cur_x
            var cpy = cur_y
            if prev_has_q:
                cpx = 2.0 * cur_x - prev_qx
                cpy = 2.0 * cur_y - prev_qy
                var ex = p.check_coord(cpx)
                if ex:
                    return (String(""), ex^)
                var ey = p.check_coord(cpy)
                if ey:
                    return (String(""), ey^)
            var (pr_0, pr_1, pr_2) = p.read_pair(first_comma)
            if pr_2:
                return (String(""), pr_2^)
            var (sp_0, sp_1, sp_2) = p.step_point(cur_x, cur_y, pr_0, pr_1, rel)
            if sp_2:
                return (String(""), sp_2^)
            cur_x = sp_0
            cur_y = sp_1
            has_q = True
            qx = cpx
            qy = cpy
        elif u == 72:  # H
            var (x_0, x_1) = p.read_coord(first_comma)
            if x_1:
                return (String(""), x_1^)
            cur_x = cur_x + x_0 if rel else x_0
            var e = p.check_coord(cur_x)
            if e:
                return (String(""), e^)
        elif u == 86:  # V
            var (y_0, y_1) = p.read_coord(first_comma)
            if y_1:
                return (String(""), y_1^)
            cur_y = cur_y + y_0 if rel else y_0
            var e = p.check_coord(cur_y)
            if e:
                return (String(""), e^)
        elif u == 83 or u == 81 or u == 67:  # S, Q, C
            # Control points: one for S/Q, two for C; only Q's feeds a following T.
            var (c1_0, c1_1, c1_2) = p.read_pair(first_comma)
            if c1_2:
                return (String(""), c1_2^)
            var (cp_0, cp_1, cp_2) = p.step_point(cur_x, cur_y, c1_0, c1_1, rel)
            if cp_2:
                return (String(""), cp_2^)
            if u == 67:
                var (c2_0, c2_1, c2_2) = p.read_pair(True)
                if c2_2:
                    return (String(""), c2_2^)
                var (_, _, c2p_2) = p.step_point(cur_x, cur_y, c2_0, c2_1, rel)
                if c2p_2:
                    return (String(""), c2p_2^)
            var (pr_0, pr_1, pr_2) = p.read_pair(True)
            if pr_2:
                return (String(""), pr_2^)
            var (sp_0, sp_1, sp_2) = p.step_point(cur_x, cur_y, pr_0, pr_1, rel)
            if sp_2:
                return (String(""), sp_2^)
            cur_x = sp_0
            cur_y = sp_1
            if u == 81:
                has_q = True
                qx = cp_0
                qy = cp_1
        elif u == 65:  # A
            var (_, rx_1) = p.read_coord(first_comma)
            if rx_1:
                return (String(""), rx_1^)
            var (_, ry_1) = p.read_coord(True)
            if ry_1:
                return (String(""), ry_1^)
            var (rot_0, rot_1) = p.read_number(True)
            if rot_1:
                return (String(""), rot_1^)
            if abs(rot_0) > MAX_ARC_ROT_DEG:
                return (String(""), _path_limit("SVG path arc rotation out of bounds"))
            var (_, f1_1) = p.read_flag()
            if f1_1:
                return (String(""), f1_1^)
            var (_, f2_1) = p.read_flag()
            if f2_1:
                return (String(""), f2_1^)
            var (pr_0, pr_1, pr_2) = p.read_pair(True)
            if pr_2:
                return (String(""), pr_2^)
            var (sp_0, sp_1, sp_2) = p.step_point(cur_x, cur_y, pr_0, pr_1, rel)
            if sp_2:
                return (String(""), sp_2^)
            cur_x = sp_0
            cur_y = sp_1
        else:
            return (String(""), _path_invalid("invalid command in SVG path d attribute"))

    if segments == 0:
        return (String(""), _path_invalid("empty SVG path d attribute"))
    return (String(d.strip()), None)


def read_path_number(src: String) -> Tuple[Float64, Int, Optional[SvgDiagnostic]]:
    """Rust `read_path_number` (test helper): one number from `src`, plus the end position."""
    var p = PathParser(src.copy(), Float64(SvgLimits.default().max_coord))
    var (rv, rerr) = p.read_number(False)
    return (rv, p.pos, rerr^)
