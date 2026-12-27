# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/sort.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable in-place sorting by a `String` key computed once per element.

Rust routes through an index sort on `(key, index)` pairs (a total order, so any correct sort gives the
same permutation) and applies the permutation in place by cycles; the same is done here with a merge
sort on the indices.
"""

from rune_spell.spell_util import str_lt


def _is_sorted(keys: List[String]) -> Bool:
    for i in range(1, len(keys)):
        if str_lt(keys[i], keys[i - 1]):
            return False
    return True


def _less(keys: List[String], a: Int, b: Int) -> Bool:
    """`(keys[a], a) < (keys[b], b)`."""
    if str_lt(keys[a], keys[b]):
        return True
    if str_lt(keys[b], keys[a]):
        return False
    return a < b


def sorted_order(keys: List[String]) -> List[Int]:
    """The permutation sorting `keys` by `(key, index)`."""
    var n = len(keys)
    var order = List[Int](capacity=n)
    for i in range(n):
        order.append(i)
    var tmp = List[Int](length=n, fill=0)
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
                if _less(keys, order[j], order[i]):
                    tmp[k] = order[j]
                    j += 1
                else:
                    tmp[k] = order[i]
                    i += 1
                k += 1
            while i < mid:
                tmp[k] = order[i]
                i += 1
                k += 1
            while j < hi:
                tmp[k] = order[j]
                j += 1
                k += 1
            lo += 2 * width
        for x in range(n):
            order[x] = tmp[x]
        width *= 2
    return order^


def apply_permutation[T: Copyable & Deinitable](mut slice: List[T], mut order: List[Int]):
    """Permutes `slice` in place so each slot `i` receives the element originally at `order[i]`.
    `order` is overwritten with `-1` sentinels as cycles are followed."""
    for start in range(len(order)):
        if order[start] == -1:
            continue
        var cur = start
        while True:
            var src = order[cur]
            order[cur] = -1
            if src == start:
                break
            var t = slice[cur].copy()
            slice[cur] = slice[src].copy()
            slice[src] = t^
            cur = src


def by_cached_str_key[T: Copyable & Deinitable](mut items: List[T], keys: List[String]):
    """Sorts `items` stably by `keys[i]` (one key per element, computed by the caller once)."""
    if len(items) < 2:
        return
    if _is_sorted(keys):
        return
    var order = sorted_order(keys)
    apply_permutation(items, order)
