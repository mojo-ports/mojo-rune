# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-rand/src/rng.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast, deterministic, non-cryptographic 64-bit pseudorandom number generators.

Rust panics (empty range, zero bound, overflow) are `raise Error(msg)` here with the same message text.
Rust RangeBounds<T> is passed as (BoundKind, value) pairs; helpers *_excl / *_incl cover a..b and a..=b."""

from rune_rand.rand_error import EntropyError
from rune_rand.rand_os import fill_os_random, os_u64

comptime F32_SCALE = Float32(1.0) / Float32(16777216.0)
comptime F64_SCALE = Float64(1.0) / Float64(9007199254740992.0)
comptime MASK32 = UInt64(0xFFFFFFFF)


enum BoundKind(Copyable, ImplicitlyCopyable, Equatable):
    case Included
    case Excluded
    case Unbounded


@always_inline
def rotate_left64(x: UInt64, k: UInt64) -> UInt64:
    return (x << k) | (x >> (64 - k))


@always_inline
def mul_wide(a: UInt64, b: UInt64) -> Tuple[UInt64, UInt64]:
    """Returns (high, low) of the 128-bit product."""
    var w = a.cast[DType.uint128]() * b.cast[DType.uint128]()
    return (UInt64((w >> 64).cast[DType.uint64]()), UInt64(w.cast[DType.uint64]()))


def resolve_u64_bounds(
    start_kind: BoundKind, start_v: UInt64, end_kind: BoundKind, end_v: UInt64
) raises -> Tuple[UInt64, UInt64]:
    var start: UInt64 = 0
    if start_kind == BoundKind.Included:
        start = start_v
    elif start_kind == BoundKind.Excluded:
        if start_v == UInt64.max:
            raise Error("range start overflowed u64")
        start = start_v + 1
    var end: UInt64 = UInt64.max
    if end_kind == BoundKind.Included:
        end = end_v
    elif end_kind == BoundKind.Excluded:
        if end_v == 0:
            raise Error("empty range in gen_range_u64")
        end = end_v - 1
    if start > end:
        raise Error(String("empty range in gen_range_u64: start (", start, ") > end (", end, ")"))
    return (start, end)


def resolve_usize_bounds(
    start_kind: BoundKind, start_v: UInt, end_kind: BoundKind, end_v: UInt
) raises -> Tuple[UInt, UInt]:
    var start: UInt = 0
    if start_kind == BoundKind.Included:
        start = start_v
    elif start_kind == BoundKind.Excluded:
        if start_v == UInt.max:
            raise Error("range start overflowed usize")
        start = start_v + 1
    var end: UInt = UInt.max
    if end_kind == BoundKind.Included:
        end = end_v
    elif end_kind == BoundKind.Excluded:
        if end_v == 0:
            raise Error("empty range in gen_range_usize")
        end = end_v - 1
    if start > end:
        raise Error(String("empty range in gen_range_usize: start (", start, ") > end (", end, ")"))
    return (start, end)


def unbiased_u64[R: RngCore](mut rng: R, bound: UInt64) raises -> UInt64:
    if bound == 0:
        raise Error("upper bound must be greater than zero")
    var x = rng.next_u64()
    var wide = mul_wide(x, bound)
    var low = wide[1]
    if low < bound:
        var threshold = (UInt64(0) - bound) % bound
        while low < threshold:
            x = rng.next_u64()
            wide = mul_wide(x, bound)
            low = wide[1]
    return wide[0]


def gen_inclusive_u64[R: RngCore](mut rng: R, start: UInt64, end: UInt64) raises -> UInt64:
    var span = end - start
    if span == 0:
        return start
    elif span == UInt64.max:
        return rng.next_u64()
    return start + unbiased_u64(rng, span + 1)


def fill_bytes_with[R: RngCore](mut rng: R, mut dest: List[UInt8]):
    var n = len(dest)
    var i = 0
    while i + 8 <= n:
        var w = rng.next_u64()
        for k in range(8):
            dest[i + k] = UInt8((w >> UInt64(8 * k)) & 0xFF)
        i += 8
    if i < n:
        var w = rng.next_u64()
        for k in range(n - i):
            dest[i + k] = UInt8((w >> UInt64(8 * k)) & 0xFF)


def shuffle_slice[R: RngCore, T: Copyable](mut rng: R, mut slice: List[T]) raises:
    var i = len(slice)
    while i > 1:
        var j = Int(unbiased_u64(rng, UInt64(i)))
        i -= 1
        slice.swap_elements(i, j)


def bits_to_f32(bits: UInt64) -> Float32:
    return Float32(UInt32(bits >> 40)) * F32_SCALE


def bits_to_f64(bits: UInt64) -> Float64:
    return Float64(bits >> 11) * F64_SCALE


trait RngCore:
    """Source of 64-bit pseudorandom words. The helper methods are the upstream impl_rng_helpers! macro."""

    def next_u64(mut self) -> UInt64:
        ...

    def next_u32(mut self) -> UInt32:
        return UInt32(self.next_u64() >> 32)

    def fill_bytes(mut self, mut dest: List[UInt8]):
        fill_bytes_with(self, dest)

    def gen_bool(mut self) -> Bool:
        return (self.next_u64() >> 63) != 0

    def gen_f32(mut self) -> Float32:
        return bits_to_f32(self.next_u64())

    def gen_f64(mut self) -> Float64:
        return bits_to_f64(self.next_u64())

    def gen_below_u64(mut self, bound: UInt64) raises -> UInt64:
        return unbiased_u64(self, bound)

    def gen_below_usize(mut self, bound: UInt) raises -> UInt:
        return UInt(unbiased_u64(self, UInt64(bound)))

    def gen_range_u64(
        mut self, start_kind: BoundKind, start: UInt64, end_kind: BoundKind, end: UInt64
    ) raises -> UInt64:
        var b = resolve_u64_bounds(start_kind, start, end_kind, end)
        return gen_inclusive_u64(self, b[0], b[1])

    def gen_range_u64_excl(mut self, start: UInt64, end: UInt64) raises -> UInt64:
        return self.gen_range_u64(BoundKind.Included, start, BoundKind.Excluded, end)

    def gen_range_u64_incl(mut self, start: UInt64, end: UInt64) raises -> UInt64:
        return self.gen_range_u64(BoundKind.Included, start, BoundKind.Included, end)

    def gen_range_usize(
        mut self, start_kind: BoundKind, start: UInt, end_kind: BoundKind, end: UInt
    ) raises -> UInt:
        var b = resolve_usize_bounds(start_kind, start, end_kind, end)
        return UInt(gen_inclusive_u64(self, UInt64(b[0]), UInt64(b[1])))

    def gen_range_usize_excl(mut self, start: UInt, end: UInt) raises -> UInt:
        return self.gen_range_usize(BoundKind.Included, start, BoundKind.Excluded, end)

    def gen_range_usize_incl(mut self, start: UInt, end: UInt) raises -> UInt:
        return self.gen_range_usize(BoundKind.Included, start, BoundKind.Included, end)

    def shuffle[T: Copyable](mut self, mut slice: List[T]) raises:
        shuffle_slice(self, slice)


struct SplitMix64(Copyable, Equatable, RngCore):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    @staticmethod
    def from_os_entropy() raises EntropyError -> Self:
        return Self(os_u64())

    def next_u64(mut self) -> UInt64:
        self.state = self.state + 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) * 0x94D049BB133111EB
        return z ^ (z >> 31)


struct WyRand(Copyable, Equatable, RngCore):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    @staticmethod
    def from_os_entropy() raises EntropyError -> Self:
        return Self(os_u64())

    def next_u64(mut self) -> UInt64:
        self.state = self.state + 0xA0761D6478BD642F
        var wide = mul_wide(self.state, self.state ^ 0xE7037ED1A0B428DB)
        return wide[0] ^ wide[1]


struct Xoshiro256StarStar(Copyable, Equatable, RngCore):
    var s0: UInt64
    var s1: UInt64
    var s2: UInt64
    var s3: UInt64

    def __init__(out self, seed: UInt64):
        var seeder = SplitMix64(seed)
        self.s0 = seeder.next_u64()
        self.s1 = seeder.next_u64()
        self.s2 = seeder.next_u64()
        self.s3 = seeder.next_u64()

    @staticmethod
    def from_state(a: UInt64, b: UInt64, c: UInt64, d: UInt64) -> Self:
        """The all-zero state is remapped to new(0)."""
        if (a | b | c | d) == 0:
            return Self(0)
        var r = Self(0)
        r.s0 = a
        r.s1 = b
        r.s2 = c
        r.s3 = d
        return r^

    @staticmethod
    def from_os_entropy() raises EntropyError -> Self:
        var bytes = List[UInt8](length=32, fill=0)
        fill_os_random(bytes)
        var st = List[UInt64](length=4, fill=0)
        for i in range(4):
            var w: UInt64 = 0
            for k in range(8):
                w |= UInt64(bytes[i * 8 + k]) << UInt64(8 * k)
            st[i] = w
        return Self.from_state(st[0], st[1], st[2], st[3])

    def next_u64(mut self) -> UInt64:
        var result = rotate_left64(self.s1 * 5, 7) * 9
        var t = self.s1 << 17
        self.s2 ^= self.s0
        self.s3 ^= self.s1
        self.s1 ^= self.s2
        self.s0 ^= self.s3
        self.s2 ^= t
        self.s3 = rotate_left64(self.s3, 45)
        return result
