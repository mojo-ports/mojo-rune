# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/memchr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Safe SWAR u64 word-at-a-time byte and substring search.

Search functions return -1 for Rust's `None`.
"""

comptime LO_U64: UInt64 = 0x0101_0101_0101_0101
comptime HI_U64: UInt64 = 0x8080_8080_8080_8080


def splat(byte: UInt8) -> UInt64:
    return LO_U64 * UInt64(byte)


def has_zero_byte(x: UInt64) -> UInt64:
    return (x - LO_U64) & ~x & HI_U64


def trailing_zeros(x: UInt64) -> Int:
    var n = 0
    var v = x
    while (v & 1) == 0:
        v >>= 1
        n += 1
    return n


def word_le[o: ImmOrigin](h: Span[UInt8, o], at: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v |= UInt64(h[at + i]) << UInt64(8 * i)
    return v


def word_be[o: ImmOrigin](h: Span[UInt8, o], at: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v = (v << 8) | UInt64(h[at + i])
    return v


def memchr3[o: ImmOrigin](n1: UInt8, n2: UInt8, n3: UInt8, h: Span[UInt8, o]) -> Int:
    var m1 = splat(n1)
    var m2 = splat(n2)
    var m3 = splat(n3)
    var full = len(h) // 8 * 8
    var offset = 0
    while offset < full:
        var word = word_le(h, offset)
        var mask = has_zero_byte(word ^ m1) | has_zero_byte(word ^ m2) | has_zero_byte(word ^ m3)
        if mask != 0:
            return offset + (trailing_zeros(mask) >> 3)
        offset += 8
    for i in range(full, len(h)):
        var b = h[i]
        if b == n1 or b == n2 or b == n3:
            return i
    return -1


def memchr2[o: ImmOrigin](n1: UInt8, n2: UInt8, h: Span[UInt8, o]) -> Int:
    var m1 = splat(n1)
    var m2 = splat(n2)
    var full = len(h) // 8 * 8
    var offset = 0
    while offset < full:
        var word = word_le(h, offset)
        var mask = has_zero_byte(word ^ m1) | has_zero_byte(word ^ m2)
        if mask != 0:
            return offset + (trailing_zeros(mask) >> 3)
        offset += 8
    for i in range(full, len(h)):
        var b = h[i]
        if b == n1 or b == n2:
            return i
    return -1


def memchr[o: ImmOrigin](n1: UInt8, h: Span[UInt8, o]) -> Int:
    var m1 = splat(n1)
    var full = len(h) // 8 * 8
    var offset = 0
    while offset < full:
        var mask = has_zero_byte(word_le(h, offset) ^ m1)
        if mask != 0:
            return offset + (trailing_zeros(mask) >> 3)
        offset += 8
    for i in range(full, len(h)):
        if h[i] == n1:
            return i
    return -1


def memrchr3[o: ImmOrigin](n1: UInt8, n2: UInt8, n3: UInt8, h: Span[UInt8, o]) -> Int:
    var m1 = splat(n1)
    var m2 = splat(n2)
    var m3 = splat(n3)
    var prefix = len(h) % 8
    var end = len(h)
    while end - 8 >= prefix and end >= 8:
        end -= 8
        var word = word_be(h, end)
        var mask = has_zero_byte(word ^ m1) | has_zero_byte(word ^ m2) | has_zero_byte(word ^ m3)
        if mask != 0:
            return end + 7 - (trailing_zeros(mask) >> 3)
    var i = prefix - 1
    while i >= 0:
        var b = h[i]
        if b == n1 or b == n2 or b == n3:
            return i
        i -= 1
    return -1


def memrchr2[o: ImmOrigin](n1: UInt8, n2: UInt8, h: Span[UInt8, o]) -> Int:
    var m1 = splat(n1)
    var m2 = splat(n2)
    var prefix = len(h) % 8
    var end = len(h)
    while end - 8 >= prefix and end >= 8:
        end -= 8
        var word = word_be(h, end)
        var mask = has_zero_byte(word ^ m1) | has_zero_byte(word ^ m2)
        if mask != 0:
            return end + 7 - (trailing_zeros(mask) >> 3)
    var i = prefix - 1
    while i >= 0:
        var b = h[i]
        if b == n1 or b == n2:
            return i
        i -= 1
    return -1


def memrchr[o: ImmOrigin](n1: UInt8, h: Span[UInt8, o]) -> Int:
    var m1 = splat(n1)
    var prefix = len(h) % 8
    var end = len(h)
    while end - 8 >= prefix and end >= 8:
        end -= 8
        var mask = has_zero_byte(word_be(h, end) ^ m1)
        if mask != 0:
            return end + 7 - (trailing_zeros(mask) >> 3)
    var i = prefix - 1
    while i >= 0:
        if h[i] == n1:
            return i
        i -= 1
    return -1


def memmem[o: ImmOrigin, p: ImmOrigin](h: Span[UInt8, o], needle: Span[UInt8, p]) -> Int:
    if len(needle) == 0:
        return 0
    if len(needle) > len(h):
        return -1
    if len(needle) == 1:
        return memchr(needle[0], h)
    var first = needle[0]
    var last_idx = len(needle) - 1
    var last = needle[last_idx]
    var limit = len(h) - len(needle) + 1
    var pos = 0
    while pos < limit:
        var rel = memchr(first, h[pos:limit])
        if rel < 0:
            break
        var idx = pos + rel
        if h[idx + last_idx] == last and _mid_eq(h, idx, needle, last_idx):
            return idx
        pos = idx + 1
    return -1


def _mid_eq[o: ImmOrigin, p: ImmOrigin](h: Span[UInt8, o], idx: Int, needle: Span[UInt8, p], last_idx: Int) -> Bool:
    for k in range(1, last_idx):
        if h[idx + k] != needle[k]:
            return False
    return True


def rmemmem[o: ImmOrigin, p: ImmOrigin](h: Span[UInt8, o], needle: Span[UInt8, p]) -> Int:
    if len(needle) == 0:
        return len(h)
    if len(needle) > len(h):
        return -1
    if len(needle) == 1:
        return memrchr(needle[0], h)
    var first = needle[0]
    var last_idx = len(needle) - 1
    var last = needle[last_idx]
    var end = len(h) - len(needle) + 1
    while end > 0:
        var idx = memrchr(first, h[:end])
        if idx < 0:
            break
        if h[idx + last_idx] == last and _mid_eq(h, idx, needle, last_idx):
            return idx
        end = idx
    return -1
