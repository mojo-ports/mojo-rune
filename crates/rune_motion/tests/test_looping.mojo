# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/looping.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import nan, inf
from rune_motion.easing import Easing
from rune_motion.looping import *
from rune_motion.sequence import Beat, Sequence


def test_doc_examples() raises:
    var spin = LoopSpec.rotation(1.0).with_essential(True)
    assert_true(not spin.held(True))
    assert_true(LoopSpec.rotation(1.0).held(True))
    assert_true(LoopTrack(spin.copy(), 0.0).sample(0.25, True) > 0.0)
    var paced = LoopSpec.rotation(1.0).with_fps(24.0)
    assert_equal(LoopTrack(paced.copy(), 0.0).frame_interval().value(), 1.0 / 24.0)
    assert_true(loop_spec_eq(paced.copy().with_fps(0.0), LoopSpec.rotation(1.0)))
    var spec = LoopSpec.slide(0.5, V2(0, 0), V2(2, 0)).with_easing(Easing.Linear())
    var track = LoopTrack.with_times(spec^, 2, 0.0)
    assert_true(track.active(0.75))
    assert_true(not track.active(1.0))
    assert_equal(track.offset(1.0, False).value(), V2(2, 0))
    assert_equal(track.times.value(), 2)


def test_held_still_and_cooling() raises:
    var pulse = LoopTrack(LoopSpec.scale(1.0, 0.0, 0.9, 1.1), 0.0)
    assert_true(pulse.held_still(0.0, True))
    assert_true(not pulse.held_still(0.0, False))
    pulse.enabled(False, 0.0)
    assert_true(not pulse.held_still(0.05, True))
    assert_true(pulse.held_still(5.0, True))


def test_non_finite_inputs_are_ignored() raises:
    var track = LoopTrack(LoopSpec.rotation(1.0), 0.0)
    track.enabled(False, 0.0)
    var before = track.phase(0.25)
    assert_equal(before, 0.25)
    var bads = List[Float64]()
    bads.append(nan[DType.float64]())
    bads.append(inf[DType.float64]())
    bads.append(-inf[DType.float64]())
    for i in range(3):
        track.shift(bads[i])
        track.advance(bads[i])
        assert_equal(track.phase(0.25), before)
        assert_true(track.active(0.05))
        assert_true(not track.active(5.0))


def test_finite_slide_phases() raises:
    var t = LoopTrack.with_times(LoopSpec.slide(0.5, V2(0, 0), V2(1, 0)), 0, 0.0)
    assert_true(not t.active(0.1))
    assert_equal(t.phase(0.1), 1.0)
    var t2 = LoopTrack.with_times(LoopSpec.slide(0.5, V2(0, 0), V2(1, 0)), 1, 0.0)
    assert_true(t2.is_finite())
    assert_equal(t2.phase(0.25), 0.5)
    t2.finish()
    assert_equal(t2.phase(0.25), 1.0)
    assert_true(not t2.active(0.25))
    var t3 = LoopTrack.with_times(LoopSpec.slide(0.5, V2(0, 0), V2(1, 0)), 1, 0.0)
    t3.retime_with_times(LoopSpec.slide(0.5, V2(0, 0), V2(1, 0)), Optional[UInt32](2), 1.0)
    assert_true(t3.active(1.5))


def test_sequence_pose() raises:
    var frames = List[Beat]()
    frames.append(Beat(0.0).with_opacity(0.0))
    frames.append(Beat(1.0).with_opacity(1.0).with_easing(Easing.Linear()))
    var t = LoopTrack(LoopSpec.sequence(Sequence(frames^).repeating()), 0.0)
    assert_true(abs(t.sample(0.5, False) - 0.5) < 1e-6)
    assert_equal(t.sample(0.5, True), 0.0)
    assert_true(not t.motion(0.5, False))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
