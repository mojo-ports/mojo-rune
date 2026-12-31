# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/fonts_tests/collection_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.mod import EngineScratch
from rune_text.engine.breaker.mod import BreakParams
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BaseDirection, InlineBox

comptime INTER_REGULAR_PATH = "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"


def test_engine_scratch_analyze_shape_and_break_paragraph() raises:
    var collection = FontCollection()
    var font_bytes = open(INTER_REGULAR_PATH, "r").read_bytes()
    _ = collection.register_fonts(font_bytes^, None)
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var span = SpanInput.plain(families^, 15.0)
    var overrides = List[SpanInput]()
    var inline_boxes = List[InlineBox]()
    var no_wrap_ranges = List[NoWrapRange]()
    var scratch = EngineScratch.new()
    var shaped = scratch.shape_paragraph(
        "Hello world",
        span,
        overrides,
        inline_boxes,
        no_wrap_ranges,
        BaseDirection.Auto,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )
    assert_equal(scratch.shape_passes, UInt64(1))
    assert_true(len(shaped.runs) > 0)
    assert_equal(len(shaped.clusters), 11)
    var broken = scratch.break_paragraph(shaped^, BreakParams.default())
    assert_true(len(broken.lines) > 0)
    var families_again = FamilyStack()
    families_again.push(family)
    var span_again = SpanInput.plain(families_again^, 15.0)
    var shaped_again = scratch.shape_paragraph(
        "Hello world",
        span_again,
        List[SpanInput](),
        List[InlineBox](),
        List[NoWrapRange](),
        BaseDirection.Auto,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )
    scratch.rebreak_into(broken, shaped_again^, BreakParams.default())
    assert_true(len(broken.lines) > 0)
    scratch.clear_caches()
    assert_equal(scratch.shaper.retained_cache_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
