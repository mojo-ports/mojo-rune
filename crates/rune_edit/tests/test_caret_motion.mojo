# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/caret_motion_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.caret_motion import (
    caret_runs,
    line_edge,
    next_word_in,
    paragraph_edge,
    prev_word_in,
)
from rune_edit.caret_motion import RunKind


def test_word_motion_skips_spaces_and_uses_platform_landing() raises:
    var text = "alpha beta gamma"
    assert_equal(prev_word_in(text, text.byte_length()), 11)
    assert_equal(prev_word_in(text, 10), 6)
    assert_equal(prev_word_in(text, 6), 0)
    assert_equal(next_word_in(text, 0), 6)
    assert_equal(next_word_in(text, 0, True), 5)
    assert_equal(next_word_in(text, 6), 11)
    assert_equal(next_word_in(text, 11), text.byte_length())


def test_punctuation_unicode_and_line_breaks_are_distinct_runs() raises:
    var text = "foo.bar  🙂\r\ntwo"
    var runs = caret_runs(text)
    assert_true(runs[0].kind == RunKind.Word)
    assert_equal(runs[0].start, 0)
    assert_equal(runs[0].end, 3)
    assert_true(runs[1].kind == RunKind.Punct)
    assert_equal(runs[1].start, 3)
    assert_equal(runs[1].end, 4)
    assert_equal(next_word_in(text, 0), 3)
    assert_equal(next_word_in(text, 4), 9)
    assert_equal(prev_word_in(text, 9), 4)
    assert_equal(next_word_in(text, 12), 13)
    assert_equal(prev_word_in(text, 15), 9)


def test_hard_line_edges_snap_around_crlf() raises:
    var text = "first\r\nsecond\nthird"
    assert_equal(line_edge(text, 3, False), 0)
    assert_equal(line_edge(text, 3, True), 5)
    assert_equal(line_edge(text, 7, False), 7)
    assert_equal(line_edge(text, 10, True), 13)
    assert_equal(line_edge(text, 99, True), text.byte_length())


def test_paragraph_edges_follow_hard_line_boundaries() raises:
    var text = "one\r\ntwo\n \nthree\nfour"
    assert_equal(paragraph_edge(text, 7, False), 5)
    assert_equal(paragraph_edge(text, 2, True), 3)
    assert_equal(paragraph_edge(text, 13, False), 11)
    assert_equal(paragraph_edge(text, 19, True), text.byte_length())


def test_long_ascii_space_runs_are_fast_word_separators() raises:
    var spaces = String(" ") * 100000
    var text = "alpha" + spaces + "omega"
    assert_equal(prev_word_in(text, text.byte_length()), 100005)
    assert_equal(next_word_in(text, 0), 100005)
    assert_equal(next_word_in(text, 0, True), 5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
