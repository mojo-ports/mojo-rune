# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/anchor.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import nan, inf
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_el.el_el import ElAlign
from rune_el.shared_types_86_1 import Anchor, Side, F4, ANCHOR_DEFAULT_MARGIN


def keyed(key: String, margin: Float32) -> Anchor:
    return Anchor(key, False, F4(0), Side.Top, ElAlign.Start, 4.0, margin, False, False, False, False, True, True, True)


def rect_anchor(x: Float32, y: Float32, w: Float32, h: Float32) -> Anchor:
    return Anchor("", True, F4(x, y, w, h), Side.Bottom, ElAlign.Center, 0.0, ANCHOR_DEFAULT_MARGIN, False, False, False, False, True, True, True)


def test_default_margin_and_sanitize() raises:
    assert_equal(keyed("a", ANCHOR_DEFAULT_MARGIN).effective_margin(), 8.0)
    assert_equal(keyed("a", -3.0).effective_margin(), 0.0)
    assert_equal(keyed("a", 5.5).effective_margin(), 5.5)
    assert_equal(keyed("a", nan[DType.float32]()).effective_margin(), 8.0)
    assert_equal(keyed("a", inf[DType.float32]()).effective_margin(), 8.0)


def test_explicit_target_clamps_negative_size() raises:
    var ok = rect_anchor(10.0, 20.0, -5.0, 6.0).explicit_target()
    assert_true(ok[0])
    assert_equal(ok[1][0], 10.0)
    assert_equal(ok[1][1], 20.0)
    assert_equal(ok[1][2], 10.0)
    assert_equal(ok[1][3], 26.0)


def test_explicit_target_none_for_keyed_and_non_finite() raises:
    assert_false(keyed("a", 8.0).explicit_target()[0])
    assert_false(rect_anchor(nan[DType.float32](), 0.0, 1.0, 1.0).explicit_target()[0])
    assert_false(rect_anchor(0.0, 0.0, inf[DType.float32](), 1.0).explicit_target()[0])


def test_scope_key() raises:
    assert_true(keyed("save", 8.0).scope_key()[0])
    assert_equal(keyed("save", 8.0).scope_key()[1], "save")
    assert_false(keyed("", 8.0).scope_key()[0])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
