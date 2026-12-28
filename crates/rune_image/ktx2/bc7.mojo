# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/ktx2/bc7.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure software BC7 (BPTC) block decoder (Khronos Data Format Specification section 17).

Deviations (Mojo 1.3 has no fixed arrays here and no closures):
- Rust `[[u8; 4]; 16]` texel blocks are `List[SIMD[DType.uint8, 4]]` of 16 entries.
- Rust `&[u8; 16]` block arguments are a `List[UInt8]` plus a byte offset `base`.
- The partition and anchor tables are module-level `comptime` SIMD constants.
- Rust `verify_tables_consistent` (`#[cfg(test)]`) is `verify_tables_consistent() raises`.
"""

from rune_image.blocks import checked_rgba_bytes


comptime WEIGHTS_2 = SIMD[DType.uint16, 4](0, 21, 43, 64)
comptime WEIGHTS_3 = SIMD[DType.uint16, 8](0, 9, 18, 27, 37, 46, 55, 64)
comptime WEIGHTS_4 = SIMD[DType.uint16, 16](0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64)

# 2-subset partition bitmasks (1 bit per texel `i in 0..16`: `(mask >> i) & 1`).
comptime PARTITION_2 = SIMD[DType.uint16, 64](
    0xCCCC, 0x8888, 0xEEEE, 0xECC8, 0xC880, 0xFEEC, 0xFEC8, 0xEC80,
    0xC800, 0xFFEC, 0xFE80, 0xE800, 0xFFE8, 0xFF00, 0xFFF0, 0xF000,
    0xF710, 0x008E, 0x7100, 0x08CE, 0x008C, 0x7310, 0x3100, 0x8CCE,
    0x088C, 0x3110, 0x6666, 0x366C, 0x17E8, 0x0FF0, 0x718E, 0x399C,
    0xAAAA, 0xF0F0, 0x5A5A, 0x33CC, 0x3C3C, 0x55AA, 0x9696, 0xA55A,
    0x73CE, 0x13C8, 0x324C, 0x3BDC, 0x6996, 0xC33C, 0x9966, 0x0660,
    0x0272, 0x04E4, 0x4E40, 0x2720, 0xC936, 0x936C, 0x39C6, 0x639C,
    0x9336, 0x9CC6, 0x817E, 0xE718, 0xCCF0, 0x0FCC, 0x7744, 0xEE22,
)

# 3-subset partition tables (2 bits per texel `i in 0..16`: `(word >> (2 * i)) & 3`).
comptime PARTITION_3 = SIMD[DType.uint32, 64](
    0xAA68_5050, 0x6A5A_5040, 0x5A5A_4200, 0x5450_A0A8,
    0xA5A5_0000, 0xA0A0_5050, 0x5555_A0A0, 0x5A5A_5050,
    0xAA55_0000, 0xAA55_5500, 0xAAAA_5500, 0x9090_9090,
    0x9494_9494, 0xA4A4_A4A4, 0xA9A5_9450, 0x2A0A_4250,
    0xA594_5040, 0x0A42_5054, 0xA5A5_A500, 0x55A0_A0A0,
    0xA8A8_5454, 0x6A6A_4040, 0xA4A4_5000, 0x1A1A_0500,
    0x0050_A4A4, 0xAAA5_9090, 0x1469_6914, 0x6969_1400,
    0xA085_85A0, 0xAA82_1414, 0x50A4_A450, 0x6A5A_0200,
    0xA9A5_8000, 0x5090_A0A8, 0xA8A0_9050, 0x2424_2424,
    0x00AA_5500, 0x2492_4924, 0x2449_9224, 0x50A5_0A50,
    0x500A_A550, 0xAAAA_4444, 0x6666_0000, 0xA5A0_A5A0,
    0x50A0_50A0, 0x6928_6928, 0x44AA_AA44, 0x6666_6600,
    0xAA44_4444, 0x54A8_54A8, 0x9580_9580, 0x9696_9600,
    0xA854_54A8, 0x8095_9580, 0xAA14_1414, 0x9696_0000,
    0xAAAA_1414, 0xA050_50A0, 0xA0A5_A5A0, 0x9600_0000,
    0x4080_4080, 0xA9A8_A9A8, 0xAAAA_AA44, 0x2A4A_5254,
)

# Second-subset anchor index for 2-subset partitions (Khronos BC7 spec Table 155).
comptime ANCHOR_2 = SIMD[DType.uint8, 64](
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15,  2,  8,  2,  2,  8,  8, 15,  2,  8,  2,  2,  8,  8,  2,  2,
    15, 15,  6,  8,  2,  8, 15, 15,  2,  8,  2,  2,  2, 15, 15,  6,
     6,  2,  6,  8, 15, 15,  2,  2, 15, 15, 15, 15, 15,  2,  2, 15,
)

# Subset-1 anchor index for 3-subset partitions (Khronos BC7 spec Table 156).
comptime ANCHOR_3A = SIMD[DType.uint8, 64](
     3,  3, 15, 15,  8,  3, 15, 15,  8,  8,  6,  6,  6,  5,  3,  3,
     3,  3,  8, 15,  3,  3,  6, 10,  5,  8,  8,  6,  8,  5, 15, 15,
     8, 15,  3,  5,  6, 10,  8, 15, 15,  3, 15,  5, 15, 15, 15, 15,
     3, 15,  5,  5,  5,  8,  5, 10,  5, 10,  8, 13, 15, 12,  3,  3,
)

# Subset-2 anchor index for 3-subset partitions (Khronos BC7 spec Table 157).
comptime ANCHOR_3B = SIMD[DType.uint8, 64](
    15,  8,  8,  3, 15, 15,  3,  8, 15, 15, 15, 15, 15, 15, 15,  8,
    15,  8, 15,  3, 15,  8, 15,  8,  3, 15,  6, 10, 15, 15, 10,  8,
    15,  3, 15, 10, 10,  8,  9, 10,  6, 15,  8, 15,  3,  6,  6,  8,
    15,  3, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,  3, 15, 15,  8,
)


struct BitReader(Copyable, Movable):
    """Little-endian 128-bit reader over one block (Rust `BitReader`)."""

    var lo: UInt64
    var hi: UInt64
    var pos: Int

    def __init__(out self, block: List[UInt8], base: Int):
        self.lo = read_u64_le(block, base)
        self.hi = read_u64_le(block, base + 8)
        self.pos = 0

    def read(mut self, bits: Int) -> Int:
        if bits == 0:
            return 0
        var p = self.pos
        self.pos = p + bits
        var mask = (UInt64(1) << UInt64(bits)) - 1
        var val: UInt64
        if p + bits <= 64:
            val = (self.lo >> UInt64(p)) & mask
        elif p >= 64:
            val = (self.hi >> UInt64(p - 64)) & mask
        else:
            var lo_part = self.lo >> UInt64(p)
            var hi_part = self.hi << UInt64(64 - p)
            val = (lo_part | hi_part) & mask
        return Int(val)


def read_u64_le(block: List[UInt8], at: Int) -> UInt64:
    """Rust `u64::from_le_bytes(block[at..at + 8])`."""
    var v: UInt64 = 0
    for i in range(8):
        v = v | (UInt64(block[at + i]) << UInt64(8 * i))
    return v


struct ModeInfo(Copyable, Movable):
    """Rust `ModeInfo`: per-mode field widths. Bool fields are `epb` and `spb`."""

    var ns: Int
    var pb: Int
    var rb: Int
    var isb: Int
    var cb: Int
    var ab: Int
    var epb: Bool
    var spb: Bool
    var ib: Int
    var ib2: Int

    def __init__(
        out self,
        ns: Int,
        pb: Int,
        rb: Int,
        isb: Int,
        cb: Int,
        ab: Int,
        epb: Bool,
        spb: Bool,
        ib: Int,
        ib2: Int,
    ):
        self.ns = ns
        self.pb = pb
        self.rb = rb
        self.isb = isb
        self.cb = cb
        self.ab = ab
        self.epb = epb
        self.spb = spb
        self.ib = ib
        self.ib2 = ib2


def mode_info(idx: Int) -> ModeInfo:
    """Rust `MODES[idx]` for `idx` in 0..8."""
    if idx == 0:
        return ModeInfo(3, 4, 0, 0, 4, 0, True, False, 3, 0)
    if idx == 1:
        return ModeInfo(2, 6, 0, 0, 6, 0, False, True, 3, 0)
    if idx == 2:
        return ModeInfo(3, 6, 0, 0, 5, 0, False, False, 2, 0)
    if idx == 3:
        return ModeInfo(2, 6, 0, 0, 7, 0, True, False, 2, 0)
    if idx == 4:
        return ModeInfo(1, 0, 2, 1, 5, 6, False, False, 2, 3)
    if idx == 5:
        return ModeInfo(1, 0, 2, 0, 7, 8, False, False, 2, 2)
    if idx == 6:
        return ModeInfo(1, 0, 0, 0, 7, 7, True, False, 4, 0)
    return ModeInfo(2, 6, 0, 0, 5, 5, True, False, 2, 0)


def unquantize_channel(val: Int, bits: Int) -> Int:
    var shift = 8 - bits
    return (val << shift) | (val >> (bits - shift))


def interp(e0: Int, e1: Int, w: Int) -> Int:
    return ((64 - w) * e0 + w * e1 + 32) >> 6


def weight_for(bits: Int, idx: Int) -> Int:
    if bits == 2:
        return Int(WEIGHTS_2[idx & 3])
    if bits == 3:
        return Int(WEIGHTS_3[idx & 7])
    return Int(WEIGHTS_4[idx & 15])


def subset_of(ns: Int, partition: Int, texel: Int) -> Int:
    if ns == 1:
        return 0
    if ns == 2:
        return Int((PARTITION_2[partition] >> UInt16(texel)) & 1)
    return Int((PARTITION_3[partition] >> UInt32(texel * 2)) & 3)


def is_anchor(ns: Int, partition: Int, texel: Int) -> Bool:
    if texel == 0:
        return True
    if ns == 2:
        return texel == Int(ANCHOR_2[partition])
    if ns == 3:
        return texel == Int(ANCHOR_3A[partition]) or texel == Int(ANCHOR_3B[partition])
    return False


def decode_block(block: List[UInt8], base: Int) -> List[SIMD[DType.uint8, 4]]:
    """Decodes the 16 bytes at `block[base..base + 16]` into 16 row-major RGBA8 texels."""
    var out = List[SIMD[DType.uint8, 4]](length=16, fill=SIMD[DType.uint8, 4](0))
    var first = Int(block[base])
    if first == 0:
        return out^
    var mode_idx = 0
    while ((first >> mode_idx) & 1) == 0:
        mode_idx += 1
    var m = mode_info(mode_idx)
    var br = BitReader(block, base)
    br.pos = mode_idx + 1

    var partition = br.read(m.pb)
    var rotation = br.read(m.rb)
    var idx_sel = br.read(m.isb)

    var ep_count = m.ns * 2
    # ep[e * 4 + ch] for endpoint e in 0..6 and channel ch in 0..4.
    var ep = List[Int](length=24, fill=0)
    for ch in range(3):
        for e in range(ep_count):
            ep[e * 4 + ch] = br.read(m.cb)
    if m.ab > 0:
        for e in range(ep_count):
            ep[e * 4 + 3] = br.read(m.ab)
    var cb_total = m.cb
    var ab_total = m.ab
    if m.epb:
        cb_total += 1
        if m.ab > 0:
            ab_total += 1
        for e in range(ep_count):
            var p = br.read(1)
            ep[e * 4 + 0] = (ep[e * 4 + 0] << 1) | p
            ep[e * 4 + 1] = (ep[e * 4 + 1] << 1) | p
            ep[e * 4 + 2] = (ep[e * 4 + 2] << 1) | p
            if m.ab > 0:
                ep[e * 4 + 3] = (ep[e * 4 + 3] << 1) | p
    elif m.spb:
        cb_total += 1
        for s in range(m.ns):
            var p = br.read(1)
            for k in range(2):
                var e = s * 2 + k
                ep[e * 4 + 0] = (ep[e * 4 + 0] << 1) | p
                ep[e * 4 + 1] = (ep[e * 4 + 1] << 1) | p
                ep[e * 4 + 2] = (ep[e * 4 + 2] << 1) | p

    var ep8 = List[Int](length=24, fill=255)
    for i in range(ep_count):
        ep8[i * 4 + 0] = unquantize_channel(ep[i * 4 + 0], cb_total)
        ep8[i * 4 + 1] = unquantize_channel(ep[i * 4 + 1], cb_total)
        ep8[i * 4 + 2] = unquantize_channel(ep[i * 4 + 2], cb_total)
        if ab_total > 0:
            ep8[i * 4 + 3] = unquantize_channel(ep[i * 4 + 3], ab_total)
        else:
            ep8[i * 4 + 3] = 255

    var idx1 = List[Int](length=16, fill=0)
    for i in range(16):
        var bits = m.ib - 1 if is_anchor(m.ns, partition, i) else m.ib
        idx1[i] = br.read(bits)
    var idx2 = List[Int](length=16, fill=0)
    if m.ib2 > 0:
        for i in range(16):
            var bits = m.ib2 - 1 if i == 0 else m.ib2
            idx2[i] = br.read(bits)

    for i in range(16):
        var s = subset_of(m.ns, partition, i)
        var e0 = s * 2
        var e1 = s * 2 + 1
        var cw: Int
        var aw: Int
        if m.ib2 == 0:
            cw = weight_for(m.ib, idx1[i])
            aw = cw
        elif idx_sel == 0:
            cw = weight_for(m.ib, idx1[i])
            aw = weight_for(m.ib2, idx2[i])
        else:
            cw = weight_for(m.ib2, idx2[i])
            aw = weight_for(m.ib, idx1[i])
        var px = List[Int](length=4, fill=0)
        px[0] = interp(ep8[e0 * 4 + 0], ep8[e1 * 4 + 0], cw)
        px[1] = interp(ep8[e0 * 4 + 1], ep8[e1 * 4 + 1], cw)
        px[2] = interp(ep8[e0 * 4 + 2], ep8[e1 * 4 + 2], cw)
        px[3] = interp(ep8[e0 * 4 + 3], ep8[e1 * 4 + 3], aw)
        if rotation == 1:
            var t = px[0]
            px[0] = px[3]
            px[3] = t
        elif rotation == 2:
            var t = px[1]
            px[1] = px[3]
            px[3] = t
        elif rotation == 3:
            var t = px[2]
            px[2] = px[3]
            px[3] = t
        out[i] = SIMD[DType.uint8, 4](UInt8(px[0]), UInt8(px[1]), UInt8(px[2]), UInt8(px[3]))
    return out^


def decode_image(width: Int, height: Int, blocks: List[UInt8], max_alloc: Int) raises -> List[UInt8]:
    """Decodes a tightly packed row-major BC7 mip level of `width x height` into RGBA8 bytes,
    enforcing `max_alloc` before allocating the output buffer. Blocks missing from `blocks`
    decode as zero (transparent black), as in Rust."""
    var out_len = checked_rgba_bytes(width, height, max_alloc)
    var bx = (width + 3) // 4
    var by = (height + 3) // 4
    var out = List[UInt8](length=out_len, fill=0)
    for ty in range(by):
        for tx in range(bx):
            var off = (ty * bx + tx) * 16
            if off + 16 > len(blocks):
                continue
            var decoded = decode_block(blocks, off)
            var rows_here = min(4, height - ty * 4)
            var cols_here = min(4, width - tx * 4)
            for py in range(rows_here):
                for px in range(cols_here):
                    var dst = ((ty * 4 + py) * width + tx * 4 + px) * 4
                    var t = decoded[py * 4 + px]
                    out[dst] = t[0]
                    out[dst + 1] = t[1]
                    out[dst + 2] = t[2]
                    out[dst + 3] = t[3]
    return out^


def verify_tables_consistent() raises:
    """Rust `verify_tables_consistent` (test-only): anchors lie in the expected subsets."""
    for p in range(64):
        if subset_of(2, p, Int(ANCHOR_2[p])) != 1:
            raise Error("2-subset anchor " + String(p))
        if subset_of(3, p, Int(ANCHOR_3A[p])) != 1:
            raise Error("3-subset anchor A " + String(p))
        if subset_of(3, p, Int(ANCHOR_3B[p])) != 2:
            raise Error("3-subset anchor B " + String(p))
