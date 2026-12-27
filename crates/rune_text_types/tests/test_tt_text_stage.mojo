# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.tt_text_stage import TextStage, Token


def test_text_stage_labels_and_distinct_values() raises:
    var stages = [TextStage.Shape, TextStage.GlyphAtlas, TextStage.Warm, TextStage.SystemFallback]
    assert_equal(stages[0].label(), "Shape")
    assert_equal(stages[1].label(), "GlyphAtlas")
    assert_equal(stages[2].label(), "Warm")
    assert_equal(stages[3].label(), "SystemFallback")
    assert_true(stages[0] != stages[1])
    var token: Token = UInt64(0)
    assert_equal(token, UInt64(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
