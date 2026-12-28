# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/syntax.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mermaid source text: label cleaning, statement splitting, a byte cursor, strict decimal
parsing and fixed-point formatting.

Deviations: Rust `&str` slices are owned `String` copies, and `statements` returns
`List[String]`. Rust `char::is_whitespace` is exact (`_ws_len`). `char::is_alphanumeric` is
exact for ASCII and approximated for other code points (`_is_alnum_cp`). `parse_f32` and
`parse_f64` check the same strict grammar as the Rust scanner, then call libc `strtof` and
`strtod` (C locale; correctly rounded, one rounding step), which replaces the Rust
big-integer rounding (`parse_decimal_slow`, `round_dec_bigint`). `floor_pow10` takes its powers
of ten from `strtod`, which gives the same correctly rounded values. `eq_byte` and
`find_clean_trigger` are scalar loops. The Rust word-at-a-time version only changes speed.
Rust `capacity()` assertions have no Mojo counterpart and are not ported.
"""
from std.ffi import external_call
from std.math import isinf, isnan
from std.bit import count_leading_zeros
from std.memory import bitcast
from rune_core.color import parse_hex


comptime _TRIG_LT = 60
comptime _TRIG_HASH = 35
comptime _TRIG_AMP = 38
comptime _TRIG_BSLASH = 92
comptime _TRIG_NL = 10


# --- byte helpers -------------------------------------------------------------------------------


def _bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def _slice(b: List[UInt8], lo: Int, hi: Int) -> String:
    var sp = Span(b)
    return String(unsafe_from_utf8=sp[lo:hi])


def _str(b: List[UInt8]) -> String:
    var sp = Span(b)
    return String(unsafe_from_utf8=sp)


def _sub(b: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=hi - lo)
    for k in range(lo, hi):
        out.append(b[k])
    return out^


def _is_digit(c: UInt8) -> Bool:
    return c >= 48 and c <= 57


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _ci_at(b: List[UInt8], at: Int, pat: String) -> Bool:
    """ASCII case-insensitive: does `b` hold `pat` (lowercase ASCII) at byte `at`?"""
    var p = pat.as_bytes()
    if at < 0 or at + len(p) > len(b):
        return False
    for k in range(len(p)):
        if _lower(b[at + k]) != p[k]:
            return False
    return True


def _exact_at(b: List[UInt8], at: Int, hi: Int, pat: String) -> Bool:
    """Byte-exact match of `pat` at `at`, with the match ending at or before `hi`."""
    var p = pat.as_bytes()
    if at < 0 or at + len(p) > hi:
        return False
    for k in range(len(p)):
        if b[at + k] != p[k]:
            return False
    return True


def _ws_len(b: List[UInt8], i: Int) -> Int:
    """Byte length of the Unicode whitespace char starting at `i` (0 if none), as Rust
    `char::is_whitespace`."""
    var n = len(b)
    if i < 0 or i >= n:
        return 0
    var c = Int(b[i])
    if c == 32 or (c >= 9 and c <= 13):
        return 1
    if c < 128:
        return 0
    if c == 0xC2 and i + 1 < n and (b[i + 1] == 0x85 or b[i + 1] == 0xA0):
        return 2
    if i + 2 >= n:
        return 0
    var c1 = Int(b[i + 1])
    var c2 = Int(b[i + 2])
    if c == 0xE1 and c1 == 0x9A and c2 == 0x80:
        return 3
    if c == 0xE2:
        if c1 == 0x80 and ((c2 >= 0x80 and c2 <= 0x8A) or c2 == 0xA8 or c2 == 0xA9 or c2 == 0xAF):
            return 3
        if c1 == 0x81 and c2 == 0x9F:
            return 3
    if c == 0xE3 and c1 == 0x80 and c2 == 0x80:
        return 3
    return 0


def _trim_range(b: List[UInt8], lo: Int, hi: Int) -> Tuple[Int, Int]:
    """Unicode-whitespace trim of `b[lo:hi]`, as absolute `(start, end)`."""
    var s = lo
    while s < hi:
        var w = _ws_len(b, s)
        if w == 0 or s + w > hi:
            break
        s += w
    var e = hi
    while e > s:
        var w = 0
        for L in range(1, 4):
            if e - L >= s and _ws_len(b, e - L) == L:
                w = L
                break
        if w == 0:
            break
        e -= w
    return (s, e)


def trim_ws(s: String) -> String:
    """Rust `str::trim`."""
    var b = _bytes(s)
    var r = _trim_range(b, 0, len(b))
    return _slice(b, r[0], r[1])


def _trim_end_index(b: List[UInt8], lo: Int, hi: Int) -> Int:
    return _trim_range(b, lo, hi)[1]


def _trim_start_index(b: List[UInt8], lo: Int, hi: Int) -> Int:
    return _trim_range(b, lo, hi)[0]


def _trim_end_repeat(s: String, pat: String) -> String:
    """Rust `trim_end_matches(&str)`: removes repeated trailing copies of `pat`."""
    var b = _bytes(s)
    var p = _bytes(pat)
    var n = len(b)
    while len(p) > 0 and n >= len(p) and _exact_at(b, n - len(p), n, pat):
        n -= len(p)
    return _slice(b, 0, n)


def split_on(s: String, c1: UInt8, c2: UInt8) -> List[String]:
    """Rust `split([c1, c2])` on single-byte separators; empty pieces kept."""
    var b = _bytes(s)
    var out = List[String]()
    var start = 0
    for k in range(len(b)):
        if b[k] == c1 or b[k] == c2:
            out.append(_slice(b, start, k))
            start = k + 1
    out.append(_slice(b, start, len(b)))
    return out^


def split_once_char(s: String, c: UInt8) -> Tuple[Bool, String, String]:
    """Rust `split_once(c)` for an ASCII byte `c`: `(found, before, after)`."""
    var b = _bytes(s)
    for k in range(len(b)):
        if b[k] == c:
            return (True, _slice(b, 0, k), _slice(b, k + 1, len(b)))
    return (False, String(""), String(""))


def split_once_ws(s: String) -> Tuple[Bool, String, String]:
    """Rust `split_once(char::is_whitespace)`: `(found, before, after)`."""
    var b = _bytes(s)
    for k in range(len(b)):
        var w = _ws_len(b, k)
        if w > 0:
            return (True, _slice(b, 0, k), _slice(b, k + w, len(b)))
    return (False, String(""), String(""))


def _find_trigger(b: List[UInt8], lo: Int, hi: Int) -> Int:
    """Index of the first `<`, `#`, `&`, `\\` or newline in `b[lo:hi]`, or `hi`."""
    for k in range(lo, hi):
        var c = Int(b[k])
        if c == _TRIG_LT or c == _TRIG_HASH or c == _TRIG_AMP or c == _TRIG_BSLASH or c == _TRIG_NL:
            return k
    return hi


def find_clean_trigger(b: List[UInt8]) -> Int:
    """Index of the first clean trigger in `b`, or -1."""
    var k = _find_trigger(b, 0, len(b))
    if k == len(b):
        return -1
    return k


def eq_byte(w: UInt64, b: UInt8) -> UInt64:
    """Sets bit 7 of each byte lane of `w` that equals `b`."""
    var out: UInt64 = 0
    for lane in range(8):
        var v = (w >> UInt64(lane * 8)) & 0xFF
        if v == UInt64(b):
            out |= UInt64(0x80) << UInt64(lane * 8)
    return out


# --- clean ----------------------------------------------------------------------------------------


def _clean_inner(s: String, unescape_quote: Bool) -> String:
    var src = _bytes(s)
    var tr = _trim_range(src, 0, len(src))
    var lo = tr[0]
    var hi = tr[1]
    # A markdown string's wrapping pair; backticks inside it mark code.
    if hi - lo >= 2 and src[lo] == 96 and src[hi - 1] == 96:
        var has_inner = False
        for k in range(lo + 1, hi - 1):
            if src[k] == 96:
                has_inner = True
                break
        if not has_inner:
            lo += 1
            hi -= 1
    var q = _find_trigger(src, lo, hi)
    if q == hi:
        var t = _trim_range(src, lo, hi)
        return _slice(src, t[0], t[1])
    var out = List[UInt8](capacity=hi - lo)
    var line_start = 0
    var ended_nl = False
    var p = lo
    while True:
        if q > p:
            var piece_lo = p
            if len(out) == line_start:
                piece_lo = _trim_start_index(src, p, q)
            for k in range(piece_lo, q):
                out.append(src[k])
            ended_nl = False
        p = q
        if p >= hi:
            break
        var b0 = Int(src[p])
        var rep = b0
        var ln = 1
        var is_nl = False
        if b0 == _TRIG_NL:
            is_nl = True
        elif b0 == _TRIG_LT and _ci_at(src, p, "<br>") and p + 4 <= hi:
            is_nl = True
            ln = 4
        elif b0 == _TRIG_LT and _ci_at(src, p, "<br/>") and p + 5 <= hi:
            is_nl = True
            ln = 5
        elif b0 == _TRIG_LT and _ci_at(src, p, "<br />") and p + 6 <= hi:
            is_nl = True
            ln = 6
        elif b0 == _TRIG_BSLASH and p + 1 < hi and src[p + 1] == 110:
            is_nl = True
            ln = 2
        elif b0 == _TRIG_BSLASH and unescape_quote and p + 1 < hi and src[p + 1] == 34:
            rep = 34
            ln = 2
        elif (b0 == _TRIG_HASH or b0 == _TRIG_AMP) and _exact_at(src, p + 1, hi, "quot;"):
            rep = 34
            ln = 6
        elif (b0 == _TRIG_HASH or b0 == _TRIG_AMP) and _exact_at(src, p + 1, hi, "apos;"):
            rep = 39
            ln = 6
        elif b0 == _TRIG_HASH and _exact_at(src, p, hi, "#59;"):
            rep = 59
            ln = 4
        elif b0 == _TRIG_HASH and _exact_at(src, p, hi, "#35;"):
            rep = 35
            ln = 4
        elif b0 == _TRIG_AMP and _exact_at(src, p, hi, "&amp;"):
            rep = 38
            ln = 5
        elif b0 == _TRIG_AMP and _exact_at(src, p, hi, "&lt;"):
            rep = 60
            ln = 4
        elif b0 == _TRIG_AMP and _exact_at(src, p, hi, "&gt;"):
            rep = 62
            ln = 4
        if is_nl:
            var te = _trim_end_index(out, line_start, len(out))
            while len(out) > te:
                _ = out.pop()
            out.append(10)
            line_start = len(out)
            ended_nl = True
        else:
            out.append(UInt8(rep))
            ended_nl = False
        p += ln
        q = _find_trigger(src, p, hi)
    var endi: Int
    if ended_nl:
        endi = len(out) - 1 if len(out) > 0 else 0
    else:
        endi = _trim_end_index(out, line_start, len(out))
    while len(out) > endi:
        _ = out.pop()
    return _str(out)


def clean(s: String) -> String:
    """Mermaid label markup to plain text: `<br>` and `\\n` breaks, entity codes, backticks."""
    return _clean_inner(s, False)


def clean_quoted(s: String) -> String:
    """Strips one pair of surrounding `"..."` quotes (unescaping `\\"`), then runs `clean`."""
    var b = _bytes(s)
    var tr = _trim_range(b, 0, len(b))
    if tr[1] - tr[0] >= 2 and b[tr[0]] == 34 and b[tr[1] - 1] == 34:
        return _clean_inner(_slice(b, tr[0] + 1, tr[1] - 1), True)
    return _clean_inner(_slice(b, tr[0], tr[1]), False)


def keyword(s: String) -> String:
    """The first word of a statement, split at whitespace or `:`."""
    var b = _bytes(s)
    var k = 0
    while k < len(b):
        if b[k] == 58 or _ws_len(b, k) > 0:
            return _slice(b, 0, k)
        k += 1
    return s


def parse_title_rest(s: String) -> Optional[String]:
    """A `title` statement's text, cleaned; `None` when it says nothing."""
    var b = _bytes(s)
    if len(b) < 5:
        return None
    var rest = trim_ws(_slice(b, 5, len(b)))
    var t = clean_quoted(rest)
    if len(t.as_bytes()) == 0:
        return None
    return t


