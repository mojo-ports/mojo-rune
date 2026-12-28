# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/writer_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of writer_fast_tests.rs through the public writer API. Six of seven tests are ported.
Skipped: swar_masks_are_carry_free_across_lanes. It checks the Rust SWAR escape_mask and
non_bare_key_mask helpers, which have no Mojo counterpart (the Mojo writer is byte-scalar).
The Rust dec_digits_lut_and_write_i64_boundaries test checks DEC_DIGITS_LUT and write_i64 directly;
the Mojo port keeps its boundary values and checks them through format_value instead, because the
Mojo writer has no LUT."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_toml.toml_parser import parse
from rune_toml.toml_value import Value, value_eq
from rune_toml.toml_writer import format_kv_line, format_table_section, format_value, is_bare_key, to_string, try_to_string, write_string


def bytes_to_str(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def ascii_char(b: Int) -> String:
    var v = List[UInt8]()
    v.append(UInt8(b))
    return bytes_to_str(v)


def repeat_str(s: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += s
    return out


def expected_escaped(s: String) -> String:
    var out = String("\"")
    for c in s.as_bytes():
        var b = Int(c)
        if b == 8:
            out += "\\b"
        elif b == 9:
            out += "\\t"
        elif b == 10:
            out += "\\n"
        elif b == 12:
            out += "\\f"
        elif b == 13:
            out += "\\r"
        elif b == 34:
            out += "\\\""
        elif b == 92:
            out += "\\\\"
        elif b < 0x20 or b == 0x7F:
            var hex = "0123456789ABCDEF".as_bytes()
            out += "\\u00"
            out += bytes_to_str([hex[b >> 4], hex[b & 15]])
        else:
            out += ascii_char(b)
    out += "\""
    return out


def test_write_string_all_ascii_and_alignments() raises:
    for b in range(0, 0x80):
        for pad in range(0, 25):
            var input = repeat_str("a", pad) + ascii_char(b) + "tail"
            var out = String()
            write_string(out, input)
            assert_equal(out, expected_escaped(input))
    var special: List[UInt8] = [0, 8, 9, 10, 12, 13, 34, 92, 0x1F, 0x7F]
    assert_equal(
        format_value(Value.string(bytes_to_str(special))),
        "\"\\u0000\\b\\t\\n\\f\\r\\\"\\\\\\u001F\\u007F\"",
    )
    assert_equal(format_value(Value.string(String())), "\"\"")


def test_write_string_multibyte_and_c1_controls_verbatim() raises:
    var c1 = List[UInt8]()
    for cp in range(0x80, 0xA0):
        c1.append(0xC2)
        c1.append(UInt8(cp))
    var c1_str = bytes_to_str(c1)
    for pad in range(0, 17):
        var sample = repeat_str("x", pad) + c1_str + "café日本語🦀"
        var out = String()
        write_string(out, sample)
        assert_equal(out, "\"" + sample + "\"")
    var mixed = Value.table(
        ["msg"],
        [Value.string("héllo\n世界\t\"ok\"\\🦀")],
    )
    var encoded = to_string(mixed)
    assert_equal(encoded, "msg = \"héllo\\n世界\\t\\\"ok\\\"\\\\🦀\"\n")
    assert_true(value_eq(parse(encoded), mixed))


def test_is_bare_key_matches_byte_predicate_and_alignments() raises:
    assert_false(is_bare_key(""))
    # Byte-level predicate: ASCII letters, digits, '_' and '-' are bare-key bytes.
    for b in range(0, 0x80):
        var c = ascii_char(b)
        var want = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b == 45
        assert_equal(is_bare_key(c), want)
    for pad in range(0, 25):
        assert_true(is_bare_key(repeat_str("k", pad) + "Z_9-a"))
        for bad in [" ", ".", "\"", "\\", "/", "@", "[", "`", "{", "\u0000", "\u007f", "é"]:
            assert_false(is_bare_key(repeat_str("k", pad) + bad))


def test_write_i64_boundaries_via_format_value() raises:
    # Rust checks DEC_DIGITS_LUT and write_i64 directly; the Mojo writer has no LUT,
    # so the same boundary values go through the public integer formatter.
    var cases = List[Int64]()
    for v in [0, 1, -1, 9, 10, 99, 100, 999, 1000, -9, -10, -99, -100, -999, -1000]:
        cases.append(Int64(v))
    cases.append(Int64(-2147483648))
    cases.append(Int64(2147483647))
    cases.append(Int64.min)
    cases.append(Int64.min + 1)
    cases.append(Int64.max - 1)
    cases.append(Int64.max)
    var p: Int64 = 1
    for exp in range(0, 19):
        if exp > 0:
            p *= 10
        if exp <= 18:
            cases.append(p - 1)
            cases.append(p)
            cases.append(p + 1)
            cases.append(-(p - 1))
            cases.append(-p)
            cases.append(-(p + 1))
    for n in cases:
        assert_equal(format_value(Value.integer(n)), String(n))


def test_section_path_dfs_nested_aot_quoted_and_inline() raises:
    var items_tags_inner = Value.array(
        [
            Value.table(["k"], [Value.string("t1")]),
            Value.table([], []),
        ]
    )
    var item_one = Value.table(
        ["name", "sub", "tags"],
        [
            Value.string("one"),
            Value.table(["v"], [Value.integer(10)]),
            items_tags_inner^,
        ],
    )
    var item_two = Value.table(["name"], [Value.string("two")])
    var doc = Value.table(
        [
            "title",
            "inline_first",
            "flag",
            "ratio",
            "empty_tbl",
            "empty_arr",
            "spaced key",
            "only_child",
            "items",
            "empty_sec",
            "a b\\c\nd\"e",
        ],
        [
            Value.string("app"),
            Value.table(["z"], [Value.integer(-7)]),
            Value.boolean(True),
            Value.float(1.5),
            Value.table([], []),
            Value.array([]),
            Value.array([Value.integer(1), Value.string("a\"b")]),
            Value.table(["has.dot"], [Value.table(["x"], [Value.integer(9)])]),
            Value.array([item_one^, item_two^]),
            Value.table([], []),
            Value.table([""], [Value.integer(0)]),
        ],
    )
    var expected = (
        "title = \"app\"\n"
        + "inline_first = { z = -7 }\n"
        + "flag = true\n"
        + "ratio = 1.5\n"
        + "empty_tbl = {}\n"
        + "empty_arr = []\n"
        + "\"spaced key\" = [1, \"a\\\"b\"]\n"
        + "\n"
        + "[only_child.\"has.dot\"]\n"
        + "x = 9\n"
        + "\n"
        + "[[items]]\n"
        + "name = \"one\"\n"
        + "\n"
        + "[items.sub]\n"
        + "v = 10\n"
        + "\n"
        + "[[items.tags]]\n"
        + "k = \"t1\"\n"
        + "\n"
        + "[[items.tags]]\n"
        + "\n"
        + "[[items]]\n"
        + "name = \"two\"\n"
        + "\n"
        + "[empty_sec]\n"
        + "\n"
        + "[\"a b\\\\c\\nd\\\"e\"]\n"
        + "\"\" = 0\n"
    )
    var written = try_to_string(doc)
    assert_equal(written, expected)
    assert_true(value_eq(parse(written), doc))
    assert_equal(try_to_string(Value.table([], [])), "")


def test_deeply_nested_table_and_prefixed_helpers() raises:
    var node = Value.table(["leaf"], [Value.integer(42)])
    for depth in range(159, -1, -1):
        node = Value.table(["k" + String(depth)], [node^])
    var expected = String("[")
    for depth in range(0, 160):
        if depth > 0:
            expected += "."
        expected += "k" + String(depth)
    expected += "]\nleaf = 42\n"
    assert_equal(try_to_string(node), expected)

    var entries = Value.table(
        ["a", "nested.key", "sibling"],
        [
            Value.integer(1),
            Value.table(["b"], [Value.boolean(False)]),
            Value.table([], []),
        ],
    )
    var section = format_table_section(["pkg", "my meta"], entries, "\r\n")
    assert_equal(
        section,
        "[pkg.\"my meta\"]\r\na = 1\r\n\r\n[pkg.\"my meta\".\"nested.key\"]\r\nb = false\r\n\r\n[pkg.\"my meta\".sibling]\r\n",
    )
    assert_equal(
        format_kv_line(["bare-key_1", "has space", ""], Value.integer(-99), "\n"),
        "bare-key_1.\"has space\".\"\" = -99\n",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
