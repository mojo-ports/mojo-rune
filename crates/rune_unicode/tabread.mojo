# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/lookup.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Readers for the hex-encoded little-endian tables in `tables.mojo`."""


@always_inline
def hexval(c: UInt8) -> UInt64:
    # '0'..'9' -> 0..9, 'a'..'f' -> 10..15
    return UInt64((c & 0xF) + 9 * (c >> 6))


@always_inline
def rd[o: ImmOrigin](t: Span[UInt8, o], idx: Int, width: Int) -> UInt64:
    """Reads the `idx`-th little-endian element of `width` bytes."""
    var base = idx * width * 2
    var v: UInt64 = 0
    for k in range(width):
        var p = base + (width - 1 - k) * 2
        v = (v << 8) | (hexval(t[p]) << 4) | hexval(t[p + 1])
    return v


def bsearch[
    o: ImmOrigin
](t: Span[UInt8, o], n: Int, width: Int, key: UInt64, shift: Int, mask: UInt64) -> Int:
    """Binary search by `(elem >> shift) & mask`; returns the index or -1 (`binary_search_by_key`)."""
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var k = (rd(t, mid, width) >> UInt64(shift)) & mask
        if k == key:
            return mid
        if k < key:
            lo = mid + 1
        else:
            hi = mid
    return -1


def partition_point_le[
    o: ImmOrigin
](t: Span[UInt8, o], n: Int, width: Int, key: UInt64, mask: UInt64) -> Int:
    """Number of leading elements with `(elem & mask) <= key` (`partition_point`)."""
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if (rd(t, mid, width) & mask) <= key:
            lo = mid + 1
        else:
            hi = mid
    return lo
