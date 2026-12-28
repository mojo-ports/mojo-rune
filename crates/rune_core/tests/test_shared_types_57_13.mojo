# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs
# (Token, Scanner, eq_byte, find_swar, validate_entities) and crates/rune-core/src/svg_sanitize/values.rs
# (IDENTITY_CTM, push_fmt_num). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared-types check for part 57.13.

The expected hashes are the output of a scratch Rust printer (copies of the upstream
push_fmt_num, eq_byte and the entity walk, run with rustc -O outside the repo). The printer
uses the same LCG and FNV-1a (byte-wise, with a 0xff separator after each item) as the checks below.
Each sweep equal means the Mojo output equals the Rust output for every generated input.
Not ported: the upstream Scanner methods that use the scratch buffers (next_token, scan_open_tag,
next_token_into) belong to 57.16 (scan); they are not in this part's shared types.
"""

from std.memory import bitcast
from std.testing import assert_equal, assert_true, TestSuite
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.shared_types_57_13 import (
    SWAR_HI,
    SWAR_LO7,
    Scanner,
    Token,
    TokenKind,
    eq_byte,
    find_swar,
    identity_ctm,
    push_fmt_num,
    validate_entities,
)


@fieldwise_init
struct Lcg(Copyable):
    var s: UInt64

    def next(mut self) -> UInt64:
        self.s = self.s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return self.s

    def next_u32_hi(mut self) -> UInt32:
        return UInt32(self.next() >> UInt64(32))


@fieldwise_init
struct Fnv(Copyable):
    var h: UInt64

    def feed_byte(mut self, b: UInt8):
        self.h = self.h ^ UInt64(b)
        self.h = self.h * UInt64(0x100000001B3)

    def feed_str(mut self, s: String):
        for b in s.as_bytes():
            self.feed_byte(b)
        self.feed_byte(0xFF)

    def feed_u64(mut self, v: UInt64):
        for k in range(8):
            self.feed_byte(UInt8((v >> UInt64(8 * k)) & UInt64(0xFF)))


def _hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    for k in range(15, -1, -1):
        var nib = Int((v >> UInt64(4 * k)) & UInt64(0xF))
        out += String(digits[byte=nib])
    return out


def _is_match_wordmask(w: UInt64) -> UInt64:
    return eq_byte(w, 0x3C)


def _is_match_byte(b: UInt8) -> Bool:
    return b == 0x3C


def test_token_constructors() raises:
    var o = Token.open("svg", False)
    assert_true(o.kind == TokenKind.Open)
    assert_equal(o.name, "svg")
    assert_equal(o.self_closing, False)
    var sc = Token.open("path", True)
    assert_true(sc.self_closing)
    var c = Token.close("svg")
    assert_true(c.kind == TokenKind.Close)
    assert_equal(c.name, "svg")
    assert_equal(c.self_closing, False)
    var t = Token.text("hi")
    assert_true(t.kind == TokenKind.Text)
    assert_equal(t.name, "hi")


def test_scanner_new_strips_bom_and_keeps_limit() raises:
    var bom_src: List[UInt8] = [0xEF, 0xBB, 0xBF, 0x3C, 0x73, 0x76, 0x67, 0x2F, 0x3E]  # BOM + "<svg/>"
    var with_bom = Scanner.new(String(unsafe_from_utf8=Span(bom_src)), 16)
    assert_equal(with_bom.source(), "<svg/>")
    assert_equal(with_bom.pos, 0)
    assert_equal(with_bom.max_attrs, 16)
    assert_equal(with_bom.seen_xml_decl, False)
    assert_equal(with_bom.seen_comment, False)
    assert_equal(with_bom.seen_markup, False)
    assert_equal(with_bom.seen_non_ws_text, False)
    var plain = Scanner.new(String("<a/>"), 3)
    assert_equal(plain.source(), "<a/>")
    assert_equal(plain.max_attrs, 3)


def test_eq_byte_lanes() raises:
    # Rust: eq_byte(0, 0) == 0x8080_8080_8080_8080 and a single matching lane sets only its bit 7.
    assert_equal(eq_byte(UInt64(0), UInt8(0)), UInt64(0x8080_8080_8080_8080))
    assert_equal(eq_byte(UInt64(0x4142_4344_4546_4748), UInt8(0x44)), UInt64(0x0000_0080_0000_0000))
    assert_equal(eq_byte(UInt64(0x4142_4344_4546_4748), UInt8(0x00)), UInt64(0))
    assert_equal(eq_byte(UInt64(0x8080_8080_8080_8080), UInt8(0x80)), UInt64(SWAR_HI))
    assert_equal(eq_byte(UInt64(0x7F7F_7F7F_7F7F_7F7F), UInt8(0x7F)), UInt64(SWAR_HI))


def test_eq_byte_sweep_matches_rust() raises:
    var rng = Lcg(777)
    var h = Fnv(0xCBF29CE484222325)
    for _ in range(5000):
        var w = rng.next()
        var b = UInt8(rng.next() >> UInt64(56))
        h.feed_u64(eq_byte(w, b))
        h.feed_byte(0xFF)
    assert_equal(_hex16(h.h), "11345870515e89bd")


def test_find_swar_offsets() raises:
    var buf = List[UInt8]()
    for _ in range(19):
        buf.append(0x41)
    buf.append(0x3C)
    buf.append(0x41)
    var span = Span(buf)
    assert_equal(find_swar[_is_match_wordmask, _is_match_byte](span), 19)
    var none = List[UInt8]()
    for _ in range(11):
        none.append(0x41)
    assert_equal(find_swar[_is_match_wordmask, _is_match_byte](Span(none)), 11)
    var empty = List[UInt8]()
    assert_equal(find_swar[_is_match_wordmask, _is_match_byte](Span(empty)), 0)
    var first = List[UInt8]()
    first.append(0x3C)
    assert_equal(find_swar[_is_match_wordmask, _is_match_byte](Span(first)), 0)


def test_validate_entities_cases() raises:
    assert_true(not validate_entities("").__bool__())
    assert_true(not validate_entities("plain").__bool__())
    assert_true(not validate_entities("&amp;").__bool__())
    assert_true(not validate_entities("&lt;&gt;&quot;&apos;").__bool__())
    assert_true(not validate_entities("a &amp; b &lt;").__bool__())

    var unterminated = validate_entities("&amp")
    assert_true(unterminated.__bool__())
    assert_true(unterminated.value().kind == SvgDiagnosticKind.MalformedXml)
    assert_equal(unterminated.value().message, "malformed XML entity")

    var lone = validate_entities("&")
    assert_equal(lone.value().message, "malformed XML entity")
    var nested = validate_entities("&lt;&amp")
    assert_equal(nested.value().message, "malformed XML entity")

    var nbsp = validate_entities("&nbsp;")
    assert_true(nbsp.value().kind == SvgDiagnosticKind.DisallowedEntity)
    assert_equal(nbsp.value().message, "disallowed XML entity &nbsp;")
    assert_equal(validate_entities("&#65;").value().message, "disallowed XML entity &#65;")
    assert_equal(validate_entities("&;").value().message, "disallowed XML entity &;")
    assert_equal(validate_entities("&&amp;;").value().message, "disallowed XML entity &&amp;")
    assert_equal(validate_entities("x&amp;y&bogus;").value().message, "disallowed XML entity &bogus;")


def test_identity_ctm_is_identity() raises:
    var m = identity_ctm()
    assert_equal(len(m), 6)
    var want: List[Float64] = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
    for i in range(6):
        assert_equal(m[i], want[i])


def test_push_fmt_num_specials_match_rust() raises:
    var s = String()
    var values: List[Float32] = [
        Float32(0.0),
        Float32(-0.0),
        Float32(1.5),
        Float32(1e-5),
        Float32(-2.5e-7),
        Float32(0.1),
        Float32(100.0),
        Float32(1e7),
        Float32(3.4028235e38),
    ]
    for v in values:
        push_fmt_num(s, v)
        s += "|"
    push_fmt_num(s, Float32(bitcast[DType.float32](UInt32(0x7F80_0000))))
    s += "|"
    push_fmt_num(s, Float32(bitcast[DType.float32](UInt32(0x7FC0_0000))))
    s += "|"
    assert_equal(s, "0|0|1.5|1e-5|-2.5e-7|0.1|100|10000000|340282350000000000000000000000000000000|inf|NaN|")


def test_push_fmt_num_bits_sweep_matches_rust() raises:
    var rng = Lcg(12345)
    var h = Fnv(0xCBF29CE484222325)
    for _ in range(20000):
        var v = bitcast[DType.float32](rng.next_u32_hi())
        var s = String()
        push_fmt_num(s, v)
        h.feed_str(s)
    assert_equal(_hex16(h.h), "33819345db76a6e9")


def test_swar_constants() raises:
    # SWAR constants used by find_swar/eq_byte must match the Rust consts.
    assert_equal(SWAR_HI, UInt64(0x8080_8080_8080_8080))
    assert_equal(SWAR_LO7, UInt64(0x7F7F_7F7F_7F7F_7F7F))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
