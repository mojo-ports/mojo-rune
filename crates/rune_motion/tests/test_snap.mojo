# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/snap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan, isnan, isfinite
from std.memory import bitcast
from rune_motion.math import round_away
from rune_motion.snap import *
from rune_motion.value import Rect


def bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def fb(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


def test_stationary_bottom_edge_never_moves() raises:
    var bottom = Float32(200.3)
    var fixed = grid(bottom, 2.0)
    var separate = List[UInt32]()
    for i in range(1000):
        var top = 10.0 + Float32(i) * 0.0137
        var r = snap_rect(Rect.from_edges(0.0, top, 10.0, bottom), 2.0)
        assert_equal(r.y + r.h, fixed)
        var y = grid(top, 2.0)
        var h = grid(bottom - top, 2.0)
        var b = bits(y + h)
        var seen = False
        for k in range(len(separate)):
            if separate[k] == b:
                seen = True
        if not seen:
            separate.append(b)
    assert_true(len(separate) > 1)


def ref_grid(v: Float32, scale: Float32) -> Float32:
    if not isfinite(v):
        return 0.0
    if (not isfinite(scale)) or scale <= 0.0:
        return v
    var q = Float32(64.0) * scale
    var scaled = v * q
    if (not isfinite(q)) or (not isfinite(scaled)):
        return v
    var snapped = round_away(scaled) / q
    return snapped if isfinite(snapped) else v


def test_snap_scale_matches_reference_bit_for_bit() raises:
    var pow2: List[Float32] = [0.5, 1.0, 2.0, 4.0, fb(1 << 23), fb(247 << 23)]
    for i in range(len(pow2)):
        assert_true(SnapScale.new(pow2[i]).is_pow2())
    var non: List[Float32] = [
        1.0520834, 1.25, 1.5, 0.0, -0.0, -1.0, nan[DType.float32](), inf[DType.float32](),
        -inf[DType.float32](), fb(0x00080000), fb(248 << 23), fb(249 << 23),
    ]
    for i in range(len(non)):
        assert_true(not SnapScale.new(non[i]).is_pow2())
    var vals: List[Float32] = [
        nan[DType.float32](), inf[DType.float32](), -inf[DType.float32](), 0.0, -0.0, -1e-20, 1e-20,
        1.17549435e-38, -1.17549435e-38, 0.5 / 64.0, -0.5 / 64.0, 0.3, -0.3, 12.34, 200.3,
        1024.0 + 1.0 / 128.0, 1e7, 1e38, 3.4028235e38, -3.4028235e38,
    ]
    var scales: List[Float32] = [
        nan[DType.float32](), inf[DType.float32](), -inf[DType.float32](), 0.0, -0.0, -1.0, fb(1),
        fb(0x00080000), 2.3e-41, 1.0520834, 1.25, 1.5, 3.4028235e38,
    ]
    for e in range(1, 255):
        scales.append(fb(UInt32(e) << 23))
    for si in range(len(scales)):
        var s = scales[si]
        var snap = SnapScale.new(s)
        var inv_q = snap.inv_q_pow2()
        var inv_s = snap.inv_scale_pow2()
        if snap.is_pow2():
            assert_true(inv_q != 0.0 and inv_s != 0.0)
        else:
            assert_equal(bits(inv_q), UInt32(0))
            assert_equal(bits(inv_s), UInt32(0))
        for vi in range(len(vals)):
            var v = vals[vi]
            assert_equal(bits(snap.grid(v)), bits(ref_grid(v, s)))
            if inv_q != 0.0:
                assert_equal(bits(SnapScale.grid_pow2(v, snap.q(), inv_q)), bits(ref_grid(v, s)))
                if isnan(v):
                    assert_true(isnan(v * inv_s))
                else:
                    assert_equal(bits(v * inv_s), bits(v / s))
        var r = snap.snap_edges(SIMD[DType.float32, 4](0.3, -0.0, 200.3, nan[DType.float32]()))
        var e = Rect.from_edges(ref_grid(0.3, s), ref_grid(-0.0, s), ref_grid(200.3, s), ref_grid(nan[DType.float32](), s))
        for k in range(4):
            assert_equal(bits(r.edges()[k]), bits(e.edges()[k]))
        var raw = snap.snap_edges_raw(SIMD[DType.float32, 4](0.3, -0.0, 200.3, nan[DType.float32]()))
        var rr = Rect.from_edges(raw[0], raw[1], raw[2], raw[3])
        for k in range(4):
            assert_equal(bits(rr.edges()[k]), bits(r.edges()[k]))


def test_grid_idempotent_below_2_pow_22_and_drifts_above() raises:
    var ss: List[Float32] = [1.0, 1.0520834, 1.25, 1.5, 1.75, 2.0]
    for si in range(len(ss)):
        var snap = SnapScale.new(ss[si])
        var q = snap.q()
        assert_true(q > 0.0 and q <= 1.0e30)
        for pass_ in range(2):
            var lo = 0 if pass_ == 0 else 4190000
            var hi = 4096 if pass_ == 0 else 4194304
            for k in range(lo, hi):
                for sign in range(2):
                    var kk = k if sign == 0 else -k
                    var e = Float32(kk) / q
                    if abs(e * q) < 4194304.0:
                        assert_equal(bits(snap.grid(e)), bits(e))
    var snap = SnapScale.new(1.0520834)
    var e = Float32(8380080.0) / snap.q()
    assert_true(bits(snap.grid(e)) != bits(e))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
