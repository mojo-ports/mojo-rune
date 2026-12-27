# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_case_lines import contains_hard_line_break, is_hard_line_break


def test_mandatory_line_break_scalar_set_is_exact() raises:
    var breaks: List[UInt32] = [10, 11, 12, 13, 0x85, 0x2028, 0x2029]
    var nearby: List[UInt32] = [0, 9, 14, 0x84, 0x86, 0x2027, 0x202A, 0x3000]
    for cp in breaks:
        assert_true(is_hard_line_break(cp))
    for cp in nearby:
        assert_false(is_hard_line_break(cp))


def test_utf8_scan_finds_only_mandatory_breaks() raises:
    var ordinary: List[String] = ["", "plain", "é", "👋", "x\u0086y", "a\u2027b"]
    var breaks: List[String] = ["\n", "\v", "\f", "\r", "x\u0085y", "x\u2028y", "x\u2029y"]
    for text in ordinary:
        assert_false(contains_hard_line_break(text))
    for text in breaks:
        assert_true(contains_hard_line_break(text))


def test_utf8_scan_detects_breaks_after_long_printable_prefixes() raises:
    var lengths: List[Int] = [1, 3, 4, 7, 8, 9, 15, 16, 17, 31, 32, 33]
    for n in lengths:
        var prefix = String("a") * n
        assert_true(contains_hard_line_break(prefix + "\u2028"))
        assert_false(contains_hard_line_break(prefix + "é"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
