from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from std.math import nan
from rune_motion.easing import Easing
from rune_motion.sequence import Beat, Sequence, ShadowBeat, ShadowSequence, normalize_sequence_fps, SequenceMode

comptime PI: Float32 = 3.1415927


def turn() -> List[Beat]:
    var f = List[Beat]()
    f.append(Beat(0.0).with_rotate(0.0))
    f.append(Beat(0.2).with_rotate(PI).with_easing(Easing.Linear()))
    return f^


def test_release_doc_example() raises:
    var s = Sequence(turn()).release()
    assert_almost_equal(s.sample(0.1).rotate, PI / 2, atol=1e-5)
    assert_equal(s.rest().rotate, 0.0)  # release rests at the neutral pose
    assert_equal(s.rest().opacity, 1.0)
    assert_true(s.moves())


def test_hold_and_repeating_rest() raises:
    var f = List[Beat]()
    f.append(Beat(0.0).with_opacity(0.4).with_scale(0.85))
    f.append(Beat(0.4).with_opacity(0.9))
    var hold = Sequence(f.copy())
    assert_almost_equal(hold.rest().opacity, 0.9)
    assert_true(not hold.moves())
    var rep = Sequence(f.copy()).repeating()
    assert_true(rep.is_repeating())
    assert_almost_equal(rep.rest().opacity, 0.4)
    assert_equal(rep.duration(), 0.4)
    # Before the start and after the end.
    assert_almost_equal(hold.sample(-1.0).opacity, 0.4)
    assert_almost_equal(hold.sample(9.0).opacity, 0.9)
    assert_almost_equal(hold.sample(0.0).scale, 0.85)


def test_fps_normalization() raises:
    assert_equal(normalize_sequence_fps(0.0), 0.0)
    assert_equal(normalize_sequence_fps(nan[DType.float32]()), 0.0)
    assert_equal(normalize_sequence_fps(-3.0), 0.0)
    assert_equal(normalize_sequence_fps(0.25), 1.0)
    assert_equal(normalize_sequence_fps(24.0), 24.0)
    assert_equal(Sequence(turn()).with_fps(30.0).fps, 30.0)


def test_scale_clamped_and_easing_applied() raises:
    var f = List[Beat]()
    f.append(Beat(0.0).with_scale(1.0).with_easing(Easing.Linear()))
    f.append(Beat(1.0).with_scale(0.0).with_easing(Easing.overshoot()))
    var s = Sequence(f^)
    for i in range(101):
        assert_true(s.sample(Float64(i) / 100.0).scale >= 0.0)


def test_shadow_sequence() raises:
    var f = List[ShadowBeat]()
    f.append(ShadowBeat(0.0).with_blur(2.0).with_alpha(0.2))
    f.append(ShadowBeat(1.0).with_blur(10.0).with_offset(4.0, 6.0).with_alpha(1.0).with_easing(Easing.Linear()))
    var s = ShadowSequence(f.copy()).with_delay(0.2)
    assert_equal(s.delay, 0.2)
    var m = s.sample(0.5)
    assert_almost_equal(m.blur, 6.0)
    assert_almost_equal(m.x, 2.0)
    assert_almost_equal(m.y, 3.0)
    assert_almost_equal(m.alpha, 0.6)
    assert_equal(ShadowSequence(f.copy()).release().rest().blur, 0.0)
    assert_equal(ShadowSequence(f.copy()).rest().blur, 10.0)
    assert_equal(ShadowSequence(f.copy()).repeating().rest().blur, 2.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
