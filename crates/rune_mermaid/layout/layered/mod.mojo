# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/layered.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layered (Sugiyama) layout for flowcharts and state diagrams, top to bottom: cycles broken by
reversing DFS back edges, longest-path ranks on a doubled scale (so edge labels get a rank of
their own), long edges split by dummy nodes, barycentre ordering sweeps that keep subgraphs
contiguous, and positions from alternating weighted isotonic regressions toward each node's
neighbours. Other directions transpose or mirror the result.

Deviations:
- `layout` takes the streaming memo as `held_on` plus a `SteadyMemo`, not a closure. The steady
  wrapper (`steady::layout`) and its `ids` are not part of this port: `layout` places with no
  streaming build active, which is what the golden runs. The held branches are ported as written.
- The Rust `wasm32` `has_missing_measures` check is dropped: it is a `cfg` for the web target.
- Rust `Option<Placed>` is a `Tuple[Bool, Placed, SteadyMemo]` from `place`.
- Rust closures (`pad_of`, `floor`, `slide`, `drawn`, `fill_boxes`, `left_of`, `on_rank`, `item_nodes`,
  `push_pair`, `at`) are `def`s taking their inputs explicitly.
- Rust `depth_order.sort` uses `crate::sort::small_sort_unstable_by` with a comparator that is not
  total (equal depths compare equal). The insertion and heap sort are ported exactly, so the
  order among equal-depth clusters matches Rust.
