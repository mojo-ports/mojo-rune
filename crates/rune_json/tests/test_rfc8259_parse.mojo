# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/tests/rfc8259.rs (parser tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 8259 conformance, nesting limits, duplicate keys, cursor and tape reuse.

Deviations: Rust pointer-address and capacity assertions (zero-copy proof, tape capacity
reuse) are not ported; borrowed-vs-escaped is checked by tag and arena length instead.
"""

from std.testing import TestSuite
from rune_json.cursor import (
    node_array_items,
    node_as_bool,
    node_as_f64,
    node_as_i64,
    node_as_str,
    node_as_u64,
    node_get,
    node_index,
    node_is_borrowed_str,
    node_is_null,
    node_kind,
    node_len,
    node_object_entries,
    node_to_value,
)
from rune_json.error import JsonError, JsonErrorKind
from rune_json.parser import DEFAULT_MAX_DEPTH, ParseOptions, parse_into_with, parse_with
from rune_json.tape import Kind, Tape
from rune_json.value import Value


def bs(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error(msg)


def is_neg(v: Float64) -> Bool:
    from std.memory import bitcast

    return (bitcast[DType.uint64](v) >> 63) != 0


def err_of(s: String, opts: ParseOptions) -> Optional[JsonError]:
    try:
        _ = parse_with(bs(s), opts)
        return None
    except e:
        return Optional[JsonError](e)


def expect_kind(s: String, want: JsonErrorKind, opts: ParseOptions = ParseOptions()) raises:
    var e = err_of(s, opts)
    if not e:
        raise Error("expected error " + want.name() + " for input: " + s)
    check(e.value().kind == want, "wrong kind for " + s + ": " + e.value().kind.name() + " want " + want.name())


def expect_ok(s: String, opts: ParseOptions = ParseOptions()) raises:
    var e = err_of(s, opts)
    if e:
        raise Error("unexpected error for " + s + ": " + e.value().describe())


def expect_i64(got: Optional[Int64], want: Int64, msg: String) raises:
    check(got.__bool__() and got.value() == want, msg)


def expect_none_i64(got: Optional[Int64], msg: String) raises:
    check(not got.__bool__(), msg)


def test_primitives_and_rfc_whitespace() raises:
    var t = parse_with(bs(" \t\r\n null \r\n\t "), ParseOptions())
    check(node_kind(t, 0) == Kind.Null, "null kind")
    check(node_is_null(t, 0), "is_null")
    check(not node_as_bool(t, 0).__bool__(), "null as_bool")
    check(not node_as_i64(t, 0).__bool__(), "null as_i64")
    check(not node_as_u64(t, 0).__bool__(), "null as_u64")
    check(not node_as_f64(t, 0).__bool__(), "null as_f64")
    check(not node_as_str(t, 0).__bool__(), "null as_str")
    check(node_len(t, 0) == 0, "null len")
    var tb = parse_with(bs("true"), ParseOptions())
    check(node_as_bool(tb, 0).value(), "true")
    var tf = parse_with(bs("false"), ParseOptions())
    check(not node_as_bool(tf, 0).value(), "false")
    var ts = parse_with(bs('"hello"'), ParseOptions())
    check(node_as_str(ts, 0).value() == "hello", "hello")
    var te = parse_with(bs('""'), ParseOptions())
    check(node_as_str(te, 0).value() == "", "empty string")
    # Non-RFC 8259 whitespace and UTF-8 BOM must be rejected.
    var bad = List[String]()
    bad.append("\x0b1")
    bad.append("\x0c1")
    bad.append("\u00a01")
    bad.append("\ufeff1")
    bad.append("1\x0b")
    bad.append("1\u00a0")
    for b in bad:
        check(err_of(b, ParseOptions()).__bool__(), "expected error for bad whitespace")


def test_numbers_exact_boundaries_and_signed_zero() raises:
    var n = parse_with(bs("0"), ParseOptions())
    check(node_kind(n, 0) == Kind.Int, "0 is int")
    expect_i64(node_as_i64(n, 0), 0, "0 as_i64")
    check(node_as_u64(n, 0).value() == 0, "0 as_u64")
    check(node_as_f64(n, 0).value() == 0.0, "0 as_f64")
    # -0, -0.0, -0e0 and friends keep the negative sign as Float.
    var neg_zero = List[String]()
    neg_zero.append("-0")
    neg_zero.append("-0.0")
    neg_zero.append("-0e0")
    neg_zero.append("-0.000")
    neg_zero.append("-1e-400")
    for s in neg_zero:
        var d = parse_with(bs(s), ParseOptions())
        check(node_kind(d, 0) == Kind.Float, s + " is float")
        var v = node_as_f64(d, 0).value()
        check(v == 0.0, s + " value")
        check(is_neg(v), s + " lost negative sign")
        check(not node_as_i64(d, 0).__bool__(), s + " as_i64")
        check(not node_as_u64(d, 0).__bool__(), s + " as_u64")

    var min_i64 = parse_with(bs("-9223372036854775808"), ParseOptions())
    check(node_kind(min_i64, 0) == Kind.Int, "min kind")
    expect_i64(node_as_i64(min_i64, 0), -9223372036854775807 - 1, "min i64")
    check(not node_as_u64(min_i64, 0).__bool__(), "min as_u64 none")
    var max_i64 = parse_with(bs("9223372036854775807"), ParseOptions())
    check(node_kind(max_i64, 0) == Kind.Int, "max kind")
    expect_i64(node_as_i64(max_i64, 0), 9223372036854775807, "max i64")
    check(node_as_u64(max_i64, 0).value() == UInt64(9223372036854775807), "max as_u64")
    var just_above = parse_with(bs("9223372036854775808"), ParseOptions())
    check(node_kind(just_above, 0) == Kind.Uint, "just above kind")
    check(not node_as_i64(just_above, 0).__bool__(), "just above as_i64")
    check(node_as_u64(just_above, 0).value() == UInt64(9223372036854775808), "just above as_u64")
    var max_u64 = parse_with(bs("18446744073709551615"), ParseOptions())
    check(node_kind(max_u64, 0) == Kind.Uint, "max u64 kind")
    check(not node_as_i64(max_u64, 0).__bool__(), "max u64 as_i64")
    check(node_as_u64(max_u64, 0).value() == UInt64(18446744073709551615), "max u64 as_u64")
    # Integers beyond i64::MIN / u64::MAX widen to finite f64.
    var below = parse_with(bs("-9223372036854775809"), ParseOptions())
    check(node_kind(below, 0) == Kind.Float, "below i64 is float")
    var above = parse_with(bs("18446744073709551616"), ParseOptions())
    check(node_kind(above, 0) == Kind.Float, "above u64 is float")
    # Scientific notation and exponent leading zeros.
    check(node_kind(parse_with(bs("1e0"), ParseOptions()), 0) == Kind.Float, "1e0 float")
    check(node_as_f64(parse_with(bs("1e-00"), ParseOptions()), 0).value() == 1.0, "1e-00")
    check(node_as_f64(parse_with(bs("0E+00"), ParseOptions()), 0).value() == 0.0, "0E+00")
    check(node_as_f64(parse_with(bs("2.5e3"), ParseOptions()), 0).value() == 2500.0, "2.5e3")
    check(
        node_as_f64(parse_with(bs("1.7976931348623157e308"), ParseOptions()), 0).value()
        == Float64("1.7976931348623157e308"),
        "f64 max",
    )
    check(node_as_f64(parse_with(bs("5e-324"), ParseOptions()), 0).value() == Float64("5e-324"), "min subnormal")
    check(node_as_f64(parse_with(bs("1e-400"), ParseOptions()), 0).value() == 0.0, "underflow to zero")
    # Overflow to infinity rejected.
    var huge = List[String]()
    huge.append("1e309")
    huge.append("-1e309")
    huge.append("1e999999")
    huge.append("-9e500")
    for h in huge:
        expect_kind(h, JsonErrorKind.NumberOutOfRange)


def test_invalid_numbers_and_literals_rejected() raises:
    var bad = List[String]()
    bad.append("+0")
    bad.append("+1")
    bad.append("00")
    bad.append("01")
    bad.append("-00")
    bad.append("-01")
    bad.append("-")
    bad.append("-a")
    bad.append(".5")
    bad.append("-.5")
    bad.append("1.")
    bad.append("0.")
    bad.append("-1.")
    bad.append("1.e5")
    bad.append("1e")
    bad.append("1E")
    bad.append("1e+")
    bad.append("1e-")
    bad.append("0x10")
    bad.append("1_000")
    bad.append("1.2.3")
    bad.append("NaN")
    bad.append("Infinity")
    bad.append("-Infinity")
    bad.append("True")
    bad.append("FALSE")
    bad.append("NULL")
    bad.append("undefined")
    bad.append("tru")
    bad.append("trux")
    bad.append("nul")
    bad.append("fals")
    for b in bad:
        check(err_of(b, ParseOptions()).__bool__(), "expected error for " + b)


def test_strings_zero_copy_escapes_and_surrogates() raises:
    var input = '{"plain":"hello world","utf8":"日本語🚀","empty":""}'
    var doc = parse_with(bs(input), ParseOptions())
    check(doc.arena_len() == 0, "plain input uses no arena")
    var plain = node_get(doc, 0, "plain").value()
    check(node_is_borrowed_str(doc, plain), "plain borrowed")
    check(node_as_str(doc, plain).value() == "hello world", "plain value")
    var utf8 = node_get(doc, 0, "utf8").value()
    check(node_is_borrowed_str(doc, utf8), "utf8 borrowed")
    check(node_as_str(doc, utf8).value() == "日本語🚀", "utf8 value")
    check(node_as_str(doc, node_get(doc, 0, "empty").value()).value() == "", "empty value")

    # All single-character escapes plus \uXXXX and UTF-16 surrogate pairs.
    var escaped = '["\\"","\\\\","\\/","\\b","\\f","\\n","\\r","\\t","\\u0000","\\u0041","\\u00e9","\\uD83D\\uDE00","\\uD834\\uDD1E","a\\nb\\tc"]'
    var ed = parse_with(bs(escaped), ParseOptions())
    check(ed.arena_len() > 0, "escapes use arena")
    var items = node_array_items(ed, 0)
    var want = List[String]()
    want.append('"')
    want.append("\\")
    want.append("/")
    want.append("\x08")
    want.append("\x0c")
    want.append("\n")
    want.append("\r")
    want.append("\t")
    want.append("\x00")
    want.append("A")
    want.append("é")
    want.append("😀")
    want.append("𝄞")
    want.append("a\nb\tc")
    check(len(items) == len(want), "escaped item count")
    for k in range(len(want)):
        check(node_as_str(ed, items[k]).value() == want[k], "escaped item " + String(k))
    check(not node_is_borrowed_str(ed, items[0]), "escaped item not borrowed")
    # Raw DEL (0x7F) is permitted unescaped by RFC 8259.
    var del_s = '"a\x7fb"'
    check(node_as_str(parse_with(bs(del_s), ParseOptions()), 0).value() == "a\x7fb", "raw DEL")


def test_invalid_strings_control_chars_and_lone_surrogates() raises:
    for code in range(0x20):
        var c = String(chr(code))
        expect_kind('"a' + c + 'b"', JsonErrorKind.UnescapedControlChar)
        expect_kind('"\\n' + c + 'b"', JsonErrorKind.UnescapedControlChar)
    var unterminated = List[String]()
    unterminated.append('"')
    unterminated.append('"abc')
    unterminated.append('"abc\\')
    unterminated.append('"abc\\"')
    unterminated.append('"abc\\n')
    unterminated.append('"\\u123')
    unterminated.append('"\\uD83D\\uDC0')
    for b in unterminated:
        expect_kind(b, JsonErrorKind.UnterminatedString)
    var invalid_escape = List[String]()
    invalid_escape.append("\"\\'\"")
    invalid_escape.append('"\\a"')
    invalid_escape.append('"\\v"')
    invalid_escape.append('"\\x41"')
    invalid_escape.append('"\\0"')
    invalid_escape.append('"\\1"')
    for b in invalid_escape:
        expect_kind(b, JsonErrorKind.InvalidEscape)
    var bad_unicode = List[String]()
    bad_unicode.append('"\\u"')
    bad_unicode.append('"\\u1"')
    bad_unicode.append('"\\u12"')
    bad_unicode.append('"\\u123"')
    bad_unicode.append('"\\u123g"')
    bad_unicode.append('"\\u-001"')
    bad_unicode.append('"\\uD83D\\u123g"')
    for b in bad_unicode:
        expect_kind(b, JsonErrorKind.InvalidUnicodeEscape)
    var lone = List[String]()
    lone.append('"\\uD800"')
    lone.append('"\\uDBFF"')
    lone.append('"\\uD83Dabc"')
    lone.append('"\\uD83D\\u0041"')
    lone.append('"\\uD83D\\uD83D"')
    lone.append('"\\uD83D\\n"')
    lone.append('"\\uDC00"')
    lone.append('"\\uDFFF"')
    lone.append('"\\uDE00\\uD83D"')
    for b in lone:
        expect_kind(b, JsonErrorKind.LoneSurrogate)


def test_structural_errors_and_line_col_tracking() raises:
    var bad = List[String]()
    bad.append("")
    bad.append("   \n\t\r  ")
    bad.append("1 2")
    bad.append("{} []")
    bad.append('"a"x')
    bad.append("[")
    bad.append("{")
    bad.append("]")
    bad.append("}")
    bad.append("[}")
    bad.append("{]")
    bad.append("[[}]")
    bad.append("[1,]")
    bad.append("[1,,2]")
    bad.append("[,1]")
    bad.append("[,]")
    bad.append("[1 2]")
    bad.append('{"a":1,}')
    bad.append('{"a":1,,"b":2}')
    bad.append('{,"a":1}')
    bad.append("{,}")
    bad.append('{"a"}')
    bad.append('{"a" 1}')
    bad.append('{"a":}')
    bad.append('{"a"::1}')
    bad.append("{1:2}")
    bad.append("{true:2}")
    bad.append("{null:2}")
    bad.append("{a:2}")
    bad.append('{"a":1 "b":2}')
    for b in bad:
        check(err_of(b, ParseOptions()).__bool__(), "expected error for " + b)
    var trailing = err_of("true false", ParseOptions()).value()
    check(trailing.kind == JsonErrorKind.TrailingCharacters, "trailing kind")
    check(trailing.offset == 5 and trailing.line == 1 and trailing.col == 6, "trailing position")
    # UTF-8 multi-byte prefix on line 2: "  \"é\": !}"
    # byte offsets: "{\n" (2), "  \"" (3), "é" (2), "\": " (3) -> '!' at byte 10, col 8.
    var multi = parse_err_pos('{\n  "é": !}')
    check(multi.kind == JsonErrorKind.ExpectedValue, "multi kind")
    check(multi.line == 2 and multi.col == 8, "multi line/col")
    check(multi.offset == 10, "multi offset")


def parse_err_pos(s: String) raises -> JsonError:
    var e = err_of(s, ParseOptions())
    if not e:
        raise Error("expected error for " + s)
    return e.value()


def test_nesting_depth_and_adversarial_100k() raises:
    check(DEFAULT_MAX_DEPTH == 128, "default depth")
    # max_depth = 0 permits scalars only.
    var zero = ParseOptions().with_max_depth(0)
    expect_ok("42", zero)
    expect_kind("[]", JsonErrorKind.MaxDepthExceeded, zero)
    expect_kind("{}", JsonErrorKind.MaxDepthExceeded, zero)
    # 128 accepted, 129 rejected (arrays and objects).
    var arr_128 = "[" * 128 + "]" * 128
    expect_ok(arr_128)
    var arr_129 = "[" * 129 + "]" * 129
    var e = parse_err_pos(arr_129)
    check(e.kind == JsonErrorKind.MaxDepthExceeded, "129 arrays kind")
    check(e.offset == 128 and e.col == 129, "129 arrays position")
    var obj_128 = '{"a":' * 128 + "0" + "}" * 128
    expect_ok(obj_128)
    var obj_129 = '{"a":' * 129 + "0" + "}" * 129
    expect_kind(obj_129, JsonErrorKind.MaxDepthExceeded)
    # 100k-deep adversarial nesting rejected.
    var deep_arr = "[" * 100000 + "]" * 100000
    expect_kind(deep_arr, JsonErrorKind.MaxDepthExceeded)
    var deep_obj = '{"a":' * 100000 + "0" + "}" * 100000
    expect_kind(deep_obj, JsonErrorKind.MaxDepthExceeded)
    # The parser is iterative: it can parse 100k depth when allowed.
    var doc = parse_with(bs(deep_arr), ParseOptions().with_max_depth(100000))
    check(node_len(doc, 0) == 1, "deep array len")


def test_duplicate_key_modes() raises:
    var dup = '{"a": 1, "b": 2, "a": 3}'
    var doc = parse_with(bs(dup), ParseOptions())
    check(node_len(doc, 0) == 3, "dup len")
    expect_i64(node_as_i64(doc, node_get(doc, 0, "a").value()), 3, "last a wins")
    var entries = node_object_entries(doc, 0)
    check(len(entries) == 3, "dup entries")
    check(entries[0].key == "a" and node_as_i64(doc, entries[0].idx).value() == 1, "entry 0")
    check(entries[1].key == "b" and node_as_i64(doc, entries[1].idx).value() == 2, "entry 1")
    check(entries[2].key == "a" and node_as_i64(doc, entries[2].idx).value() == 3, "entry 2")
    var val = node_to_value(doc, 0)
    check(val.get("a").value().as_i64().value() == 3, "value a wins")

    var strict = ParseOptions().with_reject_duplicate_keys(True)
    var e = parse_err_pos_opts(dup, strict)
    check(e.kind == JsonErrorKind.DuplicateKey, "dup kind")
    check(e.offset == 17, "dup offset")
    # Escaped equivalents and surrogate pairs count as identical decoded keys.
    expect_kind('{"a": 1, "\\u0061": 2}', JsonErrorKind.DuplicateKey, strict)
    expect_kind('{"😀": 1, "\\uD83D\\uDE00": 2}', JsonErrorKind.DuplicateKey, strict)
    # Nested duplicate rejected, outer/inner and sibling duplicates allowed.
    expect_kind('{"x": {"k": 1, "k": 2}}', JsonErrorKind.DuplicateKey, strict)
    expect_ok('{"a": {"a": 1}}', strict)
    expect_ok('[{"a": 1}, {"a": 2}]', strict)
    # Large object (> 32 keys) exercises the sort-based checker.
    var distinct = String("{")
    for i in range(64):
        if i > 0:
            distinct += ","
        distinct += '"k' + String(i) + '":' + String(i)
    distinct += "}"
    var big = parse_with(bs(distinct), strict)
    expect_i64(node_as_i64(big, node_get(big, 0, "k63").value()), 63, "k63")
    # Two duplicates at indices 40 and 45; the earliest duplicate offset is reported.
    var large_dup = String("{")
    var first_dup_offset = 0
    for i in range(64):
        if i > 0:
            large_dup += ","
        var key: String
        if i == 40:
            first_dup_offset = len(large_dup.as_bytes())
            key = "k5"
        elif i == 45:
            key = "k2"
        else:
            key = "k" + String(i)
        large_dup += '"' + key + '":' + String(i)
    large_dup += "}"
    var le = parse_err_pos_opts(large_dup, strict)
    check(le.kind == JsonErrorKind.DuplicateKey, "large dup kind")
    check(le.offset == first_dup_offset, "large dup offset")
    # Nested large objects (> 32 keys each) isolate their key sets.
    var inner = String("{")
    for i in range(40):
        if i > 0:
            inner += ","
        inner += '"k' + String(i) + '":' + String(i)
    inner += "}"
    var outer = String("{")
    for i in range(40):
        if i > 0:
            outer += ","
        if i == 20:
            outer += '"k' + String(i) + '":' + inner
        else:
            outer += '"k' + String(i) + '":' + String(i)
    outer += "}"
    expect_ok(outer, strict)


def parse_err_pos_opts(s: String, opts: ParseOptions) raises -> JsonError:
    var e = err_of(s, opts)
    if not e:
        raise Error("expected error for " + s)
    return e.value()


def test_o1_skip_and_cursor_iterators() raises:
    var big = String('{"skip":{"deep":[1,2,3,"x",{"nested":[')
    for i in range(500):
        if i > 0:
            big += ","
        big += String(i)
    big += ']}]},"target":99}'
    var doc = parse_with(bs(big), ParseOptions())
    var entries = node_object_entries(doc, 0)
    check(len(entries) == 2, "skip has 2 members")
    check(entries[0].key == "skip", "first key skip")
    check(entries[1].key == "target", "second key target")
    check(node_as_i64(doc, entries[1].idx).value() == 99, "target value")
    # Target key word starts immediately after skip's value's close word.
    check(entries[1].idx == doc.next_index(entries[0].idx) + 1, "target starts after skip value")
    expect_i64(node_as_i64(doc, node_get(doc, 0, "target").value()), 99, "get target")

    var arr = parse_with(bs('[[1,2,[3,4]],{"a":5},"last"]'), ParseOptions())
    var items = node_array_items(arr, 0)
    check(len(items) == 3, "array len 3")
    check(node_as_str(arr, node_index(arr, 0, 2).value()).value() == "last", "index 2")
    check(not node_index(arr, 0, 3).__bool__(), "index 3 none")


def test_tape_reuse_and_error_recovery() raises:
    var tape = Tape()
    var first = '{"msg":"hello\\nworld","id":1}'
    parse_into_with(tape, bs(first), ParseOptions())
    check(node_as_str(tape, node_get(tape, 0, "msg").value()).value() == "hello\nworld", "msg")
    check(tape.arena_len() > 0, "arena used")
    for i in range(32):
        var msg = '{"id":' + String(i) + ',"name":"item_' + String(i) + '","ok":true}'
        parse_into_with(tape, bs(msg), ParseOptions().with_reject_duplicate_keys(True))
        expect_i64(node_as_i64(tape, node_get(tape, 0, "id").value()), Int64(i), "reused id")
        check(node_is_borrowed_str(tape, node_get(tape, 0, "name").value()), "name borrowed")
        check(tape.arena_len() == 0, "arena empty after borrowed-only parse")
    # Failed parse clears the tape completely.
    var failed = False
    try:
        parse_into_with(tape, bs('{"broken": '), ParseOptions())
    except:
        failed = True
    check(failed, "broken parse fails")
    check(tape.is_empty(), "tape empty after error")
    check(tape.len() == 0, "tape len 0 after error")
    var ok = '{"a":1}'
    parse_into_with(tape, bs(ok), ParseOptions())
    expect_i64(node_as_i64(tape, node_get(tape, 0, "a").value()), 1, "a after reuse")
    parse_into_with(tape, bs(ok), ParseOptions().with_reject_duplicate_keys(True))
    expect_i64(node_as_i64(tape, node_get(tape, 0, "a").value()), 1, "a strict")
    tape.clear()
    check(tape.is_empty(), "cleared")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
