# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/layered/ranking.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Break cycles, assign ranks, and split long edges into chains of dummy nodes.

Deviations: Rust `Vec<usize>` sentinels `usize::MAX` are `-1`. The Rust `build` (test-only
wrapper over `&[Vec<usize>]` chains) is not ported: it exists only for `layered_tests`, which is
not part of this port. `build_with_chains` returns `Ranked` with `ok == False` where Rust returns
`None`. The Rust `ends` closure becomes two arrays `ea` (tail) and `eb` (head), computed once
after the DFS, which is the same mapping `ends(i)` gives for every live edge.
"""
from rune_mermaid.layout.layered import (
    Csr, CsrBuilder, GCluster, Graph, LNode, MAX_DUMMIES, MAX_MINLEN, NO_CLUSTER,
)
from rune_mermaid.steady_mem import SteadyMemo
from rune_mermaid.canvas.cut import Point


struct FlatChains(Copyable):
    """Flat table of each cluster's outermost-to-innermost ancestor chain (Rust `FlatChains`)."""

    var offs: List[Int]
    var items: List[Int]

    def __init__(out self):
        self.offs = List[Int]()
        self.items = List[Int]()

    def depth(self, c: Int) -> Int:
        return self.offs[c + 1] - self.offs[c]

    def get(self, cluster: Int) -> List[Int]:
        """The chain of `cluster` (Rust `get(Option)`: `NO_CLUSTER` is the empty chain)."""
        var out = List[Int]()
        if cluster == NO_CLUSTER:
            return out^
        for i in range(self.offs[cluster], self.offs[cluster + 1]):
            out.append(self.items[i])
        return out^

    def contains(self, chain: List[Int], c: Int) -> Bool:
        """Whether `c` lies on `chain`. Acyclic clusters can only sit at index `depth - 1`;
        malformed cycles (`depth > clusters`) scan the chain."""
        var d = self.depth(c)
        var n = len(self.offs) - 1
        if d > n:
            for x in chain:
                if x == c:
                    return True
            return False
        if d == 0:
            return False
        return d - 1 < len(chain) and chain[d - 1] == c


def _walk_trail(clusters: List[GCluster], mut offs: List[Int], start: Int, mut trail: List[Int]) -> Int:
    """Walks from `start` up the parent chain, marking each cluster active (`-1`) until it reaches
    a finished cluster (its depth, returned), the top (`0`), or a cluster already active (`-1`)."""
    var cur = start
    var has_cur = True
    while True:
        if not has_cur:
            return 0
        var i = cur
        if offs[i + 1] != 0:
            return offs[i + 1]
        offs[i + 1] = -1
        trail.append(i)
        has_cur = clusters[i].parent != NO_CLUSTER
        if has_cur:
            cur = clusters[i].parent


def flat_chains(clusters: List[GCluster]) -> FlatChains:
    """Builds one contiguous ancestor-chain table (Rust `FlatChains::build`)."""
    var out = FlatChains()
    var len_c = len(clusters)
    if len_c == 0:
        return out^
    # `0` = unvisited, `-1` = active on the current walk, `len + 1` = cycle or stem into one.
    var offs = List[Int](length=len_c + 1, fill=0)
    var trail = List[Int]()
    for start in range(len_c):
        if offs[start + 1] != 0:
            continue
        trail.clear()
        var base = _walk_trail(clusters, offs, start, trail)
        if base == -1 or base == len_c + 1:
            for i in trail:
                offs[i + 1] = len_c + 1
        else:
            var d = base
            var k = len(trail) - 1
            while k >= 0:
                d += 1
                offs[trail[k] + 1] = d
                k -= 1
    for i in range(1, len_c + 1):
        offs[i] += offs[i - 1]
    var items = List[Int]()
    for c in range(len_c):
        var start = len(items)
        var depth = offs[c + 1] - offs[c]
        var cur = c
        var has_cur = True
        for _ in range(depth):
            if not has_cur:
                break
            items.append(cur)
            has_cur = clusters[cur].parent != NO_CLUSTER
            if has_cur:
                cur = clusters[cur].parent
        # Reverse this chain in place: outermost first.
        var lo = start
        var hi = len(items) - 1
        while lo < hi:
            var tmp = items[lo]
            items[lo] = items[hi]
            items[hi] = tmp
            lo += 1
            hi -= 1
    out.offs = offs^
    out.items = items^
    return out^