"""
from rune_mermaid.layout.layered import (
    Csr, CsrBuilder, GCluster, Graph, LNode, LoopSlot, MAX_DUMMIES, NO_CLUSTER, Placed, Spacing,
)
from rune_mermaid.layout.order import FlatLayers, order_layers, positions
from rune_mermaid.layout.layered.ranking import FlatChains, Ranked, build_with_chains, flat_chains
from rune_mermaid.layout.layered.loops import assign, label_center, loop_span
from rune_mermaid.layout.layered.along import Solver, positions as along_positions
from rune_mermaid.canvas.cut import Point, Rect
from rune_mermaid.steady_mem import SteadyMemo

comptime F32_MAX: Float32 = 3.4028234663852886e38
comptime F32_MIN: Float32 = -3.4028234663852886e38
comptime BIG: Int = 1 << 40
"""Sentinel for an unset rank (Rust `usize::MAX`) in the cluster-span tables."""


struct PlaceResult(Copyable):
    """Rust `Option<(Placed, Memo)>`."""

    var ok: Bool
    var placed: Placed
    var memo: SteadyMemo

    def __init__(out self):
        self.ok = False
        self.placed = Placed()
        self.memo = SteadyMemo()


def layout(g: Graph, sp: Spacing) -> PlaceResult:
    """Lays out `g` with no streaming build active. `ok` is False when long edges would need more
    than `MAX_DUMMIES` points (Rust `layout` returning `None`)."""
    var empty = SteadyMemo()
    return place(g, sp, False, empty)


def _small_sort_depth(mut items: List[Int], depths: List[Int]):
    """Rust `crate::sort::small_sort_unstable_by` with `lt(a, b) = depths[b] < depths[a]`:
    insertion sort up to 20 items, then heapsort. The comparator is not total, so this exact
    algorithm decides the order among equal depths."""
    var n = len(items)
    if n < 2:
        return
    if n <= 20:
        for i in range(1, n):
            var j = i
            while j > 0 and depths[items[j - 1]] < depths[items[j]]:
                var tmp = items[j - 1]
                items[j - 1] = items[j]
                items[j] = tmp
                j -= 1
        return
    var start = n // 2
    while start > 0:
        start -= 1
        _sift_down(items, depths, start, n)
    var end = n
    while end > 1:
        end -= 1
        var tmp = items[0]
        items[0] = items[end]
        items[end] = tmp
        _sift_down(items, depths, 0, end)


def _sift_down(mut items: List[Int], depths: List[Int], start_root: Int, end: Int):
    var root = start_root
    while True:
        var left = root * 2 + 1
        if left >= end:
            break
        var largest = left
        var right = left + 1
        if right < end and depths[items[right]] < depths[items[left]]:
            largest = right
        if not (depths[items[largest]] < depths[items[root]]):
            break
        var tmp = items[root]
        items[root] = items[largest]
        items[largest] = tmp
        root = largest


def _fill_boxes(
    nodes: List[LNode],
    g: Graph,
    sp: Spacing,
    depth_order: List[Int],
    rects: List[Rect],
    mut boxes: List[Rect],
):
    """Cluster boxes from their members, nested ones included (Rust `fill_boxes`)."""
    var k = len(boxes)
    for c in range(k):
        boxes[c] = Rect(F32_MAX, F32_MAX, F32_MIN, F32_MIN)
    for v in range(len(nodes)):
        var node = nodes[v]
        if node.drawn() and node.cluster != NO_CLUSTER:
            var c = node.cluster
            var r = rects[v]
            var b = boxes[c]
            boxes[c] = Rect(min(b[0], r[0]), min(b[1], r[1]), max(b[2], r[2]), max(b[3], r[3]))
    for c in depth_order:
        var b = boxes[c]
        if b[0] > b[2]:
            continue
        var lead = g.clusters[c].lead
        var min_span = g.clusters[c].min_span
        var padded = Rect(
            b[0] - sp.cluster - lead[0],
            b[1] - sp.cluster - lead[1],
            b[2] + sp.cluster,
            b[3] + sp.cluster,
        )
        for axis in range(2):
            var cur = padded[axis + 2] - padded[axis]
            if cur < min_span[axis]:
                var extra = (min_span[axis] - cur) / Float32(2.0)
                padded[axis] = padded[axis] - extra
                padded[axis + 2] = padded[axis + 2] + extra
        boxes[c] = padded
        var p = g.clusters[c].parent
        if p != NO_CLUSTER:
            var pb = boxes[p]
            boxes[p] = Rect(
                min(pb[0], padded[0]),
                min(pb[1], padded[1]),
                max(pb[2], padded[2]),
                max(pb[3], padded[3]),
            )


def _floor_has(held_on: Bool, held: SteadyMemo, v: Int, n: Int) -> Bool:
    return held_on and v < n and v < len(held.along_has) and held.along_has[v]


def place(g: Graph, sp: Spacing, held_on: Bool, held: SteadyMemo) -> PlaceResult:
    """Places `g`, holding to `held` while a diagram streams in (Rust `place`)."""
    var res = PlaceResult()
    var n = len(g.sizes)
    var chains = flat_chains(g.clusters)
    var ranked = build_with_chains(g, chains, held_on, held)
    if not ranked.ok:
        return res^
    var nodes = ranked.nodes.copy()
    var preds = ranked.preds.copy()
    var succs = ranked.succs.copy()
    var reversed = ranked.reversed.copy()
    var edge_chain = ranked.edge_chain.copy()
    var ranks = 0
    for v in range(len(nodes)):
        if nodes[v].rank + 1 > ranks:
            ranks = nodes[v].rank + 1
    var node_chains = List[List[Int]]()
    for v in range(len(nodes)):
        node_chains.append(chains.get(nodes[v].cluster))
    var parents = List[Int]()
    for c in range(len(g.clusters)):
        parents.append(g.clusters[c].parent)
    var node_ranks = List[Int]()
    for v in range(len(nodes)):
        node_ranks.append(nodes[v].rank)

    # 4. Order within layers: DFS for a start, then barycentre sweeps; keep the fewest crossings.
    var layers = order_layers(node_ranks, succs, preds, n, ranks, node_chains, parents, g.turned, held_on, held)
    var loops_pad = assign(g, nodes, reversed, layers, node_chains)
    var loop_slots = loops_pad[0].copy()
    var pad = loops_pad[1].copy()
    var pad_zero = Rect(0.0, 0.0, 0.0, 0.0)

    # 5. Positions along layers.
    var solver = Solver()
    var along_out = along_positions(
        g, sp, nodes, preds, succs, layers, node_chains, pad, held_on, held, n, solver,
    )
    var x = along_out[0].copy()
    var seps = along_out[1].copy()

    # 6. Layer depths, with room at each cluster's top and bottom.
    var first = List[Int](length=len(g.clusters), fill=BIG)
    var last = List[Int](length=len(g.clusters), fill=0)
    for v in range(n):
        for c in node_chains[v]:
            if nodes[v].rank < first[c]:
                first[c] = nodes[v].rank
            if nodes[v].rank > last[c]:
                last[c] = nodes[v].rank
    var half_up = List[Float32](length=ranks, fill=Float32(0.0))
    var half_dn = List[Float32](length=ranks, fill=Float32(0.0))
    for r in range(ranks):
        for i in range(layers.layer_len(r)):
            var v = layers.nodes[layers.offs[r] + i]
            var p = pad[v] if v < len(pad) else pad_zero
            var h = nodes[v].size[1] / Float32(2.0)
            if h + p[1] > half_up[r]:
                half_up[r] = h + p[1]
            if h + p[3] > half_dn[r]:
                half_dn[r] = h + p[3]
    # Per-rank `(opening_margin, closing_count)`.
    var margin_open = List[Float32](length=ranks, fill=Float32(-0.0))
    var margin_close = List[Int](length=ranks, fill=0)
    if len(g.clusters) > 0:
        for c in range(len(g.clusters)):
            var start = first[c]
            if start < ranks:
                margin_open[start] = margin_open[start] + (sp.cluster + g.clusters[c].lead[1])
                if last[c] < ranks:
                    margin_close[last[c]] += 1
    var y = List[Float32](length=ranks, fill=Float32(0.0))
    var at = Float32(0.0)
    for r in range(ranks):
        var open = margin_open[r] if r < len(margin_open) else Float32(-0.0)
        if r > 0:
            var close = Float32(margin_close[r - 1]) * sp.cluster if r - 1 < len(margin_close) else Float32(0.0)
            at = at + (half_dn[r - 1] + sp.rank / Float32(2.0) + close)
        at = at + open
        if r > 0 or open > Float32(0.0):
            at = at + half_up[r]
        else:
            at = half_up[0]
        y[r] = at
    # Upright bends: a rank gap that an edge crosses far sideways grows until the edge's S runs
    # twice as far along the ranks as across them.
    var base = y.copy()
    var grown = Float32(0.0)
    for r in range(1, ranks):
        var need = Float32(0.0)
        for i in range(layers.layer_len(r)):
            var v = layers.nodes[layers.offs[r] + i]
            if not nodes[v].drawn():
                continue
            for k in range(preds.row_len(v)):
                var u = preds.at(v, k)
                if not nodes[u].drawn():
                    continue
                var dx = _abs(x[u] - x[v]) - _slide(g, nodes, u) - _slide(g, nodes, v)
                var dy = (base[r] - nodes[v].size[1] / Float32(2.0)) - (base[r - 1] + nodes[u].size[1] / Float32(2.0))
                var cand = Float32(2.0) * dx - dy
                if cand > need:
                    need = cand
        var step = need
        if step < Float32(0.0):
            step = Float32(0.0)
        if step > sp.rank:
            step = sp.rank
        grown = grown + step
        y[r] = y[r] + grown
    if held_on:
        var fresh = y.copy()
        for r in range(1, ranks):
            var was = Float32(0.0)
            if r < len(held.depth) and r - 1 < len(held.depth):
                was = held.depth[r] - held.depth[r - 1]
            var diff = fresh[r] - fresh[r - 1]
            var keep = diff if diff > was else was
            y[r] = y[r - 1] + keep

    # 7. Cluster boxes from their members (nested ones included).
    var depth_of = List[Int](length=len(g.clusters), fill=0)
    for c in range(len(g.clusters)):
        depth_of[c] = chains.depth(c)
    var depth_order = List[Int]()
    for c in range(len(g.clusters)):
        depth_order.append(c)
    _small_sort_depth(depth_order, depth_of)

    # 8. Push overlapping sibling clusters and loose nodes apart across layers.
    var boxes = List[Rect]()
    var node_rects = List[Rect]()
    if len(g.clusters) > 0:
        var k = len(g.clusters)
        var members_b = CsrBuilder(k)
        for v in range(len(node_chains)):
            for c in node_chains[v]:
                members_b.push(c, v)
        var members = members_b.finish()
        var pos = positions(layers, len(nodes))
        for _ in range(k):
            boxes.append(Rect(0.0, 0.0, 0.0, 0.0))
        # Each cluster's first member on each rank it spans, packed into one table.
        var rank_lo = List[Int](length=k, fill=0)
        var rank_start = List[Int](length=k, fill=0)
        var rank_len = List[Int](length=k, fill=0)
        var first_on_rank = List[Int]()
        for c in range(k):
            var start = len(first_on_rank)
            rank_start[c] = start
            var m_len = members.row_len(c)
            if m_len == 0:
                rank_len[c] = 0
                continue
            var lo = BIG
            var hi = -1
            for j in range(m_len):
                var rr = nodes[members.at(c, j)].rank
                if rr < lo:
                    lo = rr
                if rr > hi:
                    hi = rr
            rank_lo[c] = lo
            rank_len[c] = hi - lo + 1
            for _ in range(hi - lo + 1):
                first_on_rank.append(-1)
            for j in range(m_len):
                var v = members.at(c, j)
                var slot = start + nodes[v].rank - lo
                if first_on_rank[slot] == -1:
                    first_on_rank[slot] = v
        # Sibling nodes grouped by parent cluster (0 = top-level, c + 1 = inside cluster c).
        var parent_buckets = k + 1
        var nodes_b = CsrBuilder(parent_buckets)
        for v in range(n):
            var bucket = g.node_cluster[v] + 1
            nodes_b.push(bucket, v)
        var nodes_by_parent = nodes_b.finish()
        for v in range(len(nodes)):
            var cx = x[v]
            var cy = y[nodes[v].rank]
            var p = pad[v] if v < len(pad) else pad_zero
            node_rects.append(Rect(
                cx - nodes[v].size[0] / Float32(2.0) - p[0],
                cy - nodes[v].size[1] / Float32(2.0) - p[1],
                cx + nodes[v].size[0] / Float32(2.0) + p[2],
                cy + nodes[v].size[1] / Float32(2.0) + p[3],
            ))
        # Dummy nodes per rank, in `layers[r]` order, for the long-edge deflection pass.
        var dummy_offs = List[Int]()
        var dummy_entries = List[Int]()
        var have_dummies = len(nodes) > n and ranks > 0
        if have_dummies:
            dummy_offs.append(0)
            for r in range(ranks):
                for i in range(layers.layer_len(r)):
                    var v = layers.nodes[layers.offs[r] + i]
                    if v < n:
                        continue
                    dummy_entries.append(v)
                dummy_offs.append(len(dummy_entries))
        _fill_boxes(nodes, g, sp, depth_order, node_rects, boxes)
        var shift = List[Float32](length=len(nodes), fill=Float32(0.0))
        for _ in range(12):
            # Snapshot of which clusters have a box, per parent bucket.
            var cbp_b = CsrBuilder(parent_buckets)
            for c in range(k):
                if boxes[c][0] <= boxes[c][2]:
                    var bucket = g.clusters[c].parent + 1
                    cbp_b.push(bucket, c)
            var clusters_by_parent = cbp_b.finish()
            for v in range(len(shift)):
                shift[v] = Float32(0.0)
            var moved = False
            for p in range(parent_buckets):
                var siblings = clusters_by_parent.row(p)
                if len(siblings) == 0:
                    continue
                for i in range(len(siblings)):
                    var ca = siblings[i]
                    for jj in range(i + 1, len(siblings)):
                        var cb = siblings[jj]
                        var r_push = _push_pair(
                            g, sp, held_on, nodes, layers, pos, members, rank_lo, rank_start,
                            rank_len, first_on_rank, node_rects, boxes, shift, x,
                            True, ca, True, cb,
                        )
                        moved = moved or r_push
                    var members_p = nodes_by_parent.row(p)
                    for v in members_p:
                        var r_push = _push_pair(
                            g, sp, held_on, nodes, layers, pos, members, rank_lo, rank_start,
                            rank_len, first_on_rank, node_rects, boxes, shift, x,
                            True, ca, False, v,
                        )
                        moved = moved or r_push
            # A long edge passing a subgraph it isn't in goes around its box.
            if len(dummy_entries) > 0:
                for c in range(k):
                    var b = boxes[c]
                    if not (b[0] <= b[2]):
                        continue
                    var r_lo = first[c] - 1 if first[c] > 0 else 0
                    if first[c] == BIG:
                        r_lo = BIG
                    var r_end = last[c] + 2
                    if r_end > ranks:
                        r_end = ranks
                    var lo = b[0] - sp.node / Float32(2.0)
                    var hi = b[2] + sp.node / Float32(2.0)
                    var mid = (b[0] + b[2]) / Float32(2.0)
                    for r in range(r_lo, r_end):
                        var row_lo = dummy_offs[r]
                        var row_hi = dummy_offs[r + 1]
                        if row_lo == row_hi:
                            continue
                        var anchor = _on_rank_cluster(c, r, rank_lo, rank_start, rank_len, first_on_rank)
                        for di in range(row_lo, row_hi):
                            var v = dummy_entries[di]
                            if x[v] <= lo or x[v] >= hi:
                                continue
                            var e = g.edges[nodes[v].idx]
                            if chains.contains(node_chains[e.src], c) or chains.contains(node_chains[e.dst], c):
                                continue
                            var left: Bool
                            if anchor[0]:
                                left = pos[v] < pos[anchor[1]]
                            else:
                                left = x[v] < mid
                            if left:
                                shift[v] = shift[v] + (lo - x[v])
                            else:
                                shift[v] = shift[v] + (hi - x[v])
                            moved = True
            if not moved:
                break
            for v in range(len(x)):
                x[v] = x[v] + shift[v]
            for r in range(ranks):
                var layer_n = layers.layer_len(r)
                var aims = List[Float32]()
                var weights = List[Float32]()
                var floor_has = List[Bool]()
                var floor_val = List[Float32]()
                for i in range(layer_n):
                    var v = layers.nodes[layers.offs[r] + i]
                    aims.append(x[v])
                    weights.append(Float32(1.0))
                    var fh = _floor_has(held_on, held, v, n)
                    floor_has.append(fh)
                    floor_val.append(held.along[v] if fh else Float32(0.0))
                var sep_row = seps.row(r)
                var placed = solver.solve(aims, weights, floor_has, floor_val, sep_row)
                for i in range(layer_n):
                    x[layers.nodes[layers.offs[r] + i]] = placed[i]
            for v in range(len(nodes)):
                var half_w = nodes[v].size[0] / Float32(2.0)
                var p = pad[v] if v < len(pad) else pad_zero
                var rect = node_rects[v]
                rect[0] = x[v] - half_w - p[0]
                rect[2] = x[v] + half_w + p[2]
                node_rects[v] = rect
            _fill_boxes(nodes, g, sp, depth_order, node_rects, boxes)

    # 9. Normalise to the origin.
    var lo0 = F32_MAX
    var lo1 = F32_MAX
    if len(node_rects) > 0:
        for r in node_rects:
            if r[0] < lo0:
                lo0 = r[0]
            if r[1] < lo1:
                lo1 = r[1]
    else:
        for v in range(len(nodes)):
            var p = pad[v] if v < len(pad) else pad_zero
            var a0 = x[v] - nodes[v].size[0] / Float32(2.0) - p[0]
            var a1 = y[nodes[v].rank] - nodes[v].size[1] / Float32(2.0) - p[1]
            if a0 < lo0:
                lo0 = a0
            if a1 < lo1:
                lo1 = a1
    for b in boxes:
        if b[0] <= b[2]:
            if b[0] < lo0:
                lo0 = b[0]
            if b[1] < lo1:
                lo1 = b[1]
    if lo0 == F32_MAX:
        lo0 = Float32(0.0)
        lo1 = Float32(0.0)
    if held_on:
        lo0 = Float32(0.0)
        lo1 = Float32(0.0)

    var placed_out = Placed()
    for v in range(n):
        placed_out.centers.append(Point(x[v] - lo0, y[nodes[v].rank] - lo1))
    for i in range(len(g.edges)):
        var e = g.edges[i]
        if e.src == e.dst:
            placed_out.paths.append([Point(x[e.src] - lo0, y[nodes[e.src].rank] - lo1)])
            var slot: Optional[LoopSlot] = None
            if i < len(loop_slots):
                slot = loop_slots[i]
            if slot and e.has_label:
                var at_src = Point(x[e.src] - lo0, y[nodes[e.src].rank] - lo1)
                var sz = g.sizes[e.src]
                var lc = label_center(_swap_if(g.across, at_src), _swap_if(g.across, sz), slot.value(), _swap_if(g.across, e.label))
                placed_out.labels.append(Optional(_swap_if(g.across, lc)))
            else:
                placed_out.labels.append(None)
            continue
        var pts = List[Point]()
        var label_at: Optional[Point] = None
        var row = edge_chain.row(i)
        for v in row:
            pts.append(Point(x[v] - lo0, y[nodes[v].rank] - lo1))
            if not nodes[v].real and nodes[v].labeled and not label_at:
                label_at = Optional(Point(x[v] - lo0, y[nodes[v].rank] - lo1))
        placed_out.labels.append(label_at)
        if reversed[i]:
            var lo_i = 0
            var hi_i = len(pts) - 1
            while lo_i < hi_i:
                var tmp = pts[lo_i]
                pts[lo_i] = pts[hi_i]
                pts[hi_i] = tmp
                lo_i += 1
                hi_i -= 1
        placed_out.paths.append(pts^)
    for b in boxes:
        if b[0] <= b[2]:
            placed_out.clusters.append(Rect(b[0] - lo0, b[1] - lo1, b[2] - lo0, b[3] - lo1))
        else:
            placed_out.clusters.append(Rect(0.0, 0.0, 0.0, 0.0))
    for s in loop_slots:
        placed_out.loops.append(s)

    var memo = SteadyMemo()
    memo.rank = ranked.rank.copy()
    for v in range(n):
        memo.along.append(x[v] - lo0)
        memo.along_has.append(True)
    for r in range(ranks):
        memo.depth.append(y[r] - lo1)
    res.ok = True
    res.placed = placed_out^
    res.memo = memo^
    return res^


def _abs(v: Float32) -> Float32:
    return -v if v < 0.0 else v


def _slide(g: Graph, nodes: List[LNode], v: Int) -> Float32:
    """How far a port can slide toward the other end (Rust `slide`)."""
    if not g.across and nodes[v].real:
        return nodes[v].size[0] / Float32(4.0)
    return Float32(0.0)


def _swap_if(across: Bool, p: Point) -> Point:
    return Point(p[1], p[0]) if across else p


def _on_rank_cluster(
    c: Int,
    r: Int,
    rank_lo: List[Int],
    rank_start: List[Int],
    rank_len: List[Int],
    first_on_rank: List[Int],
) -> Tuple[Bool, Int]:
    """The first member of cluster `c` on rank `r`, as `(found, node)` (Rust `on_rank` for a cluster)."""
    var lo = rank_lo[c]
    if r < lo:
        return (False, 0)
    var d = r - lo
    if d >= rank_len[c]:
        return (False, 0)
    var v = first_on_rank[rank_start[c] + d]
    if v == -1:
        return (False, 0)
    return (True, v)


def _push_pair(
    g: Graph,
    sp: Spacing,
    held_on: Bool,
    nodes: List[LNode],
    layers: FlatLayers,
    pos: List[Int],
    members: Csr,
    rank_lo: List[Int],
    rank_start: List[Int],
    rank_len: List[Int],
    first_on_rank: List[Int],
    node_rects: List[Rect],
    boxes: List[Rect],
    mut shift: List[Float32],
    x: List[Float32],
    a_is_cluster: Bool,
    a_idx: Int,
    b_is_cluster: Bool,
    b_idx: Int,
) -> Bool:
    """Pushes two items apart when they overlap on the rank axis (Rust `push_pair`). An item is a
    cluster (its members move together) or one node. Returns whether anything moved."""
    var ba = boxes[a_idx] if a_is_cluster else node_rects[a_idx]
    var bb = boxes[b_idx] if b_is_cluster else node_rects[b_idx]
    if ba[1] >= bb[3] or bb[1] >= ba[3]:
        return False
    # `left_of`: the item whose first member sits earlier on a shared rank is the left one.
    var a_left = _left_of(a_is_cluster, a_idx, b_is_cluster, b_idx, ba, bb, nodes, layers, pos, members, rank_lo, rank_start, rank_len, first_on_rank)
    var l_is_cluster = a_is_cluster if a_left else b_is_cluster
    var l_idx = a_idx if a_left else b_idx
    var bl = ba if a_left else bb
    var r_is_cluster = b_is_cluster if a_left else a_is_cluster
    var r_idx = b_idx if a_left else a_idx
    var br = bb if a_left else ba
    var d = bl[2] + sp.node / Float32(2.0) - br[0]
    if d > 0.5:
        var back = d / Float32(2.0)
        var on = d / Float32(2.0)
        if held_on:
            back = Float32(0.0)
            on = d
        _apply_shift(l_is_cluster, l_idx, members, nodes, layers, pos, shift, -back)
        _apply_shift(r_is_cluster, r_idx, members, nodes, layers, pos, shift, on)
        return True
    return False


def _apply_shift(
    is_cluster: Bool,
    idx: Int,
    members: Csr,
    nodes: List[LNode],
    layers: FlatLayers,
    pos: List[Int],
    mut shift: List[Float32],
    amount: Float32,
):
    """Adds `amount` to the shift of every node of one item (Rust `item_nodes` plus the loop)."""
    if is_cluster:
        for j in range(members.row_len(idx)):
            var v = members.at(idx, j)
            shift[v] = shift[v] + amount
    else:
        shift[idx] = shift[idx] + amount


def _left_of(
    a_is_cluster: Bool,
    a_idx: Int,
    b_is_cluster: Bool,
    b_idx: Int,
    ba: Rect,
    bb: Rect,
    nodes: List[LNode],
    layers: FlatLayers,
    pos: List[Int],
    members: Csr,
    rank_lo: List[Int],
    rank_start: List[Int],
    rank_len: List[Int],
    first_on_rank: List[Int],
) -> Bool:
    """Whether item `a` sits left of item `b` (Rust `left_of`)."""
    if a_is_cluster:
        for j in range(members.row_len(a_idx)):
            var u = members.at(a_idx, j)
            var w = _on_rank_item(b_is_cluster, b_idx, nodes[u].rank, nodes, rank_lo, rank_start, rank_len, first_on_rank)
            if w[0]:
                return pos[u] < pos[w[1]]
    else:
        var u = a_idx
        var w = _on_rank_item(b_is_cluster, b_idx, nodes[u].rank, nodes, rank_lo, rank_start, rank_len, first_on_rank)
        if w[0]:
            return pos[u] < pos[w[1]]
    return ba[0] + ba[2] <= bb[0] + bb[2]


def _on_rank_item(
    is_cluster: Bool,
    idx: Int,
    r: Int,
    nodes: List[LNode],
    rank_lo: List[Int],
    rank_start: List[Int],
    rank_len: List[Int],
    first_on_rank: List[Int],
) -> Tuple[Bool, Int]:
    """Rust `on_rank` for one item: a cluster's first member on `r`, or a node on its own rank."""
    if is_cluster:
        return _on_rank_cluster(idx, r, rank_lo, rank_start, rank_len, first_on_rank)
    if nodes[idx].rank == r:
        return (True, idx)
    return (False, 0)
