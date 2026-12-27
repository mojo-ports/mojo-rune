# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast, non-cryptographic 64-bit hashing for trusted internal keys.

Deviation: Rust's generic `hash_one<T: Hash>` and the `Hasher`/`BuildHasher`
traits have no Mojo twin; use the typed `write_*` methods of `FxHasher`.
"""

comptime K: UInt64 = 0xF135_7AEA_2E62_A9C5
comptime SEED1: UInt64 = 0x243F_6A88_85A3_08D3
comptime SEED2: UInt64 = 0x1319_8A2E_0370_7344
comptime PREVENT_TRIVIAL_ZERO_COLLAPSE: UInt64 = 0xA409_3822_299F_31D0


def rotate_left(x: UInt64, n: Int) -> UInt64:
    var k = UInt64(n & 63)
    if k == 0:
        return x
    return (x << k) | (x >> (UInt64(64) - k))


def rotate_right(x: UInt64, n: Int) -> UInt64:
    return rotate_left(x, 64 - (n & 63))


@fieldwise_init
struct FxHasher(Copyable, ImplicitlyCopyable):
    var hash: UInt64

    def __init__(out self):
        self.hash = 0

    @staticmethod
    def with_seed(seed: UInt64) -> Self:
        return Self(seed)

    def add_to_hash(mut self, word: UInt64):
        self.hash = (self.hash + word) * K

    def write[o: ImmOrigin](mut self, bytes: Span[UInt8, o]):
        self.add_to_hash(hash_bytes(bytes))

    def write_u8(mut self, i: UInt8):
        self.add_to_hash(UInt64(i))

    def write_u16(mut self, i: UInt16):
        self.add_to_hash(UInt64(i))

    def write_u32(mut self, i: UInt32):
        self.add_to_hash(UInt64(i))

    def write_u64(mut self, i: UInt64):
        self.add_to_hash(i)

    def write_u128(mut self, lo: UInt64, hi: UInt64):
        self.add_to_hash(lo)
        self.add_to_hash(hi)

    def write_usize(mut self, i: Int):
        self.add_to_hash(UInt64(i))

    def finish(self) -> UInt64:
        return rotate_left(self.hash, 26)


def load_u64_le[o: ImmOrigin](bytes: Span[UInt8, o], at: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v |= UInt64(bytes[at + i]) << UInt64(8 * i)
    return v


def load_u32_le[o: ImmOrigin](bytes: Span[UInt8, o], at: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(4):
        v |= UInt64(bytes[at + i]) << UInt64(8 * i)
    return v


def multiply_mix(x: UInt64, y: UInt64) -> UInt64:
    var full = UInt128(x) * UInt128(y)
    return UInt64(full & 0xFFFF_FFFF_FFFF_FFFF) ^ UInt64(full >> 64)


def hash_bytes[o: ImmOrigin](bytes: Span[UInt8, o]) -> UInt64:
    return hash_bytes_with_seed(bytes, 0)


def hash_bytes_with_seed[o: ImmOrigin](bytes: Span[UInt8, o], seed: UInt64) -> UInt64:
    var length = len(bytes)
    var s0 = SEED1 ^ seed
    var s1 = SEED2 ^ rotate_left(seed, 31)

    if length <= 16:
        if length >= 8:
            s0 ^= load_u64_le(bytes, 0)
            s1 ^= load_u64_le(bytes, length - 8)
        elif length >= 4:
            s0 ^= load_u32_le(bytes, 0)
            s1 ^= load_u32_le(bytes, length - 4)
        elif length > 0:
            var lo = UInt64(bytes[0])
            var mid = UInt64(bytes[length // 2])
            var hi = UInt64(bytes[length - 1])
            s0 ^= lo
            s1 ^= (hi << 8) | mid
    else:
        var pos = 0
        # bulk = bytes[..len-1], consumed in 16-byte chunks
        while length - 1 - pos >= 16:
            var x = load_u64_le(bytes, pos)
            var y = load_u64_le(bytes, pos + 8)
            var mixed = multiply_mix(s0 ^ x, PREVENT_TRIVIAL_ZERO_COLLAPSE ^ y)
            s0 = s1
            s1 = mixed
            pos += 16
        s0 ^= load_u64_le(bytes, length - 16)
        s1 ^= load_u64_le(bytes, length - 8)

    return multiply_mix(s0, s1) ^ UInt64(length)
