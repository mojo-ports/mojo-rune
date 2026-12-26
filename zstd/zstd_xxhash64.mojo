# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/xxhash64.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""xxHash64 (one-shot and streaming). Slices are `(data, start, end)` ranges over a `List[UInt8]`."""

comptime PRIME1: UInt64 = 0x9E3779B185EBCA87
comptime PRIME2: UInt64 = 0xC2B2AE3D27D4EB4F
comptime PRIME3: UInt64 = 0x165667B19E3779F9
comptime PRIME4: UInt64 = 0x85EBCA77C2B2AE63
comptime PRIME5: UInt64 = 0x27D4EB2F165667C5


@always_inline
def _rotl(x: UInt64, n: Int) -> UInt64:
    return (x << UInt64(n)) | (x >> UInt64(64 - n))


@always_inline
def _round(acc: UInt64, lane: UInt64) -> UInt64:
    return _rotl(acc + lane * PRIME2, 31) * PRIME1


@always_inline
def _merge_round(acc: UInt64, val: UInt64) -> UInt64:
    return (acc ^ _round(0, val)) * PRIME1 + PRIME4


def _merge_lanes(v1: UInt64, v2: UInt64, v3: UInt64, v4: UInt64) -> UInt64:
    var h = _rotl(v1, 1) + _rotl(v2, 7) + _rotl(v3, 12) + _rotl(v4, 18)
    h = _merge_round(h, v1)
    h = _merge_round(h, v2)
    h = _merge_round(h, v3)
    return _merge_round(h, v4)


@always_inline
def _read_u64_le(data: List[UInt8], p: Int) -> UInt64:
    var v: UInt64 = 0
    for i in range(8):
        v |= UInt64(data[p + i]) << UInt64(8 * i)
    return v


@always_inline
def _read_u32_le(data: List[UInt8], p: Int) -> UInt64:
    var v: UInt64 = 0
    for i in range(4):
        v |= UInt64(data[p + i]) << UInt64(8 * i)
    return v


def _finalize_tail(h_in: UInt64, data: List[UInt8], start: Int, end: Int) -> UInt64:
    var h = h_in
    var p = start
    while end - p >= 8:
        var k1 = _round(0, _read_u64_le(data, p))
        h = _rotl(h ^ k1, 27) * PRIME1 + PRIME4
        p += 8
    if end - p >= 4:
        var k1 = _read_u32_le(data, p) * PRIME1
        h = _rotl(h ^ k1, 23) * PRIME2 + PRIME3
        p += 4
    while p < end:
        h = _rotl(h ^ (UInt64(data[p]) * PRIME5), 11) * PRIME1
        p += 1
    h ^= h >> 33
    h = h * PRIME2
    h ^= h >> 29
    h = h * PRIME3
    return h ^ (h >> 32)


struct XxHash64(Copyable):
    var seed: UInt64
    var total_len: UInt64
    var v1: UInt64
    var v2: UInt64
    var v3: UInt64
    var v4: UInt64
    var mem: List[UInt8]
    var mem_len: Int
    var large: Bool

    def __init__(out self, seed: UInt64 = 0):
        self.seed = seed
        self.total_len = 0
        self.v1 = seed + PRIME1 + PRIME2
        self.v2 = seed + PRIME2
        self.v3 = seed
        self.v4 = seed - PRIME1
        self.mem = List[UInt8](length=32, fill=0)
        self.mem_len = 0
        self.large = False

    def reset(mut self):
        var s = self.seed
        self = XxHash64(s)

    def _process_stripe(mut self, stripe: List[UInt8], p: Int):
        self.v1 = _round(self.v1, _read_u64_le(stripe, p))
        self.v2 = _round(self.v2, _read_u64_le(stripe, p + 8))
        self.v3 = _round(self.v3, _read_u64_le(stripe, p + 16))
        self.v4 = _round(self.v4, _read_u64_le(stripe, p + 24))
        self.large = True

    def update(mut self, data: List[UInt8], start: Int = 0, end: Int = -1):
        var stop = len(data) if end < 0 else end
        var n = stop - start
        self.total_len += UInt64(n)
        var p = start
        if self.mem_len + n < 32:
            for i in range(n):
                self.mem[self.mem_len + i] = data[p + i]
            self.mem_len += n
            return
        if self.mem_len > 0:
            var fill = 32 - self.mem_len
            for i in range(fill):
                self.mem[self.mem_len + i] = data[p + i]
            var stripe = self.mem.copy()
            self._process_stripe(stripe, 0)
            self.mem_len = 0
            p += fill
        while stop - p >= 32:
            self._process_stripe(data, p)
            p += 32
        var rem = stop - p
        if rem > 0:
            for i in range(rem):
                self.mem[i] = data[p + i]
            self.mem_len = rem

    def finish(self) -> UInt64:
        var base: UInt64
        if self.large:
            base = _merge_lanes(self.v1, self.v2, self.v3, self.v4)
        else:
            base = self.seed + PRIME5
        return _finalize_tail(base + self.total_len, self.mem, 0, self.mem_len)

    def checksum(self) -> UInt32:
        return UInt32(self.finish() & 0xFFFFFFFF)


def xxhash64(data: List[UInt8], seed: UInt64 = 0, start: Int = 0, end: Int = -1) -> UInt64:
    var stop = len(data) if end < 0 else end
    var n = stop - start
    var p = start
    var base: UInt64
    if n >= 32:
        var v1 = seed + PRIME1 + PRIME2
        var v2 = seed + PRIME2
        var v3 = seed
        var v4 = seed - PRIME1
        while stop - p >= 32:
            v1 = _round(v1, _read_u64_le(data, p))
            v2 = _round(v2, _read_u64_le(data, p + 8))
            v3 = _round(v3, _read_u64_le(data, p + 16))
            v4 = _round(v4, _read_u64_le(data, p + 24))
            p += 32
        base = _merge_lanes(v1, v2, v3, v4)
    else:
        base = seed + PRIME5
    return _finalize_tail(base + UInt64(n), data, p, stop)
