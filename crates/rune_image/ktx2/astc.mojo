# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/ktx2/astc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure software ASTC 2D LDR block decoder (Khronos ASTC Data Format Specification).

Deviations (Mojo 1.3 has no fixed arrays here and no closures):
- Rust `[[u8; 4]; N]` texel and endpoint arrays are `List[SIMD[...]]` of RGBA lanes; RGBA
  endpoints use `SIMD[DType.int64, 4]`, texels use `SIMD[DType.uint8, 4]`.
- Rust `&[u8; 16]` block arguments are a `List[UInt8]` plus a byte offset `base`.
- Rust `u64::reverse_bits` is `reverse_u64`, a bit loop.
- Rust `usize::MAX` (no dual-plane colour component) is the sentinel `-1`.
- Rust `as u8` casts are masked with `& 0xFF`.
- Errors are raised as `Error("ImageError(...)")`, the convention in `rune_image.blocks`.
"""

from rune_image.blocks import checked_rgba_bytes


comptime ERROR_RGBA = SIMD[DType.uint8, 4](255, 0, 255, 255)
comptime ERROR_RGBA_I64 = SIMD[DType.int64, 4](255, 0, 255, 255)


def s4(a: Int, b: Int, c: Int, d: Int) -> SIMD[DType.int64, 4]:
    """RGBA endpoint lanes from `Int` values."""
    return SIMD[DType.int64, 4](Int64(a), Int64(b), Int64(c), Int64(d))

# BISE range descriptor `(trits, quints, bits)` for ranges 0..21, padded to 32 lanes.
comptime BISE_TRITS = SIMD[DType.int64, 32](0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
comptime BISE_QUINTS = SIMD[DType.int64, 32](0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
comptime BISE_BITS = SIMD[DType.int64, 32](1, 0, 2, 0, 1, 3, 1, 2, 4, 2, 3, 5, 3, 4, 6, 4, 5, 7, 5, 6, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)


def get_bits(lo: UInt64, hi: UInt64, start: Int, length: Int) -> Int:
    """Rust `get_bits`: `length` bits (0..32) of the 128-bit value `hi:lo` starting at `start`."""
    if length == 0:
        return 0
    var mask = (UInt64(1) << UInt64(length)) - 1
    var val: UInt64
    if start + length <= 64:
        val = (lo >> UInt64(start)) & mask
    elif start >= 64:
        val = (hi >> UInt64(start - 64)) & mask
    else:
        val = ((lo >> UInt64(start)) | (hi << UInt64(64 - start))) & mask
    return Int(val)


def read_u64_le(block: List[UInt8], at: Int) -> UInt64:
    """Rust `u64::from_le_bytes(block[at..at + 8])`."""
    var v: UInt64 = 0
    for i in range(8):
        v = v | (UInt64(block[at + i]) << UInt64(8 * i))
    return v


def reverse_u64(v: UInt64) -> UInt64:
    """Rust `u64::reverse_bits`."""
    var x = v
    var r: UInt64 = 0
    for _ in range(64):
        r = (r << 1) | (x & 1)
        x = x >> 1
    return r


def bise_bit_count(count: Int, range_idx: Int) -> Int:
    var t = Int(BISE_TRITS[range_idx])
    var q = Int(BISE_QUINTS[range_idx])
    var b = Int(BISE_BITS[range_idx])
    var t_bits = (count * 8 + 4) // 5 if t != 0 else 0
    var q_bits = (count * 7 + 2) // 3 if q != 0 else 0
    return t_bits + q_bits + count * b


def decode_trit_block(t: Int) -> SIMD[DType.int64, 8]:
    """Five trits (lanes 0..5) from a 7-bit trit block."""
    var c: Int
    var t4: Int
    var t3: Int
    if ((t >> 2) & 7) == 7:
        c = (((t >> 5) & 7) << 2) | (t & 3)
        t4 = 2
        t3 = 2
    else:
        c = t & 0x1F
        if ((t >> 5) & 3) == 3:
            t4 = 2
            t3 = (t >> 7) & 1
        else:
            t4 = (t >> 7) & 1
            t3 = (t >> 5) & 3
    var t2: Int
    var t1: Int
    var t0: Int
    if (c & 3) == 3:
        var b3 = (c >> 3) & 1
        var b2 = (c >> 2) & 1
        t2 = 2
        t1 = (c >> 4) & 1
        t0 = (b3 << 1) | (b2 & (b3 ^ 1))
    elif ((c >> 2) & 3) == 3:
        t2 = 2
        t1 = 2
        t0 = c & 3
    else:
        t2 = (c >> 4) & 1
        t1 = (c >> 2) & 3
        t0 = c & 3
    return SIMD[DType.int64, 8](Int64(t0), Int64(t1), Int64(t2), Int64(t3), Int64(t4), 0, 0, 0)


def decode_quint_block(q: Int) -> SIMD[DType.int64, 4]:
    """Three quints (lanes 0..2) from a 7-bit quint block."""
    if ((q >> 1) & 3) == 3 and ((q >> 5) & 3) == 0:
        var b0 = q & 1
        var m2 = (b0 << 2) | ((((q >> 4) & 1) & (b0 ^ 1)) << 1) | (((q >> 3) & 1) & (b0 ^ 1))
        return s4(4, 4, m2, 0)
    var m2: Int
    var c: Int
    if ((q >> 1) & 3) == 3:
        m2 = 4
        c = (((q >> 3) & 3) << 3) | (((~(q >> 5)) & 3) << 1) | (q & 1)
    else:
        m2 = (q >> 5) & 3
        c = q & 0x1F
    var m1: Int
    var m0: Int
    if (c & 7) == 5:
        m1 = 4
        m0 = (c >> 3) & 3
    else:
        m1 = (c >> 3) & 3
        m0 = c & 7
    return s4(m0, m1, m2, 0)


def decode_bise(
    lo: UInt64, hi: UInt64, start_bit: Int, count: Int, range_idx: Int, mut out: List[Int]
):
    """Decodes `count` BISE integers in `range_idx` starting at `start_bit` into `out[0..count]`."""
    var t = Int(BISE_TRITS[range_idx])
    var q = Int(BISE_QUINTS[range_idx])
    var b = Int(BISE_BITS[range_idx])
    var pos = start_bit
    if t != 0:
        var i = 0
        while i < count:
            var rem = count - i
            var low = List[Int](length=5, fill=0)
            var tb = 0
            low[0] = get_bits(lo, hi, pos, b)
            pos += b
            tb |= get_bits(lo, hi, pos, 2)
            pos += 2
            if rem > 1:
                low[1] = get_bits(lo, hi, pos, b)
                pos += b
                tb |= get_bits(lo, hi, pos, 2) << 2
                pos += 2
            if rem > 2:
                low[2] = get_bits(lo, hi, pos, b)
                pos += b
                tb |= get_bits(lo, hi, pos, 1) << 4
                pos += 1
            if rem > 3:
                low[3] = get_bits(lo, hi, pos, b)
                pos += b
                tb |= get_bits(lo, hi, pos, 2) << 5
                pos += 2
            if rem > 4:
                low[4] = get_bits(lo, hi, pos, b)
                pos += b
                tb |= get_bits(lo, hi, pos, 1) << 7
                pos += 1
            var trits = decode_trit_block(tb)
            for k in range(min(rem, 5)):
                out[i + k] = (Int(trits[k]) << b) | low[k]
            i += 5
    elif q != 0:
        var i = 0
        while i < count:
            var rem = count - i
            var low = List[Int](length=3, fill=0)
            var qb = 0
            low[0] = get_bits(lo, hi, pos, b)
            pos += b
            qb |= get_bits(lo, hi, pos, 3)
            pos += 3
            if rem > 1:
                low[1] = get_bits(lo, hi, pos, b)
                pos += b
                qb |= get_bits(lo, hi, pos, 2) << 3
                pos += 2
            if rem > 2:
                low[2] = get_bits(lo, hi, pos, b)
                pos += b
                qb |= get_bits(lo, hi, pos, 2) << 5
                pos += 2
            var quints = decode_quint_block(qb)
            for k in range(min(rem, 3)):
                out[i + k] = (Int(quints[k]) << b) | low[k]
            i += 3
    else:
        for i in range(count):
            out[i] = get_bits(lo, hi, pos, b)
            pos += b


def bit(v: Int, i: Int) -> Int:
    return (v >> i) & 1


def unquantize_weight(range_idx: Int, val: Int) -> Int:
    var v = val
    var u: Int
    if range_idx == 0:
        return 64 if v != 0 else 0
    elif range_idx == 1:
        return (v * 32) & 0xFF
    elif range_idx == 2:
        u = v * 21
    elif range_idx == 3:
        return (v * 16) & 0xFF
    elif range_idx == 4:
        var a = 0x7F if (v & 1) != 0 else 0
        var t = ((v >> 1) * 50) ^ a
        u = (a & 0x20) | (t >> 2)
    elif range_idx == 5:
        u = (v << 3) | v
    elif range_idx == 6:
        var a = 0x7F if (v & 1) != 0 else 0
        var t = ((v >> 1) * 28) ^ a
        u = (a & 0x20) | (t >> 2)
    elif range_idx == 7:
        var a = 0x7F if (v & 1) != 0 else 0
        var b1 = bit(v, 1)
        var b = (b1 << 6) | (b1 << 2) | b1
        var t = ((v >> 2) * 23 + b) ^ a
        u = (a & 0x20) | (t >> 2)
    elif range_idx == 8:
        u = (v << 2) | (v >> 2)
    elif range_idx == 9:
        var a = 0x7F if (v & 1) != 0 else 0
        var b1 = bit(v, 1)
        var b = (b1 << 6) | (b1 << 1)
        var t = ((v >> 2) * 13 + b) ^ a
        u = (a & 0x20) | (t >> 2)
    elif range_idx == 10:
        var a = 0x7F if (v & 1) != 0 else 0
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        var b = (b2 << 6) | (b1 << 5) | (b2 << 1) | b1
        var t = ((v >> 3) * 11 + b) ^ a
        u = (a & 0x20) | (t >> 2)
    else:
        u = (v << 1) | (v >> 4)
    var r = u + 1 if u > 32 else u
    return r & 0xFF


def unquantize_color(range_idx: Int, val: Int) -> Int:
    var v = val
    if range_idx == 5:
        return ((v << 5) | (v << 2) | (v >> 1)) & 0xFF
    elif range_idx == 8:
        return ((v << 4) | v) & 0xFF
    elif range_idx == 11:
        return ((v << 3) | (v >> 2)) & 0xFF
    elif range_idx == 14:
        return ((v << 2) | (v >> 4)) & 0xFF
    elif range_idx == 17:
        return ((v << 1) | (v >> 6)) & 0xFF
    elif range_idx == 20:
        return v & 0xFF
    var a = 0x1FF if (v & 1) != 0 else 0
    var b: Int
    var c: Int
    var d: Int
    if range_idx == 4:
        b = 0
        c = 204
        d = v >> 1
    elif range_idx == 6:
        b = 0
        c = 113
        d = v >> 1
    elif range_idx == 7:
        var b1 = bit(v, 1)
        b = (b1 << 8) | (b1 << 4) | (b1 << 2) | (b1 << 1)
        c = 93
        d = v >> 2
    elif range_idx == 9:
        var b1 = bit(v, 1)
        b = (b1 << 8) | (b1 << 3) | (b1 << 2)
        c = 54
        d = v >> 2
    elif range_idx == 10:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        b = (b2 << 8) | (b1 << 7) | (b2 << 3) | (b1 << 2) | (b2 << 1) | b1
        c = 44
        d = v >> 3
    elif range_idx == 12:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        b = (b2 << 8) | (b1 << 7) | (b2 << 2) | (b1 << 1) | b2
        c = 26
        d = v >> 3
    elif range_idx == 13:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        var b3 = bit(v, 3)
        b = (b3 << 8) | (b2 << 7) | (b1 << 6) | (b3 << 2) | (b2 << 1) | b1
        c = 22
        d = v >> 4
    elif range_idx == 15:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        var b3 = bit(v, 3)
        b = (b3 << 8) | (b2 << 7) | (b1 << 6) | (b3 << 1) | b2
        c = 13
        d = v >> 4
    elif range_idx == 16:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        var b3 = bit(v, 3)
        var b4 = bit(v, 4)
        b = (b4 << 8) | (b3 << 7) | (b2 << 6) | (b1 << 5) | (b4 << 1) | b3
        c = 11
        d = v >> 5
    elif range_idx == 18:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        var b3 = bit(v, 3)
        var b4 = bit(v, 4)
        b = (b4 << 8) | (b3 << 7) | (b2 << 6) | (b1 << 5) | b4
        c = 6
        d = v >> 5
    else:
        var b1 = bit(v, 1)
        var b2 = bit(v, 2)
        var b3 = bit(v, 3)
        var b4 = bit(v, 4)
        var b5 = bit(v, 5)
        b = (b5 << 8) | (b4 << 7) | (b3 << 6) | (b2 << 5) | (b1 << 4) | b5
        c = 5
        d = v >> 6
    var t = (d * c + b) ^ a
    return ((a & 0x80) | (t >> 2)) & 0xFF


struct BlockMode(Copyable, Movable):
    """Rust `BlockMode`. `valid` is False where Rust returns `None`."""

    var grid_w: Int
    var grid_h: Int
    var weight_range: Int
    var dual_plane: Bool
    var valid: Bool

    def __init__(out self, grid_w: Int, grid_h: Int, weight_range: Int, dual_plane: Bool, valid: Bool):
        self.grid_w = grid_w
        self.grid_h = grid_h
        self.weight_range = weight_range
        self.dual_plane = dual_plane
        self.valid = valid


def decode_block_mode(m: Int) -> BlockMode:
    if (m & 0xF) == 0:
        return BlockMode(0, 0, 0, False, False)
    var a = (m >> 5) & 3
    var grid_w: Int
    var grid_h: Int
    var r: Int
    var h: Bool
    var dual: Bool
    if (m & 3) == 0:
        r = (((m >> 2) & 3) << 1) | ((m >> 4) & 1)
        if r < 2:
            return BlockMode(0, 0, 0, False, False)
        dual = ((m >> 10) & 1) != 0
        var h_bit = ((m >> 9) & 1) != 0
        var sel = (m >> 7) & 3
        if sel == 0:
            grid_w = 12
            grid_h = a + 2
            h = h_bit
        elif sel == 1:
            grid_w = a + 2
            grid_h = 12
            h = h_bit
        elif sel == 2:
            var b = (m >> 9) & 3
            grid_w = a + 6
            grid_h = b + 6
            h = False
            dual = False
        else:
            var sub = (m >> 5) & 3
            if sub == 0:
                grid_w = 6
                grid_h = 10
                h = h_bit
            elif sub == 1:
                grid_w = 10
                grid_h = 6
                h = h_bit
            else:
                return BlockMode(0, 0, 0, False, False)
    else:
        r = ((m & 3) << 1) | ((m >> 4) & 1)
        dual = ((m >> 10) & 1) != 0
        var h_bit = ((m >> 9) & 1) != 0
        var b = (m >> 7) & 3
        var sub = (m >> 2) & 3
        h = h_bit
        if sub == 0:
            grid_w = b + 4
            grid_h = a + 2
        elif sub == 1:
            grid_w = b + 8
            grid_h = a + 2
        elif sub == 2:
            grid_w = a + 2
            grid_h = b + 8
        else:
            var b7 = (m >> 7) & 1
            if ((m >> 8) & 1) == 0:
                grid_w = a + 2
                grid_h = b7 + 6
            else:
                grid_w = b7 + 2
                grid_h = a + 2
    var weight_range = (r - 2) + (6 if h else 0)
    return BlockMode(grid_w, grid_h, weight_range, dual, True)


def hash52(p_in: UInt32) -> UInt32:
    var p = p_in
    p = p ^ (p >> 15)
    p = p - (p << 17)
    p = p + (p << 7)
    p = p + (p << 4)
    p = p ^ (p >> 5)
    p = p + (p << 16)
    p = p ^ (p >> 7)
    p = p ^ (p >> 3)
    p = p ^ (p << 6)
    p = p ^ (p >> 17)
    return p


def select_partition(seed: Int, x_in: Int, y_in: Int, part_count: Int, small_block: Bool) -> Int:
    var x = x_in
    var y = y_in
    if small_block:
        x = x << 1
        y = y << 1
    var s = seed + 1024 * (part_count - 1)
    var rnum = Int(hash52(UInt32(s)))
    var s1 = rnum & 0xF
    var s2 = (rnum >> 4) & 0xF
    var s3 = (rnum >> 8) & 0xF
    var s4 = (rnum >> 12) & 0xF
    var s5 = (rnum >> 16) & 0xF
    var s6 = (rnum >> 20) & 0xF
    var s7 = (rnum >> 24) & 0xF
    var s8 = (rnum >> 28) & 0xF

    s1 = s1 * s1
    s2 = s2 * s2
    s3 = s3 * s3
    s4 = s4 * s4
    s5 = s5 * s5
    s6 = s6 * s6
    s7 = s7 * s7
    s8 = s8 * s8

    var sh1: Int
    var sh2: Int
    if (s & 1) != 0:
        sh1 = 4 if (s & 2) != 0 else 5
        sh2 = 6 if part_count == 3 else 5
    else:
        sh1 = 6 if part_count == 3 else 5
        sh2 = 4 if (s & 2) != 0 else 5
    s1 = s1 >> sh1
    s2 = s2 >> sh2
    s3 = s3 >> sh1
    s4 = s4 >> sh2
    s5 = s5 >> sh1
    s6 = s6 >> sh2
    s7 = s7 >> sh1
    s8 = s8 >> sh2

    var a = (s1 * x + s2 * y + (rnum >> 14)) & 0x3F
    var b = (s3 * x + s4 * y + (rnum >> 10)) & 0x3F
    var c = (s5 * x + s6 * y + (rnum >> 6)) & 0x3F if part_count >= 3 else 0
    var d = (s7 * x + s8 * y + (rnum >> 2)) & 0x3F if part_count >= 4 else 0
    if a >= b and a >= c and a >= d:
        return 0
    if b >= c and b >= d:
        return 1
    if c >= d:
        return 2
    return 3


def bit_transfer_signed(mut a: Int, mut b: Int):
    b = b >> 1
    b = b | (a & 0x80)
    a = a >> 1
    a = a & 0x3F
    if (a & 0x20) != 0:
        a = a - 0x40


def clamp_u8(v: Int) -> Int:
    return min(max(v, 0), 255)


def blue_contract(r: Int, g: Int, b: Int, a: Int) -> SIMD[DType.int64, 4]:
    return s4(
        clamp_u8((r + b) >> 1), clamp_u8((g + b) >> 1), clamp_u8(b), clamp_u8(a)
    )


def decode_endpoints(cem: Int, v: List[Int]) -> Tuple[SIMD[DType.int64, 4], SIMD[DType.int64, 4]]:
    """Rust `decode_endpoints`: colour endpoint pair for `cem` from its unquantised values `v`."""
    if cem == 0:
        var v0 = v[0]
        var v1 = v[1]
        return (
            s4(v0, v0, v0, 255),
            s4(v1, v1, v1, 255),
        )
    if cem == 1:
        var l0 = (v[0] >> 2) | (v[1] & 0xC0)
        var l1 = min(l0 + (v[1] & 0x3F), 255)
        return (
            s4(l0, l0, l0, 255),
            s4(l1, l1, l1, 255),
        )
    if cem == 4:
        return (
            s4(v[0], v[0], v[0], v[2]),
            s4(v[1], v[1], v[1], v[3]),
        )
    if cem == 5:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        bit_transfer_signed(v1, v0)
        bit_transfer_signed(v3, v2)
        return (
            s4(clamp_u8(v0), clamp_u8(v0), clamp_u8(v0), clamp_u8(v2)),
            s4(
                clamp_u8(v0 + v1), clamp_u8(v0 + v1), clamp_u8(v0 + v1), clamp_u8(v2 + v3)
            ),
        )
    if cem == 6:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        return (
            s4(
                clamp_u8((v0 * v3) >> 8), clamp_u8((v1 * v3) >> 8), clamp_u8((v2 * v3) >> 8), 255
            ),
            s4(v0, v1, v2, 255),
        )
    if cem == 8:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        var v4 = v[4]
        var v5 = v[5]
        if v1 + v3 + v5 >= v0 + v2 + v4:
            return (
                s4(v0, v2, v4, 255),
                s4(v1, v3, v5, 255),
            )
        return (blue_contract(v1, v3, v5, 255), blue_contract(v0, v2, v4, 255))
    if cem == 9:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        var v4 = v[4]
        var v5 = v[5]
        bit_transfer_signed(v1, v0)
        bit_transfer_signed(v3, v2)
        bit_transfer_signed(v5, v4)
        if v1 + v3 + v5 >= 0:
            return (
                s4(clamp_u8(v0), clamp_u8(v2), clamp_u8(v4), 255),
                s4(
                    clamp_u8(v0 + v1), clamp_u8(v2 + v3), clamp_u8(v4 + v5), 255
                ),
            )
        return (
            blue_contract(v0 + v1, v2 + v3, v4 + v5, 255),
            blue_contract(v0, v2, v4, 255),
        )
    if cem == 10:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        var v4 = v[4]
        var v5 = v[5]
        return (
            s4(
                clamp_u8((v0 * v3) >> 8), clamp_u8((v1 * v3) >> 8), clamp_u8((v2 * v3) >> 8), v4
            ),
            s4(v0, v1, v2, v5),
        )
    if cem == 12:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        var v4 = v[4]
        var v5 = v[5]
        var v6 = v[6]
        var v7 = v[7]
        if v1 + v3 + v5 >= v0 + v2 + v4:
            return (
                s4(v0, v2, v4, v6),
                s4(v1, v3, v5, v7),
            )
        return (blue_contract(v1, v3, v5, v7), blue_contract(v0, v2, v4, v6))
    if cem == 13:
        var v0 = v[0]
        var v1 = v[1]
        var v2 = v[2]
        var v3 = v[3]
        var v4 = v[4]
        var v5 = v[5]
        var v6 = v[6]
        var v7 = v[7]
        bit_transfer_signed(v1, v0)
        bit_transfer_signed(v3, v2)
        bit_transfer_signed(v5, v4)
        bit_transfer_signed(v7, v6)
        if v1 + v3 + v5 >= 0:
            return (
                s4(clamp_u8(v0), clamp_u8(v2), clamp_u8(v4), clamp_u8(v6)),
                s4(
                    clamp_u8(v0 + v1),
                    clamp_u8(v2 + v3),
                    clamp_u8(v4 + v5),
                    clamp_u8(v6 + v7),
                ),
            )
        return (
            blue_contract(v0 + v1, v2 + v3, v4 + v5, v6 + v7),
            blue_contract(v0, v2, v4, v6),
        )
    return (ERROR_RGBA_I64, ERROR_RGBA_I64)


def interpolate_channel(e0: Int, e1: Int, w: Int, is_srgb_rgb: Bool) -> Int:
    if is_srgb_rgb:
        var c0 = (e0 << 8) | 0x80
        var c1 = (e1 << 8) | 0x80
        var c = (c0 * (64 - w) + c1 * w + 32) >> 6
        return (c >> 8) & 0xFF
    var c0 = (e0 << 8) | e0
    var c1 = (e1 << 8) | e1
    var c = (c0 * (64 - w) + c1 * w + 32) >> 6
    return ((c * 255 + 32768) >> 16) & 0xFF


def fill_block_error(mut out: List[SIMD[DType.uint8, 4]], count: Int):
    for i in range(count):
        out[i] = ERROR_RGBA


def decode_block(
    block: List[UInt8],
    base: Int,
    bw: Int,
    bh: Int,
    srgb: Bool,
    mut out: List[SIMD[DType.uint8, 4]],
):
    """Decodes the 16 bytes at `block[base..base + 16]` of footprint `bw x bh` into `out[0..bw*bh]`."""
    var texel_count = bw * bh
    var lo = read_u64_le(block, base)
    var hi = read_u64_le(block, base + 8)

    # Void-extent constant colour block (bits 0..9 == 0x1FC, bit 9 == 0 for 2D, bits 10..12 == 3).
    if (lo & 0x1FF) == 0x1FC:
        if ((lo >> 9) & 1) != 0 or ((lo >> 10) & 3) != 3:
            fill_block_error(out, texel_count)
            return
        var min_s = Int((lo >> 12) & 0x1FFF)
        var max_s = Int((lo >> 25) & 0x1FFF)
        var min_t = Int((lo >> 38) & 0x1FFF)
        var max_t = Int((lo >> 51) & 0x1FFF)
        var all_ones = min_s == 0x1FFF and max_s == 0x1FFF and min_t == 0x1FFF and max_t == 0x1FFF
        if not all_ones and (min_s >= max_s or min_t >= max_t):
            fill_block_error(out, texel_count)
            return
        var r = Int(block[base + 8]) | (Int(block[base + 9]) << 8)
        var g = Int(block[base + 10]) | (Int(block[base + 11]) << 8)
        var b = Int(block[base + 12]) | (Int(block[base + 13]) << 8)
        var a = Int(block[base + 14]) | (Int(block[base + 15]) << 8)
        var ra: Int
        var ga: Int
        var ba: Int
        var aa = ((a * 255 + 32768) >> 16) & 0xFF
        if srgb:
            ra = (r >> 8) & 0xFF
            ga = (g >> 8) & 0xFF
            ba = (b >> 8) & 0xFF
        else:
            ra = ((r * 255 + 32768) >> 16) & 0xFF
            ga = ((g * 255 + 32768) >> 16) & 0xFF
            ba = ((b * 255 + 32768) >> 16) & 0xFF
        var rgba = SIMD[DType.uint8, 4](UInt8(ra), UInt8(ga), UInt8(ba), UInt8(aa))
        for i in range(texel_count):
            out[i] = rgba
        return

    var mode = decode_block_mode(Int(lo & 0x7FF))
    if not mode.valid:
        fill_block_error(out, texel_count)
        return
    if mode.grid_w > bw or mode.grid_h > bh:
        fill_block_error(out, texel_count)
        return
    var planes = 2 if mode.dual_plane else 1
    var num_weights = mode.grid_w * mode.grid_h * planes
    if num_weights > 64:
        fill_block_error(out, texel_count)
        return
    var weight_bits = bise_bit_count(num_weights, mode.weight_range)
    if weight_bits < 24 or weight_bits > 96:
        fill_block_error(out, texel_count)
        return

    var part_count = Int((lo >> 11) & 3) + 1
    if part_count == 4 and mode.dual_plane:
        fill_block_error(out, texel_count)
        return

    var cems = List[Int](length=4, fill=0)
    var part_seed = 0
    var color_start = 17
    var extra_config_bits = 0
    if part_count == 1:
        cems[0] = get_bits(lo, hi, 13, 4)
    else:
        var seed = get_bits(lo, hi, 13, 10)
        var cem_hdr = get_bits(lo, hi, 23, 6)
        part_seed = seed
        color_start = 29
        if (cem_hdr & 3) == 0:
            var shared = cem_hdr >> 2
            for p in range(part_count):
                cems[p] = shared
        else:
            var base_class = (cem_hdr & 3) - 1
            var extra_bits = 3 * part_count - 4
            var extra_start = 128 - weight_bits - extra_bits
            var extra = get_bits(lo, hi, extra_start, extra_bits)
            var combined = (cem_hdr >> 2) | (extra << 4)
            var classes = List[Int](length=4, fill=0)
            for p in range(part_count):
                classes[p] = base_class + ((combined >> p) & 1)
            var bit_off = part_count
            for p in range(part_count):
                var low2 = (combined >> bit_off) & 3
                bit_off += 2
                cems[p] = (classes[p] << 2) | low2
            extra_config_bits = extra_bits

    var ccs = -1
    if mode.dual_plane:
        var ccs_bit = 128 - weight_bits - extra_config_bits - 2
        ccs = get_bits(lo, hi, ccs_bit, 2)

    var color_val_count = 0
    for p in range(part_count):
        color_val_count += ((cems[p] >> 2) + 1) * 2
    if color_val_count > 18:
        fill_block_error(out, texel_count)
        return

    var config_end = 128 - (weight_bits + extra_config_bits + (2 if mode.dual_plane else 0))
    if config_end < 0:
        config_end = 0
    if config_end <= color_start:
        fill_block_error(out, texel_count)
        return
    var avail_color_bits = config_end - color_start
    var color_range = -1
    var r = 20
    while r >= 4:
        if bise_bit_count(color_val_count, r) <= avail_color_bits:
            color_range = r
            break
        r -= 1
    if color_range < 0:
        fill_block_error(out, texel_count)
        return

    # Decode colour endpoints.
    var raw_colors = List[Int](length=18, fill=0)
    decode_bise(lo, hi, color_start, color_val_count, color_range, raw_colors)
    for i in range(color_val_count):
        raw_colors[i] = unquantize_color(color_range, raw_colors[i])
    var ep0 = List[SIMD[DType.int64, 4]](length=4, fill=SIMD[DType.int64, 4](0))
    var ep1 = List[SIMD[DType.int64, 4]](length=4, fill=SIMD[DType.int64, 4](0))
    var off = 0
    for p in range(part_count):
        var n = ((cems[p] >> 2) + 1) * 2
        var sl = List[Int](length=n, fill=0)
        for i in range(n):
            sl[i] = raw_colors[off + i]
        var pair = decode_endpoints(cems[p], sl)
        ep0[p] = pair[0]
        ep1[p] = pair[1]
        off += n

    # Decode bit-reversed weights starting at bit 127 downwards.
    var rlo = reverse_u64(hi)
    var rhi = reverse_u64(lo)
    var raw_weights = List[Int](length=64, fill=0)
    decode_bise(rlo, rhi, 0, num_weights, mode.weight_range, raw_weights)
    for i in range(num_weights):
        raw_weights[i] = unquantize_weight(mode.weight_range, raw_weights[i])

    # Weight grid infill (or direct copy when grid == block footprint).
    var gw = mode.grid_w
    var gh = mode.grid_h
    var ds = (1024 + bw // 2) // (bw - 1)
    var dt = (1024 + bh // 2) // (bh - 1)
    var small_block = texel_count < 31

    for y in range(bh):
        for x in range(bw):
            var w0: Int
            var w1: Int
            if gw == bw and gh == bh:
                var idx = (y * gw + x) * planes
                w0 = raw_weights[idx]
                w1 = raw_weights[idx + 1] if mode.dual_plane else raw_weights[idx]
            else:
                var cs = ds * x
                var ct = dt * y
                var gs = (cs * (gw - 1) + 32) >> 6
                var gt = (ct * (gh - 1) + 32) >> 6
                var js = min(gs >> 4, gw - 1)
                var fs = gs & 0xF
                var jt = min(gt >> 4, gh - 1)
                var ft = gt & 0xF
                var w11 = (fs * ft + 8) >> 4
                var w10 = ft - w11
                var w01 = fs - w11
                var w00 = 16 + w11 - fs - ft
                var v00_i = (jt * gw + js) * planes
                var v01_i = (jt * gw + min(js + 1, gw - 1)) * planes
                var v10_i = (min(jt + 1, gh - 1) * gw + js) * planes
                var v11_i = (min(jt + 1, gh - 1) * gw + min(js + 1, gw - 1)) * planes
                w0 = ((w00 * raw_weights[v00_i] + w01 * raw_weights[v01_i]
                       + w10 * raw_weights[v10_i] + w11 * raw_weights[v11_i] + 8) >> 4) & 0xFF
                if mode.dual_plane:
                    w1 = ((w00 * raw_weights[v00_i + 1] + w01 * raw_weights[v01_i + 1]
                           + w10 * raw_weights[v10_i + 1] + w11 * raw_weights[v11_i + 1] + 8) >> 4) & 0xFF
                else:
                    w1 = w0
            var part = 0
            if part_count != 1:
                part = select_partition(part_seed, x, y, part_count, small_block)
            var e0 = ep0[part]
            var e1 = ep1[part]
            var px = SIMD[DType.uint8, 4](0)
            for ch in range(4):
                var w = w1 if ch == ccs else w0
                px[ch] = UInt8(interpolate_channel(Int(e0[ch]), Int(e1[ch]), w, srgb and ch < 3))
            out[y * bw + x] = px


def decode_image(
    width: Int,
    height: Int,
    bw: Int,
    bh: Int,
    blocks: List[UInt8],
    srgb: Bool,
    max_alloc: Int,
) raises -> List[UInt8]:
    """Decodes a tightly packed row-major ASTC 2D LDR mip level into RGBA8 bytes, enforcing
    `max_alloc` before allocating the output buffer. Blocks missing from `blocks` decode as
    zero (transparent black), as in Rust."""
    var out_len = checked_rgba_bytes(width, height, max_alloc)
    if bw == 0 or bh == 0 or bw * bh > 144:
        raise Error("ImageError(\"invalid ASTC block footprint\")")
    var bx = (width + bw - 1) // bw
    var by = (height + bh - 1) // bh
    var out = List[UInt8](length=out_len, fill=0)
    var scratch = List[SIMD[DType.uint8, 4]](length=144, fill=SIMD[DType.uint8, 4](0))
    for ty in range(by):
        var rows_here = min(bh, height - ty * bh)
        for tx in range(bx):
            var off = (ty * bx + tx) * 16
            if off + 16 <= len(blocks):
                decode_block(blocks, off, bw, bh, srgb, scratch)
            else:
                for i in range(bw * bh):
                    scratch[i] = SIMD[DType.uint8, 4](0)
            var cols_here = min(bw, width - tx * bw)
            for py in range(rows_here):
                for px in range(cols_here):
                    var dst = ((ty * bh + py) * width + tx * bw + px) * 4
                    var t = scratch[py * bw + px]
                    out[dst] = t[0]
                    out[dst + 1] = t[1]
                    out[dst + 2] = t[2]
                    out[dst + 3] = t[3]
    return out^
