# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports 4 of the 8 tests: path_lut_matches_reference_sets_and_error_precedence (path_lut, validate_path_data),
# fast_float_f64_and_f32_match_std_parse_bit_for_bit (parse_fast_f32, read_path_number),
# swar_control_bytes_matches_scalar_at_every_lane_and_precedence (check_control_bytes, admit_icon_svg) and
# sanitize_svg_preserves_output_limits_and_security_rejections (admit_icon_svg, sanitize_svg).
# Note: Float32 parses go through Float64 (Mojo has no direct String -> Float32), so the f32 check
# can differ from std f32 parsing by a double rounding; Float64 parses are direct.
# Not ported: tls_warm_reuse_caps_small_retention_and_rest_drop, tls_epoch_reentrancy_and_borrow_contention,
# tls_unwind_discards_checked_out_scratch and tls_is_isolated_across_threads (thread-local scratch, rest and trim
# hooks, borrow contention, unwinding and threads; Mojo 1.3 port is single-threaded with no TLS).
# The thread-isolation test (tls_is_isolated_across_threads) is deferred to 57.15r (after 161).
from std.memory import bitcast
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.mod import admit_icon_svg, check_control_bytes, sanitize_svg
from rune_core.svg_sanitize.path import (
    PATH_CMD,
    PATH_VALID,
    PATH_WS,
    is_ascii_whitespace,
    parse_fast_f32,
    path_lut,
    read_path_number,
    validate_path_data,
)


def _contains_byte(set: String, c: Int) -> Bool:
    for b in set.as_bytes():
        if Int(b) == c:
            return True
    return False


def test_path_lut_matches_reference_sets_and_error_precedence() raises:
    for bi in range(256):
        var is_cmd = _contains_byte("MmLlHhVvCcSsQqTtAaZz", bi)
        var is_valid = is_cmd or _contains_byte("0123456789eE.+-, \t\r\n", bi)
        var flags = path_lut(UInt8(bi))
        assert_equal((flags & PATH_CMD) != 0, is_cmd)
        assert_equal((flags & PATH_VALID) != 0, is_valid)
        assert_equal((flags & PATH_WS) != 0, is_ascii_whitespace(bi))

    # Form feed (0x0c), disallowed ASCII, and non-ASCII fail before coordinate/command checks.
    var bad_inputs = List[String]()
    bad_inputs.append("M 0\x0c0")
    bad_inputs.append("M 999999 0 @")
    bad_inputs.append("L 0 0 @")
    bad_inputs.append("M 0 0 caf\u00e9")
    for bad in bad_inputs:
        var r = validate_path_data(bad, SvgLimits.default())
        assert_true(Bool(r[1]), "expected an error for " + bad)
        assert_true(r[1].value().kind == SvgDiagnosticKind.InvalidValue)
        assert_true("invalid character" in r[1].value().message, "got " + r[1].value().message)

    var ok = validate_path_data("  M 0 0 L 1 2 Z  ", SvgLimits.default())
    assert_true(not ok[1])
    assert_equal(ok[0], "M 0 0 L 1 2 Z")


