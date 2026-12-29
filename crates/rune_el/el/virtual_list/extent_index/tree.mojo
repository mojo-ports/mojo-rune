# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/virtual_list/extent_index/tree.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Internal chunked order-statistic B-tree nodes, run-length encoding, bulk construction, point
mutation, and `O(log N)` split/join primitives backing the extent index.

Deviations from the Rust module:
- `Node` is one struct with an `is_leaf` flag, not an enum. In-place `&mut` access to a child
  (`set_run_in_node`, `extend_last_if_same`, ...) is needed on every mutation, and a Mojo union
  payload can only be read by copy, which would deep-copy a whole subtree per update. The
  leaf fields (`runs`, `gens`) and the internal fields (`children`) are both present; the one
  not used for a node stays empty.
- `Node::height()` is the `height` field (0 for leaves) and `Node::summary()` is the `summary`
  field.
- `Root` and `MergedLeaf` stay unions. `join_*` returns `(Node, Optional[Node])` instead of
  `JoinPair` for the same reason: a union with a `Node` payload cannot be moved out by match.
- Rust's `checked_count_add` panics on overflow for 32-bit targets. This port runs on 64-bit
  only, where a row count cannot overflow, so it is a plain add.
- `Vec::split_off`, `Vec::drain(..1)` and `splice` become `List` pops and inserts with the
  same resulting order.
- `Node::heap_bytes` counts `List` capacities; Rust's `size_of::<Node>()` has no Mojo
  equivalent, so children are counted as one pointer each.
