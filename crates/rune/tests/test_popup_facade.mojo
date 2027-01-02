# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/popup.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Facade check (no upstream tests): the rune.popup names are the rune_shell ones and are usable."""
from std.testing import assert_true, assert_equal, TestSuite
from rune.popup.mod import (
    PopupSpec,
    PopupPlacement,
    PopupAnchorRect,
    MAX_POPUP_DEPTH,
    CONSTRAINT_DEFAULT,
    sanitize_shadow_insets,
)


def test_popup_spec_builds_through_facade() raises:
    var anchor = PopupAnchorRect.from_point(10.0, 20.0)
    var placement = PopupPlacement.below(anchor, SIMD[DType.float32, 2](100.0, 50.0), 4.0)
    var _spec = PopupSpec(placement)
    assert_equal(MAX_POPUP_DEPTH, 16)
    assert_equal(CONSTRAINT_DEFAULT, UInt32(15))
    assert_true(sanitize_shadow_insets(-1.0) == 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