def _repeat(s: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += s
    return out


def _expect_kind(doc: String, want: SvgDiagnosticKind) raises:
    var r = admit_icon_svg(doc)
    assert_true(not r[0], "admitted a rejected doc: " + doc)
    assert_true(Bool(r[1]), "no diagnostic for " + doc)
    assert_true(r[1].value().kind == want, "doc=" + doc)


def test_swar_control_bytes_matches_scalar_at_every_lane_and_precedence() raises:
    for pad_len in range(18):
        var prefix = _repeat("a", pad_len)
        for b in range(0x80):
            var s = prefix + chr(b) + "zzzzzzzzz"
            var res = check_control_bytes(s)
            if b == 0:
                assert_true(Bool(res), "NUL accepted at pad=" + String(pad_len))
                assert_true(res.value().kind == SvgDiagnosticKind.MalformedXml)
                assert_equal(res.value().message, "SVG contains NUL byte")
            elif b < 0x20 and b != 9 and b != 10 and b != 13:
                assert_true(Bool(res), "control accepted at pad=" + String(pad_len))
                assert_true(res.value().kind == SvgDiagnosticKind.MalformedXml)
                assert_true("disallowed control byte" in res.value().message, res.value().message)
            else:
                assert_true(not res, "unexpected error at pad=" + String(pad_len) + " b=" + String(b))

        # Allowed UTF-8 C1 controls (U+0080..=U+009F), BOM, ZWSP, and multibyte chars pass.
        var utf8 = prefix
        for cp in range(0x80, 0xA0):
            utf8 += chr(cp)
        utf8 += "\ufeff\u200bcafé日本語😀\t\n\r\x7f"
        assert_true(not check_control_bytes(utf8), "utf8 rejected at pad=" + String(pad_len))

    # First offending byte wins even when preceded by allowed controls or followed by NUL.
    var samples = List[String]()
    var needles = List[String]()
    samples.append("\t\n\r\x01\x00")
    needles.append("0x01")
    samples.append("\t\x00\x01")
    needles.append("NUL")
    samples.append("abcdef\t\x1f")
    needles.append("0x1f")
    samples.append("abcdefg\r\x0b\x00")
    needles.append("0x0b")
    samples.append("12345678\n\x0c")
    needles.append("0x0c")
    samples.append("0123456\t\x00")
    needles.append("NUL")
    for i in range(len(samples)):
        var err = check_control_bytes(samples[i])
        assert_true(Bool(err), "expected error for sample " + String(i))
        assert_true(err.value().kind == SvgDiagnosticKind.MalformedXml)
        assert_true(needles[i] in err.value().message, "got " + err.value().message)

    var title_ok = admit_icon_svg(
        "<svg viewBox=\"0 0 8 8\" aria-label=\"ok\x7f\"><title>\u0085\u009fé</title><path d=\"M0 0\"/></svg>"
    )
    assert_true(Bool(title_ok[0]), "icon title with C1 controls rejected")


def test_sanitize_svg_preserves_output_limits_and_security_rejections() raises:
    var rich = (
        "\ufeff<?xml version=\"1.0\" encoding=\"utf-8\"?><!-- ok -->"
        + "<svg viewBox=\"0 0 20 10\" preserveAspectRatio=\"xMidYMid meet\" data-x=\"a&amp;b\" aria-label=\"x&lt;y\">"
        + "<title>Hi &amp; bye</title><desc>d</desc>"
        + "<g transform=\"translate(1 2) rotate(45)\" opacity=\"0.5\">"
        + "<rect x=\"0\" y=\"0\" width=\"20\" height=\"10\" display=\"none\" fill=\"white\" style=\"display: inline; fill: black\"/>"
        + "<circle cx=\"12\" cy=\"12\" r=\"5\" fill=\"rgb(16,32,48)\" stroke=\"rgba(1,2,3,1)\" stroke-dasharray=\"1, 2.5\" paint-order=\"stroke fill\"/>"
        + "<polyline points=\"0,0 1-2 .5 5. 4 5\" fill=\"transparent\"/>"
        + "<path d=\"M0 0L10 10H12V-2C1 2 3 4 5 6S7 8 9 10Q1 1 2 2T4 4a5 5 0 015 5l.5.5 1e-2 0z\"/>"
        + "<animate attributeName=\"stroke-dasharray\" values=\"1 2;3,4\" dur=\"500ms\" keyTimes=\"0;1\" calcMode=\"spline\" keySplines=\"0.25 0.1 0.25 1\" repeatCount=\"indefinite\"/>"
        + "<animateTransform attributeName=\"transform\" type=\"rotate\" from=\"0 12 12\" to=\"360 12 12\" dur=\"2s\"/>"
        + "<set attributeName=\"opacity\" to=\"1\" dur=\"indefinite\"/>"
        + "</g></svg>"
    )
    var out = admit_icon_svg(rich)
    assert_true(Bool(out[0]), "rich icon rejected")
    ref admitted = out[0].value()
    assert_equal(admitted.view, Float32(20.0))
    assert_true(admitted.animated)
    assert_true(admitted.is_color)
    assert_true(admitted.body.startswith("<g transform=\"translate(0 5)\">"))
    assert_true("<rect x=\"0\" y=\"0\" width=\"20\" height=\"10\" fill=\"#000000\"/>" in admitted.body)
    assert_true(
        "fill=\"#102030\" stroke=\"#010203ff\" stroke-dasharray=\"1 2.5\" paint-order=\"stroke fill\"" in admitted.body
    )
    assert_true("<polyline points=\"0 0 1 -2 0.5 5 4 5\" fill=\"none\"/>" in admitted.body)
    assert_true("values=\"1 2;3 4\" dur=\"0.5s\"" in admitted.body)
    assert_true(admitted.body.endswith("</g>"))

    # Nesting: 15 levels admitted, 16 rejected.
    var nest15 = "<svg viewBox=\"0 0 8 8\">" + _repeat("<g>", 15) + "<path d=\"M0 0\"/>" + _repeat("</g>", 15) + "</svg>"
    assert_true(Bool(admit_icon_svg(nest15)[0]), "15-deep nest rejected")
    var nest16 = "<svg viewBox=\"0 0 8 8\">" + _repeat("<g>", 16) + "<path d=\"M0 0\"/>" + _repeat("</g>", 16) + "</svg>"
    _expect_kind(nest16, SvgDiagnosticKind.LimitExceeded)

    # 105 attributes rejected at the default 32, accepted when raised.
    var attrs = String()
    for i in range(105):
        attrs += " data-a" + String(i) + "=\"1\""
    var many_doc = "<svg viewBox=\"0 0 8 8\"" + attrs + "><path d=\"M0 0\"/></svg>"
    _expect_kind(many_doc, SvgDiagnosticKind.LimitExceeded)
    var wide = SvgLimits.default()
    wide.max_attrs_per_tag = 128
    assert_true(Bool(sanitize_svg(many_doc, wide)[0]), "wide limits rejected 105 attrs")

    # Security rejections, malformed prologs, entities, CSS escapes, and size caps.
    var huge = "<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" data-p=\"" + _repeat("x", Int(SvgLimits.MAX_SVG_BYTES)) + "\"/></svg>"
    var rejected = List[Tuple[String, SvgDiagnosticKind]]()
    rejected.append(("", SvgDiagnosticKind.Empty))
    rejected.append((huge, SvgDiagnosticKind.LimitExceeded))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><script/></svg>", SvgDiagnosticKind.DisallowedElement))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><svg:script/></svg>", SvgDiagnosticKind.DisallowedElement))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><foreignObject/></svg>", SvgDiagnosticKind.DisallowedElement))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" onload=\"x\"/></svg>", SvgDiagnosticKind.DisallowedAttribute))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" ONCLICK=\"x\"/></svg>", SvgDiagnosticKind.DisallowedAttribute))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" xlink:href=\"#x\"/></svg>", SvgDiagnosticKind.DisallowedAttribute))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"javascript:x\"/></svg>", SvgDiagnosticKind.DisallowedReference))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"java\tscript:x\"/></svg>", SvgDiagnosticKind.DisallowedReference))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"u r l ( #x )\"/></svg>", SvgDiagnosticKind.DisallowedReference))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"data:text/html,x\"/></svg>", SvgDiagnosticKind.DisallowedReference))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"@import x\"/></svg>", SvgDiagnosticKind.DisallowedReference))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"expression(1)\"/></svg>", SvgDiagnosticKind.DisallowedReference))
    rejected.append(("<!DOCTYPE svg><svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>", SvgDiagnosticKind.DisallowedProlog))
    rejected.append(("<!ENTITY x \"y\"><svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>", SvgDiagnosticKind.DisallowedProlog))
    rejected.append(("<![CDATA[x]]><svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>", SvgDiagnosticKind.DisallowedProlog))
    rejected.append(("<?xml-stylesheet href=\"a\"?><svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>", SvgDiagnosticKind.DisallowedProlog))
    rejected.append(("<!-- a--b --><svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>", SvgDiagnosticKind.MalformedXml))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"&#x6a;\"/></svg>", SvgDiagnosticKind.DisallowedEntity))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"&#0;\"/></svg>", SvgDiagnosticKind.DisallowedEntity))
    rejected.append(("<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" style=\"fill: \\62 lack\"/></svg>", SvgDiagnosticKind.DisallowedCssProperty))
    for i in range(len(rejected)):
        _expect_kind(rejected[i][0], rejected[i][1])

    # SWAR forbidden-ref prefilter catches '(', ':', '@' at every 8-byte lane.
    var payloads = List[String]()
    payloads.append("url(x)")
    payloads.append("javascript:1")
    payloads.append("@import")
    for pad in range(25):
        for p in range(len(payloads)):
            var doc = "<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\" aria-label=\"" + _repeat("a", pad) + payloads[p] + "\"/></svg>"
            _expect_kind(doc, SvgDiagnosticKind.DisallowedReference)


