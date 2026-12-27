# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/idct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact 13-bit fixed-point Loeffler/LLM 8x8 integer IDCT (libjpeg `jpeg_idct_islow` order)."""

# Zigzag scan order mapping scan position 0..64 to natural row-major `row * 8 + col`.
comptime ZIGZAG = SIMD[DType.uint8, 64](
    0, 1, 8, 16, 9, 2, 3, 10,
    17, 24, 32, 25, 18, 11, 4, 5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
)


@always_inline
def zz(k: Int) -> Int:
    return Int(ZIGZAG[k])


comptime CONST_BITS: Int32 = 13
comptime PASS1_BITS: Int32 = 2
comptime PASS1_SHIFT: Int32 = 11
comptime PASS2_SHIFT: Int32 = 18

comptime FIX_0_298631336: Int32 = 2446
comptime FIX_0_390180644: Int32 = 3196
comptime FIX_0_541196100: Int32 = 4433
comptime FIX_0_765366865: Int32 = 6270
comptime FIX_0_899976223: Int32 = 7373
comptime FIX_1_175875602: Int32 = 9633
comptime FIX_1_501321110: Int32 = 12299
comptime FIX_1_847759065: Int32 = 15137
comptime FIX_1_961570560: Int32 = 16069
comptime FIX_2_053119869: Int32 = 16819
comptime FIX_2_562915447: Int32 = 20995
comptime FIX_3_072711026: Int32 = 25172


@always_inline
def descale(x: Int32, shift: Int32) -> Int32:
    return (x + (Int32(1) << (shift - 1))) >> shift


@always_inline
def clamp_u8(v: Int32) -> UInt8:
    if v <= 0:
        return 0
    if v >= 255:
        return 255
    return UInt8(v)


def idct_dc_only(dc: Int16, q0: UInt16, mut out: List[UInt8], out_off: Int, stride: Int):
    """DC-only 8x8 block: `descale(dc * q0, 3) + 128` clamped, replicated over the block."""
    var val = clamp_u8(descale(Int32(dc) * Int32(q0), 3) + 128)
    for r in range(8):
        var base = out_off + r * stride
        for c in range(8):
            out[base + c] = val


comptime V = SIMD[DType.int32, 8]


@always_inline
def idct_1d(
    d0: V, d1: V, d2: V, d3: V, d4: V, d5: V, d6: V, d7: V
) -> Tuple[V, V, V, V, V, V, V, V]:
    """The 1-D Loeffler/LLM kernel applied lane-wise: lane `l` of `dK` is element `K` of line `l`."""
    var z1 = (d2 + d6) * V(FIX_0_541196100)
    var tmp2 = z1 + d6 * V(-FIX_1_847759065)
    var tmp3 = z1 + d2 * V(FIX_0_765366865)

    var tmp0 = (d0 + d4) * V(8192)
    var tmp1 = (d0 - d4) * V(8192)

    var tmp10 = tmp0 + tmp3
    var tmp13 = tmp0 - tmp3
    var tmp11 = tmp1 + tmp2
    var tmp12 = tmp1 - tmp2

    var t0 = d7
    var t1 = d5
    var t2 = d3
    var t3 = d1

    var y1 = t0 + t3
    var y2 = t1 + t2
    var y3 = t0 + t2
    var y4 = t1 + t3
    var z5 = (y3 + y4) * V(FIX_1_175875602)

    t0 = t0 * V(FIX_0_298631336)
    t1 = t1 * V(FIX_2_053119869)
    t2 = t2 * V(FIX_3_072711026)
    t3 = t3 * V(FIX_1_501321110)

    y1 = y1 * V(-FIX_0_899976223)
    y2 = y2 * V(-FIX_2_562915447)
    y3 = y3 * V(-FIX_1_961570560) + z5
    y4 = y4 * V(-FIX_0_390180644) + z5

    var o0 = t0 + y1 + y3
    var o1 = t1 + y2 + y4
    var o2 = t2 + y2 + y3
    var o3 = t3 + y1 + y4

    return (tmp10 + o3, tmp11 + o2, tmp12 + o1, tmp13 + o0, tmp13 - o0, tmp12 - o1, tmp11 - o2, tmp10 - o3)


