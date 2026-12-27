# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/numerical_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from rune_motion.curve import Anim, Curve, Decay
from rune_motion.easing import Easing
from rune_motion.keyframes import Keyframes
from rune_motion.play_keyframes import play_keyframes
from rune_motion.props import *
from rune_motion.store import *
from rune_motion.value import F32


def X() -> Prop[F32]:
    return Prop[F32].custom(121, PropClass.Spatial)


def test_keyframes_non_finite_durations_finish_immediately() raises:
    var store = AnimationStore()
    var n2 = NodeId(2)
    var kf = (
        Keyframes().with_delay(inf[DType.float32]())
        .linear(0.5, inf[DType.float32]()).cubic(0.75, nan[DType.float32]()).cubic(1.0, 1e-16)
    )
    assert_true(abs(kf.duration() - 1e-16) < 1e-20)
    _ = store.set(n2, prop_OPACITY(), F32(0.0))
    _ = play_keyframes(store, n2, prop_OPACITY(), kf)
    store.tick_at(0.016)
    assert_true(not store.is_animating(n2, prop_OPACITY()))
    assert_equal(store.get(n2, prop_OPACITY()).value().v, 1.0)


def test_keyframes_cap_repeats_and_stop_cubic_wrapping_on_final_pass() raises:
    var store = AnimationStore()
    var n = NodeId(20)
    _ = store.set(n, X(), F32(0.0))
    var capped = Keyframes().linear(1.0, 0.25).linear(2.0, 0.25).linear(3.0, 0.25).with_repeat(UInt32.max_finite)
    var id = play_keyframes(store, n, X(), capped).value()
    assert_equal(store.logical_end(id).value(), 1023.75)

    var long = Keyframes()
    for i in range(4100):
        long = long^.linear(Float32(i + 1), 0.25)
    long = long^.with_repeat(4)
    var long_id = play_keyframes(store, NodeId(21), X(), long).value()
    assert_equal(store.logical_end(long_id).value(), 1024.0)
    assert_equal(store.target(NodeId(21), X()).value().v, 4096.0)

    var reduced = AnimationStore()
    reduced.set_reduced_motion(True)
    _ = reduced.set(n, prop_OPACITY(), F32(0.0))
    var short = Keyframes().linear(1.0, 0.00001).with_repeat(UInt32.max_finite)
    var rid = play_keyframes(reduced, n, prop_OPACITY(), short).value()
    var rend = reduced.logical_end(rid).value()
    assert_true(abs(rend - Float64(Float32(0.00001) * 4096.0)) < 1e-6)

    var cstore = AnimationStore()
    _ = cstore.set(n, X(), F32(0.0))
    var cubic = Keyframes().cubic(10.0, 0.25).cubic(20.0, 0.25).cubic(30.0, 0.25).with_repeat(2)
    _ = play_keyframes(cstore, n, X(), cubic)
    cstore.tick_at(0.75 - 1e-4)
    var before_join = cstore.velocity(n, X()).value().v
    cstore.tick_at(0.75 + 1e-4)
    var after_join = cstore.velocity(n, X()).value().v
    assert_true(before_join < -15.0 and after_join < -15.0)
    assert_true(abs(before_join - after_join) < 1.0)
    cstore.tick_at(1.5 - 1e-4)
    assert_true(abs(cstore.velocity(n, X()).value().v) < 0.5)
    cstore.tick_at(1.5)
    assert_equal(cstore.get(n, X()).value().v, 30.0)
    assert_equal(cstore.velocity(n, X()).value().v, 0.0)
    assert_true(not cstore.is_animating(n, X()))

    var lstore = AnimationStore()
    _ = lstore.set(n, X(), F32(0.0))
    var lc = Keyframes()
    var vals: List[Float32] = [10.0, 20.0, 30.0]
    for i in range(4100):
        lc = lc^.cubic(vals[i % 3], 0.25)
    var lid = play_keyframes(lstore, n, X(), lc).value()
    assert_equal(lstore.logical_end(lid).value(), 1024.0)
    lstore.tick_at(1024.0 - 1e-4)
    assert_true(abs(lstore.velocity(n, X()).value().v) < 0.5)
    lstore.tick_at(1024.0)
    assert_equal(lstore.get(n, X()).value().v, 10.0)
    assert_equal(lstore.velocity(n, X()).value().v, 0.0)
    assert_true(not lstore.is_animating(n, X()))


def test_empty_keyframes_is_none() raises:
    var store = AnimationStore()
    assert_true(not play_keyframes(store, NodeId(1), X(), Keyframes()))
    assert_equal(store.track_len(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
