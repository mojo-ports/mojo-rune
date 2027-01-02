# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs (icon builder)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_equal
from rune_core.color import Color
from rune_el.el_el import El, icon, row, col, spacer, text


def test_icon_builder_sizes_and_tints() raises:
    var e = icon[Int]("caret-down", 11.0).color(Color.BLACK())
    assert_equal(e.role_name(), "icon")
    assert_true(e.nodes[0].has_icon)
    assert_equal(e.nodes[0].icon_name, "caret-down")
    assert_true(e.nodes[0].icon_tint == Color.BLACK())
    var t = text[Int]("x").color(Color.BLACK())
    assert_true(not t.nodes[0].has_icon)
    var r = row[Int]().child(spacer[Int]()).child(icon[Int]("a", 8.0)).child(col[Int]())
    assert_equal(r.child_count(), 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