@always_inline
def transpose8(
    a0: V, a1: V, a2: V, a3: V, a4: V, a5: V, a6: V, a7: V
) -> Tuple[V, V, V, V, V, V, V, V]:
    var b0 = a0.shuffle[0, 8, 2, 10, 4, 12, 6, 14](a1)
    var b1 = a0.shuffle[1, 9, 3, 11, 5, 13, 7, 15](a1)
    var b2 = a2.shuffle[0, 8, 2, 10, 4, 12, 6, 14](a3)
    var b3 = a2.shuffle[1, 9, 3, 11, 5, 13, 7, 15](a3)
    var b4 = a4.shuffle[0, 8, 2, 10, 4, 12, 6, 14](a5)
    var b5 = a4.shuffle[1, 9, 3, 11, 5, 13, 7, 15](a5)
    var b6 = a6.shuffle[0, 8, 2, 10, 4, 12, 6, 14](a7)
    var b7 = a6.shuffle[1, 9, 3, 11, 5, 13, 7, 15](a7)
    var c0 = b0.shuffle[0, 1, 8, 9, 4, 5, 12, 13](b2)
    var c2 = b0.shuffle[2, 3, 10, 11, 6, 7, 14, 15](b2)
    var c1 = b1.shuffle[0, 1, 8, 9, 4, 5, 12, 13](b3)
    var c3 = b1.shuffle[2, 3, 10, 11, 6, 7, 14, 15](b3)
    var c4 = b4.shuffle[0, 1, 8, 9, 4, 5, 12, 13](b6)
    var c6 = b4.shuffle[2, 3, 10, 11, 6, 7, 14, 15](b6)
    var c5 = b5.shuffle[0, 1, 8, 9, 4, 5, 12, 13](b7)
    var c7 = b5.shuffle[2, 3, 10, 11, 6, 7, 14, 15](b7)
    return (
        c0.shuffle[0, 1, 2, 3, 8, 9, 10, 11](c4),
        c1.shuffle[0, 1, 2, 3, 8, 9, 10, 11](c5),
        c2.shuffle[0, 1, 2, 3, 8, 9, 10, 11](c6),
        c3.shuffle[0, 1, 2, 3, 8, 9, 10, 11](c7),
        c0.shuffle[4, 5, 6, 7, 12, 13, 14, 15](c4),
        c1.shuffle[4, 5, 6, 7, 12, 13, 14, 15](c5),
        c2.shuffle[4, 5, 6, 7, 12, 13, 14, 15](c6),
        c3.shuffle[4, 5, 6, 7, 12, 13, 14, 15](c7),
    )


@always_inline
def load_dq(coeffs: List[Int16], coff: Int, quant: List[UInt16], row: Int) -> V:
    var c = coeffs.unsafe_ptr().unsafe_load[width=8](coff + row * 8).cast[DType.int32]()
    var q = quant.unsafe_ptr().unsafe_load[width=8](row * 8).cast[DType.int32]()
    return min(max(c * q, V(-2048)), V(2048))


@always_inline
def pass1_out(x: V) -> V:
    return min(max((x + V(1024)) >> V(11), V(-16384)), V(16384))


@always_inline
def pass2_out(x: V) -> SIMD[DType.uint8, 8]:
    return min(max(((x + V(131072)) >> V(18)) + V(128), V(0)), V(255)).cast[DType.uint8]()


def idct_8x8(
    coeffs: List[Int16],
    coff: Int,
    quant: List[UInt16],
    mut out: List[UInt8],
    out_off: Int,
    stride: Int,
    mut ws: List[Int32],
):
    """Dequantizes the natural-order block `coeffs[coff:coff+64]`, runs the IDCT, adds 128 and
    clamps. Pass 1 (columns) is vectorized across the 8 columns, pass 2 (rows) across the 8 rows
    after a transpose; the arithmetic is lane-wise identical to the scalar libjpeg order.
    `ws` is unused (kept for the call signature)."""
    debug_assert(coff + 64 <= len(coeffs) and len(quant) >= 64, "idct_8x8 bounds")
    debug_assert(out_off + 7 * stride + 8 <= len(out), "idct_8x8 output bounds")
    var c = idct_1d(
        load_dq(coeffs, coff, quant, 0), load_dq(coeffs, coff, quant, 1),
        load_dq(coeffs, coff, quant, 2), load_dq(coeffs, coff, quant, 3),
        load_dq(coeffs, coff, quant, 4), load_dq(coeffs, coff, quant, 5),
        load_dq(coeffs, coff, quant, 6), load_dq(coeffs, coff, quant, 7),
    )
    var t = transpose8(
        pass1_out(c[0]), pass1_out(c[1]), pass1_out(c[2]), pass1_out(c[3]),
        pass1_out(c[4]), pass1_out(c[5]), pass1_out(c[6]), pass1_out(c[7]),
    )
    var r = idct_1d(t[0], t[1], t[2], t[3], t[4], t[5], t[6], t[7])
    var o = transpose8(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7])
    var p = out.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin]()
    var base = out_off
    p.unsafe_store(base, pass2_out(o[0]))
    p.unsafe_store(base + stride, pass2_out(o[1]))
    p.unsafe_store(base + 2 * stride, pass2_out(o[2]))
    p.unsafe_store(base + 3 * stride, pass2_out(o[3]))
    p.unsafe_store(base + 4 * stride, pass2_out(o[4]))
    p.unsafe_store(base + 5 * stride, pass2_out(o[5]))
    p.unsafe_store(base + 6 * stride, pass2_out(o[6]))
    p.unsafe_store(base + 7 * stride, pass2_out(o[7]))