"""

from std.math import isfinite

from rune_el.el.virtual_list.extent_index.gens import (
    LeafGens,
    MergedLeaf,
    leaf_gens_append_from,
    leaf_gens_collapse,
    leaf_gens_first,
    leaf_gens_get,
    leaf_gens_insert,
    leaf_gens_last,
    leaf_gens_remove,
    leaf_gens_set,
    leaf_gens_splice_two,
    leaf_gens_split_off,
    leaf_gens_heap_bytes,
    merge_leaf_runs,
)


comptime MIN_LEAF: Int = 32
"""Minimum runs per non-root leaf (`MAX_LEAF / 2`)."""
comptime MAX_LEAF: Int = 64
"""Maximum runs per leaf before splitting."""
comptime MIN_INTERNAL: Int = 16
"""Minimum children per non-root internal node (`MAX_INTERNAL / 2`)."""
comptime MAX_INTERNAL: Int = 32
"""Maximum children per internal node before splitting."""
comptime DEFAULT_SENTINEL: Float64 = -1.0
"""Sentinel stored in `Run.extent` for rows inheriting `default_extent`.
Every explicit extent is finite and `>= 0.0`, so negative values never collide."""
comptime U32_MAX: UInt32 = 4294967295


def _bits(x: Float64) -> UInt64:
    return UInt64(x.to_bits())


def normalize_extent(v: Float64) -> Float64:
    if not isfinite(v) or v <= 0.0:
        return 0.0
    return v


def checked_count_add(a: Int, b: Int) -> Int:
    """Row count addition. Rust panics on overflow only on 32-bit targets; see the module
    docstring for why the plain add is kept here."""
    return a + b


def _take_front[T: Movable](mut v: List[T], n: Int) -> List[T]:
    """Moves the first `n` entries out of `v`, in order."""
    var out = List[T](capacity=n)
    for _ in range(n):
        out.append(v.pop(0))
    return out^


def _split_off[T: Movable](mut v: List[T], at: Int) -> List[T]:
    """Moves entries `at..` out of `v` into a new list, in order (`Vec::split_off`)."""
    var out = List[T](capacity=len(v) - at)
    var count = len(v) - at
    for _ in range(count):
        out.append(v.pop(at))
    return out^


struct Run(Copyable, ImplicitlyCopyable):
    """Compact run of consecutive rows sharing either the default extent or one explicit extent."""

    var count: Int
    var extent: Float64

    def __init__(out self, count: Int, extent: Float64):
        self.count = count
        self.extent = extent

    @staticmethod
    def default_run(count: Int) -> Run:
        return Run(count, DEFAULT_SENTINEL)

    @staticmethod
    def fixed(count: Int, extent: Float64) -> Run:
        return Run(count, normalize_extent(extent))

    @staticmethod
    def from_opt(count: Int, extent: Optional[Float64]) -> Run:
        if extent:
            return Run.fixed(count, extent.value())
        return Run.default_run(count)

    def is_default(self) -> Bool:
        return self.extent < 0.0

    def resolved(self, default_extent: Float64) -> Float64:
        if self.is_default():
            return default_extent
        return self.extent

    def same_extent(self, other: Run) -> Bool:
        return _bits(self.extent) == _bits(other.extent)

    def summary_with_gen(self, generation: UInt32) -> Summary:
        if self.is_default():
            return Summary(self.count, self.count, 0.0, generation)
        return Summary(self.count, 0, Float64(self.count) * self.extent, generation)


struct Summary(Copyable, ImplicitlyCopyable):
    """Subtree order-statistic summary excluding inter-row gaps (added algebraically in `O(1)`).

    `min_gen` is the smallest generation across all runs in the subtree (`u32::MAX` when empty).
    """

    var count: Int
    var default_count: Int
    var custom_extent: Float64
    var min_gen: UInt32

    def __init__(out self, count: Int, default_count: Int, custom_extent: Float64, min_gen: UInt32):
        self.count = count
        self.default_count = default_count
        self.custom_extent = custom_extent
        self.min_gen = min_gen

    def add(self, other: Summary) -> Summary:
        return Summary(
            checked_count_add(self.count, other.count),
            checked_count_add(self.default_count, other.default_count),
            self.custom_extent + other.custom_extent,
            min(self.min_gen, other.min_gen),
        )

    def extent(self, default_extent: Float64) -> Float64:
        return self.custom_extent + Float64(self.default_count) * default_extent


def summary_zero() -> Summary:
    """Rust `Summary::ZERO`."""
    return Summary(0, 0, 0.0, U32_MAX)


def sum_runs(runs: List[Run], gens: LeafGens) -> Summary:
    var acc = summary_zero()
    for i in range(len(runs)):
        acc = acc.add(runs[i].summary_with_gen(leaf_gens_get(gens, i)))
    return acc


def sum_children(children: List[Node]) -> Summary:
    var acc = summary_zero()
    for i in range(len(children)):
        acc = acc.add(children[i].summary)
    return acc


struct Node(Copyable):
    """A leaf (`is_leaf`) holds `runs` and `gens`; an internal node holds `children` and its
    `height` (>= 1). Leaves have `height == 0`."""

    var is_leaf: Bool
    var height: UInt8
    var summary: Summary
    var runs: List[Run]
    var gens: LeafGens
    var children: List[Node]

    def __init__(
        out self,
        is_leaf: Bool,
        height: UInt8,
        var summary: Summary,
        var runs: List[Run],
        var gens: LeafGens,
        var children: List[Node],
    ):
        self.is_leaf = is_leaf
        self.height = height
        self.summary = summary
        self.runs = runs^
        self.gens = gens^
        self.children = children^

    @staticmethod
    def leaf_uniform(var runs: List[Run], generation: UInt32) -> Node:
        var gens = LeafGens.Uniform(generation)
        var summary = sum_runs(runs, gens)
        return Node(True, 0, summary, runs^, gens^, List[Node]())

    @staticmethod
    def leaf_with_gens(var runs: List[Run], var gens: LeafGens) -> Node:
        leaf_gens_collapse(gens)
        var summary = sum_runs(runs, gens)
        return Node(True, 0, summary, runs^, gens^, List[Node]())

    @staticmethod
    def internal(height: UInt8, var children: List[Node]) -> Node:
        var summary = sum_children(children)
        return Node(False, height, summary, List[Run](), LeafGens.Uniform(0), children^)


def node_run_count(node: Node) -> Int:
    if node.is_leaf:
        return len(node.runs)
    var total = 0
    for i in range(len(node.children)):
        total += node_run_count(node.children[i])
    return total


def node_heap_bytes(node: Node) -> Int:
    if node.is_leaf:
        return node.runs.capacity() * 16 + leaf_gens_heap_bytes(node.gens)
    var total = node.children.capacity() * 8
    for i in range(len(node.children)):
        total += node_heap_bytes(node.children[i])
    return total


def node_assert_invariants(node: Node, is_root: Bool) raises -> Tuple[UInt8, Summary]:
    """Checks structural invariants (Rust `Node::assert_invariants`, test helper)."""
    if node.is_leaf:
        var n = len(node.runs)
        if is_root:
            if not (n > 0 and n <= MAX_LEAF):
                raise Error("root leaf len " + String(n))
        elif not (n >= MIN_LEAF and n <= MAX_LEAF):
            raise Error("non-root leaf len " + String(n) + " outside " + String(MIN_LEAF) + ".." + String(MAX_LEAF))
        match node.gens:
            case LeafGens.Mixed(v):
                if len(v) != n:
                    raise Error("mixed leaf gens len mismatch")
                var any_diff = False
                for g in v:
                    if g != v[0]:
                        any_diff = True
                if not any_diff:
                    raise Error("mixed leaf gens with uniform entries should have collapsed")
            case LeafGens.Uniform(_):
                pass
        for i in range(n):
            var r = node.runs[i]
            if r.count <= 0:
                raise Error("zero-count run")
            if not r.is_default():
                if not (isfinite(r.extent) and r.extent >= 0.0):
                    raise Error("invalid extent")
        var expected = sum_runs(node.runs, node.gens)
        if node.summary.count != expected.count:
            raise Error("leaf count mismatch")
        if node.summary.default_count != expected.default_count:
            raise Error("leaf default_count mismatch")
        if _bits(node.summary.custom_extent) != _bits(expected.custom_extent):
            raise Error("leaf custom_extent mismatch")
        if node.summary.min_gen != expected.min_gen:
            raise Error("leaf min_gen mismatch")
        return (0, expected)
    if node.height < 1:
        raise Error("internal height must be >= 1")
    var nc = len(node.children)
    if is_root:
        if not (nc >= 2 and nc <= MAX_INTERNAL):
            raise Error("root internal len " + String(nc))
    elif not (nc >= MIN_INTERNAL and nc <= MAX_INTERNAL):
        raise Error("non-root internal len " + String(nc))
    var acc = summary_zero()
    for i in range(nc):
        var pair = node_assert_invariants(node.children[i], False)
        if pair[0] + 1 != node.height:
            raise Error("child height mismatch")
        acc = acc.add(pair[1])
    if node.summary.count != acc.count:
        raise Error("internal count mismatch")
    if node.summary.default_count != acc.default_count:
        raise Error("internal default_count mismatch")
    if _bits(node.summary.custom_extent) != _bits(acc.custom_extent):
        raise Error("internal custom_extent mismatch")
    if node.summary.min_gen != acc.min_gen:
        raise Error("internal min_gen mismatch")
    return (node.height, acc)


union Root(Copyable):
    """Root of an extent index tree.

    `Single` is an inline run with its generation (no heap allocation for empty or uniform
    lists). `Tree` is a balanced order-statistic B-tree.
    """

    case Empty()
    case Single(Run, UInt32)
    case Tree(Node)


def push_coalesced(mut runs: List[Run], run: Run):
    if run.count == 0:
        return
    var n = len(runs)
    if n > 0 and runs[n - 1].same_extent(run):
        runs[n - 1].count = checked_count_add(runs[n - 1].count, run.count)
    else:
        runs.append(run)


def root_from_opt_node(var node: Optional[Node]) -> Root:
    if not node:
        return Root.Empty()
    var n = node.take()
    if n.is_leaf and len(n.runs) == 1:
        return Root.Single(n.runs[0], leaf_gens_first(n.gens))
    return Root.Tree(n^)


def root_from_coalesced(runs: List[Run], generation: UInt32) -> Root:
    if len(runs) == 0:
        return Root.Empty()
    if len(runs) == 1:
        return Root.Single(runs[0], generation)
    return root_from_opt_node(build_tree_coalesced(runs, generation))


def root_from_coalesced_vec(var runs: List[Run], generation: UInt32) -> Root:
    var n = len(runs)
    if n == 0:
        return Root.Empty()
    if n == 1:
        return Root.Single(runs[0], generation)
    if n <= MAX_LEAF:
        return Root.Tree(Node.leaf_uniform(runs^, generation))
    return root_from_opt_node(build_tree_coalesced(runs, generation))


def _balanced_chunk_len(rem: Int, min_len: Int, max_len: Int) -> Int:
    if rem <= max_len:
        return rem
    if rem < max_len + min_len:
        return rem // 2
    return max_len


def build_tree_coalesced(runs: List[Run], generation: UInt32) -> Optional[Node]:
    var n = len(runs)
    if n == 0:
        return Optional[Node]()
    if n <= MAX_LEAF:
        return Optional[Node](Node.leaf_uniform(runs.copy(), generation))
    var level = List[Node]()
    var pos = 0
    while pos < n:
        var take = _balanced_chunk_len(n - pos, MIN_LEAF, MAX_LEAF)
        var sub = List[Run](capacity=take)
        for i in range(pos, pos + take):
            sub.append(runs[i])
        level.append(Node.leaf_uniform(sub^, generation))
        pos += take
    var height: UInt8 = 1
    while len(level) > 1:
        var next = List[Node]()
        var rem = len(level)
        while rem > 0:
            var take = _balanced_chunk_len(rem, MIN_INTERNAL, MAX_INTERNAL)
            var kids = _take_front(level, take)
            next.append(Node.internal(height, kids^))
            rem -= take
        level = next^
        height += 1
    return Optional[Node](level.pop())


def extend_last_if_same(mut node: Node, run: Run, generation: UInt32) -> Bool:
    if node.is_leaf:
        var n = len(node.runs)
        if n > 0 and node.runs[n - 1].same_extent(run) and leaf_gens_last(node.gens) == generation:
            node.runs[n - 1].count = checked_count_add(node.runs[n - 1].count, run.count)
            node.summary = sum_runs(node.runs, node.gens)
            return True
        return False
    var n = len(node.children)
    if n > 0 and extend_last_if_same(node.children[n - 1], run, generation):
        node.summary = sum_children(node.children)
        return True
    return False


def extend_first_if_same(mut node: Node, run: Run, generation: UInt32) -> Bool:
    if node.is_leaf:
        if len(node.runs) > 0 and node.runs[0].same_extent(run) and leaf_gens_first(node.gens) == generation:
            node.runs[0].count = checked_count_add(node.runs[0].count, run.count)
            node.summary = sum_runs(node.runs, node.gens)
            return True
        return False
    if len(node.children) > 0 and extend_first_if_same(node.children[0], run, generation):
        node.summary = sum_children(node.children)
        return True
    return False


def set_run_in_node(
    mut node: Node,
    index: Int,
    target_raw: Float64,
    target_gen: UInt32,
    is_root: Bool,
) -> Tuple[Float64, Optional[Node]]:
    """Sets the run at row `index` to `(target_raw, target_gen)`. Returns the raw extent that was
    there before, and a right sibling if this node split."""
    if node.is_leaf:
        var acc = 0
        var i = 0
        while i + 1 < len(node.runs) and acc + node.runs[i].count <= index:
            acc += node.runs[i].count
            i += 1
        var orig = node.runs[i]
        var orig_gen = leaf_gens_get(node.gens, i)
        var local = index - acc
        if _bits(orig.extent) == _bits(target_raw) and orig_gen == target_gen:
            return (orig.extent, Optional[Node]())
        var old_len = len(node.runs)
        if orig.count == 1:
            node.runs[i].extent = target_raw
            leaf_gens_set(node.gens, old_len, i, target_gen)
            if (
                i + 1 < len(node.runs)
                and node.runs[i].same_extent(node.runs[i + 1])
                and leaf_gens_get(node.gens, i) == leaf_gens_get(node.gens, i + 1)
                and (is_root or len(node.runs) > MIN_LEAF)
            ):
                var c = node.runs.pop(i + 1).count
                leaf_gens_remove(node.gens, i + 1)
                node.runs[i].count += c
            if (
                i > 0
                and node.runs[i - 1].same_extent(node.runs[i])
                and leaf_gens_get(node.gens, i - 1) == leaf_gens_get(node.gens, i)
                and (is_root or len(node.runs) > MIN_LEAF)
            ):
                var c = node.runs.pop(i).count
                leaf_gens_remove(node.gens, i)
                node.runs[i - 1].count += c
        elif local == 0:
            node.runs[i].count -= 1
            if (
                i > 0
                and _bits(node.runs[i - 1].extent) == _bits(target_raw)
                and leaf_gens_get(node.gens, i - 1) == target_gen
            ):
                node.runs[i - 1].count += 1
            else:
                node.runs.insert(i, Run(1, target_raw))
                leaf_gens_insert(node.gens, old_len, i, target_gen)
        elif local + 1 == orig.count:
            node.runs[i].count -= 1
            if (
                i + 1 < len(node.runs)
                and _bits(node.runs[i + 1].extent) == _bits(target_raw)
                and leaf_gens_get(node.gens, i + 1) == target_gen
            ):
                node.runs[i + 1].count += 1
            else:
                node.runs.insert(i + 1, Run(1, target_raw))
                leaf_gens_insert(node.gens, old_len, i + 1, target_gen)
        else:
            var right_count = orig.count - local - 1
            node.runs[i].count = local
            node.runs.insert(i + 1, Run(1, target_raw))
            node.runs.insert(i + 2, Run(right_count, orig.extent))
            leaf_gens_splice_two(node.gens, old_len, i + 1, target_gen, orig_gen)
        if len(node.runs) > MAX_LEAF:
            var mid = len(node.runs) // 2
            var right_runs = _split_off(node.runs, mid)
            var right_gens = leaf_gens_split_off(node.gens, mid)
            node.summary = sum_runs(node.runs, node.gens)
            return (orig.extent, Optional[Node](Node.leaf_with_gens(right_runs^, right_gens^)))
        node.summary = sum_runs(node.runs, node.gens)
        return (orig.extent, Optional[Node]())
    var acc = 0
    var i = 0
    while i + 1 < len(node.children) and acc + node.children[i].summary.count <= index:
        acc += node.children[i].summary.count
        i += 1
    var result = set_run_in_node(node.children[i], index - acc, target_raw, target_gen, False)
    var old_raw = result[0]
    if result[1]:
        var right_child = result[1].take()
        node.children.insert(i + 1, right_child^)
        if len(node.children) > MAX_INTERNAL:
            var mid = len(node.children) // 2
            var right_children = _split_off(node.children, mid)
            node.summary = sum_children(node.children)
            return (old_raw, Optional[Node](Node.internal(node.height, right_children^)))
    node.summary = sum_children(node.children)
    return (old_raw, Optional[Node]())


struct SplitPair(Movable):
    """Result of `split_tree`: left and right halves, either of which may be empty."""

    var left: Optional[Node]
    var right: Optional[Node]

    def __init__(out self, var left: Optional[Node], var right: Optional[Node]):
        self.left = left^
        self.right = right^


struct JoinPair(Movable):
    """Result of a join step: one node, or two siblings when the node overflowed.

    `nodes` holds one or two entries; they are moved out with `pop(0)`.
    """

    var nodes: List[Node]

    def __init__(out self, var first: Node, var second: Optional[Node]):
        self.nodes = List[Node]()
        self.nodes.append(first^)
        if second:
            self.nodes.append(second.take())


def wrap_internal(height: UInt8, var children: List[Node]) -> Optional[Node]:
    var n = len(children)
    if n == 0:
        return Optional[Node]()
    if n == 1:
        return Optional[Node](children.pop())
    return Optional[Node](Node.internal(height, children^))


def split_tree(var node: Node, at: Int) -> SplitPair:
    """Splits the tree so that the left half holds the first `at` rows."""
    var total = node.summary.count
    if at == 0:
        return SplitPair(Optional[Node](), Optional[Node](node^))
    if at >= total:
        return SplitPair(Optional[Node](node^), Optional[Node]())
    if node.is_leaf:
        var acc = 0
        var i = 0
        var runs = _take_front(node.runs, len(node.runs))
        var gens = node.gens.copy()
        while i + 1 < len(runs) and acc + runs[i].count <= at:
            acc += runs[i].count
            i += 1
        var rem = at - acc
        if rem == 0:
            var right_runs = _split_off(runs, i)
            var right_gens = leaf_gens_split_off(gens, i)
            return SplitPair(
                Optional[Node](Node.leaf_with_gens(runs^, gens^)),
                Optional[Node](Node.leaf_with_gens(right_runs^, right_gens^)),
            )
        var orig = runs[i]
        var orig_gen = leaf_gens_get(gens, i)
        var right_runs = _split_off(runs, i + 1)
        var right_old_len = len(right_runs)
        var right_gens = leaf_gens_split_off(gens, i + 1)
        runs[i] = Run(rem, orig.extent)
        right_runs.insert(0, Run(orig.count - rem, orig.extent))
        leaf_gens_insert(right_gens, right_old_len, 0, orig_gen)
        return SplitPair(
            Optional[Node](Node.leaf_with_gens(runs^, gens^)),
            Optional[Node](Node.leaf_with_gens(right_runs^, right_gens^)),
        )
    var height = node.height
    var children = _take_front(node.children, len(node.children))
    var acc = 0
    var i = 0
    while i + 1 < len(children) and acc + children[i].summary.count <= at:
        acc += children[i].summary.count
        i += 1
    var rem = at - acc
    var right_children = _split_off(children, i + 1)
    if len(children) == 0:
        return SplitPair(Optional[Node](), wrap_internal(height, right_children^))
    var mid = children.pop()
    var pair = split_tree(mid^, rem)
    return SplitPair(
        join_opt(wrap_internal(height, children^), pair.left.take()),
        join_opt(pair.right.take(), wrap_internal(height, right_children^)),
    )


def merge_leaves(
    var a_runs: List[Run], var a_gens: LeafGens, var b_runs: List[Run], var b_gens: LeafGens
) -> JoinPair:
    var merged = merge_leaf_runs(a_runs^, a_gens^, b_runs^, b_gens^)
    match merged:
        case MergedLeaf.One(lr, lg):
            return JoinPair(Node.leaf_with_gens(lr.copy(), lg.copy()), Optional[Node]())
        case MergedLeaf.Two(lr, lg, rr, rg):
            return JoinPair(
                Node.leaf_with_gens(lr.copy(), lg.copy()),
                Optional[Node](Node.leaf_with_gens(rr.copy(), rg.copy())),
            )


def split_or_wrap(height: UInt8, var children: List[Node]) -> JoinPair:
    if len(children) <= MAX_INTERNAL:
        return JoinPair(Node.internal(height, children^), Optional[Node]())
    var mid = len(children) // 2
    var right = _split_off(children, mid)
    return JoinPair(Node.internal(height, children^), Optional[Node](Node.internal(height, right^)))


def join_same_height(var a: Node, var b: Node) -> JoinPair:
    if a.is_leaf and b.is_leaf:
        return merge_leaves(
            _take_front(a.runs, len(a.runs)),
            a.gens.copy(),
            _take_front(b.runs, len(b.runs)),
            b.gens.copy(),
        )
    # Matching heights imply matching node kinds; the leaf/leaf branch is the only other case.
    var height = a.height
    var a_kids = _take_front(a.children, len(a.children))
    var b_kids = _take_front(b.children, len(b.children))
    a_kids.extend(b_kids^)
    return split_or_wrap(height, a_kids^)


def join_right(var a: Node, var b: Node) -> JoinPair:
    if a.height == b.height:
        return join_same_height(a^, b^)
    var height = a.height
    var children = _take_front(a.children, len(a.children))
    if len(children) == 0:
        return JoinPair(b^, Optional[Node]())
    var last = children.pop()
    var joined = join_right(last^, b^)
    children.append(joined.nodes.pop(0))
    if len(joined.nodes) > 0:
        children.append(joined.nodes.pop(0))
    return split_or_wrap(height, children^)


def join_left(var a: Node, var b: Node) -> JoinPair:
    if a.height == b.height:
        return join_same_height(a^, b^)
    var height = b.height
    var children = _take_front(b.children, len(b.children))
    if len(children) == 0:
        return JoinPair(a^, Optional[Node]())
    var first = children.pop(0)
    var joined = join_left(a^, first^)
    if len(joined.nodes) > 1:
        children.insert(0, joined.nodes.pop(1))
    children.insert(0, joined.nodes.pop(0))
    return split_or_wrap(height, children^)


def join_opt(var left: Optional[Node], var right: Optional[Node]) -> Optional[Node]:
    if not left:
        return right^
    if not right:
        return left^
    var a = left.take()
    var b = right.take()
    var a_height = a.height
    var b_height = b.height
    var pair: JoinPair
    if a_height >= b_height:
        pair = join_right(a^, b^)
    else:
        pair = join_left(a^, b^)
    if len(pair.nodes) == 1:
        return Optional[Node](pair.nodes.pop(0))
    var h = pair.nodes[0].height + 1
    var kids = List[Node]()
    kids.append(pair.nodes.pop(0))
    kids.append(pair.nodes.pop(0))
    return Optional[Node](Node.internal(h, kids^))
