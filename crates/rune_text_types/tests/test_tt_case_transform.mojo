# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/project.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.tt_case_source import CaseBoundary, CaseReplacement
from rune_text_types.tt_case_transform import merge_active_transforms, project_uncased


def test_concealment_beats_overlapping_replacements() raises:
    var hidden: List[CaseBoundary] = [(UInt32(2), UInt32(4))]
    var replacements: List[CaseReplacement] = [
        (UInt32(1), UInt32(3), "overlaps"),
        (UInt32(4), UInt32(5), "A"),
        (UInt32(5), UInt32(6), "B"),
    ]
    var active = merge_active_transforms("012345", Span(hidden), Span(replacements))
    assert_equal(len(active), 3)
    assert_equal(active[0][2], "")
    assert_equal(active[1][2], "A")
    assert_equal(active[2][2], "B")
    var result = project_uncased("012345", Span(hidden), Span(replacements))
    assert_equal(result[0], "01AB")
    assert_true(result[1].has_concealed())
    assert_equal(result[1].source(2, False), UInt32(4))


def test_breaks_fold_across_invisible_markers() raises:
    var concealed: List[CaseBoundary] = [(UInt32(3), UInt32(4))]
    var replacements = List[CaseReplacement]()
    var result = project_uncased("\nA\n|\nB\r\n", Span(concealed), Span(replacements), True)
    assert_equal(result[0], "A B")
    assert_equal(result[1].source(0, False), UInt32(0))
    assert_equal(result[1].source(3, True), UInt32(8))
    assert_equal(result[1].inner_source_range(0, 3).value()[0], UInt32(1))
    assert_equal(result[1].inner_source_range(0, 3).value()[1], UInt32(6))


def test_replacement_line_breaks_remain_literal() raises:
    var hidden = List[CaseBoundary]()
    var replacements: List[CaseReplacement] = [(UInt32(1), UInt32(2), "\n")]
    var result = project_uncased("x|y", Span(hidden), Span(replacements), True)
    assert_equal(result[0], "x\ny")
    replacements.clear()
    var invisible = project_uncased("\r\n\u2028", Span(hidden), Span(replacements), True)
    assert_equal(invisible[0], "")
    assert_equal(invisible[1].source(0, True), UInt32(5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
