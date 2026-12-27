# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_pill import BareIcon, PillChip, Replace
from rune_text_types.tt_span import PillMetrics


def test_image_and_leading_visual_predicates() raises:
    var chip = PillChip[String](3, 7)
    assert_false(chip.has_image())
    assert_false(chip.has_lead_visual())
    chip.bare = BareIcon[String](12, 2, 0, String("inline"), None, None, None)
    assert_true(chip.has_image())
    assert_false(chip.has_lead_visual())
    chip.bare = None
    chip.icon = Icon("badge", 16, "<path/>")
    assert_false(chip.has_image())
    assert_true(chip.has_lead_visual())
    chip.image = String("leading")
    assert_true(chip.has_image())
    assert_true(chip.has_lead_visual())


def test_pill_metrics_and_replacement_geometry() raises:
    var base = PillMetrics(2, 3, 12, 1)
    var chip = PillChip[String](8, 16)
    assert_true(chip.metrics(base) == base)
    chip.margin_x = Float32(-4.0)
    chip.pad_x = inf[DType.float32]()
    assert_true(chip.metrics(base) == PillMetrics(0, 0, 12, 1))
    chip.pad_x = Float32(7.5)
    assert_equal(chip.metrics(base).lead(True), Float32(20.5))
    var replacement = Replace(10, 7, 3, -1, 2)
    var icon = BareIcon[String](10, 0, 2, String("image"), replacement, String("Weather"), String("Forecast details"))
    chip.bare = icon^
    chip.icon_anim_rate = AnimRate.from_fps(12)
    chip.icon_playback = AnimPlayback.paused()
    var copy = chip.copy()
    assert_true(copy.bare.value().replace.value() == replacement)
    assert_equal(copy.bare.value().label.value(), "Weather")
    assert_equal(copy.bare.value().help.value(), "Forecast details")
    assert_equal(copy.icon_anim_rate.value().fps(), Float32(12))
    assert_true(copy.icon_playback.value() == AnimPlayback.paused())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
