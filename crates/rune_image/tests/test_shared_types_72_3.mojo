# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs (byte) and
# crates/rune-image/src/mips/area/horiz.rs. Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared-types check for part 72.3.

The sweep below replays the scratch Rust printer (same LCG, same draw order, same synthetic
decode table `dec[i] = i * 257`). Each line of the printer is `name count fnv1a`; the expected
hashes here are those lines. Equal hashes mean the Mojo kernels match the Rust arithmetic.
"""

from std.testing import assert_equal, assert_true, TestSuite
from rune_image.mips.area.mod import AxisSpan, AxisWeights
from rune_image.shared_types_72_3 import (
    byte,
    horiz_opaque_pixel,
    horiz_opaque_linear_u16,
    horiz_rgba_pixel,
)


@fieldwise_init
struct Lcg(Copyable):
    var s: UInt64

    def next(mut self) -> UInt64:
        self.s = self.s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return self.s >> UInt64(33)


@fieldwise_init
struct Fnv(Copyable):
    var h: UInt64

    def feed(mut self, v: UInt64):
        self.h = self.h ^ v
        self.h = self.h * UInt64(0x100000001B3)


def test_byte_edges() raises:
    assert_equal(Int(byte(Float32(0.5))), 128)
    assert_equal(Int(byte(Float32(-1.0))), 0)
    assert_equal(Int(byte(Float32(2.0))), 255)
    assert_equal(Int(byte(Float32(1.0) / Float32(510.0))), 1)


def test_horiz_kernels_match_rust() raises:
    var dec = List[UInt16]()
    for i in range(256):
        dec.append(UInt16(i * 257))
    var rng = Lcg(12345)
    var h_byte = Fnv(0xCBF29CE484222325)
    var h_op = Fnv(0xCBF29CE484222325)
    var h_lin = Fnv(0xCBF29CE484222325)
    var h_rf = Fnv(0xCBF29CE484222325)
    var h_rt = Fnv(0xCBF29CE484222325)
    var c_byte = 0
    var c_op = 0
    var c_lin = 0
    var c_rf = 0
    var c_rt = 0
    for _ in range(2000):
        var nsrc = 1 + Int(rng.next() % 24)
        var ndst = 1 + Int(rng.next() % 8)
        var spans = List[AxisSpan]()
        var weights = List[Int]()
        for _ in range(ndst):
            var start = Int(rng.next() % UInt64(nsrc))
            var span_len = 1 + Int(rng.next() % UInt64(nsrc - start))
            spans.append(AxisSpan(start, len(weights), span_len))
            for _ in range(span_len):
                weights.append(1 + Int(rng.next() % 65536))
        var xw = AxisWeights(spans^, weights^)
        var rgba = List[SIMD[DType.uint8, 4]]()
        for _ in range(nsrc):
            var r0 = UInt8(rng.next() % 256)
            var g0 = UInt8(rng.next() % 256)
            var b0 = UInt8(rng.next() % 256)
            var a0 = UInt8(rng.next() % 256)
            rgba.append(SIMD[DType.uint8, 4](r0, g0, b0, a0))
        # RGB8 row: same draws as the Rust [u8; 3] view (alpha lane set to 255, unused)
        var rgb = List[SIMD[DType.uint8, 4]]()
        for p in rgba:
            rgb.append(SIMD[DType.uint8, 4](p[0], p[1], p[2], UInt8(255)))
        var lin = List[SIMD[DType.uint16, 4]]()
        for _ in range(nsrc):
            var l0 = UInt16(rng.next() % 65536)
            var l1 = UInt16(rng.next() % 65536)
            var l2 = UInt16(rng.next() % 65536)
            lin.append(SIMD[DType.uint16, 4](l0, l1, l2, UInt16(0)))

        var out_op = List[SIMD[DType.uint32, 4]]()
        for _ in range(ndst):
            out_op.append(SIMD[DType.uint32, 4](0))
        horiz_opaque_pixel(rgb, xw, dec, out_op)
        for o in out_op:
            for lane in range(3):
                h_op.feed(UInt64(o[lane]))
                c_op += 1

        var out_lin = List[SIMD[DType.uint32, 4]]()
        for _ in range(ndst):
            out_lin.append(SIMD[DType.uint32, 4](0))
        horiz_opaque_linear_u16(lin, xw, out_lin)
        for o in out_lin:
            for lane in range(3):
                h_lin.feed(UInt64(o[lane]))
                c_lin += 1

        var out_rf = List[SIMD[DType.uint32, 4]]()
        for _ in range(ndst):
            out_rf.append(SIMD[DType.uint32, 4](0))
        horiz_rgba_pixel[False](rgba, xw, dec, out_rf)
        for o in out_rf:
            for lane in range(4):
                h_rf.feed(UInt64(o[lane]))
                c_rf += 1

        var out_rt = List[SIMD[DType.uint32, 4]]()
        for _ in range(ndst):
            out_rt.append(SIMD[DType.uint32, 4](0))
        horiz_rgba_pixel[True](rgba, xw, dec, out_rt)
        for o in out_rt:
            for lane in range(4):
                h_rt.feed(UInt64(o[lane]))
                c_rt += 1

        for _ in range(8):
            var v = Float32(Int(rng.next() % 1000)) * Float32(0.00137) - Float32(0.2)
            h_byte.feed(UInt64(byte(v)))
            c_byte += 1

    assert_equal(c_byte, 16000)
    assert_equal(h_byte.h, UInt64(0xcf0368019b649139))
    assert_equal(c_op, 27576)
    assert_equal(h_op.h, UInt64(0x17b898373b7a0d96))
    assert_equal(c_lin, 27576)
    assert_equal(h_lin.h, UInt64(0x63385a3be0189947))
    assert_equal(c_rf, 36768)
    assert_equal(h_rf.h, UInt64(0xb8d164cdf288eff5))
    assert_equal(c_rt, 36768)
    assert_equal(h_rt.h, UInt64(0x609f5d415242dde6))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
