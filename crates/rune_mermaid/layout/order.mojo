# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/order.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Within-layer ordering and crossing minimisation for the layered layout: DFS seed order,
barycentre sweeps that keep subgraphs contiguous, consistent sibling cluster order across
layers, and order preservation while a diagram streams in.

Deviations:
- `order_layers` takes the node ranks, `succs` and `preds` as values instead of an `LGraph`
  view. The shared package types would otherwise make `order` and `layered` import each other.
- Rust `FlatLayers` is one `nodes` list sliced by `offs`. A layer slice is copied out, sorted,
  and written back, which is what the Rust `&mut [usize]` slice does in place.
- The Rust `Index` impls and `iter` become `layer_list` and `layer_put`.
- `HashMap` with a fast hasher becomes `Dict[Int, Int]` keyed by `a * clusters + b`. Only the sums
  over its entries are read, and integer sums do not depend on iteration order.
- `crossings_with` counts crossing pairs directly. The Rust code switches to a Fenwick-tree
  inversion count above 32 edges; both count the same pairs, so the result is identical.
- `OrderScratch` keeps Rust's buffer reuse only where a list is cleared and refilled. The
  allocations themselves are not reproduced.
"""
from std.memory import bitcast
from rune_mermaid.layout.layered import Csr, CsrBuilder, NO_CLUSTER
from rune_mermaid.steady_mem import SteadyMemo


struct Item(Copyable, ImplicitlyCopyable):
    """A node in a layer with its sort key (Rust `(usize, f32)` pair)."""

    var v: Int
    var key: Float32

    def __init__(out self, v: Int, key: Float32):
        self.v = v
        self.key = key


struct Group(Copyable, ImplicitlyCopyable):
    var key: Float32
    var ord: Int
    var cluster: Int
    var start: Int
    var len: Int

    def __init__(out self, key: Float32, ord: Int, cluster: Int, start: Int, len: Int):
        self.key = key
        self.ord = ord
        self.cluster = cluster
        self.start = start
        self.len = len


struct HeldGroup(Copyable, ImplicitlyCopyable):
    var ord: Int
    var cluster: Int
    var start: Int
    var len: Int

    def __init__(out self, ord: Int, cluster: Int, start: Int, len: Int):
        self.ord = ord
        self.cluster = cluster
        self.start = start
        self.len = len


struct FlatLayers(Copyable):
    """All layers packed contiguously into `nodes`, sliced by `offs` (`ranks + 1` entries, or
    empty when there are no ranks)."""

    var nodes: List[Int]
    var offs: List[Int]

    def __init__(out self):
        self.nodes = List[Int]()
        self.offs = List[Int]()

    def count(self) -> Int:
        var n = len(self.offs) - 1
        return n if n > 0 else 0

    def layer_len(self, r: Int) -> Int:
        return self.offs[r + 1] - self.offs[r]

    def layer_list(self, r: Int) -> List[Int]:
        var out = List[Int]()
        for i in range(self.offs[r], self.offs[r + 1]):
            out.append(self.nodes[i])
        return out^

    def layer_put(mut self, r: Int, layer: List[Int]):
        for i in range(len(layer)):
            self.nodes[self.offs[r] + i] = layer[i]


struct OrderScratch(Copyable):
    """Scratch reused across every layer, sweep and alignment in one `order_layers` pass."""

    var items: List[Item]
    var work: List[Item]
    var item_group: List[Int]
    var groups: List[Group]
    var cluster_slot: List[Int]
    var slots: List[Int]
    var held: List[HeldGroup]
    var lead: Dict[Int, Int]
    var mean_sum: List[Float32]
    var mean_cnt: List[Int]
    var present: List[Bool]
    var seen_layer: List[Int]
    var behind: List[Int]
    var rank: List[Float32]

    def __init__(out self, clusters: Int):
        self.items = List[Item]()
        self.work = List[Item]()
        self.item_group = List[Int]()
        self.groups = List[Group]()
        self.cluster_slot = List[Int](length=clusters, fill=NO_CLUSTER)
        self.slots = List[Int]()
        self.held = List[HeldGroup]()
        self.lead = Dict[Int, Int]()
        self.mean_sum = List[Float32](length=clusters, fill=Float32(0.0))
        self.mean_cnt = List[Int](length=clusters, fill=0)
        self.present = List[Bool](length=clusters, fill=False)
        self.seen_layer = List[Int]()
        self.behind = List[Int]()
        self.rank = List[Float32]()


def _f32_key(v: Float32) -> UInt32:
    """Rust `crate::sort::f32_sort_key`: the unsigned order of `f32::total_cmp`."""
    var bits = bitcast[DType.uint32](v)
    var mask = UInt32(0xFFFFFFFF) if (bits & UInt32(0x80000000)) != 0 else UInt32(0x80000000)
    return bits ^ mask


def _key_lt(a: Float32, b: Float32) -> Bool:
    return _f32_key(a) < _f32_key(b)


def _insertion_sort_items(mut items: List[Item]):
    """Stable ascending sort of items by total key order."""
    for i in range(1, len(items)):
        var x = items[i]
        var j = i
        while j > 0 and _key_lt(x.key, items[j - 1].key):
            items[j] = items[j - 1]
            j -= 1
        items[j] = x


def _sort_groups_by_key(mut groups: List[Group], lo: Int, hi: Int):
    """Sorts `groups[lo..hi]` by (key total order, ord). The order is total: `ord` is unique."""
    for i in range(lo + 1, hi):
        var x = groups[i]
        var j = i
        while j > lo:
            var p = groups[j - 1]
            var lt = _key_lt(x.key, p.key) or (x.key == p.key and x.ord < p.ord)
            if not lt:
                break
            groups[j] = p
            j -= 1
        groups[j] = x


def _sort_held(mut held: List[HeldGroup], rank: List[Float32]):
    """Sorts `held` by (cluster rank total order, ord). The order is total: `ord` is unique."""
    for i in range(1, len(held)):
        var x = held[i]
        var j = i
        while j > 0:
            var p = held[j - 1]
            var rx = rank[x.cluster]
            var rp = rank[p.cluster]
            var lt = _key_lt(rx, rp) or (rx == rp and x.ord < p.ord)
            if not lt:
                break
            held[j] = p
            j -= 1
        held[j] = x


def _grouped_by_index(mut s: OrderScratch, mut layer: List[Int], chains: List[List[Int]], use_rank: Bool):
    if len(layer) <= 1 or (not use_rank and len(s.cluster_slot) == 0):
        return
    s.items.clear()
    for i in range(len(layer)):
        s.items.append(Item(layer[i], Float32(i)))
    _sort_layer(s, layer, chains, use_rank)


def _sort_layer(mut s: OrderScratch, mut layer: List[Int], chains: List[List[Int]], use_rank: Bool):
    """Sorts `layer` by the items in `s.items`, keeping each cluster's members together at their
    members' mean key, recursively. With `use_rank`, the clusters among each group's items then
    trade places into `s.rank` order while loose nodes keep theirs."""
    var n = len(layer)
    if n <= 1:
        return
    if len(s.cluster_slot) == 0:
        _insertion_sort_items(s.items)
        for i in range(n):
            layer[i] = s.items[i].v
        return
    s.work.clear()
    s.item_group.clear()
    for _ in range(n):
        s.work.append(Item(0, Float32(0.0)))
        s.item_group.append(0)
    s.groups.clear()
    _sort_grouped_range(s, 0, n, 0, chains, use_rank)
    for i in range(n):
        layer[i] = s.items[i].v


def _sort_grouped_range(
    mut s: OrderScratch,
    start: Int,
    end: Int,
    depth: Int,
    chains: List[List[Int]],
    use_rank: Bool,
):
    if end - start <= 1:
        return
    var g_base = len(s.groups)
    for i in range(start, end):
        var v = s.items[i].v
        var chain = chains[v].copy()
        var local: Int
        if depth < len(chain):
            var c = chain[depth]
            var slot = s.cluster_slot[c]
            if slot == NO_CLUSTER:
                var idx = len(s.groups) - g_base
                s.cluster_slot[c] = idx
                s.groups.append(Group(Float32(0.0), idx, c, 0, 1))
                local = idx
            else:
                s.groups[g_base + slot].len += 1
                local = slot
        else:
            var idx = len(s.groups) - g_base
            s.groups.append(Group(Float32(0.0), idx, NO_CLUSTER, 0, 1))
            local = idx
        s.item_group[i] = local
    var g_end = len(s.groups)
    # Reset touched cluster slots before recursing, and turn member counts into slice offsets.
    var cursor = start
    for gi in range(g_base, g_end):
        var g = s.groups[gi]
        if g.cluster != NO_CLUSTER:
            s.cluster_slot[g.cluster] = NO_CLUSTER
        g.start = cursor
        cursor += g.len
        g.len = 0
        s.groups[gi] = g
    for i in range(start, end):
        var it = s.items[i]
        var gi = g_base + s.item_group[i]
        var g = s.groups[gi]
        s.work[g.start + g.len] = it
        g.len += 1
        g.key += it.key
        s.groups[gi] = g
    for i in range(start, end):
        s.items[i] = s.work[i]
    for gi in range(g_base, g_end):
        var g = s.groups[gi]
        g.key = g.key / Float32(g.len)
        s.groups[gi] = g
        if g.cluster != NO_CLUSTER and g.len > 1:
            _sort_grouped_range(s, g.start, g.start + g.len, depth + 1, chains, use_rank)
    _sort_groups_by_key(s.groups, g_base, g_end)
    if use_rank:
        s.slots.clear()
        s.held.clear()
        for i in range(g_base, g_end):
            var g = s.groups[i]
            if g.cluster != NO_CLUSTER:
                var ord = len(s.slots)
                s.slots.append(i)
                s.held.append(HeldGroup(ord, g.cluster, g.start, g.len))
        if len(s.held) > 1:
            _sort_held(s.held, s.rank)
            for k in range(len(s.slots)):
                var slot = s.slots[k]
                var h = s.held[k]
                var g = s.groups[slot]
                g.cluster = h.cluster
                g.start = h.start
                g.len = h.len
                s.groups[slot] = g
    var out = start
    for gi in range(g_base, g_end):
        var g = s.groups[gi]
        for k in range(g.len):
            s.work[out + k] = s.items[g.start + k]
        out += g.len
    for i in range(start, end):
        s.items[i] = s.work[i]
    while len(s.groups) > g_base:
        _ = s.groups.pop()


def _align_clusters(mut layers: FlatLayers, chains: List[List[Int]], parents: List[Int], mut s: OrderScratch):
    """Puts sibling clusters in one order on every layer, the one most layers already agree on."""
    var k = len(parents)
    if k < 2:
        return
    # Sparse lead[(a, b)] for a < b: layers where a precedes b minus those where b precedes a.
    s.lead.clear()
    for c in range(k):
        s.mean_sum[c] = Float32(0.0)
        s.mean_cnt[c] = 0
    s.seen_layer.clear()
    for r in range(layers.count()):
        var layer = layers.layer_list(r)
        var denom = Float32(max(len(layer), 1))
        for i in range(len(layer)):
            for c in chains[layer[i]]:
                if not s.present[c]:
                    s.present[c] = True
                    s.seen_layer.append(c)
                s.mean_sum[c] = s.mean_sum[c] + Float32(i) / denom
                s.mean_cnt[c] += 1
        for idx in range(len(s.seen_layer)):
            var a = s.seen_layer[idx]
            var pa = parents[a]
            for jdx in range(idx + 1, len(s.seen_layer)):
                var b = s.seen_layer[jdx]
                if parents[b] == pa:
                    var key: Int
                    var delta: Int
                    if a < b:
                        key = a * k + b
                        delta = 1
                    else:
                        key = b * k + a
                        delta = -1
                    var cur = s.lead.get(key, 0)
                    s.lead[key] = cur + delta
        for c in s.seen_layer:
            s.present[c] = False
        s.seen_layer.clear()
    s.behind.clear()
    for _ in range(k):
        s.behind.append(0)
    for item in s.lead.items():
        var key = item.key
        var v = item.value
        var a = key // k
        var b = key % k
        if v > 0:
            s.behind[a] -= 1
            s.behind[b] += 1
        elif v < 0:
            s.behind[a] += 1
            s.behind[b] -= 1
    # Siblings that come after more of the others sort later; where layers tie, mean place decides.
    s.rank.clear()
    for c in range(k):
        var cnt = s.mean_cnt[c]
        if cnt < 1:
            cnt = 1
        s.rank.append(Float32(s.behind[c]) + Float32(0.5) * s.mean_sum[c] / Float32(cnt))
    for r in range(layers.count()):
        var layer = layers.layer_list(r)
        _grouped_by_index(s, layer, chains, True)
        layers.layer_put(r, layer)


def _fill_positions(layers: FlatLayers, mut pos: List[Int]):
    for i in range(len(pos)):
        pos[i] = 0
    for r in range(layers.count()):
        for i in range(layers.layer_len(r)):
            pos[layers.nodes[layers.offs[r] + i]] = i


def positions(layers: FlatLayers, n: Int) -> List[Int]:
    """Each node's index within its layer (Rust `positions`)."""
    var pos = List[Int](length=n, fill=0)
    _fill_positions(layers, pos)
    return pos^


