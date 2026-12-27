# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/{carry,cycle,rate}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from std.hash import hash
from rune_motion.carry import Carry
from rune_motion.cycle import Cycle, CYCLE_DISPLAY_RATE
from rune_motion.rate import AnimRate


def test_carry_each_item_reported_once() raises:
    var c = Carry[Int]()
    c.push(1)
    c.begin()
    c.push(2)
    c.end()
    assert_equal(len(c.items), 2)
    c.push(3)
    assert_equal(len(c.items), 3)
    c.begin()
    assert_equal(len(c.items), 1)
    assert_equal(c.items[0], 3)
    c.end()
    c.begin()
    c.end()
    assert_equal(len(c.items), 0)


def test_anim_rate_defaults_normalizes_and_computes_steps() raises:
    assert_equal(AnimRate.ICON_DEFAULT().fps(), 30.0)
    assert_true(not AnimRate.ICON_DEFAULT().is_display_rate())
    assert_equal(AnimRate.ICON_DEFAULT().step_secs().value(), 1.0 / 30.0)
    assert_equal(AnimRate.DISPLAY_RATE().fps(), CYCLE_DISPLAY_RATE)
    assert_true(AnimRate.DISPLAY_RATE().is_display_rate())
    assert_true(not AnimRate.DISPLAY_RATE().step_secs())
    var raws: List[Float32] = [CYCLE_DISPLAY_RATE, -0.0, -12.0, nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for i in range(len(raws)):
        var r = AnimRate.from_fps(raws[i])
        assert_true(r == AnimRate.DISPLAY_RATE() or (raws[i] == 0.0))
        assert_true(r.is_display_rate())
        assert_true(not r.step_secs())
    assert_equal(hash(AnimRate.from_fps(-12.0)), hash(AnimRate.DISPLAY_RATE()))
    var smalls: List[Float32] = [1e-30, 0.25, 0.99, 1.0]
    for i in range(len(smalls)):
        var r = AnimRate.from_fps(smalls[i])
        assert_equal(r.fps(), 1.0)
        assert_equal(r.step_secs().value(), 1.0)
    var hzs: List[Float32] = [12.0, 30.0, 60.0, 120.0]
    for i in range(len(hzs)):
        var r = AnimRate.from_fps(hzs[i])
        assert_equal(r.fps(), hzs[i])
        assert_true(not r.is_display_rate())
        assert_equal(r.step_secs().value(), 1.0 / Float64(hzs[i]))


def base_cycle(period: Float32 = 1.0, phase: Float32 = 0.0, still: Float32 = 0.4, fps: Float32 = 0.0) -> Cycle:
    var stops: List[Tuple[Float32, Float32]] = [(Float32(0.0), Float32(0.2)), (Float32(1.0), Float32(0.8))]
    return Cycle(period, phase, stops^, still, fps)


def test_cycle_normalizes_non_finite_fps_and_degenerate_periods() raises:
    var nanf = nan[DType.float32]()
    var inff = inf[DType.float32]()
    var raws: List[Float32] = [CYCLE_DISPLAY_RATE, -0.0, -5.0, nanf, inff, -inff]
    for i in range(len(raws)):
        assert_true(not base_cycle(fps=raws[i]).frame_interval())
    assert_equal(base_cycle(fps=0.25).frame_interval().value(), 1.0)
    assert_equal(base_cycle(fps=20.0).frame_interval().value(), 1.0 / 20.0)
    assert_equal(base_cycle(period=0.0).sample(0.5), 0.4)
    assert_equal(base_cycle(period=-2.0).sample(0.5), 0.4)
    assert_equal(base_cycle(period=nanf).sample(0.5), 0.4)
    assert_equal(base_cycle(period=inff).sample(0.5), 0.4)
    assert_equal(base_cycle(phase=nanf).sample(0.5), 0.4)
    assert_equal(base_cycle().sample(nan[DType.float64]()), 0.4)
    assert_equal(base_cycle().sample(inf[DType.float64]()), 0.4)
    assert_equal(base_cycle(period=0.0, still=nanf).sample(0.5), 1.0)
    assert_equal(base_cycle(period=0.0, still=inff).sample(0.5), 1.0)
    assert_equal(base_cycle(period=1e-45).sample(1.7976931348623157e308), 0.4)
    assert_true(abs(base_cycle().sample(0.25) - 0.35) < 1e-6)


def test_cycle_bad_stops_stay_finite() raises:
    var nanf = nan[DType.float32]()
    var inff = inf[DType.float32]()
    var fmax: Float32 = 3.4028235e38
    var sets = List[List[Tuple[Float32, Float32]]]()
    sets.append(List[Tuple[Float32, Float32]]())
    sets.append([(Float32(0.0), nanf)])
    sets.append([(Float32(0.0), Float32(0.2)), (Float32(0.5), inff)])
    sets.append([(nanf, Float32(0.2)), (Float32(1.0), Float32(0.8))])
    sets.append([(-fmax, Float32(0.1)), (fmax, Float32(0.9))])
    sets.append([(Float32(0.0), -fmax), (Float32(1.0), fmax)])
    var ts: List[Float64] = [0.0, 0.25, 0.5, 0.9, -0.3]
    for i in range(len(sets)):
        var c = Cycle(1.0, 0.0, sets[i].copy(), 0.4, 0.0)
        for j in range(len(ts)):
            var y = c.sample(ts[j])
            assert_true(abs(y) < inf[DType.float32]())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
