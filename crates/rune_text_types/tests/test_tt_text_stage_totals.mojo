# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_text_stage import TextStage
from rune_text_types.tt_text_stage_totals import TextStageTotals


def test_records_each_stage_independently() raises:
    var totals = TextStageTotals.default()
    totals.record(TextStage.Shape, UInt64(12))
    totals.record(TextStage.Shape, UInt64(8))
    totals.record(TextStage.GlyphAtlas, UInt64(30))
    totals.record(TextStage.SystemFallback, UInt64(5))
    assert_equal(totals.count(TextStage.Shape), UInt64(2))
    assert_equal(totals.elapsed_ns(TextStage.Shape), UInt64(20))
    assert_equal(totals.count(TextStage.GlyphAtlas), UInt64(1))
    assert_equal(totals.elapsed_ns(TextStage.GlyphAtlas), UInt64(30))
    assert_equal(totals.count(TextStage.Warm), UInt64(0))
    assert_equal(totals.elapsed_ns(TextStage.SystemFallback), UInt64(5))


def test_accumulation_saturates_at_uint64_max() raises:
    var totals = TextStageTotals.default()
    totals.record(TextStage.Warm, UInt64.max - UInt64(4))
    totals.record(TextStage.Warm, UInt64(10))
    assert_equal(totals.elapsed_ns(TextStage.Warm), UInt64.max)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