def word(l: String, w: String) -> Optional[String]:
    """What follows keyword `w` and a space, trimmed."""
    var b = _bytes(l)
    var wb = _bytes(w)
    if len(b) < len(wb) or not _exact_at(b, 0, len(b), w):
        return None
    var n = len(wb)
    if n == len(b) or _ws_len(b, n) > 0:
        return trim_ws(_slice(b, n, len(b)))
    return None


# --- statements -----------------------------------------------------------------------------------


def _push_stmt(mut out: List[String], b: List[UInt8], lo: Int, hi: Int):
    var t = _trim_range(b, lo, hi)
    if t[1] > t[0] and not (t[1] - t[0] >= 2 and b[t[0]] == 37 and b[t[0] + 1] == 37):
        out.append(_slice(b, t[0], t[1]))


def _is_style_directive(f: List[UInt8]) -> Bool:
    var s0 = _trim_start_index(f, 0, len(f))
    for kw in ["style", "classdef", "linkstyle"]:
        var n = len(kw.as_bytes())
        if _ci_at(f, s0, kw) and _ws_len(f, s0 + n) > 0:
            return True
    return False


def _prev_char_ok(name: List[UInt8], at: Int) -> Bool:
    """Rust `chars().next_back().is_none_or(|c| !c.is_alphanumeric() && c != '_' && c != '-')`."""
    if at == 0:
        return True
    var j = at - 1
    while j > 0 and (name[j] & 0xC0) == 0x80:
        j -= 1
    var cp = _decode_cp(name, j)
    if cp == 95 or cp == 45:
        return False
    return not _is_alnum_cp(cp)


