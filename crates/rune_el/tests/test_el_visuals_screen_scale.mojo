# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/visuals/screen_scale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_el.el.visuals.screen_scale import ScaleMode, ScreenScale, ScreenUnitOverride, scale_mode_flags


def test_screen_scale_presets() raises:
    assert_false(ScreenScale.none().any())
    assert_true(ScreenScale.strokes().non_scaling_strokes)
    assert_false(ScreenScale.strokes().screen_text)
    assert_true(ScreenScale.text().screen_text)
    assert_false(ScreenScale.text().non_scaling_strokes)
    assert_true(ScreenScale.all().any())
    assert_true(ScreenScale.all().non_scaling_strokes and ScreenScale.all().screen_text)


def test_scale_mode_maps_to_flags() raises:
    assert_true(scale_mode_flags(ScaleMode.Layer) == ScreenScale.none())
    assert_true(scale_mode_flags(ScaleMode.ScreenUnits) == ScreenScale.all())


def test_override_default_inherits() raises:
    var o = ScreenUnitOverride.inherit()
    assert_true(o.is_inherit())
    assert_true(o.resolve(ScreenScale.text()) == ScreenScale.text())


def test_override_slots_are_independent() raises:
    var o = ScreenUnitOverride.inherit()
    o.set_strokes(True)
    assert_equal(Int(o.bits), 2)
    o.set_text(False)
    assert_equal(Int(o.bits), 2 | (1 << 2))
    var r = o.resolve(ScreenScale.none())
    assert_true(r.non_scaling_strokes)
    assert_false(r.screen_text)


def test_override_false_beats_inherited_true() raises:
    var o = ScreenUnitOverride.inherit()
    o.set_strokes(False)
    var r = o.resolve(ScreenScale.all())
    assert_false(r.non_scaling_strokes)
    assert_true(r.screen_text)


def test_override_set_then_clear_round_trip() raises:
    var o = ScreenUnitOverride.inherit()
    o.set_text(True)
    o.set_text(False)
    assert_equal(Int(o.bits), 1 << 2)
    o.set_strokes(True)
    o.set_strokes(False)
    assert_equal(Int(o.bits), 1 | (1 << 2))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
