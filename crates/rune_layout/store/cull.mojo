# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/cull.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure interval helpers of the culled-column cache (60.12, partial).

Ported: `keep_two_largest`, `runs_contain`, `insert_cleared_run`, `remove_cleared_index` and
`first_overflow_row_y` (cull.rs). A run is a half-open `[lo, hi)` interval of row ordinals. A cleared-run
set holds at most two runs, stored as a `List[Run]` of length 2 with `Run(0, 0)` marking an empty slot.

Not ported yet: the `CulledColumnCache` struct, `uniform_culled_run_end` and the `LayoutStore` methods in
cull.rs. They need the store's cache fields (store/mod.mojo) and the partial-commit undo log (60.11, 60.12).
"""
from std.collections import Optional


@fieldwise_init
struct Run(Copyable, ImplicitlyCopyable):
    """A half-open interval `[lo, hi)`. `lo >= hi` is empty."""

    var lo: UInt32
    var hi: UInt32


def _run_lt(a: Run, b: Run) -> Bool:
    """Tuple ordering of `(lo, hi)`, as upstream compares `(u32, u32)` pairs."""
    return a.lo < b.lo or (a.lo == b.lo and a.hi < b.hi)


def _run_len(r: Run) -> UInt32:
    return r.hi - r.lo


def _swap(mut items: List[Run], i: Int, j: Int):
    var t = items[i].copy()
    items[i] = items[j].copy()
    items[j] = t^


def keep_two_largest(items: List[Run], n: Int) -> List[Run]:
    """Keeps the two longest of the first `n` runs (`n <= 3`); the dropped one is the shortest.

    Returns a list of length 2. Unused entries are `Run(0, 0)`."""
    var out = List[Run]()
    out.append(Run(0, 0))
    out.append(Run(0, 0))
    if n == 0:
        return out^
    if n == 1:
        out[0] = items[0].copy()
        return out^
    if n == 2:
        out[0] = items[0].copy()
        out[1] = items[1].copy()
        return out^
    var l0 = _run_len(items[0])
    var l1 = _run_len(items[1])
    var l2 = _run_len(items[2])
    if l0 <= l1 and l0 <= l2:
        out[0] = items[1].copy()
        out[1] = items[2].copy()
    elif l1 <= l2:
        out[0] = items[0].copy()
        out[1] = items[2].copy()
    else:
        out[0] = items[0].copy()
        out[1] = items[1].copy()
    return out^


def runs_contain(runs: List[Run], from_: UInt32, to: UInt32) -> Bool:
    """True when `[from_, to)` lies inside one run. An empty query is always contained."""
    if from_ >= to:
        return True
    return (runs[0].lo <= from_ and to <= runs[0].hi) or (runs[1].lo <= from_ and to <= runs[1].hi)


def insert_cleared_run(mut runs: List[Run], from_: UInt32, to: UInt32):
    """Adds `[from_, to)` to the run set, merging adjacent and overlapping runs."""
    if from_ >= to:
        return
    var items = List[Run]()
    for i in range(2):
        if runs[i].lo < runs[i].hi:
            items.append(runs[i].copy())
    items.append(Run(from_, to))
    var n = len(items)
    if n >= 2 and _run_lt(items[1], items[0]):
        _swap(items, 0, 1)
    if n == 3:
        if _run_lt(items[2], items[1]):
            _swap(items, 1, 2)
        if _run_lt(items[1], items[0]):
            _swap(items, 0, 1)
    var merged = List[Run]()
    for k in range(n):
        var r = items[k].copy()
        var m = len(merged)
        if m > 0 and r.lo <= merged[m - 1].hi:
            var last = merged[m - 1].copy()
            last.hi = max(last.hi, r.hi)
            merged[m - 1] = last^
        else:
            merged.append(r^)
    runs = keep_two_largest(merged, len(merged))


def remove_cleared_index(mut runs: List[Run], k: UInt32):
    """Removes row ordinal `k` from the run set, splitting the run that contains it."""
    var out = List[Run]()
    for i in range(2):
        var from_ = runs[i].lo
        var to = runs[i].hi
        if from_ >= to:
            continue
        if k < from_ or k >= to:
            out.append(Run(from_, to))
        else:
            if from_ < k:
                out.append(Run(from_, k))
            if k + 1 < to:
                out.append(Run(k + 1, to))
    runs = keep_two_largest(out, len(out))


def first_overflow_row_y(
    start_y: Float32,
    gap: Float32,
    margin_top: Float32,
    step: Float32,
    count: UInt32,
    first_row_y: Float32,
    last_row_y: Float32,
    border_top: Float32,
    ch: Float32,
    is_scroll: Bool,
) -> Optional[Float32]:
    """First row whose bottom edge passes `border_top`, or None when no row in the run overflows."""
    if not is_scroll or (first_row_y - border_top) + ch > 0.0:
        return Optional[Float32](first_row_y)
    if (last_row_y - border_top) + ch <= 0.0:
        return None
    var probe_y = start_y
    for _ in range(count):
        var ry = (probe_y + gap) + margin_top
        if (ry - border_top) + ch > 0.0:
            return Optional[Float32](ry)
        probe_y += step
    return None