def _after_css_color_prop(f: List[UInt8]) -> Bool:
    var e = _trim_end_index(f, 0, len(f))
    if e == 0 or f[e - 1] != 58:
        return False
    var name_end = _trim_end_index(f, 0, e - 1)
    var props = ["fill", "stroke", "color", "background", "background-color"]
    for prop in props:
        var n = len(prop.as_bytes())
        var at = name_end - n
        if at < 0:
            continue
        if _ci_at(f, at, prop) and _prev_char_ok(f, at):
            return True
    return False


def _ends_with_entity_bytes(f: List[UInt8]) -> Bool:
    var n = len(f)
    var named = ["&amp", "&lt", "&gt", "&quot", "&apos", "#quot", "#apos"]
    for ent in named:
        var m = len(ent.as_bytes())
        if n >= m and _ci_at(f, n - m, ent):
            return True
    if _is_style_directive(f):
        return False
    var digits = 0
    var k = n
    while k > 0 and _is_digit(f[k - 1]):
        digits += 1
        k -= 1
    if digits < 1 or digits > 6:
        return False
    var hash_at = n - digits - 1
    if hash_at < 0 or f[hash_at] != 35:
        return False
    var prefix = _sub(f, 0, hash_at)
    return not ((digits == 3 or digits == 4 or digits == 6) and _after_css_color_prop(prefix))


