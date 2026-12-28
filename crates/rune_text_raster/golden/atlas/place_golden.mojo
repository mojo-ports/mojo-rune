# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/place.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print place and RunPlacePlan results as f32 bit patterns, one line per call, for diffing
against the Rust driver. Run from the project root; redirect stdout to a file."""
from std.memory import bitcast
from std.math import nan
from rune_text_raster.outline.mod import V2
from rune_text_raster.atlas.place import place, RunPlacePlan, Placement


def _bits(x: Float32) -> String:
    return String(bitcast[DType.uint32](x))


def _f(p: Placement) -> String:
    return String(_bits(p.fx), " ", _bits(p.fy), " ", p.subpx, " ", p.subpy)


def _b(x: Float32) -> String:
    return _bits(x)


def main() raises:
    var nanv = nan[DType.float32]()
    var ppems: List[Float32] = [-1.0, 0.0, 6.0, 8.3, 8.34, 10.0, 11.1, 11.12, 13.0, 16.66,
                                16.67, 20.0, 33.33, 33.34, 48.0, nanv]
    var scales: List[Float32] = [1.0, 1.1, 1.25, 1.3333334, 1.5, 1.75, 2.0]
    var glides: List[V2] = [V2(0.0, 0.0), V2(-0.0, -0.0), V2(-0.05, -0.05), V2(0.125, -0.125),
                            V2(-0.25, 0.25), V2(0.375, -0.375), V2(-0.5, 0.5)]
    var baselines: List[Float32] = [-1024.0, -0.0, 0.0, 16.0]
    var y_offsets: List[Float32] = [0.0, -0.0, 0.25, -0.25, 0.5, -0.5, 3.0, -3.5]
    var key_xs: List[Float32] = [-300000.25, -353.00390625, -1.0 / 3.0, -1.0 / 5.0, -1.0 / 256.0,
                                 -0.0, 0.0, 1.0 / 256.0, 1.0 / 5.0, 1.0 / 3.0, 0.5, 0.999,
                                 353.0 - 1.0 / 256.0, 262144.25, 300000.25, 1.0e7]
    for skia in [False, True]:
        var s = String(1 if skia else 0)
        for pb in ppems:
            for scale in scales:
                var ppem = pb * scale
                for glide in glides:
                    for baseline in baselines:
                        var plan = RunPlacePlan.new(baseline, ppem, glide, skia)
                        for x in key_xs:
                            var at = V2(x, baseline)
                            print("A", s, _b(ppem), _b(glide[0]), _b(glide[1]), _b(baseline), _b(x), "|",
                                  _f(place(at, ppem, glide, skia)), "|", _f(plan.place(at)), "|",
                                  _f(plan.place_baseline(x)))
    for skia in [False, True]:
        var s = String(1 if skia else 0)
        for ppem in [Float32(6.0), 10.0, 14.0, 20.0, 40.0]:
            for glide in [V2(0.0, 0.0), V2(-0.05, -0.05), V2(0.25, -0.375)]:
                var plan = RunPlacePlan.new(Float32(16.0), ppem, glide, skia)
                for i in range(-512, 513):
                    var x = Float32(i) / 256.0
                    var at = V2(x, 16.0)
                    print("D", s, _b(ppem), _b(glide[0]), _b(glide[1]), _b(Float32(16.0)), _b(x), "|",
                          _f(place(at, ppem, glide, skia)), "|", _f(plan.place(at)), "|",
                          _f(plan.place_baseline(x)))
    for skia in [False, True]:
        var s = String(1 if skia else 0)
        for baseline in baselines:
            for glide in glides:
                var plan = RunPlacePlan.new(baseline, 14.0, glide, skia)
                for dy in y_offsets:
                    for x in [Float32(-1.25), -0.0, 0.0, 1.0 / 3.0, 12.75]:
                        var at = V2(x, baseline + dy)
                        print("Y", s, _b(baseline), _b(glide[0]), _b(glide[1]), _b(dy), _b(x), "|",
                              _f(plan.place(at)), "|", _f(place(at, 14.0, glide, skia)))
    for skia in [False, True]:
        var s = String(1 if skia else 0)
        var plan = RunPlacePlan.new(nanv, 14.0, V2(0.0, 0.0), skia)
        print("N", s, "|", _f(plan.place(V2(1.25, 16.0))), "|",
              _f(place(V2(1.25, 16.0), 14.0, V2(0.0, 0.0), skia)))
        print("NY", s, "|", _f(plan.place(V2(1.25, nanv))))
