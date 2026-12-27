# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-light/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false
from rune_light.settings import Gi, Settings


def test_settings_defaults() raises:
    var value = Settings.default()
    assert_equal(value.ambient[0], Float32(0.55))
    assert_equal(value.ambient[1], Float32(0.55))
    assert_equal(value.ambient[2], Float32(0.58))
    assert_equal(value.exposure, Float32(1.0))
    assert_equal(value.text.floor, Float32(0.82))
    assert_equal(value.text.ceiling, Float32(1.25))
    assert_equal(value.text.lit, Float32(1.0))
    assert_equal(value.text.specular, Float32(0.15))
    assert_false(Bool(value.gi))
    assert_equal(value.background_gloss, Float32(0.4))
    assert_equal(value.background_roughness, Float32(0.55))
    assert_equal(value.contact_ao, Float32(0.35))
    assert_equal(value.rim, Float32(0.6))
    assert_equal(value.shafts_over, Float32(0.35))
    assert_equal(value.albedo_floor, Float32(0.025))
    assert_equal(value.seed, Float32(0.0))
    assert_equal(value.time, Float32(0.0))


def test_gi_defaults() raises:
    var value = Gi.default()
    assert_equal(value.strength, Float32(1.0))
    assert_equal(value.air, Float32(0.12))
    assert_equal(value.bounce, Float32(0.25))
    assert_equal(value.absorption, Float32(0.35))
    assert_equal(value.emission, Float32(1.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
