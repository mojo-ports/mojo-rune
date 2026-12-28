# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs (Token, Scanner, eq_byte, find_swar, validate_entities) and crates/rune-core/src/svg_sanitize/values.rs (IDENTITY_CTM, push_fmt_num)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the SVG sanitizer import cycle (scan, validate, validate/anim) and the helpers they need from later parts."""

from std.bit import count_trailing_zeros
from std.math import inf
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind

comptime SWAR_LO: UInt64 = 0x0101_0101_0101_0101
comptime SWAR_HI: UInt64 = 0x8080_8080_8080_8080
comptime SWAR_LO7: UInt64 = 0x7F7F_7F7F_7F7F_7F7F


enum TokenKind(Copyable, ImplicitlyCopyable):
    case Open
    case Close
    case Text


@fieldwise_init
struct Token(Copyable, Movable):
    """Rust `Token<'a>`: an opening (or self-closing) tag, a closing tag, or text."""

    var kind: TokenKind
    var name: String
    var self_closing: Bool

    @staticmethod
    def open(name: String, self_closing: Bool) -> Token:
        return Token(TokenKind.Open, name, self_closing)

    @staticmethod
    def close(name: String) -> Token:
        return Token(TokenKind.Close, name, False)

    @staticmethod
    def text(content: String) -> Token:
        return Token(TokenKind.Text, content, False)


@fieldwise_init
struct Scanner(Copyable, Movable):
    """Rust `Scanner<'a>`: the single-pass XML cursor state. Methods that use the scratch buffers live in the scan part."""

    var src: String
    var pos: Int
    var max_attrs: Int
    var seen_xml_decl: Bool
    var seen_comment: Bool
    var seen_markup: Bool
    var seen_non_ws_text: Bool

    @staticmethod
    def new(raw: String, max_attrs: Int) -> Scanner:
        var bytes = raw.as_bytes()
        var start = 0
        if len(bytes) >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
            start = 3
        var src = String(unsafe_from_utf8=bytes[start:])
        return Scanner(src^, 0, max_attrs, False, False, False, False)

    def source(self) -> String:
        """Returns the BOM-stripped source that attribute value ranges index into."""
        return self.src.copy()


def eq_byte(w: UInt64, b: UInt8) -> UInt64:
    """Sets bit 7 of each byte lane iff that lane equals `b` (strictly carry-free across lanes)."""
    var x = w ^ (UInt64(b) * SWAR_LO)
    return ~(((x & SWAR_LO7) + SWAR_LO7) | x) & SWAR_HI


def find_swar[
    word_mask: def(UInt64) thin -> UInt64,
    byte_hit: def(UInt8) thin -> Bool,
](bytes: Span[UInt8, _]) -> Int:
    """Returns the offset of the first byte matching `word_mask` / `byte_hit`, or `len(bytes)`.

    Rust takes two closures; Mojo 1.3 has none, so the predicates are non-capturing comptime functions.
    """
    var n = len(bytes)
    var chunks = n // 8
    for idx in range(chunks):
        var word: UInt64 = 0
        for k in range(8):
            word |= UInt64(bytes[idx * 8 + k]) << UInt64(8 * k)
        var mask = word_mask(word)
        if mask != 0:
            return idx * 8 + Int(count_trailing_zeros(mask) >> 3)
    for i in range(chunks * 8, n):
        if byte_hit(bytes[i]):
            return i
    return n


def _find_byte(bytes: Span[UInt8, _], start: Int, target: UInt8) -> Int:
    for i in range(start, len(bytes)):
        if bytes[i] == target:
            return i
    return -1


def validate_entities(raw: String) -> Optional[SvgDiagnostic]:
    """Rust `validate_entities`: accepts only the five predefined XML entities, each terminated by `;`."""
    var bytes = raw.as_bytes()
    var pos = 0
    while True:
        var amp = _find_byte(bytes, pos, 0x26)  # '&'
        if amp < 0:
            return None
        var semi = _find_byte(bytes, amp + 1, 0x3B)  # ';'
        if semi < 0:
            return Optional[SvgDiagnostic](
                SvgDiagnostic.new(SvgDiagnosticKind.MalformedXml, "malformed XML entity")
            )
        var ent = String(unsafe_from_utf8=bytes[amp + 1 : semi])
        if ent != "amp" and ent != "lt" and ent != "gt" and ent != "quot" and ent != "apos":
            return Optional[SvgDiagnostic](
                SvgDiagnostic.new(
                    SvgDiagnosticKind.DisallowedEntity,
                    "disallowed XML entity &" + ent + ";",
                )
            )
        pos = semi + 1


