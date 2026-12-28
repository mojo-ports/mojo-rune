# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/rate_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from std.hash import hash
from rune_motion.cycle import CYCLE_DISPLAY_RATE
from rune_motion.rate import AnimRate


def test_anim_rate_defaults_normalizes_and_computes_steps() raises:
    assert_equal(AnimRate.ICON_DEFAULT().fps(), Float32(30.0))
    assert_true(not AnimRate.ICON_DEFAULT().is_display_rate())
    assert_equal(AnimRate.ICON_DEFAULT().step_secs().value(), 1.0 / 30.0)

    assert_equal(AnimRate.DISPLAY_RATE().fps(), CYCLE_DISPLAY_RATE)
    assert_true(AnimRate.DISPLAY_RATE().is_display_rate())
    assert_true(not AnimRate.DISPLAY_RATE().step_secs())

    var raws = List[Float32]()
    raws.append(CYCLE_DISPLAY_RATE)
    raws.append(Float32(-0.0))
    raws.append(Float32(-12.0))
    raws.append(Float32(nan[DType.float32]()))
    raws.append(Float32(inf[DType.float32]()))
    raws.append(Float32(-inf[DType.float32]()))
    for raw in raws:
        var r = AnimRate.from_fps(raw)
        assert_true(r == AnimRate.DISPLAY_RATE())
        assert_true(r.is_display_rate())
        assert_true(not r.step_secs())
        assert_equal(hash(r), hash(AnimRate.DISPLAY_RATE()))

    var smalls = List[Float32]()
    smalls.append(Float32(1e-30))
    smalls.append(Float32(0.25))
    smalls.append(Float32(0.99))
    smalls.append(Float32(1.0))
    for small in smalls:
        var r = AnimRate.from_fps(small)
        assert_equal(r.fps(), Float32(1.0))
        assert_equal(r.step_secs().value(), 1.0)

    var hzs = List[Float32]()
    hzs.append(Float32(12.0))
    hzs.append(Float32(30.0))
    hzs.append(Float32(60.0))
    hzs.append(Float32(120.0))
    for hz in hzs:
        var r = AnimRate.from_fps(hz)
        assert_equal(r.fps(), hz)
        assert_true(not r.is_display_rate())
        assert_equal(r.step_secs().value(), 1.0 / Float64(hz))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
