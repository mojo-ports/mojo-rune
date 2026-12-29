# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/sparse.rs (sort helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sort helpers for scene slot lists (sparse.rs `sort_u32`, `sort_slots_by_order`, `sort_slots_by_u64_keys`).

Each helper sorts in place and returns the same multiset in the same order as upstream. Upstream routes the sort
through rune-alloc's shared helpers; here one heapsort per key type is used (no closures in Mojo 1.3, no
allocation-free ipnsort copies). Results are fully determined by the keys (ties broken by slot index), so the
algorithm choice does not change any output. The Mojo scene does not call these helpers yet; they exist so the
upstream sparse-sort test ports one to one.
"""


def _is_sorted_u32(slots: List[UInt32]) -> Bool:
    for i in range(1, len(slots)):
        if slots[i] < slots[i - 1]:
            return False
    return True


def _sift_down_u32(mut a: List[UInt32], start: Int, end: Int):
    var root = start
    while True:
        var child = 2 * root + 1
        if child >= end:
            return
        if child + 1 < end and a[child] < a[child + 1]:
            child += 1
        if a[root] < a[child]:
            var t = a[root]
            a[root] = a[child]
            a[child] = t
            root = child
        else:
            return


def sort_u32(mut slots: List[UInt32]):
    """Ascending in-place sort of `u32` slot values (upstream skips the sort when already ascending)."""
    if _is_sorted_u32(slots):
        return
    var n = len(slots)
    var start = n // 2 - 1
    while start >= 0:
        _sift_down_u32(slots, start, n)
        start -= 1
    var end = n - 1
    while end > 0:
        var t = slots[0]
        slots[0] = slots[end]
        slots[end] = t
        _sift_down_u32(slots, 0, end)
        end -= 1


def _pair_less(k1: UInt64, s1: UInt32, k2: UInt64, s2: UInt32) -> Bool:
    return k1 < k2 or (k1 == k2 and s1 < s2)


def _sift_down_pairs(mut keys: List[UInt64], mut vals: List[UInt32], start: Int, end: Int):
    var root = start
    while True:
        var child = 2 * root + 1
        if child >= end:
            return
        if child + 1 < end and _pair_less(keys[child], vals[child], keys[child + 1], vals[child + 1]):
            child += 1
        if _pair_less(keys[root], vals[root], keys[child], vals[child]):
            var tk = keys[root]
            keys[root] = keys[child]
            keys[child] = tk
            var tv = vals[root]
            vals[root] = vals[child]
            vals[child] = tv
            root = child
        else:
            return


def sort_slots_by_order(mut slots: List[UInt32], order_pos: List[UInt32], order: List[UInt32]):
    """Sorts active slot indices by ascending `order_pos[slot]`, where `order[order_pos[slot]] == slot`.

    Positions are mapped back through `order` after the sort; when the mapping is the identity the mapping step is
    skipped (no output change).
    """
    var n = len(slots)
    if n < 2:
        return
    var sorted = True
    for i in range(1, n):
        if order_pos[Int(slots[i])] < order_pos[Int(slots[i - 1])]:
            sorted = False
            break
    if sorted:
        return
    var identity = True
    for i in range(n):
        var s = slots[i]
        var pos = order_pos[Int(s)]
        identity = identity and pos == s
        slots[i] = pos
    sort_u32(slots)
    if not identity:
        for i in range(n):
            slots[i] = order[Int(slots[i])]


def sort_slots_by_u64_keys(mut slots: List[UInt32], keys: List[UInt64]):
    """Sorts `slots` in place by ascending `(keys[slot], slot)`; equal keys keep ascending slot order."""
    var n = len(slots)
    if n < 2:
        return
    var sorted = True
    for i in range(1, n):
        var a = Int(slots[i - 1])
        var b = Int(slots[i])
        if not (keys[a] < keys[b] or (keys[a] == keys[b] and slots[i - 1] <= slots[i])):
            sorted = False
            break
    if sorted:
        return
    var pk = List[UInt64]()
    var pv = List[UInt32]()
    for i in range(n):
        pk.append(keys[Int(slots[i])])
        pv.append(slots[i])
    var start = n // 2 - 1
    while start >= 0:
        _sift_down_pairs(pk, pv, start, n)
        start -= 1
    var end = n - 1
    while end > 0:
        var tk = pk[0]
        pk[0] = pk[end]
        pk[end] = tk
        var tv = pv[0]
        pv[0] = pv[end]
        pv[end] = tv
        _sift_down_pairs(pk, pv, 0, end)
        end -= 1
    for i in range(n):
        slots[i] = pv[i]