def ends_with_entity(before_semi: String) -> Bool:
    """Whether the text before a `;` ends with a Mermaid or HTML entity head, such as `&amp`
    or a numeric `#59`. Numeric tails are not entities inside `style`, `classDef` and
    `linkStyle` or after a CSS colour property, so `fill:#333;` still ends its statement."""
    return _ends_with_entity_bytes(_bytes(before_semi))


def statements(line: String) -> List[String]:
    """A line split at `;` outside quotes and brackets (never at an entity's `;`)."""
    var b = _bytes(line)
    var n = len(b)
    var out = List[String]()
    var has_semi = False
    for k in range(n):
        if b[k] == 59:
            has_semi = True
            break
    if not has_semi:
        var t = _trim_range(b, 0, n)
        if t[1] > t[0] and not (t[1] - t[0] >= 2 and b[t[0]] == 37 and b[t[0] + 1] == 37):
            out.append(_slice(b, t[0], t[1]))
        return out^
    var start = 0
    var quoted = False
    var escaped = False
    var brackets = 0
    for i in range(n):
        var c = b[i]
        if escaped:
            escaped = False
            continue
        if quoted:
            if c == 92:
                escaped = True
            elif c == 34:
                quoted = False
            continue
        if c == 34:
            quoted = True
        elif c == 91 or c == 40 or c == 123:
            brackets += 1
        elif c == 93 or c == 41 or c == 125:
            if brackets > 0:
                brackets -= 1
        elif c == 59 and brackets == 0 and not _ends_with_entity_bytes(_sub(b, start, i)):
            _push_stmt(out, b, start, i)
            start = i + 1
    _push_stmt(out, b, start, n)
    return out^