def _bits64(v: Float64) -> UInt64:
    return bitcast[DType.uint64](v)


def _bits32(v: Float32) -> UInt32:
    return bitcast[DType.uint32](v)


def _std_f32(s: String) -> Optional[Float32]:
    try:
        return Optional[Float32](Float32(Float64(s)))
    except:
        return None


def _std_f64(s: String) -> Optional[Float64]:
    try:
        return Optional[Float64](Float64(s))
    except:
        return None


def _check_case(s: String) raises:
    var fast = parse_fast_f32(s)
    if fast:
        var std32 = _std_f32(s)
        assert_true(Bool(std32), "fast accepted an unparsable " + s)
        var std_val = std32.value()
        assert_true(std_val == std_val, "fast accepted non-finite " + s)
        assert_equal(_bits32(fast.value()), _bits32(std_val), "f32 mismatch for " + s)

    var std_f64 = _std_f64(s)
    var res = read_path_number(s)
    var pos = res[1]
    if not res[2] and std_f64 and pos == s.byte_length():
        var expected = std_f64.value()
        assert_equal(_bits64(res[0]), _bits64(expected), "f64 mismatch for " + s)
    elif not res[2]:
        # Prefix parse: the reader stopped early, so the value must equal the parse of that prefix.
        var prefix = String(unsafe_from_utf8=s.as_bytes()[0:pos])
        var expected = Float64(prefix)
        assert_equal(_bits64(res[0]), _bits64(expected), "prefix f64 mismatch for " + s)
    else:
        var kind = res[2].value().kind
        var has_digit = False
        for b in s.as_bytes():
            if b >= 48 and b <= 57:
                has_digit = True
        if std_f64 and has_digit:
            var expected = std_f64.value()
            if not (expected == expected and abs(expected) <= 1.7976931348623157e308):
                assert_true(kind == SvgDiagnosticKind.LimitExceeded, "s=" + s)
                return
        assert_true(
            kind == SvgDiagnosticKind.InvalidValue or kind == SvgDiagnosticKind.LimitExceeded,
            "s=" + s,
        )


