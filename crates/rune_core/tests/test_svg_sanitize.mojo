# Ported from Rune (https://github.com/anomalyco/rune), upstream/src/crates/rune-core/src/svg_sanitize/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the 4 swar / xml_byte_lut tests (tests.rs lines 665 to 927):
#   swar_eq_byte_is_strictly_carry_free_across_lanes
#   swar_attr_scan_boundary_sweeps_quotes_entities_and_error_precedence
#   xml_byte_lut_preserves_name_stops_error_precedence_and_non_ascii_handling
#   swar_escape_xml_attr_covers_all_five_special_bytes_at_every_lane
# Note: Rust Cow::Borrowed / Cow::Owned checks have no Mojo equivalent (every attribute value is an
# owned String), so only the value and error assertions are ported.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.values import SvgFail
from rune_core.svg_sanitize.scratch import RawAttrBuf
from rune_core.svg_sanitize.shared_types_57_13 import Scanner, Token, TokenKind, eq_byte
from rune_core.svg_sanitize.scan import scanner_next_token, emit_attrs


def _rep(c: String, n: Int) -> String:
    var s = String()
    for _ in range(n):
        s += c
    return s


def _splat(b: UInt8) -> UInt64:
    var w: UInt64 = 0
    for k in range(8):
        w |= UInt64(b) << UInt64(8 * k)
    return w


def _word(fill: UInt8, lane: Int, target: UInt8) -> UInt64:
    """Little-endian 8-byte word: `fill` everywhere except `target` at `lane` (Rust `[fill; 8]` with `buf[lane] = target`)."""
    var w: UInt64 = 0
    for k in range(8):
        var b = target if k == lane else fill
        w |= UInt64(b) << UInt64(8 * k)
    return w


def _scan_one(
    doc: String,
    max_attrs: Int,
    mut attrs: RawAttrBuf,
    mut tok: Token,
    mut eof: Bool,
) -> SvgFail:
    """Rust `Scanner::new(doc, max_attrs).next_token(&mut attrs)`."""
    var sc = Scanner.new(doc, max_attrs)
    return scanner_next_token(sc, attrs, tok, eof)


def _expect_err(doc: String, max_attrs: Int, kind: SvgDiagnosticKind, needle: String) raises:
    var attrs = RawAttrBuf()
    var tok = Token.text("")
    var eof = False
    var f = _scan_one(doc, max_attrs, attrs, tok, eof)
    assert_true(f.failed, "expected an error for " + doc)
    assert_true(f.kind == kind, "wrong kind for " + doc + ": " + f.message)
    assert_true(needle in f.message, "doc=" + doc + " got " + f.message)


def _assert_open_path_self_closing(doc: String, max_attrs: Int, mut attrs: RawAttrBuf) raises:
    var tok = Token.text("")
    var eof = False
    var f = _scan_one(doc, max_attrs, attrs, tok, eof)
    assert_true(not f.failed, "unexpected error for " + doc + ": " + f.message)
    assert_true(not eof, "unexpected eof for " + doc)
    assert_true(tok.kind == TokenKind.Open, "not an open tag for " + doc)
    assert_equal(tok.name, "path")
    assert_true(tok.self_closing, "expected self-closing for " + doc)


def test_swar_eq_byte_is_strictly_carry_free_across_lanes() raises:
    # '"', '&', '\'', '<', '>' are 0x22, 0x26, 0x27, 0x3C, 0x3E.
    var probes: List[UInt8] = [
        0x00, 0x01, 0x02, 0x22, 0x26, 0x27, 0x3C, 0x3E, 0x7E, 0x7F, 0x80, 0x81, 0xFE, 0xFF,
    ]
    for ti in range(len(probes)):
        var target = probes[ti]
        for fi in range(len(probes)):
            var fill = probes[fi]
            if fill == target:
                continue
            for lane in range(8):
                var mask = eq_byte(_word(fill, lane, target), target)
                assert_equal(mask, UInt64(0x80) << UInt64(lane * 8))
            assert_equal(eq_byte(_splat(fill), target), UInt64(0))
        assert_equal(eq_byte(_splat(target), target), UInt64(0x8080_8080_8080_8080))


