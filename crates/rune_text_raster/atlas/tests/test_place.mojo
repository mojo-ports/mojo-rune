# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/place.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests: RunPlacePlan and place agree to the bit (run_place_plan_matches_place_bit_for_bit)."""
from std.memory import bitcast
from std.math import nan
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_raster.outline.mod import V2
from rune_text_raster.atlas.place import place, RunPlacePlan, Placement


def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _same(a: Placement, b: Placement) -> Bool:
    return (_bits(a.fx) == _bits(b.fx) and _bits(a.fy) == _bits(b.fy)
            and a.subpx == b.subpx and a.subpy == b.subpy)


def _check(actual: Placement, expected: Placement, label: String) raises:
    assert_true(_same(actual, expected), label)


def test_run_place_plan_matches_place_bit_for_bit() raises:
    var ppems: List[Float32] = [-1.0, 0.0, 6.0, 8.3, 8.34, 10.0, 11.1, 11.12, 13.0, 16.66,
                                16.67, 20.0, 33.33, 33.34, 48.0, nan[DType.float32]()]
    var scales: List[Float32] = [1.0, 1.1, 1.25, 1.3333334, 1.5, 1.75, 2.0]
    var glides: List[V2] = [V2(0.0, 0.0), V2(-0.0, -0.0), V2(-0.05, -0.05), V2(0.125, -0.125),
                            V2(-0.25, 0.25), V2(0.375, -0.375), V2(-0.5, 0.5)]
    var baselines: List[Float32] = [-1024.0, -0.0, 0.0, 16.0]
    var y_offsets: List[Float32] = [0.0, -0.0, 0.25, -0.25, 0.5, -0.5, 3.0, -3.5]
    var key_xs: List[Float32] = [-300000.25, -353.00390625, -1.0 / 3.0, -1.0 / 5.0, -1.0 / 256.0,
                                 -0.0, 0.0, 1.0 / 256.0, 1.0 / 5.0, 1.0 / 3.0, 0.5, 0.999,
                                 353.0 - 1.0 / 256.0, 262144.25, 300000.25, 1.0e7]
    for skia in [False, True]:
        for pb in ppems:
            for scale in scales:
                var ppem = pb * scale
                for glide in glides:
                    for baseline in baselines:
                        var plan = RunPlacePlan.new(baseline, ppem, glide, skia)
                        for x in key_xs:
                            var at = V2(x, baseline)
                            var expected = place(at, ppem, glide, skia)
                            _check(plan.place(at), expected, "place")
                            _check(plan.place_baseline(x), expected, "place_baseline")
    for skia in [False, True]:
        for ppem in [6.0, 10.0, 14.0, 20.0, 40.0]:
            for glide in [V2(0.0, 0.0), V2(-0.05, -0.05), V2(0.25, -0.375)]:
                var plan = RunPlacePlan.new(16.0, Float32(ppem), glide, skia)
                for i in range(-512, 513):
                    var x = Float32(i) / 256.0
                    var at = V2(x, 16.0)
                    var expected = place(at, Float32(ppem), glide, skia)
                    _check(plan.place(at), expected, "dense")
                    _check(plan.place_baseline(x), expected, "dense_base")
    for skia in [False, True]:
        for baseline in baselines:
            for glide in glides:
                var plan = RunPlacePlan.new(baseline, 14.0, glide, skia)
                for dy in y_offsets:
                    for x in [Float32(-1.25), -0.0, 0.0, 1.0 / 3.0, 12.75]:
                        var at = V2(x, baseline + dy)
                        _check(plan.place(at), place(at, 14.0, glide, skia), "y_offset")
    for skia in [False, True]:
        var plan = RunPlacePlan.new(nan[DType.float32](), 14.0, V2(0.0, 0.0), skia)
        _check(plan.place(V2(1.25, 16.0)), place(V2(1.25, 16.0), 14.0, V2(0.0, 0.0), skia), "nan_baseline")
        assert_true(plan.place(V2(1.25, nan[DType.float32]())).fy != plan.place(V2(1.25, nan[DType.float32]())).fy)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