# --- cursor ---------------------------------------------------------------------------------------


def _char_at(b: List[UInt8], i: Int) -> Tuple[Int, Int]:
    """`(code point, byte length)` of the char at `i`; `(-1, 0)` at the end."""
    if i >= len(b):
        return (-1, 0)
    var n = _utf8_len(b[i])
    return (_decode_cp(b, i), n)


def _utf8_len(c: UInt8) -> Int:
    if c < 0x80:
        return 1
    if (c & 0xE0) == 0xC0:
        return 2
    if (c & 0xF0) == 0xE0:
        return 3
    if (c & 0xF8) == 0xF0:
        return 4
    return 1


def _decode_cp(b: List[UInt8], i: Int) -> Int:
    var c = Int(b[i])
    var n = _utf8_len(b[i])
    if n == 1 or i + n > len(b):
        return c
    if n == 2:
        return ((c & 0x1F) << 6) | (Int(b[i + 1]) & 0x3F)
    if n == 3:
        return ((c & 0x0F) << 12) | ((Int(b[i + 1]) & 0x3F) << 6) | (Int(b[i + 2]) & 0x3F)
    return (
        ((c & 0x07) << 18)
        | ((Int(b[i + 1]) & 0x3F) << 12)
        | ((Int(b[i + 2]) & 0x3F) << 6)
        | (Int(b[i + 3]) & 0x3F)
    )


def _is_alnum_cp(cp: Int) -> Bool:
    """Rust `char::is_alphanumeric`: exact for ASCII, approximated by block elsewhere."""
    if cp < 128:
        return (cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122)
    if cp < 0x100:
        if cp == 0xAA or cp == 0xB5 or cp == 0xBA or cp == 0xB2 or cp == 0xB3 or cp == 0xB9:
            return True
        if cp >= 0xBC and cp <= 0xBE:
            return True
        if cp < 0xC0 or cp == 0xD7 or cp == 0xF7:
            return False
        return True
    if _ws_len_cp(cp):
        return False
    if (cp >= 0x2000 and cp <= 0x2BFF) or (cp >= 0x3000 and cp <= 0x303F):
        return False
    if cp >= 0x1F000 and cp <= 0x1FAFF:
        return False
    return True


def _ws_len_cp(cp: Int) -> Bool:
    return cp == 0x1680 or (cp >= 0x2000 and cp <= 0x200A) or cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000


struct Cur(Copyable, Movable):
    """A byte cursor over one statement (Rust `Cur`)."""

    var s: String
    var i: Int

    def __init__(out self, s: String):
        self.s = s
        self.i = 0

    def rest(self) -> String:
        var b = _bytes(self.s)
        return _slice(b, self.i, len(b))

    def peek(self) -> Optional[Int]:
        var b = _bytes(self.s)
        var c = _char_at(b, self.i)
        if c[1] == 0:
            return None
        return c[0]

    def peek2(self) -> Optional[Int]:
        var b = _bytes(self.s)
        var c1 = _char_at(b, self.i)
        if c1[1] == 0:
            return None
        var c2 = _char_at(b, self.i + c1[1])
        if c2[1] == 0:
            return None
        return c2[0]

    def bump(mut self):
        var b = _bytes(self.s)
        var c = _char_at(b, self.i)
        self.i += c[1]

    def eat(mut self, t: String) -> Bool:
        var b = _bytes(self.s)
        if _exact_at(b, self.i, len(b), t):
            self.i += len(t.as_bytes())
            return True
        return False

    def skip_ws(mut self):
        var b = _bytes(self.s)
        while self.i < len(b) and _ws_len(b, self.i) > 0:
            self.i += _ws_len(b, self.i)

    def done(self) -> Bool:
        return self.i >= len(_bytes(self.s))


