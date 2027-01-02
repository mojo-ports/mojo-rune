# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/rows.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for rows.rs; these check the non-El rules (touch, readout, shape).
from std.testing import TestSuite, assert_true, assert_equal

from rune_knobs.knob import Knob
from rune_knobs.lib import Knobs
from rune_knobs.rows import Id, Shape, digit, knob_title, readout, shape, touch


def test_touch_sets_group_cursor_and_keyboard_knob() raises:
    var k = Knobs.default()
    touch(k, Id("Layout", 2, 5))
    assert_equal(k.group, "Layout")
    assert_equal(k.cursor, 5)
    assert_true(k.has_at)
    assert_true(k.at.same(k.at))
    assert_true(k.kbd)


def test_readout_decimals_follow_span_and_step() raises:
    assert_equal(readout(Knob.new("a", 0.0, 100.0, 1.0), 42.4), "42")
    assert_equal(readout(Knob.new("a", 0.0, 10.0, 1.0), 4.26), "4.3")
    assert_equal(readout(Knob.new("a", 0.0, 1.0, 1.0), 0.256), "0.26")
    assert_equal(readout(Knob.new("a", 0.0, 1.0, 1.0), -0.5), "-0.50")


def test_shape_segmented_only_when_it_fits() raises:
    var labels: List[String] = ["A", "B"]
    var d = Knob.choice("c", labels^, 0)
    var widths: List[Float32] = [10.0, 10.0]
    assert_true(shape(d, 400.0, False, widths, 40.0) == Shape.Segmented)
    assert_true(shape(d, 100.0, False, widths, 40.0) == Shape.Dropdown)
    var many: List[String] = ["a", "b", "c", "d", "e"]
    var d5 = Knob.choice("c", many^, 0)
    var w5: List[Float32] = [1.0, 1.0, 1.0, 1.0, 1.0]
    assert_true(shape(d5, 4000.0, False, w5, 1.0) == Shape.Dropdown)


def test_title_and_digit() raises:
    var d = Knob.new("name", 0.0, 1.0, 0.0)
    assert_equal(knob_title(d), "name")
    d.label = "Label"
    assert_equal(knob_title(d), "Label")
    assert_equal(digit(0), "1")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
