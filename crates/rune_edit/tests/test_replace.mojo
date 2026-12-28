# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/replace_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.replace import TextReplacement, apply_replacements


def test_replacements_use_original_utf8_boundaries() raises:
    var edits = List[TextReplacement]()
    edits.append(TextReplacement(0, 1, "👩‍🔬"))
    edits.append(TextReplacement(3, 4, "Z"))
    var changed = apply_replacements("aéx", edits)
    assert_true(changed)
    assert_equal(changed.value(), "👩‍🔬éZ")


def test_replacements_reject_overlap_order_and_mid_scalar_offsets() raises:
    var overlap = List[TextReplacement]()
    overlap.append(TextReplacement(0, 2, "x"))
    overlap.append(TextReplacement(1, 3, "y"))
    assert_false(apply_replacements("abcd", overlap))

    var mid_scalar = List[TextReplacement]()
    mid_scalar.append(TextReplacement(2, 2, "!"))
    assert_false(apply_replacements("aé", mid_scalar))

    var reversed = List[TextReplacement]()
    reversed.append(TextReplacement(2, 3, "x"))
    reversed.append(TextReplacement(0, 1, "y"))
    assert_false(apply_replacements("abcd", reversed))

    var duplicate_insertions = List[TextReplacement]()
    duplicate_insertions.append(TextReplacement(1, 1, "x"))
    duplicate_insertions.append(TextReplacement(1, 1, "y"))
    assert_false(apply_replacements("abcd", duplicate_insertions))


def test_insertions_at_distinct_empty_ranges() raises:
    var edits = List[TextReplacement]()
    edits.append(TextReplacement(1, 1, "X"))
    edits.append(TextReplacement(3, 3, "Y"))
    var changed = apply_replacements("abcd", edits)
    assert_true(changed)
    assert_equal(changed.value(), "aXbcYd")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