def test_fast_float_f64_and_f32_match_std_parse_bit_for_bit() raises:
    var cases = List[String]()
    for c in [
        "0", "-0", "+0", "0.0", "-0.0", "+0.0", ".5", "-.5", "+.5", "5.", "-5.", "0.", ".0",
        "1.e2", "1e0", "1e-4", "1e-400", "-1e-400", "1e39", "1e309", "0e999999999999",
        "-0.0e999999999999", "1e999999999999", "00000000000000000001.5", "1.5000000000000000000",
        "999999999999999", "999999999999999e22", "1000000000000000", "99999999999999999999",
        "16777215", "16777216", "1234567", "1234567e10", "1234567e-10", "1234567e11",
        "1234567e-11", "0.1", "0.2", "0.3", "0.016", "3.141592", "1.2345678", "1.234567e-7",
        "1e-22", "1e22", "1e-23", "1e23", "NaN", "Inf", "-inf", "infinity", "", ".", "-.", "+",
        "-", "1e", "1e+", "1e-", ".e2", "1.2.3", "1px", "1 2", "0e",
    ]:
        cases.append(String(c))
    for s in cases:
        _check_case(s)

    # Deterministic xorshift stream, as in the upstream random section.
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    for _ in range(400):
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        var neg = (state & 1) == 1
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        var digits_len = 1 + Int(state % 16)
        var s = String("-") if neg else String("")
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        var dot_pos = Int(state % UInt64(digits_len + 2))
        for j in range(digits_len):
            if j == dot_pos:
                s += "."
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            s += String(Int(state % 10))
        if dot_pos == digits_len:
            s += "."
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        if (state & 3) == 0:
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            var exp = Int(state % 51) - 25
            s += "e" + String(exp)
        _check_case(s)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
