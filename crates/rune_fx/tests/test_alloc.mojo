# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/tests/alloc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Layer footprint for the effect catalog. Deviation: the Rust test counts heap allocations with a
# global allocator. Mojo 1.3 has no allocation hook, so the allocation-count assertions are not
# ported; the size bound (2,400 FxLayers under 600 KiB, one reserved buffer) is.
# Not ported: steady motion-blur in-place sample updates allocate nothing (needs the allocation counter).

from std.sys import size_of
from std.testing import TestSuite, assert_equal, assert_true

from rune_fx.lib import Fx, FxLayer, Shape
from rune_fx.params import (
    AuroraParams,
    ElectricParams,
    FireParams,
    GlowParams,
    GrainParams,
    PulseParams,
    ShimmerParams,
    SparkleParams,
)
from rune_fx.fill.mod import FillParams, FillStyle
from rune_fx.fill.styles import LiquidMetalParams


def _variant(i: Int) raises -> Fx:
    var k = i % 10
    if k == 0:
        return Fx.glow(GlowParams.default())
    if k == 1:
        return Fx.pulse(PulseParams.default())
    if k == 2:
        return Fx.electric(ElectricParams.default())
    if k == 3:
        return Fx.fire(FireParams.default())
    if k == 4:
        return Fx.shimmer(ShimmerParams.default())
    if k == 5:
        return Fx.sparkles(SparkleParams.default())
    if k == 6:
        return Fx.aurora(AuroraParams.default())
    if k == 7:
        return Fx.grain(GrainParams.default())
    if k == 8:
        return Fx.fill(FillParams.new(FillStyle.LiquidMetal(LiquidMetalParams.chrome())))
    return Fx.glow(GlowParams.default())


def test_2400_layers_fit_in_one_reserved_buffer_under_600_kib() raises:
    comptime COUNT = 2400
    var bytes = COUNT * size_of[FxLayer]()
    assert_true(bytes <= 600 * 1024, "2,400 FxLayers take " + String(bytes) + " bytes")

    var shape = Shape.rounded(0.0, 0.0, 64.0, 32.0, 8.0)
    var layers = List[FxLayer]()
    layers.reserve(COUNT)
    for i in range(COUNT):
        layers.append(_variant(i).on(shape).with_time(0.5))
    assert_equal(len(layers), COUNT)
    assert_true(layers.capacity() >= COUNT)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
