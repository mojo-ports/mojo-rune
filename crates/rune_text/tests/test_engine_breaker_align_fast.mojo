# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/align_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.breaker.align import TotalFitConfig, TotalFitScratch, plan_total_fit_vec
from rune_text.engine.shaped.mod import ShapedCluster, ShapedParagraph, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BidiLevel


def test_plan_total_fit_reuses_scratch_across_hard_breaks_and_empty_paragraphs() raises:
    var source = String("a b\n\nc d   ")
    var shaped = ShapedParagraph(11, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 2.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.0, 1, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 2.0, 2, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(3, 1, 0.0, 3, 0, False, Whitespace.Newline, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(4, 1, 0.0, 4, 0, False, Whitespace.Newline, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(5, 1, 3.0, 5, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(6, 1, 1.0, 6, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(7, 1, 3.0, 7, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(8, 1, 1.0, 8, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(9, 1, 1.0, 9, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(10, 1, 1.0, 10, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 11, 0, 11, 0, 11, 0, 0, 12.0, 14.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var ranges = List[Tuple[Int, Int]]()
    var cfg = TotalFitConfig(0.0, ranges^)
    var scratch = TotalFitScratch()
    var text = StringSpan(source)
    var first = plan_total_fit_vec(
        shaped, text, cfg, Optional[Float32](20.0), 0.0, 0.0, scratch
    )
    assert_equal(len(first), 2)
    assert_equal(first[0][0][0], 0)
    assert_equal(first[0][0][1], 0)
    assert_equal(first[1][0][0], 2)
    assert_equal(first[1][0][1], 0)
    assert_equal(first[0][1].width, 5.0)
    assert_equal(first[1][1].width, 7.0)
    var second = plan_total_fit_vec(
        shaped, text, cfg, Optional[Float32](20.0), 0.0, 0.0, scratch
    )
    assert_equal(len(second), len(first))
    for idx in range(len(first)):
        assert_equal(second[idx][0][0], first[idx][0][0])
        assert_equal(second[idx][0][1], first[idx][0][1])
        assert_equal(second[idx][1].cap.to_bits(), first[idx][1].cap.to_bits())
        assert_equal(second[idx][1].width.to_bits(), first[idx][1].width.to_bits())
    scratch.clear()
    var after_clear = plan_total_fit_vec(
        shaped, text, cfg, Optional[Float32](20.0), 0.0, 0.0, scratch
    )
    assert_equal(len(after_clear), len(first))
    for idx in range(len(first)):
        assert_equal(after_clear[idx][0][0], first[idx][0][0])
        assert_equal(after_clear[idx][0][1], first[idx][0][1])
        assert_equal(after_clear[idx][1].cap.to_bits(), first[idx][1].cap.to_bits())
        assert_equal(after_clear[idx][1].width.to_bits(), first[idx][1].width.to_bits())


def test_total_fit_without_width_uses_single_line_fallback() raises:
    var shaped = ShapedParagraph(3, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 2.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.0, 1, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 3.0, 2, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 3, 0, 3, 0, 3, 0, 0, 12.0, 6.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var ranges = List[Tuple[Int, Int]]()
    var cfg = TotalFitConfig(0.0, ranges^)
    var scratch = TotalFitScratch()
    var plan = plan_total_fit_vec(shaped, StringSpan("a b"), cfg, None, 0.0, 0.0, scratch)
    assert_equal(len(plan), 1)
    assert_equal(plan[0][0][0], 0)
    assert_equal(plan[0][0][1], 0)
    assert_equal(plan[0][1].width, 6.0)


def test_total_fit_scratch_clear_caps_retained_capacity() raises:
    var scratch = TotalFitScratch()
    for idx in range(1400):
        scratch.paragraph.push_word(Float64(idx), 1.0, 0)
        scratch.solve.reachable.append(idx)
        scratch.solve.openings.append(Float64(idx))
        scratch.solve.hangings.append(Float64(idx))
    for idx in range(5000):
        scratch.solve.costs.append(Float64(idx))
        scratch.solve.previous.append(idx)
    scratch.clear()
    assert_true(scratch.paragraph.capacity() <= 1024)
    assert_true(scratch.solve.word_capacity() <= 1024)
    assert_true(scratch.solve.cell_capacity() <= 4096)
    assert_true(scratch.paragraph.is_empty())


def test_empty_shaped_paragraph_has_no_fit_lines() raises:
    var ranges = List[Tuple[Int, Int]]()
    var cfg = TotalFitConfig(0.0, ranges^)
    var scratch = TotalFitScratch()
    var plan = plan_total_fit_vec(
        ShapedParagraph.empty(), StringSpan(""), cfg, Optional[Float32](20.0), 0.0, 0.0, scratch
    )
    assert_equal(len(plan), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