def _crossings_with(layers: FlatLayers, succs: Csr, mut pos: List[Int]) -> Int:
    """Crossing count of the layers: pairs of edges between consecutive ranks whose ends are
    ordered oppositely (Rust `crossings_with`, pairwise form)."""
    _fill_positions(layers, pos)
    var total = 0
    for r in range(layers.count()):
        var eu = List[Int]()
        var ev = List[Int]()
        for i in range(layers.layer_len(r)):
            var v = layers.nodes[layers.offs[r] + i]
            for k in range(succs.row_len(v)):
                eu.append(pos[v])
                ev.append(pos[succs.at(v, k)])
        for i in range(len(eu)):
            for j in range(i + 1, len(eu)):
                if (eu[i] < eu[j] and ev[i] > ev[j]) or (eu[i] > eu[j] and ev[i] < ev[j]):
                    total += 1
    return total


def _hold_order(mut layers: FlatLayers, m: SteadyMemo, n: Int, chains: List[List[Int]], mut s: OrderScratch):
    """While a diagram streams in, the nodes laid out last time keep their order along each rank;
    the rest keep the places the sweeps gave them."""
    for r in range(layers.count()):
        var layer = layers.layer_list(r)
        var slots = List[Int]()
        for i in range(len(layer)):
            if _along_has(m, layer[i], n):
                slots.append(i)
        var kept = List[Item]()
        for ord in range(len(slots)):
            kept.append(Item(layer[slots[ord]], Float32(ord)))
        # Sort by (along, then slot order); the order is total because the slot order is unique.
        for i in range(1, len(kept)):
            var x = kept[i]
            var j = i
            while j > 0:
                var p = kept[j - 1]
                var ax = _along_value(m, x.v)
                var ap = _along_value(m, p.v)
                var lt = _key_lt(ax, ap) or (ax == ap and x.key < p.key)
                if not lt:
                    break
                kept[j] = p
                j -= 1
            kept[j] = x
        for ord in range(len(slots)):
            layer[slots[ord]] = kept[ord].v
        _grouped_by_index(s, layer, chains, False)
        layers.layer_put(r, layer)


