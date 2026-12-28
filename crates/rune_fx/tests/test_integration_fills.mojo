# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/tests/integration/fills.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Fill integration tests. Only `external_struct_update_and_emitted_rust_compile` runs without a
# device; it is ported with the struct-update literals replaced by catalog presets and `fill_set`.
# Deviation: the Rust test builds a `FxLayer` struct literal with every field; the Mojo test checks
# the placement rule through `Fx.on`.
#
# MARKERS (need a GPU device, not run here):
#   linear_backdrop_views_are_not_double_decoded_in_srgb_frames   (rune_gpu device)
#   gpu_fills_are_finite_at_extremes_degenerate_params_and_large_time (rune_gpu device)
#   plastic_never_paints_past_its_coverage                        (rune_gpu device)
#   plastic_highlight_follows_roughness_and_light                 (rune_gpu device)
#   element_anchored_metal_keys_are_identical                     (rune_gpu device)

from std.testing import TestSuite, assert_true

from rune_fx.catalog import fill_to_rust
from rune_fx.fill.mod import FillParams, FillStyle
from rune_fx.fill.styles import (
    DitherParams,
    FlutedGlassParams,
    GrainGradientParams,
    HalftoneParams,
    LiquidMetalParams,
    MeshGradientParams,
    MetaballParams,
    PlasticParams,
    SwirlParams,
    VoronoiParams,
    WaveParams,
)
from rune_fx.lib import Fx, Place, Shape


def test_external_struct_update_and_emitted_rust_compile() raises:
    var card = Shape.rounded(10.0, 10.0, 120.0, 80.0, 12.0)
    var fills = List[FillParams]()

    var lm = LiquidMetalParams.rose()
    lm.flow = 0.9
    lm.scale = 80.0
    var lm_fill = FillParams.new(FillStyle.LiquidMetal(lm))
    lm_fill.border = 4.0
    lm_fill.intensity = 0.8
    fills.append(lm_fill^)

    fills.append(FillParams.new(FillStyle.MeshGradient(MeshGradientParams.dusk())))
    fills.append(FillParams.new(FillStyle.Dither(DitherParams.backdrop())))
    fills.append(FillParams.new(FillStyle.GrainGradient(GrainGradientParams.sweep())))
    fills.append(FillParams.new(FillStyle.FlutedGlass(FlutedGlassParams.reeded())))
    fills.append(FillParams.new(FillStyle.Metaballs(MetaballParams.mint())))
    fills.append(FillParams.new(FillStyle.Swirl(SwirlParams.marble())))
    fills.append(FillParams.new(FillStyle.Voronoi(VoronoiParams.stained())))
    fills.append(FillParams.new(FillStyle.Waves(WaveParams.dunes())))
    fills.append(FillParams.new(FillStyle.Halftone(HalftoneParams.print_())))
    fills.append(FillParams.new(FillStyle.Plastic(PlasticParams.glossy())))

    for p in fills:
        var layer = Fx.fill(p.copy()).on(card).with_time(1.0)
        var want = Place.Under
        if p.needs_backdrop():
            want = Place.Over
        assert_true(layer.place == want)
        assert_true(fill_to_rust(p).byte_length() > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