def test_swar_attr_scan_boundary_sweeps_quotes_entities_and_error_precedence() raises:
    for q in ["\"", "'"]:
        var quote = String(q)
        for length in range(25):
            var pad = _rep("a", length)

            # Plain value: one attribute, value equal to the padding.
            var plain_doc = "<path d=" + quote + pad + quote + "/>"
            var attrs = RawAttrBuf()
            _assert_open_path_self_closing(plain_doc, 4, attrs)
            assert_equal(attrs.count(), 1)
            assert_equal(attrs.names[0], "d")
            assert_equal(attrs.values[0], pad)

            # Entity in value: decoded to '&'.
            for suffix_len in [0, 1, 7, 8, 9]:
                var suffix = _rep("b", suffix_len)
                var ent_doc = "<path d=" + quote + pad + "&amp;" + suffix + quote + "/>"
                var ent_attrs = RawAttrBuf()
                _assert_open_path_self_closing(ent_doc, 4, ent_attrs)
                assert_equal(ent_attrs.values[0], pad + "&" + suffix)

            # Raw '<' beats '&amp;' and disallowed '&bogus;' regardless of order or termination.
            var raw_bodies = List[String]()
            raw_bodies.append(pad + "<&amp;")
            raw_bodies.append(pad + "&amp;<")
            raw_bodies.append(pad + "&bogus;<")
            raw_bodies.append(pad + "<" + pad + "&amp;" + quote)
            raw_bodies.append(pad + "&amp;" + pad + "<" + quote)
            for bi in range(len(raw_bodies)):
                var raw_lt_doc = "<path d=" + quote + raw_bodies[bi]
                _expect_err(raw_lt_doc, 4, SvgDiagnosticKind.MalformedXml, "unescaped '<'")
                var attrs_e = RawAttrBuf()
                var tok_e = Token.text("")
                var eof_e = False
                var f_e = _scan_one(raw_lt_doc, 4, attrs_e, tok_e, eof_e)
                assert_equal(f_e.element, "path")
                assert_equal(f_e.attribute, "d")

            # Unterminated attribute with '&' reports unterminated before entity decode.
            for tail in ["&", "&amp;", "&foo;"]:
                var unterm_doc = "<path d=" + quote + pad + tail
                _expect_err(unterm_doc, 4, SvgDiagnosticKind.MalformedXml, "unterminated attribute")

            # Disallowed entity fails once the quote closes without '<'.
            var bad_ent_doc = "<path d=" + quote + pad + "&foo;" + quote + "/>"
            _expect_err(bad_ent_doc, 4, SvgDiagnosticKind.DisallowedEntity, "")

    # Duplicate and attribute-limit diagnostics still fire before entity decoding.
    _expect_err("<path d=\"x\" d=\"&foo;\"/>", 4, SvgDiagnosticKind.MalformedXml, "duplicate attribute")
    _expect_err("<path d=\"&foo;\"/>", 0, SvgDiagnosticKind.LimitExceeded, "too many attributes")


def test_xml_byte_lut_preserves_name_stops_error_precedence_and_non_ascii_handling() raises:
    _expect_err("<path a\">b\">", 4, SvgDiagnosticKind.MalformedXml, "expected '='")
    _expect_err("<path a@\">b\">", 4, SvgDiagnosticKind.MalformedXml, "invalid attribute name \"a@\"")
    _expect_err("<path a?b=\"1\"/>", 4, SvgDiagnosticKind.MalformedXml, "invalid attribute name \"a?b\"")
    _expect_err("<path a/b=\"1\"/>", 4, SvgDiagnosticKind.MalformedXml, "expected '='")
    _expect_err("<path \"x\"/>", 4, SvgDiagnosticKind.MalformedXml, "invalid attribute name \"\"")
    _expect_err("<café/>", 4, SvgDiagnosticKind.MalformedXml, "invalid opening tag name \"café\"")
    _expect_err("<path café=\"1\"/>", 4, SvgDiagnosticKind.MalformedXml, "invalid attribute name \"café\"")
    _expect_err("</café>", 4, SvgDiagnosticKind.MalformedXml, "invalid closing tag name \"café\"")
    _expect_err(
        "<?xml version=\"1.0\" a?=\"1\"?><svg/>",
        4,
        SvgDiagnosticKind.DisallowedProlog,
        "malformed XML declaration",
    )

    # Form feed (0x0c) matches u8::is_ascii_whitespace in the scanner (sanitize_svg rejects it earlier).
    var ff_attrs = RawAttrBuf()
    _assert_open_path_self_closing(
        "<path a\x0c=\x0c\"café日本語\" b='café&amp;日本語'/>", 4, ff_attrs
    )
    assert_equal(ff_attrs.count(), 2)
    assert_equal(ff_attrs.values[0], "café日本語")
    assert_equal(ff_attrs.values[1], "café&日本語")


def test_swar_escape_xml_attr_covers_all_five_special_bytes_at_every_lane() raises:
    var chars = ["&", "<", ">", "\"", "'"]
    var escs = ["&amp;", "&lt;", "&gt;", "&quot;", "&apos;"]
    for ci in range(len(chars)):
        for base in [0, 8, 16]:
            for lane in range(8):
                var prefix = _rep("x", base + lane)
                var suffix = _rep("y", 7 - lane)
                var val = prefix + chars[ci] + suffix
                var keys = List[String]()
                var vals = List[String]()
                keys.append("k")
                vals.append(val)
                var out = String()
                emit_attrs(out, keys, vals)
                assert_equal(out, " k=\"" + prefix + escs[ci] + suffix + "\"")

    var keys = List[String]()
    var vals = List[String]()
    keys.append("empty")
    keys.append("clean")
    keys.append("all")
    vals.append("")
    vals.append("abcdefgh1234567890café")
    vals.append("&<>\"'\t\n\r\x00")
    var out = String()
    emit_attrs(out, keys, vals)
    assert_equal(
        out,
        " empty=\"\" clean=\"abcdefgh1234567890café\" all=\"&amp;&lt;&gt;&quot;&apos;\t\n\r\x00\"",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