struct Ranked(Copyable):
    """What ranking hands to ordering and placement (Rust `Ranked`)."""

    var ok: Bool
    var nodes: List[LNode]
    var preds: Csr
    var succs: Csr
    var rank: List[Int]
    var reversed: List[Bool]
    var edge_chain: Csr

    def __init__(out self):
        self.ok = False
        self.nodes = List[LNode]()
        self.preds = Csr()
        self.succs = Csr()
        self.rank = List[Int]()
        self.reversed = List[Bool]()
        self.edge_chain = Csr()


def _span(g: Graph, i: Int) -> Int:
    """Doubled rank span of edge `i`: every edge spans at least two, so its label has a rank."""
    var m = g.edges[i].minlen
    if m < 1:
        m = 1
    if m > MAX_MINLEN:
        m = MAX_MINLEN
    return 2 * m


def build_with_chains(g: Graph, chains: FlatChains, held_on: Bool, held: SteadyMemo) -> Ranked:
    var n = len(g.sizes)
    var n_edges = len(g.edges)
    # 1. Break cycles: edges back to a node on the DFS stack are reversed.
    var out_b = CsrBuilder(n)
    for i in range(n_edges):
        if g.edges[i].src != g.edges[i].dst:
            out_b.push(g.edges[i].src, i)
    var out = out_b.finish()
    var reversed = List[Bool](length=n_edges, fill=False)
    var state = List[Int](length=n, fill=0)
    var stack_v = List[Int]()
    var stack_k = List[Int]()
    for root in range(n):
        if state[root] != 0:
            continue
        stack_v.clear()
        stack_k.clear()
        stack_v.append(root)
        stack_k.append(0)
        state[root] = 1
        while len(stack_v) > 0:
            var top = len(stack_v) - 1
            var v = stack_v[top]
            var k = stack_k[top]
            if k < out.row_len(v):
                stack_k[top] = k + 1
                var e = out.at(v, k)
                var w = g.edges[e].dst
                if state[w] == 0:
                    state[w] = 1
                    stack_v.append(w)
                    stack_k.append(0)
                elif state[w] == 1:
                    reversed[e] = True
            else:
                state[v] = 2
                _ = stack_v.pop()
                _ = stack_k.pop()
    # Tail and head of every edge after the reversal (self-loops are excluded below).
    var ea = List[Int](length=n_edges, fill=0)
    var eb = List[Int](length=n_edges, fill=0)
    for i in range(n_edges):
        if reversed[i]:
            ea[i] = g.edges[i].dst
            eb[i] = g.edges[i].src
        else:
            ea[i] = g.edges[i].src
            eb[i] = g.edges[i].dst
    var live = List[Int]()
    for i in range(n_edges):
        if g.edges[i].src != g.edges[i].dst:
            live.append(i)

    # 2. Ranks, doubled.
    var succ_b = CsrBuilder(n)
    for i in live:
        succ_b.push(ea[i], i)
    var succ = succ_b.finish()
    var pred_b = CsrBuilder(n)
    for i in live:
        pred_b.push(eb[i], i)
    var pred = pred_b.finish()
    var indeg = List[Int](length=n, fill=0)
    for v in range(n):
        indeg[v] = pred.row_len(v)
    var in_topo = List[Bool](length=n, fill=False)
    var topo = List[Int]()
    var ready = List[Int]()
    var v_rev = n - 1
    while v_rev >= 0:
        if indeg[v_rev] == 0:
            ready.append(v_rev)
        v_rev -= 1
    while len(ready) > 0:
        var v = ready.pop()
        in_topo[v] = True
        topo.append(v)
        var k = succ.row_len(v) - 1
        while k >= 0:
            var i = succ.at(v, k)
            var b = eb[i]
            indeg[b] -= 1
            if indeg[b] == 0:
                ready.append(b)
            k -= 1
    for v in range(n):
        if not in_topo[v]:
            topo.append(v)
    var rank = List[Int](length=n, fill=0)
    for t in range(len(topo)):
        var v = topo[t]
        for j in range(pred.row_len(v)):
            var i = pred.at(v, j)
            var cand = rank[ea[i]] + _span(g, i)
            if cand > rank[v]:
                rank[v] = cand
    # Pull sources down next to their first successor, so a late root doesn't trail a long edge.
    var t = len(topo) - 1
    while t >= 0:
        var v = topo[t]
        if pred.row_len(v) == 0 and succ.row_len(v) > 0:
            var best = rank[eb[succ.at(v, 0)]] - _span(g, succ.at(v, 0))
            for j in range(1, succ.row_len(v)):
                var i = succ.at(v, j)
                var cand = rank[eb[i]] - _span(g, i)
                if cand < best:
                    best = cand
            rank[v] = best
        t -= 1
    _lift_into_clusters(g, chains, live, ea, eb, pred, topo, rank)
    if held_on:
        for t2 in range(len(topo)):
            var v = topo[t2]
            var floor = rank[v]
            if v < len(held.rank) and held.rank[v] > floor:
                floor = held.rank[v]
            var acc = floor
            for j in range(pred.row_len(v)):
                var i = pred.at(v, j)
                var cand = rank[ea[i]] + _span(g, i)
                if cand > acc:
                    acc = cand
            rank[v] = acc

    # 3. The layered graph: real nodes, then one dummy per rank an edge crosses.
    var dummies = 0
    for i in live:
        var gap = rank[eb[i]] - rank[ea[i]] - 1
        if rank[eb[i]] > rank[ea[i]] + 1:
            dummies += gap
    var res = Ranked()
    if dummies > MAX_DUMMIES:
        return res^
    var nodes = List[LNode]()
    for v in range(n):
        nodes.append(LNode(True, v, False, rank[v], g.sizes[v], g.node_cluster[v]))
    for i in live:
        var a = ea[i]
        var b = eb[i]
        var ca = chains.get(g.node_cluster[a])
        var cb = chains.get(g.node_cluster[b])
        var common = 0
        while common < len(ca) and common < len(cb) and ca[common] == cb[common]:
            common += 1
        var cluster = ca[common - 1] if common > 0 else NO_CLUSTER
        var mid = rank[a] + (rank[b] - rank[a]) // 2
        for r in range(rank[a] + 1, rank[b]):
            var labeled = g.edges[i].has_label and r == mid
            var size = g.edges[i].label if labeled else Point(0.0, 0.0)
            nodes.append(LNode(False, i, labeled, r, size, cluster))
    var chain_b = CsrBuilder(n_edges)
    var next_id = n
    for i in live:
        var a = ea[i]
        var b = eb[i]
        var count = rank[b] - rank[a] - 1
        if count < 0:
            count = 0
        chain_b.push(i, a)
        for id in range(next_id, next_id + count):
            chain_b.push(i, id)
        next_id += count
        chain_b.push(i, b)
    var edge_chain = chain_b.finish()
    var total = len(nodes)
    var s_b = CsrBuilder(total)
    var p_b = CsrBuilder(total)
    for i in live:
        var row = edge_chain.row(i)
        for k in range(len(row) - 1):
            s_b.push(row[k], row[k + 1])
            p_b.push(row[k + 1], row[k])
    res.ok = True
    res.nodes = nodes^
    res.preds = p_b.finish()
    res.succs = s_b.finish()
    res.rank = rank^
    res.reversed = reversed^
    res.edge_chain = edge_chain^
    return res^


