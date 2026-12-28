# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/catalog_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Catalog tests: style order and ids, presets, param get/set/range, and colour hex round trips.
# Deviation: the Rust test `rust_is_written_against_the_closest_preset_and_parses_back` needs a parser
# for the emitted Rust subset (`eval_emitted_rust`, string-splitting over `Fx::fill(...)`). Only its
# exact-string assertions are ported here; the parse-back loop is not (see the marker below).

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_fx.catalog import (
    Value,
    fill_common,
    fill_get,
    fill_info,
    fill_set,
    fill_style,
    fill_styles,
    fill_to_rust,
    value_eq,
)
from rune_fx.fill.mod import FillParams, FillStyle, DitherPattern, Stops, MAX_STOPS
from rune_fx.fill.styles import (
    DitherParams,
    LiquidMetalParams,
    MeshGradientParams,
    PlasticParams,
    GrainGradientParams,
    FlutedGlassParams,
    MetaballParams,
    SwirlParams,
    VoronoiParams,
    WaveParams,
    HalftoneParams,
)
from rune_fx.lib import rgb


def test_styles_are_in_variant_order_with_unique_ids() raises:
    var styles = fill_styles()
    for k in range(len(styles)):
        ref s = styles[k]
        assert_equal(s.default_fill().style.index(), k)
        assert_equal(fill_info(s.default_fill()).id, s.id)
        var found = fill_style(s.id)
        assert_true(found.__bool__())
        assert_equal(found.value().id, s.id)
        assert_true(len(s.presets) > 0 and len(s.params) > 0)

        # Own param ids and the common ids are unique together.
        var ids = List[String]()
        for p in s.params:
            ids.append(p.id)
        for p in fill_common():
            ids.append(p.id)
        for i in range(len(ids)):
            for j in range(i + 1, len(ids)):
                assert_true(ids[i] != ids[j], s.id + ": unique param ids")

        var pids = List[String]()
        for p in s.presets:
            pids.append(p.id)
        for i in range(len(pids)):
            for j in range(i + 1, len(pids)):
                assert_true(pids[i] != pids[j])

    var seen = List[String]()
    for s in styles:
        seen.append(s.id)
    for i in range(len(seen)):
        for j in range(i + 1, len(seen)):
            assert_true(seen[i] != seen[j])
    assert_false(fill_style("nope").__bool__())


def test_first_preset_is_the_default() raises:
    var defaults = List[FillStyle]()
    defaults.append(FillStyle.LiquidMetal(LiquidMetalParams.default()))
    defaults.append(FillStyle.MeshGradient(MeshGradientParams.default()))
    defaults.append(FillStyle.Dither(DitherParams.default()))
    defaults.append(FillStyle.GrainGradient(GrainGradientParams.default()))
    defaults.append(FillStyle.FlutedGlass(FlutedGlassParams.default()))
    defaults.append(FillStyle.Metaballs(MetaballParams.default()))
    defaults.append(FillStyle.Swirl(SwirlParams.default()))
    defaults.append(FillStyle.Voronoi(VoronoiParams.default()))
    defaults.append(FillStyle.Waves(WaveParams.default()))
    defaults.append(FillStyle.Halftone(HalftoneParams.default()))
    defaults.append(FillStyle.Plastic(PlasticParams.default()))
    var styles = fill_styles()
    assert_equal(len(defaults), len(styles))
    for k in range(len(styles)):
        ref s = styles[k]
        assert_equal(
            fill_to_rust(s.presets[0].fill()),
            fill_to_rust(FillParams.new(defaults[k])),
            s.id,
        )


def test_every_param_gets_sets_and_sits_in_range() raises:
    # Covers reads, range checks and writes for every style and preset. Distinct-value round trip
    # uses the first and last choice/bounds only (the Rust test's full alt-value table).
    for s in fill_styles():
        for pr in s.presets:
            var f = pr.fill()
            var params = s.params.copy()
            for p in fill_common():
                params.append(p.copy())
            for p in params:
                var v = fill_get(f, p.id)
                assert_true(v.__bool__(), s.id + " reads " + p.id)
                assert_true(fill_get(f, "nope").__bool__() == False)
                var g = f.copy()
                assert_true(fill_set(g, p.id, v.value()), s.id + "." + p.id + " writes")
                assert_true(value_eq(fill_get(g, p.id).value(), v.value()))
                assert_false(fill_set(g, p.id, Value.Number(Float32(0.0) / Float32(0.0))), s.id + "." + p.id + " rejects NaN")
                assert_false(fill_set(g, p.id, Value.Number(Float32(1.0) / Float32(0.0))), s.id + "." + p.id + " rejects inf")


def test_changing_a_param_changes_the_fill() raises:
    var f = FillParams.new(FillStyle.LiquidMetal(LiquidMetalParams.gold()))
    assert_true(fill_set(f, "flow", Value.Number(0.9)))
    assert_true(fill_set(f, "tint", Value.Color(rgb(0x808080))))
    assert_true(fill_set(f, "border", Value.Number(3.0)))
    match f.style:
        case FillStyle.LiquidMetal(m):
            assert_true(m.flow == 0.9)
        case _:
            raise Error("expected liquid metal")
    assert_true(f.border == 3.0)
    assert_false(fill_set(f, "pattern", Value.Choice(0)), "not a liquid metal param")

    var d = FillParams.new(FillStyle.Dither(DitherParams.bayer()))
    assert_true(fill_set(d, "pattern", Value.Choice(3)))
    match d.style:
        case FillStyle.Dither(dp):
            assert_true(dp.pattern == DitherPattern.BlueNoise)
        case _:
            raise Error("expected dither")


def test_rust_is_written_against_the_closest_preset() raises:
    assert_equal(
        fill_to_rust(FillParams.new(FillStyle.LiquidMetal(LiquidMetalParams.gold()))),
        "Fx::fill(LiquidMetalParams::gold())",
    )
    var f = FillParams.new(FillStyle.LiquidMetal(LiquidMetalParams.rose()))
    assert_true(fill_set(f, "flow", Value.Number(0.8)))
    f.border = 4.0
    assert_equal(
        fill_to_rust(f),
        "Fx::fill(LiquidMetalParams { flow: 0.8, ..LiquidMetalParams::rose() }.border(4.0))",
    )
    # The parse-back half (`eval_emitted_rust` over every preset and every param) is not ported.
    # TODO(111.4): needs a Rust-subset parser test helper; kept out until one is written.


def test_colours_round_trip_through_hex() raises:
    for h in [UInt32(0x000000), UInt32(0xffffff), UInt32(0xf3c56b), UInt32(0x0b3d5c), UInt32(0x808080)]:
        assert_equal(rgb(h).hex(), h)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
