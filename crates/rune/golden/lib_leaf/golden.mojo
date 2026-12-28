# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/lib.rs (re-exports)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_rust.rs, through the rune.lib facade."""
from std.math import floor
from rune.lib import Color, hex, oklch, rubber_band, rubber_band_with, rubber_band_clamp, FlingRule, fling_commits, Spring


def q(x: Float32) -> Int:
    return Int(floor(Float64(x) * 1000000.0 + 0.5))


def main():
    var inputs = List[String]()
    inputs.append("#000000")
    inputs.append("#3b63fb")
    inputs.append("#ff880080")
    inputs.append("zz")
    for s in inputs:
        var h = hex(s)
        if h:
            print("hex " + s + " = " + h.value().hex())
        else:
            print("hex " + s + " = none")
    print("oklch = " + oklch(0.7, 0.1, 250.0).hex())
    var ods = List[SIMD[DType.float32, 2]]()
    ods.append(SIMD[DType.float32, 2](0.0, 300.0))
    ods.append(SIMD[DType.float32, 2](40.0, 300.0))
    ods.append(SIMD[DType.float32, 2](-80.0, 200.0))
    for od in ods:
        var o = od[0]
        var d = od[1]
        print("rubber_band " + String(Int(o)) + " " + String(Int(d)) + " = " + String(q(rubber_band(o, d))))
        print("rubber_band_with " + String(Int(o)) + " " + String(Int(d)) + " = " + String(q(rubber_band_with(o, d, 0.55))))
        print("rubber_band_clamp " + String(Int(o)) + " " + String(Int(d)) + " = " + String(q(rubber_band_clamp(o, 0.0, 100.0, d))))
    var rule = FlingRule()
    var tvs = List[SIMD[DType.float32, 2]]()
    tvs.append(SIMD[DType.float32, 2](10.0, 600.0))
    tvs.append(SIMD[DType.float32, 2](200.0, 0.0))
    tvs.append(SIMD[DType.float32, 2](-30.0, -800.0))
    for tv in tvs:
        var t = tv[0]
        var v = tv[1]
        var c = fling_commits(t, v, 300.0, rule)
        print("fling_commits " + String(Int(t)) + " " + String(Int(v)) + " = " + ("true" if c else "false"))
    var s = Spring(0.5, 0.2)
    print("spring omega = " + String(q(s.omega())))
    print("spring zeta = " + String(q(s.zeta())))