def _lift_into_clusters(
    g: Graph,
    chains: FlatChains,
    live: List[Int],
    ea: List[Int],
    eb: List[Int],
    pred: Csr,
    topo: List[Int],
    mut rank: List[Int],
):
    """A subgraph starts where it's entered: a member nothing leads into ranks with the first
    member an edge from outside reaches, not ahead of it (Rust `lift_into_clusters`)."""
    var k = len(g.clusters)
    if k == 0:
        return
    var big = -1
    var entry = List[Int](length=k, fill=big)
    for i in live:
        var a = ea[i]
        var b = eb[i]
        var from_chain = chains.get(g.node_cluster[a])
        for c in chains.get(g.node_cluster[b]):
            if not chains.contains(from_chain, c):
                if entry[c] == big or rank[b] < entry[c]:
                    entry[c] = rank[b]
    var lifted = False
    for v in range(len(rank)):
        if pred.row_len(v) != 0:
            continue
        var has_lo = False
        var lo = 0
        for c in chains.get(g.node_cluster[v]):
            var e = entry[c]
            if e != big and (not has_lo or e > lo):
                lo = e
                has_lo = True
        if has_lo and lo > rank[v]:
            rank[v] = lo
            lifted = True
    if lifted:
        for t in range(len(topo)):
            var v = topo[t]
            for j in range(pred.row_len(v)):
                var i = pred.at(v, j)
                var cand = rank[ea[i]] + _span(g, i)
                if cand > rank[v]:
                    rank[v] = cand
