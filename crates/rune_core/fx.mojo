# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/fx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast, non-cryptographic Fx hashing for trusted internal keys (64-bit target only).

Multiplicative polynomial hash with a single bit-rotation finalizer, and a wyhash-inspired
byte-slice compressor. Not collision-resistant: never use on untrusted external keys.

Rust's `FxHashMap` / `FxHashSet` are Mojo's `Dict` / `Set` here; the stdlib picks its own
hasher, so only the hash values themselves are ported (`FxHasher`, `fx_hash_*`).
Wrapping 64-bit arithmetic is written with UInt128 and truncation, because Mojo 1.3 has no
`&+` / `&*` operators.
"""

from std.bit import rotate_bits_left
from std.hash import Hasher

comptime FX_K: UInt64 = 0xF1357AEA2E62A9C5
comptime FX_SEED1: UInt64 = 0x243F6A8885A308D3
comptime FX_SEED2: UInt64 = 0x13198A2E03707344
comptime FX_PREVENT_TRIVIAL_ZERO_COLLAPSE: UInt64 = 0xA4093822299F31D0
comptime FX_ROTATE: UInt64 = 26


def wrap_add64(a: UInt64, b: UInt64) -> UInt64:
    """`a.wrapping_add(b)` for UInt64."""
    return UInt64(UInt128(a) + UInt128(b))


def wrap_mul64(a: UInt64, b: UInt64) -> UInt64:
    """`a.wrapping_mul(b)` for UInt64 (low 64 bits of the exact 128-bit product)."""
    return UInt64(UInt128(a) * UInt128(b))


def multiply_mix(x: UInt64, y: UInt64) -> UInt64:
    """Folds the 128-bit product of `x` and `y` into 64 bits (the 64-bit-target branch)."""
    var full = UInt128(x) * UInt128(y)
    return UInt64(full) ^ UInt64(full >> 64)


def le_u64(bytes: List[UInt8], at: Int) -> UInt64:
    var v: UInt64 = 0
    for i in range(8):
        v |= UInt64(bytes[at + i]) << UInt64(8 * i)
    return v


def le_u32(bytes: List[UInt8], at: Int) -> UInt32:
    var v: UInt32 = 0
    for i in range(4):
        v |= UInt32(bytes[at + i]) << UInt32(8 * i)
    return v


def hash_bytes(bytes: List[UInt8]) -> UInt64:
    """Port of `hash_bytes`: hashes a byte slice to 64 bits."""
    var len = len(bytes)
    var s0 = FX_SEED1
    var s1 = FX_SEED2

    if len <= 16:
        if len >= 8:
            s0 ^= le_u64(bytes, 0)
            s1 ^= le_u64(bytes, len - 8)
        elif len >= 4:
            s0 ^= UInt64(le_u32(bytes, 0))
            s1 ^= UInt64(le_u32(bytes, len - 4))
        elif len > 0:
            var lo = UInt64(bytes[0])
            var mid = UInt64(bytes[len // 2])
            var hi = UInt64(bytes[len - 1])
            s0 ^= lo
            s1 ^= (hi << 8) | mid
    else:
        # Bulk: 16-byte chunks taken from the first len-1 bytes; the tail is the last 16 bytes.
        var off = 0
        var bulk_end = len - 1
        while bulk_end - off >= 16:
            var x = le_u64(bytes, off)
            var y = le_u64(bytes, off + 8)
            var t = multiply_mix(s0 ^ x, FX_PREVENT_TRIVIAL_ZERO_COLLAPSE ^ y)
            s0 = s1
            s1 = t
            off += 16
        s0 ^= le_u64(bytes, len - 16)
        s1 ^= le_u64(bytes, len - 8)

    return multiply_mix(s0, s1) ^ UInt64(len)


struct FxHasher(Copyable, ImplicitlyCopyable, Hasher):
    """Fast non-cryptographic hasher for trusted internal keys (`FxHasher` in upstream)."""

    var hash: UInt64

    def __init__(out self):
        """Zero-seeded hasher (`FxHasher::default`)."""
        self.hash = 0

    @staticmethod
    def with_seed(seed: UInt64) -> FxHasher:
        var h = FxHasher()
        h.hash = seed
        return h^

    def add_to_hash(mut self, i: UInt64):
        self.hash = wrap_mul64(wrap_add64(self.hash, i), FX_K)

    def write_u8(mut self, i: UInt8):
        self.add_to_hash(UInt64(i))

    def write_u16(mut self, i: UInt16):
        self.add_to_hash(UInt64(i))

    def write_u32(mut self, i: UInt32):
        self.add_to_hash(UInt64(i))

    def write_u64(mut self, i: UInt64):
        self.add_to_hash(i)

    def write_u128(mut self, i: UInt128):
        self.add_to_hash(UInt64(i))
        self.add_to_hash(UInt64(i >> 64))

    def write_usize(mut self, i: UInt64):
        self.add_to_hash(i)

    def write_bytes(mut self, bytes: List[UInt8]):
        """`Hasher::write` for a byte slice: one u64 of the byte hash."""
        self.write_u64(hash_bytes(bytes))

    def write(mut self, bytes: List[UInt8]):
        self.write_bytes(bytes)

    def update(mut self, bytes: ImmSpan[UInt8, _]):
        var owned = List[UInt8]()
        for i in range(len(bytes)):
            owned.append(bytes[i])
        self.write(owned)

    def _update_with_simd(mut self, value: SIMD[_, _]):
        var encoded = value.as_bytes()
        var owned = List[UInt8]()
        for i in range(len(encoded)):
            owned.append(encoded[i])
        self.write(owned)

    def write_slice(mut self, bytes: List[UInt8]):
        """`Hash for [u8]`: length prefix, then the bytes."""
        self.write_usize(UInt64(len(bytes)))
        self.write_bytes(bytes)

    def finish(self) -> UInt64:
        return rotate_bits_left[26](self.hash)


def fx_hash_u64(i: UInt64) -> UInt64:
    """`FxBuildHasher.hash_one(i)` for a u64 key."""
    var h = FxHasher()
    h.write_u64(i)
    return h.finish()


def fx_hash_u32(i: UInt32) -> UInt64:
    var h = FxHasher()
    h.write_u32(i)
    return h.finish()


def fx_hash_u128(i: UInt128) -> UInt64:
    var h = FxHasher()
    h.write_u128(i)
    return h.finish()


def fx_hash_bytes(bytes: List[UInt8]) -> UInt64:
    """`FxBuildHasher.hash_one(&[u8])`."""
    var h = FxHasher()
    h.write_slice(bytes)
    return h.finish()
