# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/element_info.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for element_info.rs; these check the defaults the file states.
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune_core.color import Color
from rune_el.el.element_info import element_info_default, element_info_stub


def test_default_is_plain_opaque_group() raises:
    var i = element_info_default()
    assert_equal(i.role, "group")
    assert_equal(i.path, "")
    assert_false(Bool(i.key))
    assert_equal(i.opacity, 1.0)
    assert_equal(i.layer_opacity, 1.0)
    assert_equal(i.scale, 1.0)
    assert_true(i.fill == Color.TRANSPARENT())
    assert_true(Bool(i.layout))
    assert_equal(i.rect[3], 0.0)
    assert_false(i.focusable)
    assert_equal(i.live_intent, 0)
    assert_false(i.scroll_axes[0] or i.scroll_axes[1])


def test_stub_sets_key_and_path() raises:
    var i = element_info_stub("send")
    assert_equal(i.path, "send")
    assert_equal(i.key.value(), "send")
    assert_equal(i.role, "group")
    i.focused = True
    assert_true(i.focused)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