def identity_ctm() -> List[Float64]:
    """Rust `IDENTITY_CTM`: the identity affine matrix [a, b, c, d, e, f]."""
    return [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]


def _digits_and_point(v: Float32) -> Tuple[String, Int]:
    """Shortest round-trip decimal digits of |v| (no leading or trailing zeros) and the decimal point position.

    |v| = 0.d1d2... * 10^point is not used; the value is d1.d2... * 10^(point - 1).
    """
    var text = String(abs(v))
    var bytes = text.as_bytes()
    var exp10 = 0
    var mant_end = len(bytes)
    var e_pos = _find_byte(bytes, 0, 0x65)  # 'e'
    if e_pos >= 0:
        mant_end = e_pos
        var sign = 1
        var i = e_pos + 1
        if bytes[i] == 0x2D:  # '-'
            sign = -1
            i += 1
        elif bytes[i] == 0x2B:  # '+'
            i += 1
        var value = 0
        while i < len(bytes):
            value = value * 10 + Int(bytes[i]) - 0x30
            i += 1
        exp10 = sign * value
    var int_len = mant_end
    var dot = _find_byte(bytes[:mant_end], 0, 0x2E)  # '.'
    if dot >= 0:
        int_len = dot
    var digits = String()
    var point = int_len + exp10
    for i in range(mant_end):
        if i != dot:
            digits += String(unsafe_from_utf8=bytes[i : i + 1])
    var d = digits.as_bytes()
    var lead = 0
    while lead < len(d) and d[lead] == 0x30:
        lead += 1
    point -= lead
    var end = len(d)
    while end > lead and d[end - 1] == 0x30:
        end -= 1
    return (String(unsafe_from_utf8=d[lead:end]), point)


def _round_half_up(v: Float32, digits: String, point: Int) -> Tuple[String, Int]:
    """Rust picks the upper of two equally short candidates; Mojo's shortest repr picks the even one.

    When |v| is exactly the midpoint of `digits` and `digits + 1` in the last place, return the upper one.
    """
    var d = digits.as_bytes()
    var n = len(d)
    var mid = String(unsafe_from_utf8=d) + "5e" + String(point - n - 1)
    var mid_value: Float64
    try:
        mid_value = Float64(mid)
    except:
        return (digits.copy(), point)
    if Float64(abs(v)) != mid_value:
        return (digits.copy(), point)
    var up = List[UInt8]()
    for b in d:
        up.append(b)
    var i = n - 1
    var new_point = point
    while True:
        if i < 0:
            up.insert(0, 0x31)  # carry out of the leading digit: 9.. -> 10..
            new_point += 1
            break
        if up[i] == 0x39:
            up[i] = 0x30
            i -= 1
        else:
            up[i] += 1
            break
    var end = len(up)
    while end > 1 and up[end - 1] == 0x30:
        end -= 1
    return (String(unsafe_from_utf8=up[:end]), new_point)


def _push_display(mut out: String, digits: String, point: Int):
    """Rust `{}` for a finite nonzero f32: plain decimal, never an exponent."""
    var n = len(digits.as_bytes())
    if point <= 0:
        out += "0."
        for _ in range(-point):
            out += "0"
        out += digits
    elif point >= n:
        out += digits
        for _ in range(point - n):
            out += "0"
    else:
        out += String(unsafe_from_utf8=digits.as_bytes()[:point])
        out += "."
        out += String(unsafe_from_utf8=digits.as_bytes()[point:])


def _push_lower_exp(mut out: String, digits: String, point: Int):
    """Rust `{:e}` for a finite nonzero f32: shortest digits as d.ddd e<exp>."""
    var d = digits.as_bytes()
    out += String(unsafe_from_utf8=d[:1])
    if len(d) > 1:
        out += "."
        out += String(unsafe_from_utf8=d[1:])
    out += "e"
    out += String(point - 1)


def push_fmt_num(mut out: String, v: Float32):
    """Rust `push_fmt_num`: `0` for zero, LowerExp below 1e-4, Display otherwise."""
    if v == 0.0:
        out += "0"
        return
    if v != v:
        out += "NaN"
        return
    if v < 0.0:
        out += "-"
    if abs(v) == inf[DType.float32]():
        out += "inf"
        return
    var parts = _digits_and_point(v)
    var fixed = _round_half_up(v, parts[0], parts[1])
    var digits = fixed[0].copy()
    var point = fixed[1]
    if abs(v) < 1e-4:
        _push_lower_exp(out, digits, point)
    else:
        _push_display(out, digits, point)
