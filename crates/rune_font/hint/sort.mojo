# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/sort.rs (small_sort_unstable_by)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The `small_sort_unstable_by` used by the light autohinter, with the same element order.

Rune's sort is an insertion sort for up to 20 elements and a heapsort above that. The autohinter
depends on the exact order of ties, so the same two algorithms are used here.

Deviation: the Rust closure comparator becomes a `lt` method on a key struct (`LessKey`). The
`total_cmp` ordering of Rust floats is `total_lt_f32` (bit comparison, so -0.0 < +0.0 and NaN
sorts at the ends, as in `f32::total_cmp`).
"""
from std.memory import bitcast

comptime INSERTION_THRESHOLD = 20


def total_lt_f32(a: Float32, b: Float32) -> Bool:
    """`a.total_cmp(&b).is_lt()` for `f32`."""
    var ia = bitcast[DType.int32](a)
    var ib = bitcast[DType.int32](b)
    if ia < 0:
        ia = ia ^ 0x7FFFFFFF
    if ib < 0:
        ib = ib ^ 0x7FFFFFFF
    return ia < ib


trait LessKey(Copyable, ImplicitlyCopyable, Deinitable):
    def lt(self, other: Self) -> Bool:
        ...


def small_sort_unstable[T: LessKey](mut items: List[T]):
    """`small_sort_unstable_by`: insertion sort up to 20 items, heapsort above."""
    var n = len(items)
    if n < 2:
        return
    if n <= INSERTION_THRESHOLD:
        var i = 1
        while i < n:
            var j = i
            while j > 0 and items[j].lt(items[j - 1]):
                var tmp = items[j]
                items[j] = items[j - 1]
                items[j - 1] = tmp
                j -= 1
            i += 1
        return
    var start = n // 2
    while start > 0:
        start -= 1
        _sift_down(items, start, n)
    var end = n
    while end > 1:
        end -= 1
        var tmp = items[0]
        items[0] = items[end]
        items[end] = tmp
        _sift_down(items, 0, end)


def _sift_down[T: LessKey](mut items: List[T], start: Int, end: Int):
    var root = start
    while True:
        var left = root * 2 + 1
        if left >= end:
            break
        var largest = left
        var right = left + 1
        if right < end and items[left].lt(items[right]):
            largest = right
        if not items[root].lt(items[largest]):
            break
        var tmp = items[root]
        items[root] = items[largest]
        items[largest] = tmp
        root = largest


@fieldwise_init
struct FloatKey(Copyable, ImplicitlyCopyable, LessKey):
    var v: Float32

    def lt(self, other: Self) -> Bool:
        return total_lt_f32(self.v, other.v)


@fieldwise_init
struct IndexedFloatKey(Copyable, ImplicitlyCopyable, LessKey):
    """A float sort key carrying the index of the item it belongs to."""
    var v: Float32
    var idx: Int

    def lt(self, other: Self) -> Bool:
        return total_lt_f32(self.v, other.v)
