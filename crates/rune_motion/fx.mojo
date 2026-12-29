# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/store.rs (Fx)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fx: the unkeyed hasher of store.rs for small fixed-size keys. Only the byte-slice `write` and
`finish` are ported (the integer writes are plain `add` calls and are not needed by the tests).
Wrapping 64-bit multiply is written with UInt128 and truncation (Mojo 1.3 has no wrapping operators)."""

from std.bit import rotate_bits_left

comptime FX_MUL: UInt64 = 0x517CC1B727220A95


struct Fx(Copyable, ImplicitlyCopyable, Defaultable):
    var h: UInt64

    def __init__(out self):
        self.h = 0

    def add(mut self, i: UInt64):
        var x = rotate_bits_left[5](self.h) ^ i
        self.h = UInt64(UInt128(x) * UInt128(FX_MUL))

    def write(mut self, bytes: List[UInt8]):
        """`Hasher::write`: 8-byte little-endian words, a zero-padded tail word, then the length."""
        var n = len(bytes)
        var full = n // 8
        for w in range(full):
            var v: UInt64 = 0
            for b in range(8):
                v |= UInt64(bytes[w * 8 + b]) << UInt64(8 * b)
            self.add(v)
        var rem = n - full * 8
        if rem > 0:
            var v: UInt64 = 0
            for b in range(rem):
                v |= UInt64(bytes[full * 8 + b]) << UInt64(8 * b)
            self.add(v)
        self.add(UInt64(n))

    def finish(self) -> UInt64:
        return self.h
