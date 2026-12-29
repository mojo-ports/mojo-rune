# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/store/started.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Store unit test ported from store/started.rs: a delayed start holds its first pose for the delay, and
running motion keeps its own clock (1 upstream test)."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.spring import Spring
from rune_motion.store import *
from rune_motion.value import F32


def x_prop() -> Prop[F32]:
    return Prop[F32].custom(64, PropClass.Spatial)


def test_a_delayed_start_holds_its_first_pose_for_the_delay_and_running_motion_keeps_time() raises:
    var spring = Spring(0.4, 0.0)
    var old = NodeId(1)
    var new = NodeId(2)
    var s = AnimationStore()
    _ = s.set(old, x_prop(), F32(0.0))
    _ = s.set(new, x_prop(), F32(0.0))
    _ = s.animate(old, x_prop(), F32(100.0), Anim.from_spring(spring))
    s.tick_at(0.1)
    _ = s.animate(new, x_prop(), F32(100.0), Anim.from_spring(spring))
    s.tick_at(0.11)
    var started = s.started()
    assert_equal(len(started), 1)  # only what the last tick sampled first
    var n = len(started)
    for i in range(n):
        started.append(started[i])
    s.delay(started^, 0.05)
    s.tick_at(0.17)
    assert_equal(len(s.started()), 0)
    var reference = AnimationStore()
    _ = reference.set(new, x_prop(), F32(0.0))
    reference.set_time(0.1)
    _ = reference.animate(new, x_prop(), F32(100.0), Anim.from_spring(spring))
    reference.tick_at(0.12)
    var got = s.get(new, x_prop()).value().v
    var want = reference.get(new, x_prop()).value().v
    assert_true(abs(got - want) < 1e-4)  # new motion moved 10 ms on from its first pose, not 60 ms
    var steady = AnimationStore()
    _ = steady.set(old, x_prop(), F32(0.0))
    _ = steady.animate(old, x_prop(), F32(100.0), Anim.from_spring(spring))
    steady.tick_at(0.17)
    assert_true(abs(s.get(old, x_prop()).value().v - steady.get(old, x_prop()).value().v) < 1e-4)  # running motion keeps real time


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
