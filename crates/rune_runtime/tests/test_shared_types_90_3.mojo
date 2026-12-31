# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/runtime/layout_seed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 90.3 seed types and their state transitions."""

from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_runtime.runtime.shared_types_90_3 import LayoutRead, LayoutRect, LayoutSeed, Seeded
from rune_runtime.runtime.layout_seed import seed_checked, seed_offer, seed_take, seed_is_given


def _seed(scale: Float32) -> LayoutSeed:
    var rects = List[LayoutRead]()
    rects.append(LayoutRead("title", LayoutRect(True, 0.0, 0.0, 10.0, 4.0)))
    return LayoutSeed(800.0, 600.0, scale, 1.0, rects^)


def test_offer_then_take_gives_rects_once() raises:
    var s = Seeded.No()
    seed_offer(s, 0, _seed(2.0))
    var taken = seed_take(s, 0, 800.0, 600.0, 2.0)
    assert_true(Bool(taken))
    assert_true(seed_is_given(s))
    assert_true(seed_checked(s))
    assert_false(seed_checked(s))


def test_seed_for_other_scale_is_dropped() raises:
    var s = Seeded.No()
    seed_offer(s, 0, _seed(2.0))
    assert_false(Bool(seed_take(s, 0, 800.0, 600.0, 1.0)))
    assert_false(seed_is_given(s))


def test_offer_after_first_commit_is_ignored() raises:
    var s = Seeded.No()
    seed_offer(s, 1, _seed(2.0))
    assert_false(Bool(seed_take(s, 1, 800.0, 600.0, 2.0)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