# --- strict decimal parsing -----------------------------------------------------------------------


def _valid_decimal(b: List[UInt8]) -> Bool:
    """The Rust `scan_decimal` grammar: sign, digits with at most one `.`, optional exponent."""
    var n = len(b)
    var i = 0
    if i < n and (b[i] == 43 or b[i] == 45):
        i += 1
    var digits = False
    var in_frac = False
    while i < n:
        var c = b[i]
        if c == 46 and not in_frac:
            in_frac = True
            i += 1
            continue
        if not _is_digit(c):
            break
        digits = True
        i += 1
    if not digits:
        return False
    if i < n and (b[i] == 101 or b[i] == 69):
        i += 1
        if i < n and (b[i] == 43 or b[i] == 45):
            i += 1
        var ed = False
        while i < n and _is_digit(b[i]):
            ed = True
            i += 1
        if not ed:
            return False
    return i == n


def _c_strtod(b: List[UInt8]) -> Float64:
    var c = List[UInt8](b)
    c.append(0)
    return external_call["strtod", Float64](c.unsafe_ptr(), UInt(0))


def _c_strtof(b: List[UInt8]) -> Float32:
    var c = List[UInt8](b)
    c.append(0)
    return external_call["strtof", Float32](c.unsafe_ptr(), UInt(0))


def parse_f64(s: String) -> Optional[Float64]:
    """A finite decimal literal as `f64` (correctly rounded); `None` on malformed input,
    overflow, or NaN."""
    var b = _bytes(s)
    if not _valid_decimal(b):
        return None
    var v = _c_strtod(b)
    if isnan(v) or isinf(v):
        return None
    return v


def parse_f32(s: String) -> Optional[Float32]:
    """A finite decimal literal as `f32`, rounded once from the decimal value."""
    var b = _bytes(s)
    if not _valid_decimal(b):
        return None
    var v = _c_strtof(b)
    if isnan(v) or isinf(v):
        return None
    return v


def _pow10(k: Int) -> Float64:
    return _c_strtod(_bytes("1e" + String(k)))


def floor_pow10(x: Float64) -> Float64:
    """The largest IEEE-754 `f64` power of ten not exceeding `x` (clamped to
    `1e-323..=1e308`)."""
    if isnan(x) or x <= 1e-323:
        return 1e-323
    if x >= 1e308:
        return 1e308
    var bits = bitcast[DType.uint64](x)
    var raw_exp = Int((bits >> 52) & 0x7FF)
    var frac = bits & ((UInt64(1) << 52) - 1)
    var e2: Int
    if raw_exp == 0:
        e2 = -1074 + (63 - Int(count_leading_zeros(frac)))
    else:
        e2 = raw_exp - 1023
    var k = (e2 * 1233) >> 12
    if k < -323:
        k = -323
    if k > 308:
        k = 308
    var p = _pow10(k)
    if p > x and k > -323:
        return _pow10(k - 1)
    if k < 308:
        var nxt = _pow10(k + 1)
        if nxt <= x:
            return nxt
    return p


# --- formatting -----------------------------------------------------------------------------------


def push_hex_byte(mut out: String, b: UInt8):
    """Two lowercase hexadecimal ASCII digits."""
    var hex = "0123456789abcdef".as_bytes()
    out += String(unsafe_from_utf8=Span(hex)[Int(b >> 4) : Int(b >> 4) + 1])
    out += String(unsafe_from_utf8=Span(hex)[Int(b & 0x0F) : Int(b & 0x0F) + 1])