def _along_has(m: SteadyMemo, v: Int, n: Int) -> Bool:
    return v < n and v < len(m.along_has) and m.along_has[v]


def _along_value(m: SteadyMemo, v: Int) -> Float32:
    """`along(v).unwrap_or(0.0)` for a node that has a held value."""
    if v < len(m.along) and v < len(m.along_has) and m.along_has[v]:
        return m.along[v]
    return Float32(0.0)


def order_layers(
    node_ranks: List[Int],
    succs: Csr,
    preds: Csr,
    n: Int,
    ranks: Int,
    node_chains: List[List[Int]],
    parents: List[Int],
    turned: Bool,
    held_on: Bool,
    held: SteadyMemo,
) -> FlatLayers:
    """Orders the nodes within their `ranks` layers, keeping subgraphs contiguous and minimising
    edge crossings, then holds previously placed nodes to their prior order when streaming."""
    var out = FlatLayers()
    if ranks == 0:
        return out^
    var total = len(node_ranks)
    var offs = List[Int](length=ranks + 1, fill=0)
    for v in range(total):
        offs[node_ranks[v] + 1] += 1
    for r in range(1, ranks + 1):
        offs[r] += offs[r - 1]
    var buf = List[Int](length=total, fill=0)
    var seen = List[Bool](length=total, fill=False)
    var stack = List[Int]()
    for root in range(n):
        if seen[root]:
            continue
        stack.append(root)
        while len(stack) > 0:
            var v = stack.pop()
            if seen[v]:
                continue
            seen[v] = True
            var slot = offs[node_ranks[v]]
            buf[slot] = v
            offs[node_ranks[v]] = slot + 1
            var k = succs.row_len(v) - 1
            while k >= 0:
                stack.append(succs.at(v, k))
                k -= 1
    for v in range(total):
        if not seen[v]:
            var slot = offs[node_ranks[v]]
            buf[slot] = v
            offs[node_ranks[v]] = slot + 1
    # The cursors now sit at each layer's end; shift them into start offsets.
    var starts = List[Int](length=ranks + 1, fill=0)
    for r in range(ranks):
        starts[r + 1] = offs[r]
    starts[0] = 0
    var max_layer = 0
    for r in range(ranks):
        var len_r = starts[r + 1] - starts[r]
        if len_r > max_layer:
            max_layer = len_r
    var layers = FlatLayers()
    layers.nodes = buf^
    layers.offs = starts^
    var s = OrderScratch(len(parents))
    for r in range(ranks):
        var layer = layers.layer_list(r)
        _grouped_by_index(s, layer, node_chains, False)
        layers.layer_put(r, layer)
    _align_clusters(layers, node_chains, parents, s)
    # One position table for every crossing count and sweep below.
    var pos = List[Int](length=total, fill=0)
    var best_x = _crossings_with(layers, succs, pos)
    if best_x > 0:
        var best = layers.nodes.copy()
        var prev_cycle = layers.nodes.copy()
        # Each (down, up) sweep pair depends only on `layers.nodes`, so a repeat of `prev_cycle`
        # repeats states already scored.
        for it in range(16):
            var down = it % 2 == 0
            for step in range(max(ranks - 1, 0)):
                var r = step + 1 if down else ranks - 2 - step
                var layer = layers.layer_list(r)
                if len(layer) <= 1:
                    continue
                s.items.clear()
                for i in range(len(layer)):
                    var v = layer[i]
                    var nb_count = preds.row_len(v) if down else succs.row_len(v)
                    var key: Float32
                    if nb_count == 0:
                        key = Float32(i)
                    else:
                        var acc = Float32(0.0)
                        for k in range(nb_count):
                            var u = preds.at(v, k) if down else succs.at(v, k)
                            acc = acc + Float32(pos[u])
                        key = acc / Float32(nb_count)
                    s.items.append(Item(v, key))
                _sort_layer(s, layer, node_chains, False)
                layers.layer_put(r, layer)
                for i in range(len(layer)):
                    pos[layer[i]] = i
            _align_clusters(layers, node_chains, parents, s)
            var x = _crossings_with(layers, succs, pos)
            if x < best_x:
                best_x = x
                best = layers.nodes.copy()
                if best_x == 0:
                    break
            if not down:
                if layers.nodes == prev_cycle:
                    break
                prev_cycle = layers.nodes.copy()
        layers.nodes = best^
    # Turning rightward ranks down (or leftward ranks up) is a rotation, not a transpose: a lane
    # below the chain must end up on its left. Applied before the streaming hold.
    if turned:
        for r in range(ranks):
            var layer = layers.layer_list(r)
            var lo = 0
            var hi = len(layer) - 1
            while lo < hi:
                var tmp = layer[lo]
                layer[lo] = layer[hi]
                layer[hi] = tmp
                lo += 1
                hi -= 1
            layers.layer_put(r, layer)
    if held_on:
        _hold_order(layers, held, n, node_chains, s)
        _align_clusters(layers, node_chains, parents, s)
    return layers^
