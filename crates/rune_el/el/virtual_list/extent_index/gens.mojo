# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/virtual_list/extent_index/gens.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Generation-tagged leaf storage (`LeafGens`) and `O(log N)` stale-range queries for the
extent index.

Deviations from the Rust module:
- `LeafGens` is a union. Rust `&mut Vec<u32>` access is replaced by copy-modify-assign on
  the payload (at most `MAX_LEAF` entries, so the copy is cheap). Methods that Rust exposes on
  `&mut self` become free functions that take `mut gens: LeafGens`.
- `Vec::capacity` is `List.capacity()`; `heap_bytes` reports that capacity.
- `LeafGens::Mixed` values and `Vec` operations use `List` methods with the same order.
"""

from rune_el.el.virtual_list.extent_index.tree import (
    MAX_LEAF,
    Node,
    Run,
    checked_count_add,
    sum_children,
    sum_runs,
)


union LeafGens(Copyable):
    """Per-run generations inside a leaf node.

    `Uniform` allocates no heap memory and is used whenever every run in the leaf belongs to
    the same generation. `Mixed` holds one generation per run while a leaf is partially
    reconciled and collapses back to `Uniform` once all entries agree.
    """

    case Uniform(UInt32)
    case Mixed(List[UInt32])


def _uniform_of(gens: LeafGens) -> Optional[UInt32]:
    match gens:
        case LeafGens.Uniform(g):
            return Optional[UInt32](g)
        case LeafGens.Mixed(_):
            return Optional[UInt32]()


def _repeat(g: UInt32, n: Int) -> List[UInt32]:
    var v = List[UInt32](capacity=n)
    for _ in range(n):
        v.append(g)
    return v^


def _mixed_copy(gens: LeafGens, len: Int) -> List[UInt32]:
    """Per-run generations of `gens` as a fresh list (`len` entries for `Uniform`)."""
    match gens:
        case LeafGens.Uniform(g):
            return _repeat(g, len)
        case LeafGens.Mixed(v):
            return v.copy()


def leaf_gens_get(gens: LeafGens, index: Int) -> UInt32:
    match gens:
        case LeafGens.Uniform(g):
            return g
        case LeafGens.Mixed(v):
            return v[index]


def leaf_gens_first(gens: LeafGens) -> UInt32:
    match gens:
        case LeafGens.Uniform(g):
            return g
        case LeafGens.Mixed(v):
            return v[0]


def leaf_gens_last(gens: LeafGens) -> UInt32:
    match gens:
        case LeafGens.Uniform(g):
            return g
        case LeafGens.Mixed(v):
            if len(v) == 0:
                return 0
            return v[len(v) - 1]


def leaf_gens_collapse(mut gens: LeafGens):
    var target = Optional[UInt32]()
    match gens:
        case LeafGens.Mixed(v):
            if len(v) > 0:
                var first = v[0]
                var all_equal = True
                for g in v:
                    if g != first:
                        all_equal = False
                        break
                if all_equal:
                    target = Optional[UInt32](first)
        case LeafGens.Uniform(_):
            pass
    if target:
        gens = LeafGens.Uniform(target.value())


def leaf_gens_equal(a: LeafGens, b: LeafGens) -> Bool:
    """Rust `PartialEq` for `LeafGens`: same variant and same payload."""
    match a:
        case LeafGens.Uniform(ga):
            match b:
                case LeafGens.Uniform(gb):
                    return ga == gb
                case LeafGens.Mixed(_):
                    return False
        case LeafGens.Mixed(va):
            match b:
                case LeafGens.Uniform(_):
                    return False
                case LeafGens.Mixed(vb):
                    if len(va) != len(vb):
                        return False
                    for i in range(len(va)):
                        if va[i] != vb[i]:
                            return False
                    return True


def leaf_gens_set(mut gens: LeafGens, len: Int, index: Int, generation: UInt32):
    var uni = _uniform_of(gens)
    if uni:
        var g = uni.value()
        if g == generation:
            return
        if len == 1:
            gens = LeafGens.Uniform(generation)
            return
        var v = _repeat(g, len)
        v[index] = generation
        gens = LeafGens.Mixed(v^)
        return
    var v = _mixed_copy(gens, len)
    v[index] = generation
    gens = LeafGens.Mixed(v^)
    leaf_gens_collapse(gens)


def leaf_gens_insert(mut gens: LeafGens, old_len: Int, index: Int, generation: UInt32):
    var uni = _uniform_of(gens)
    if uni:
        if uni.value() == generation:
            return
        var v = _repeat(uni.value(), old_len)
        v.insert(index, generation)
        gens = LeafGens.Mixed(v^)
        return
    var v = _mixed_copy(gens, old_len)
    v.insert(index, generation)
    gens = LeafGens.Mixed(v^)


def leaf_gens_remove(mut gens: LeafGens, index: Int):
    match gens:
        case LeafGens.Uniform(_):
            return
        case LeafGens.Mixed(_):
            pass
    var v = _mixed_copy(gens, 0)
    _ = v.pop(index)
    gens = LeafGens.Mixed(v^)
    leaf_gens_collapse(gens)


def leaf_gens_splice_two(
    mut gens: LeafGens, old_len: Int, index: Int, first: UInt32, second: UInt32
):
    var uni = _uniform_of(gens)
    if uni:
        if uni.value() == first and uni.value() == second:
            return
        var v = _repeat(uni.value(), old_len)
        v.insert(index, first)
        v.insert(index + 1, second)
        gens = LeafGens.Mixed(v^)
        return
    var v = _mixed_copy(gens, old_len)
    v.insert(index, first)
    v.insert(index + 1, second)
    gens = LeafGens.Mixed(v^)


def leaf_gens_split_off(mut gens: LeafGens, mid: Int) -> LeafGens:
    var uni = _uniform_of(gens)
    if uni:
        return LeafGens.Uniform(uni.value())
    var v = _mixed_copy(gens, 0)
    var left = List[UInt32](capacity=mid)
    var right = List[UInt32](capacity=len(v) - mid)
    for i in range(len(v)):
        if i < mid:
            left.append(v[i])
        else:
            right.append(v[i])
    gens = LeafGens.Mixed(left^)
    leaf_gens_collapse(gens)
    var out = LeafGens.Mixed(right^)
    leaf_gens_collapse(out)
    return out^


def leaf_gens_append_from(
    mut gens: LeafGens,
    self_len: Int,
    other: LeafGens,
    other_len: Int,
    skip_first: Bool,
):
    var take = other_len
    if skip_first:
        take = other_len - 1 if other_len > 0 else 0
    if take == 0:
        return
    if self_len == 0:
        match other:
            case LeafGens.Uniform(g):
                gens = LeafGens.Uniform(g)
            case LeafGens.Mixed(src):
                var v = src.copy()
                if skip_first:
                    # Rust `v.get(1..).split_first()`: needs at least two entries.
                    var collapsed = Optional[UInt32]()
                    if len(v) >= 2:
                        var first = v[1]
                        var all_equal = True
                        for i in range(2, len(v)):
                            if v[i] != first:
                                all_equal = False
                                break
                        if all_equal:
                            collapsed = Optional[UInt32](first)
                    if collapsed:
                        gens = LeafGens.Uniform(collapsed.value())
                    else:
                        if len(v) > 0:
                            _ = v.pop(0)
                        gens = LeafGens.Mixed(v^)
                else:
                    gens = LeafGens.Mixed(v^)
                    leaf_gens_collapse(gens)
        return
    var uni_self = _uniform_of(gens)
    match other:
        case LeafGens.Uniform(b):
            if uni_self:
                var a = uni_self.value()
                if a == b:
                    return
                var v = _repeat(a, self_len)
                for _ in range(take):
                    v.append(b)
                gens = LeafGens.Mixed(v^)
                return
            var v = _mixed_copy(gens, self_len)
            for _ in range(take):
                v.append(b)
            gens = LeafGens.Mixed(v^)
            leaf_gens_collapse(gens)
        case LeafGens.Mixed(bv):
            var v = _mixed_copy(gens, self_len)
            var start = 1 if skip_first else 0
            for i in range(start, len(bv)):
                v.append(bv[i])
            gens = LeafGens.Mixed(v^)
            leaf_gens_collapse(gens)


def leaf_gens_heap_bytes(gens: LeafGens) -> Int:
    match gens:
        case LeafGens.Uniform(_):
            return 0
        case LeafGens.Mixed(v):
            return v.capacity() * 4


def leaf_gens_is_mixed(gens: LeafGens) -> Bool:
    match gens:
        case LeafGens.Uniform(_):
            return False
        case LeafGens.Mixed(_):
            return True


def normalize_generations_in_node(mut node: Node, current: UInt32):
    """Normalizes all generations on `u32::MAX` wrap: `< current` -> `0`, `>= current` -> `1`."""
    if node.is_leaf:
        var uni = _uniform_of(node.gens)
        if uni:
            node.gens = LeafGens.Uniform(UInt32(1) if uni.value() >= current else UInt32(0))
        else:
            var v = _mixed_copy(node.gens, 0)
            for i in range(len(v)):
                v[i] = UInt32(1) if v[i] >= current else UInt32(0)
            node.gens = LeafGens.Mixed(v^)
            leaf_gens_collapse(node.gens)
        node.summary = sum_runs(node.runs, node.gens)
    else:
        for i in range(len(node.children)):
            normalize_generations_in_node(node.children[i], current)
        node.summary = sum_children(node.children)


def raw_extent_and_gen(node: Node, index: Int) -> Optional[Tuple[Float64, UInt32]]:
    """Returns `(raw_extent, generation)` for `index` inside `node`, or `None` if out of bounds."""
    if node.is_leaf:
        var rem = index
        for i in range(len(node.runs)):
            var r = node.runs[i]
            if rem < r.count:
                return Optional[Tuple[Float64, UInt32]]((r.extent, leaf_gens_get(node.gens, i)))
            rem -= r.count
        return Optional[Tuple[Float64, UInt32]]()
    var rem = index
    for i in range(len(node.children)):
        var cnt = node.children[i].summary.count
        if rem < cnt:
            return raw_extent_and_gen(node.children[i], rem)
        rem -= cnt
    return Optional[Tuple[Float64, UInt32]]()


def first_stale_in_node(
    node: Node, base: Int, q_start: Int, q_end: Int, current_gen: UInt32
) -> Optional[Tuple[Int, Int, UInt32]]:
    """First contiguous run range `(start, end)` and its generation inside `[q_start, q_end)`
    whose generation is strictly less than `current_gen`. Fresh subtrees are skipped in `O(1)`
    via `Summary.min_gen`.
    """
    var end = base + node.summary.count
    if node.summary.min_gen >= current_gen or q_start >= end or q_end <= base:
        return Optional[Tuple[Int, Int, UInt32]]()
    if node.is_leaf:
        var pos = base
        for i in range(len(node.runs)):
            var r = node.runs[i]
            var run_end = pos + r.count
            var run_gen = leaf_gens_get(node.gens, i)
            if run_end > q_start and pos < q_end and run_gen < current_gen:
                return Optional[Tuple[Int, Int, UInt32]](
                    (max(pos, q_start), min(run_end, q_end), run_gen)
                )
            pos = run_end
            if pos >= q_end:
                break
        return Optional[Tuple[Int, Int, UInt32]]()
    var pos = base
    for i in range(len(node.children)):
        var cnt = node.children[i].summary.count
        var child_end = pos + cnt
        if (
            child_end > q_start
            and pos < q_end
            and node.children[i].summary.min_gen < current_gen
        ):
            var found = first_stale_in_node(node.children[i], pos, q_start, q_end, current_gen)
            if found:
                return found
        pos = child_end
        if pos >= q_end:
            break
    return Optional[Tuple[Int, Int, UInt32]]()


def last_stale_in_node(
    node: Node, base: Int, q_start: Int, q_end: Int, current_gen: UInt32
) -> Optional[Tuple[Int, Int]]:
    """Last contiguous run range `(start, end)` inside `[q_start, q_end)` whose generation is
    strictly less than `current_gen`. Fresh subtrees are skipped in `O(1)` via `Summary.min_gen`.
    """
    var end = base + node.summary.count
    if node.summary.min_gen >= current_gen or q_start >= end or q_end <= base:
        return Optional[Tuple[Int, Int]]()
    if node.is_leaf:
        var pos = end
        var i = len(node.runs) - 1
        while i >= 0:
            var r = node.runs[i]
            var run_start = pos - r.count
            if pos > q_start and run_start < q_end and leaf_gens_get(node.gens, i) < current_gen:
                return Optional[Tuple[Int, Int]]((max(run_start, q_start), min(pos, q_end)))
            pos = run_start
            if pos <= q_start:
                break
            i -= 1
        return Optional[Tuple[Int, Int]]()
    var pos = end
    var i = len(node.children) - 1
    while i >= 0:
        var cnt = node.children[i].summary.count
        var child_start = pos - cnt
        if (
            pos > q_start
            and child_start < q_end
            and node.children[i].summary.min_gen < current_gen
        ):
            var found = last_stale_in_node(node.children[i], child_start, q_start, q_end, current_gen)
            if found:
                return found
        pos = child_start
        if pos <= q_start:
            break
        i -= 1
    return Optional[Tuple[Int, Int]]()


union MergedLeaf(Copyable):
    """Result of concatenating two leaf run/generation vectors."""

    case One(List[Run], LeafGens)
    case Two(List[Run], LeafGens, List[Run], LeafGens)


def merge_leaf_runs(
    var a_runs: List[Run],
    var a_gens: LeafGens,
    var b_runs: List[Run],
    var b_gens: LeafGens,
) -> MergedLeaf:
    """Keeps `runs` and `gens` synchronized on single-leaf splits when merging leaves."""
    var a_len = len(a_runs)
    var b_len = len(b_runs)
    var merged_seam = False
    if b_len > 0:
        var first = b_runs[0]
        var n = len(a_runs)
        if n > 0 and a_runs[n - 1].same_extent(first) and leaf_gens_last(a_gens) == leaf_gens_first(b_gens):
            a_runs[n - 1].count = checked_count_add(a_runs[n - 1].count, first.count)
            merged_seam = True
        else:
            a_runs.append(first)
        for i in range(1, b_len):
            a_runs.append(b_runs[i])
    leaf_gens_append_from(a_gens, a_len, b_gens, b_len, merged_seam)
    if len(a_runs) <= MAX_LEAF:
        return MergedLeaf.One(a_runs^, a_gens^)
    var mid = len(a_runs) // 2
    var right_runs = List[Run](capacity=len(a_runs) - mid)
    for i in range(mid, len(a_runs)):
        right_runs.append(a_runs[i])
    var left_runs = List[Run](capacity=mid)
    for i in range(mid):
        left_runs.append(a_runs[i])
    var right_gens = leaf_gens_split_off(a_gens, mid)
    return MergedLeaf.Two(left_runs^, a_gens^, right_runs^, right_gens^)