def push_i64_padded(mut out: String, v: Int, width: Int, pad: UInt8):
    """Base-10 `v` padded to `width` with d3 rules: `'0'` zero-pads after a leading `-`,
    `'_'` space-pads on the left, anything else disables padding."""
    var digits = String(abs(v))
    var neg = v < 0
    var nd = len(digits.as_bytes())
    var fill = 0
    if pad == 48 or pad == 95:
        var used = nd + (1 if neg else 0)
        if width > used:
            fill = width - used
    if neg and pad == 48:
        out += "-"
    var ch = "0" if pad == 48 else " "
    for _ in range(fill):
        out += ch
    if neg and pad != 48:
        out += "-"
    out += digits


def _push_f64_int(mut out: String, absv: Float64):
    """The exact decimal expansion of a finite `f64` integer (`absv >= 2^52`)."""
    comptime BASE: Int = 1_000_000_000
    var bits = bitcast[DType.uint64](absv)
    var mant = Int((bits & ((UInt64(1) << 52) - 1)) | (UInt64(1) << 52))
    var shift = Int((bits >> 52) & 0x7FF) - 1075
    var limbs = List[Int](length=35, fill=0)
    limbs[0] = mant % BASE
    limbs[1] = mant // BASE
    var n = 2 if limbs[1] > 0 else 1
    while shift > 0:
        var step = shift if shift < 29 else 29
        var carry = 0
        for k in range(n):
            var v = (limbs[k] << step) + carry
            limbs[k] = v % BASE
            carry = v // BASE
        while carry > 0 and n < 35:
            limbs[n] = carry % BASE
            carry //= BASE
            n += 1
        shift -= step
    push_i64_padded(out, limbs[n - 1], 0, 45)
    var k = n - 2
    while k >= 0:
        push_i64_padded(out, limbs[k], 9, 48)
        k -= 1


def push_trimmed_fixed(mut out: String, v: Float64, decimals: Int):
    """The exact value of `v` rounded (ties-to-even) to at most `decimals` fractional digits
    (`0..=9`, clamped to `9`), trailing fractional zeros and any bare point dropped. `-0.0`, and
    negatives that round to zero, print as `0`."""
    if isnan(v):
        out += "NaN"
        return
    var bits = bitcast[DType.uint64](v)
    var neg = (bits >> 63) != 0
    var absv = abs(v)
    if isinf(v) or absv >= 4503599627370496.0:
        if neg:
            out += "-"
        if isinf(v):
            out += "inf"
        else:
            _push_f64_int(out, absv)
        return
    if absv == 0.0:
        out += "0"
        return
    var prec = decimals
    if prec > 9:
        prec = 9
    if prec < 0:
        prec = 0
    var abits = bitcast[DType.uint64](absv)
    var raw_exp = Int((abits >> 52) & 0x7FF)
    var frac_bits = UInt128(abits & ((UInt64(1) << 52) - 1))
    var mant: UInt128
    var exp: Int
    if raw_exp == 0:
        mant = frac_bits
        exp = -1074
    else:
        mant = frac_bits | (UInt128(1) << 52)
        exp = raw_exp - 1075
    var num = mant
    for _ in range(prec):
        num = num * 5
    var e2 = exp + prec
    var scaled: UInt128
    if e2 >= 0:
        scaled = num << UInt128(e2)
    elif -e2 > 74:
        scaled = 0
    else:
        var shift = -e2
        var q = num >> UInt128(shift)
        var half = UInt128(1) << UInt128(shift - 1)
        var rem = num & ((half << 1) - 1)
        var up = rem > half or (rem == half and (q & 1) != 0)
        scaled = q + (UInt128(1) if up else UInt128(0))
    var scale10 = UInt128(1)
    for _ in range(prec):
        scale10 = scale10 * 10
    var whole = Int(scaled / scale10)
    var frac = Int(scaled % scale10)
    if neg and (whole > 0 or frac > 0):
        out += "-"
    push_i64_padded(out, whole, 0, 45)
    if frac == 0:
        return
    var width = prec
    while frac % 10 == 0:
        frac //= 10
        width -= 1
    out += "."
    push_i64_padded(out, frac, width, 48)
