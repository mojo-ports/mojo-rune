# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports 2 of the 8 tests: path_lut_matches_reference_sets_and_error_precedence (path_lut, validate_path_data)
# and fast_float_f64_and_f32_match_std_parse_bit_for_bit (parse_fast_f32, read_path_number).
# Note: Float32 parses go through Float64 (Mojo has no direct String -> Float32), so the f32 check
# can differ from std f32 parsing by a double rounding; Float64 parses are direct.
# Deferred: swar_control_bytes_matches_scalar_at_every_lane_and_precedence and
# sanitize_svg_preserves_output_limits_and_security_rejections need check_control_bytes, admit_icon_svg
# and sanitize_svg from svg_sanitize/mod.mojo, which imports svg_sanitize/validate and scan (step 57.16, not ported).
# Not ported: tls_warm_reuse_caps_small_retention_and_rest_drop, tls_epoch_reentrancy_and_borrow_contention,
# tls_unwind_discards_checked_out_scratch and tls_is_isolated_across_threads (thread-local scratch, rest and trim
# hooks, borrow contention, unwinding and threads; Mojo 1.3 port is single-threaded with no TLS).
from std.memory import bitcast
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnosticKind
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
