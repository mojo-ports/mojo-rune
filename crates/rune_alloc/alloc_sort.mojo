# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/sort.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact slice-sorting helpers.

Deviations: no closures, so `small_sort_unstable_by` is expressed through the
`Sortable` trait (index based, as upstream's erased version) and
`sort_by_u64_key_stable` takes the keys precomputed in a List (key(item) is
evaluated once per item either way). Integer sorts use a bottom-up merge sort
(results are identical to any correct sort for totally ordered values).
"""

comptime INSERTION_THRESHOLD = 20
comptime INLINE_KEY_CAP = 32


def f32_sort_key(v: Float32) -> UInt32:
    return f32_sort_key_bits(UInt32(v.to_bits()))


def f32_sort_key_bits(bits: UInt32) -> UInt32:
    var mask: UInt32
    if (bits & (UInt32(1) << 31)) != 0:
        mask = 0xFFFF_FFFF
    else:
        mask = UInt32(1) << 31
    return bits ^ mask


def sort_u64(mut s: List[UInt64]):
    var n = len(s)
    var tmp = List[UInt64](length=n, fill=0)
    var width = 1
    while width < n:
        var lo = 0
        while lo < n:
            var mid = min(lo + width, n)
            var hi = min(lo + 2 * width, n)
            var i = lo
            var j = mid
            var k = lo
            while i < mid and j < hi:
                if s[j] < s[i]:
                    tmp[k] = s[j]
                    j += 1
                else:
                    tmp[k] = s[i]
                    i += 1
                k += 1
            while i < mid:
                tmp[k] = s[i]
                i += 1
                k += 1
            while j < hi:
                tmp[k] = s[j]
                j += 1
                k += 1
            lo += 2 * width
        for t in range(n):
            s[t] = tmp[t]
        width *= 2


def sort_u32(mut s: List[UInt32]):
    var w = List[UInt64]()
    for i in range(len(s)):
        w.append(UInt64(s[i]))
    sort_u64(w)
    for i in range(len(s)):
        s[i] = UInt32(w[i])


def sort_usize(mut s: List[Int]):
    var w = List[UInt64]()
    for i in range(len(s)):
        w.append(UInt64(s[i]))
    sort_u64(w)
    for i in range(len(s)):
        s[i] = Int(w[i])


@fieldwise_init
struct PairU64U32(Copyable, ImplicitlyCopyable):
    var key: UInt64
    var value: UInt32

    def less(self, o: Self) -> Bool:
        return self.key < o.key or (self.key == o.key and self.value < o.value)


def sort_u64_u32_pairs(mut s: List[PairU64U32]):
    var n = len(s)
    var tmp = s.copy()
    var width = 1
    while width < n:
        var lo = 0
        while lo < n:
            var mid = min(lo + width, n)
            var hi = min(lo + 2 * width, n)
            var i = lo
            var j = mid
            var k = lo
            while i < mid and j < hi:
                if s[j].less(s[i]):
                    tmp[k] = s[j]
                    j += 1
                else:
                    tmp[k] = s[i]
                    i += 1
                k += 1
            while i < mid:
                tmp[k] = s[i]
                i += 1
                k += 1
            while j < hi:
                tmp[k] = s[j]
                j += 1
                k += 1
            lo += 2 * width
        for t in range(n):
            s[t] = tmp[t]
        width *= 2


def sort_u32_pairs(mut s: List[PairU64U32]):
    sort_u64_u32_pairs(s)


trait Sortable:
    def lt(mut self, a: Int, b: Int) -> Bool:
        ...

    def swap(mut self, a: Int, b: Int):
        ...


def small_sort_unstable_erased[S: Sortable](length: Int, mut items: S):
    if length < 2:
        return
    if length <= INSERTION_THRESHOLD:
        insertion_sort_erased(length, items)
        return
    var start = length // 2
    while start > 0:
        start -= 1
        sift_down_erased(start, length, items)
    var end = length
    while end > 1:
        end -= 1
        items.swap(0, end)
        sift_down_erased(0, end, items)


def insertion_sort_erased[S: Sortable](length: Int, mut items: S):
    var i = 1
    while i < length:
        var j = i
        while j > 0 and items.lt(j, j - 1):
            items.swap(j - 1, j)
            j -= 1
        i += 1


def sift_down_erased[S: Sortable](root_in: Int, end: Int, mut items: S):
    var root = root_in
    while True:
        var left = root * 2 + 1
        if left >= end:
            break
        var largest = left
        var right = left + 1
        if right < end and items.lt(left, right):
            largest = right
        if not items.lt(root, largest):
            break
        items.swap(root, largest)
        root = largest


def small_sort_unstable_by[T: Copyable](mut items: List[T], lt: def(T, T) thin -> Bool):
    """`small_sort_unstable_by`: insertion sort up to 20 items, heapsort above.

    Unstable for len > 20 (same algorithm and swap sequence as upstream, so tie order matches).
    """
    var length = len(items)
    if length < 2:
        return
    if length <= INSERTION_THRESHOLD:
        var i = 1
        while i < length:
            var j = i
            while j > 0 and lt(items[j], items[j - 1]):
                items.swap_elements(j - 1, j)
                j -= 1
            i += 1
        return
    var start = length // 2
    while start > 0:
        start -= 1
        _sift_down_by(items, start, length, lt)
    var end = length
    while end > 1:
        end -= 1
        items.swap_elements(0, end)
        _sift_down_by(items, 0, end, lt)


def _sift_down_by[T: Copyable](mut items: List[T], root_in: Int, end: Int, lt: def(T, T) thin -> Bool):
    var root = root_in
    while True:
        var left = root * 2 + 1
        if left >= end:
            break
        var largest = left
        var right = left + 1
        if right < end and lt(items[left], items[right]):
            largest = right
        if not lt(items[root], items[largest]):
            break
        items.swap_elements(root, largest)
        root = largest


def sort_by_u64_key_stable[T: Copyable](mut data: List[T], keys: List[UInt64]) raises:
    """Stable sort of `data` by `keys[i]` (keys[i] is the key of data[i])."""
    var length = len(data)
    if length < 2:
        return
    if length > 0xFFFF_FFFF:
        raise Error("sort_by_u64_key_stable requires slice.len() <= u32::MAX")
    var sorted = True
    for i in range(1, length):
        if keys[i] < keys[i - 1]:
            sorted = False
            break
    if sorted:
        return
    var pairs = List[PairU64U32]()
    for i in range(length):
        pairs.append(PairU64U32(keys[i], UInt32(i)))
    apply_u64_key_permutation(data, pairs)


def apply_u64_key_permutation[T: Copyable](mut data: List[T], mut keys: List[PairU64U32]):
    sort_u64_u32_pairs(keys)
    for start in range(len(keys)):
        if keys[start].value == 0xFFFF_FFFF:
            continue
        var cur = start
        while True:
            var src = Int(keys[cur].value)
            keys[cur].value = 0xFFFF_FFFF
            if src == start:
                break
            data.swap_elements(cur, src)
            cur = src
