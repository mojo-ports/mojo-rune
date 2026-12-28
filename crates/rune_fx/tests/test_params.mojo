# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/params_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `all_params_knobs_match_default_and_sit_within_bounds`: every `KNOBS` table has the expected length, unique
# names, finite bounds with min < max, a default inside its range, and a default equal to the matching field of
# `Default::default()`.
# Deviation: the Rust helper takes a `field_of` closure. Mojo 1.3 has no closures, so each struct passes its
# (name, value) pairs built from `default()`, and the helper checks them against the knob list.

from std.testing import TestSuite, assert_equal, assert_true
from std.math import isfinite

from rune_fx.params import (
    ElectricParams,
    FireParams,
    GlowParams,
    Knob,
    MotionBlurParams,
    PulseParams,
)


def _check_knobs(
    type_name: String,
    knobs: List[Knob],
    expected_len: Int,
    names: List[String],
    values: List[Float32],
) raises:
    assert_equal(len(knobs), expected_len, type_name + ": KNOBS count changed; update test mapping")
    assert_equal(len(names), len(values))
    var seen = List[String]()
    for k in range(len(knobs)):
        ref knob = knobs[k]
        for s in seen:
            assert_true(s != knob.name, type_name + ": duplicate knob " + knob.name)
        seen.append(knob.name)
        assert_true(
            isfinite(knob.min) and isfinite(knob.max) and isfinite(knob.default),
            type_name + "." + knob.name + ": non-finite knob",
        )
        assert_true(knob.min < knob.max, type_name + "." + knob.name + ": min >= max")
        assert_true(
            knob.min <= knob.default and knob.default <= knob.max,
            type_name + "." + knob.name + ": default outside range",
        )
        var found = False
        for i in range(len(names)):
            if names[i] == knob.name:
                found = True
                assert_true(
                    knob.default == values[i],
                    type_name + "." + knob.name + ": KNOBS default disagrees with default()",
                )
        assert_true(found, type_name + ": unmapped knob " + knob.name)


def test_glow_knobs_match_default() raises:
    var d = GlowParams.default()
    var names = List[String]()
    var values = List[Float32]()
    names.append("radius"); values.append(d.radius)
    names.append("intensity"); values.append(d.intensity)
    names.append("inner"); values.append(d.inner)
    names.append("occlusion"); values.append(d.occlusion)
    names.append("breathe"); values.append(d.breathe)
    names.append("breathe_period"); values.append(d.breathe_period)
    names.append("heat"); values.append(d.heat)
    names.append("hot"); values.append(d.hot)
    names.append("aura_speed"); values.append(d.aura_speed)
    names.append("rim_width"); values.append(d.rim_width)
    names.append("reach"); values.append(d.reach)
    _check_knobs("GlowParams", GlowParams.knobs(), 11, names, values)


def test_pulse_knobs_match_default() raises:
    var d = PulseParams.default()
    var names = List[String]()
    var values = List[Float32]()
    names.append("count"); values.append(Float32(d.count))
    names.append("period"); values.append(d.period)
    names.append("reach"); values.append(d.reach)
    names.append("width"); values.append(d.width)
    names.append("intensity"); values.append(d.intensity)
    names.append("duration"); values.append(d.duration)
    names.append("repeat"); values.append(d.repeat)
    names.append("lag"); values.append(d.lag)
    names.append("head_radius"); values.append(d.head_radius)
    names.append("occlusion"); values.append(d.occlusion)
    _check_knobs("PulseParams", PulseParams.knobs(), 10, names, values)


def test_electric_knobs_match_default() raises:
    var d = ElectricParams.default()
    var names = List[String]()
    var values = List[Float32]()
    names.append("amplitude"); values.append(d.amplitude)
    names.append("frequency"); values.append(d.frequency)
    names.append("speed"); values.append(d.speed)
    names.append("core_width"); values.append(d.core_width)
    names.append("intensity"); values.append(d.intensity)
    names.append("glow"); values.append(d.glow)
    names.append("forks"); values.append(d.forks)
    names.append("flicker"); values.append(d.flicker)
    names.append("strands"); values.append(Float32(d.strands))
    names.append("gap"); values.append(d.gap)
    names.append("fork_len"); values.append(d.fork_len)
    names.append("occlusion"); values.append(d.occlusion)
    _check_knobs("ElectricParams", ElectricParams.knobs(), 12, names, values)


def test_fire_knobs_match_default() raises:
    var d = FireParams.default()
    var names = List[String]()
    var values = List[Float32]()
    names.append("height"); values.append(d.height)
    names.append("scale"); values.append(d.scale)
    names.append("speed"); values.append(d.speed)
    names.append("intensity"); values.append(d.intensity)
    names.append("embers"); values.append(Float32(d.embers))
    names.append("ember_rise"); values.append(d.ember_rise)
    names.append("ember_size"); values.append(d.ember_size)
    names.append("ember_life"); values.append(d.ember_life)
    names.append("warp"); values.append(d.warp)
    names.append("sides"); values.append(d.sides)
    names.append("base_glow"); values.append(d.base_glow)
    names.append("occlusion"); values.append(d.occlusion)
    names.append("swirl"); values.append(d.swirl)
    names.append("smoke"); values.append(d.smoke)
    _check_knobs("FireParams", FireParams.knobs(), 14, names, values)


def test_motion_blur_knobs_match_default() raises:
    var d = MotionBlurParams.default()
    var names = List[String]()
    var values = List[Float32]()
    names.append("shutter_angle"); values.append(d.shutter_angle)
    names.append("max_samples"); values.append(Float32(d.max_samples))
    names.append("px_per_sample"); values.append(d.px_per_sample)
    _check_knobs("MotionBlurParams", MotionBlurParams.knobs(), 3, names, values)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
