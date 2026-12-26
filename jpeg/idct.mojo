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


@always_inline
def idct_1d(d: SIMD[DType.int32, 8]) -> SIMD[DType.int32, 8]:
    var z2 = d[2]
    var z3 = d[6]
    var z1 = (z2 + z3) * FIX_0_541196100
    var tmp2 = z1 + z3 * (-FIX_1_847759065)
    var tmp3 = z1 + z2 * FIX_0_765366865

    var tmp0 = (d[0] + d[4]) << CONST_BITS
    var tmp1 = (d[0] - d[4]) << CONST_BITS

    var tmp10 = tmp0 + tmp3
    var tmp13 = tmp0 - tmp3
    var tmp11 = tmp1 + tmp2
    var tmp12 = tmp1 - tmp2

    var t0 = d[7]
    var t1 = d[5]
    var t2 = d[3]
    var t3 = d[1]

    var y1 = t0 + t3
    var y2 = t1 + t2
    var y3 = t0 + t2
    var y4 = t1 + t3
    var z5 = (y3 + y4) * FIX_1_175875602

    t0 = t0 * FIX_0_298631336
    t1 = t1 * FIX_2_053119869
    t2 = t2 * FIX_3_072711026
    t3 = t3 * FIX_1_501321110

    y1 = y1 * (-FIX_0_899976223)
    y2 = y2 * (-FIX_2_562915447)
    y3 = y3 * (-FIX_1_961570560) + z5
    y4 = y4 * (-FIX_0_390180644) + z5

    var o0 = t0 + y1 + y3
    var o1 = t1 + y2 + y4
    var o2 = t2 + y2 + y3
    var o3 = t3 + y1 + y4

    return SIMD[DType.int32, 8](
        tmp10 + o3,
        tmp11 + o2,
        tmp12 + o1,
        tmp13 + o0,
        tmp13 - o0,
        tmp12 - o1,
        tmp11 - o2,
        tmp10 - o3,
    )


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
    clamps. `ws` is a 64-entry scratch list."""
    for c in range(8):
        var d0 = min(max(Int32(coeffs[coff + c]) * Int32(quant[c]), -2048), 2048)
        var r1 = coeffs[coff + 8 + c]
        var r2 = coeffs[coff + 16 + c]
        var r3 = coeffs[coff + 24 + c]
        var r4 = coeffs[coff + 32 + c]
        var r5 = coeffs[coff + 40 + c]
        var r6 = coeffs[coff + 48 + c]
        var r7 = coeffs[coff + 56 + c]
        if (r1 | r2 | r3 | r4 | r5 | r6 | r7) == 0:
            var dc_val = d0 << PASS1_BITS
            for r in range(8):
                ws[r * 8 + c] = dc_val
            continue
        var d = SIMD[DType.int32, 8](
            d0,
            min(max(Int32(r1) * Int32(quant[8 + c]), -2048), 2048),
            min(max(Int32(r2) * Int32(quant[16 + c]), -2048), 2048),
            min(max(Int32(r3) * Int32(quant[24 + c]), -2048), 2048),
            min(max(Int32(r4) * Int32(quant[32 + c]), -2048), 2048),
            min(max(Int32(r5) * Int32(quant[40 + c]), -2048), 2048),
            min(max(Int32(r6) * Int32(quant[48 + c]), -2048), 2048),
            min(max(Int32(r7) * Int32(quant[56 + c]), -2048), 2048),
        )
        var col = idct_1d(d)
        for r in range(8):
            ws[r * 8 + c] = min(max(descale(col[r], PASS1_SHIFT), -16384), 16384)

    for r in range(8):
        var i = r * 8
        var w0 = ws[i]
        var base = out_off + r * stride
        if (ws[i + 1] | ws[i + 2] | ws[i + 3] | ws[i + 4] | ws[i + 5] | ws[i + 6] | ws[i + 7]) == 0:
            var dc_val = clamp_u8(descale(w0, PASS1_BITS + 3) + 128)
            for c in range(8):
                out[base + c] = dc_val
            continue
        var row = idct_1d(
            SIMD[DType.int32, 8](
                w0, ws[i + 1], ws[i + 2], ws[i + 3], ws[i + 4], ws[i + 5], ws[i + 6], ws[i + 7]
            )
        )
        for c in range(8):
            out[base + c] = clamp_u8(descale(row[c], PASS2_SHIFT) + 128)
