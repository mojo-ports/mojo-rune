# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/grip.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_headless.grip import Grip, Point


def p(x: Float32, y: Float32) -> Point:
    return Point(x, y)


def test_a_live_drag_hears_each_move_in_either_order() raises:
    var g = Grip[Int]()
    assert_false(g.press(7, Optional[Point](p(0.0, 0.0))))
    for x in range(1, 5):
        var at = p(Float32(x), 0.0)
        # The observer first, as the runtime queues them, then the drag.
        assert_false(g.pointer(at))
        assert_false(g.pointer(at))  # a second observer at the same point
        assert_equal(g.moved(at).value(), 7)
    for x in range(5, 9):
        var at = p(Float32(x), 0.0)
        assert_equal(g.moved(at).value(), 7)
        assert_false(g.pointer(at))  # the drag first
    assert_equal(g.release().value(), 7)
    assert_false(g.release())  # one release


def test_a_move_the_drag_never_hears_lets_go() raises:
    var g = Grip[Int]()
    _ = g.press(7, Optional[Point](p(0.0, 0.0)))
    assert_false(g.pointer(p(1.0, 0.0)))  # one move the drag hasn't heard yet
    assert_equal(g.pointer(p(2.0, 0.0)).value(), 7)  # the second: its release was lost
    assert_false(g.is_held())
    assert_false(g.pointer(p(3.0, 0.0)))  # idle, a move is nothing
    assert_false(g.moved(p(3.0, 0.0)))  # nor is a stray drag move


def test_a_new_press_replaces_a_grip_whose_release_was_lost() raises:
    var g = Grip[Int]()
    _ = g.press(1, Optional[Point](p(0.0, 0.0)))
    assert_equal(g.press(2, Optional[Point](p(9.0, 9.0))).value(), 1)
    assert_equal(g.get().value(), 2)
    assert_equal(g.lose().value(), 2)
    assert_false(g.lose())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
