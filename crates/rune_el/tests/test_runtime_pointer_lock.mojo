# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/pointer_lock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for runtime/pointer_lock. Upstream has no tests for this file; the checks cover its
ported behaviour (drain semantics and emptiness)."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_el.el.tx_input import PointerButton
from rune_el.runtime.pointer_lock import PointerButtonEvent, RawPointerInput


def test_default_is_empty() raises:
    var r = RawPointerInput()
    assert_true(r.is_empty())
    assert_equal(len(r.buttons), 0)


def test_motion_makes_non_empty_and_take_resets() raises:
    var r = RawPointerInput()
    r.motion = SIMD[DType.float32, 2](1.5, -2.0)
    assert_false(r.is_empty())
    var m = r.take_motion()
    assert_equal(m[0], 1.5)
    assert_equal(m[1], -2.0)
    assert_true(r.is_empty())


def test_buttons_make_non_empty_and_take_drains() raises:
    var r = RawPointerInput()
    var evs = List[PointerButtonEvent]()
    evs.append(PointerButtonEvent(PointerButton.primary(), True))
    evs.append(PointerButtonEvent(PointerButton.primary(), False))
    r.buttons = evs^
    assert_false(r.is_empty())
    var taken = r.take_buttons()
    assert_equal(len(taken), 2)
    assert_true(taken[0].pressed)
    assert_false(taken[1].pressed)
    assert_equal(len(r.buttons), 0)
    assert_true(r.is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
