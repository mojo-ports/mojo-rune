# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/layered/along.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pack each layer and pull its nodes toward their neighbours without breaking spacing or
streaming floors.

Deviations: Rust `impl Iterator` targets and the `impl Fn` floor closure become parallel lists
(`aims`, `weights`, `floor_has`, `floor_val`), built once per layer. The solve reads only the
caller's `x`, which is not written until `solve` returns, so building the lists first gives the
same values the lazy iterator gave. `Solver::solve` returns a copy of `placed`.
"""
from rune_mermaid.layout.layered import Csr, LNode, GCluster, Graph, Spacing
from rune_mermaid.layout.order import FlatLayers
from rune_mermaid.canvas.cut import Point, Rect
from rune_mermaid.steady_mem import SteadyMemo

comptime HOLD: Float32 = 1000.0
"""How hard a node streaming in holds its place along its rank (1 for each neighbour, 4 for a
long edge's point)."""
comptime PINNED: Float32 = 1e9
"""The weight that pins a node to its floor: past any pull or room it is solved with."""
comptime F32_MIN: Float32 = -3.4028234663852886e38


struct FlatSeps(Copyable):
    """Minimum centre-to-centre separations between consecutive nodes in each layer, packed into
    `data` and sliced by `offs` (`ranks + 1` entries, or empty when there are no ranks)."""

    var data: List[Float32]
    var offs: List[Int]

    def __init__(out self):
        self.data = List[Float32]()
        self.offs = List[Int]()

    def row(self, r: Int) -> List[Float32]:
        var out = List[Float32]()
        for i in range(self.offs[r], self.offs[r + 1]):
            out.append(self.data[i])
        return out^


struct Solver(Copyable):
    """Scratch shared by every rank and sweep of one layout (Rust `Solver`)."""

    var t_aim: List[Float32]
    var t_weight: List[Float32]
    var t_gap: List[Float32]
    var t_floor_has: List[Bool]
    var t_floor: List[Float32]
    var b_mean: List[Float32]
    var b_weight: List[Float32]
    var b_count: List[Int]
    var placed: List[Float32]

    def __init__(out self):
        self.t_aim = List[Float32]()
        self.t_weight = List[Float32]()
        self.t_gap = List[Float32]()
        self.t_floor_has = List[Bool]()
        self.t_floor = List[Float32]()
        self.b_mean = List[Float32]()
        self.b_weight = List[Float32]()
        self.b_count = List[Int]()
        self.placed = List[Float32]()

    def solve(
        mut self,
        aims: List[Float32],
        weights: List[Float32],
        floor_has: List[Bool],
        floor_val: List[Float32],
        sep: List[Float32],
    ) -> List[Float32]:
        """Closest weighted positions respecting separation and streaming floors."""
        # A floor also lifts the floors after it by the room between them.
        self.t_aim.clear()
        self.t_weight.clear()
        self.t_gap.clear()
        self.t_floor_has.clear()
        self.t_floor.clear()
        var gap = Float32(0.0)
        var lift = F32_MIN
        for i in range(len(aims)):
            if i > 0:
                gap = gap + sep[i - 1]
            if floor_has[i]:
                var cand = floor_val[i] - gap
                if cand > lift:
                    lift = cand
            var has = lift > F32_MIN
            self.t_aim.append(aims[i])
            self.t_weight.append(weights[i])
            self.t_gap.append(gap)
            self.t_floor_has.append(has)
            self.t_floor.append(lift + gap)
        while True:
            self._isotonic()
            # Pin nodes that fell below their floors, then solve around them.
            var pinned = False
            for i in range(len(self.t_aim)):
                if self.t_floor_has[i] and self.placed[i] < self.t_floor[i] - Float32(0.01) and self.t_weight[i] < PINNED:
                    self.t_aim[i] = self.t_floor[i]
                    self.t_weight[i] = PINNED
                    pinned = True
            if not pinned:
                return self.placed.copy()

    def _isotonic(mut self):
        """Pool adjacent violators on the positions less their cumulative gaps."""
        self.b_mean.clear()
        self.b_weight.clear()
        self.b_count.clear()
        for i in range(len(self.t_aim)):
            var mean = self.t_aim[i] - self.t_gap[i]
            var weight = self.t_weight[i]
            if weight < Float32(0.001):
                weight = Float32(0.001)
            var count = 1
            while len(self.b_mean) > 0:
                var last = len(self.b_mean) - 1
                var pm = self.b_mean[last]
                if pm <= mean:
                    break
                var pw = self.b_weight[last]
                var pc = self.b_count[last]
                _ = self.b_mean.pop()
                _ = self.b_weight.pop()
                _ = self.b_count.pop()
                var total = pw + weight
                mean = (pm * pw + mean * weight) / total
                weight = total
                count = pc + count
            self.b_mean.append(mean)
            self.b_weight.append(weight)
            self.b_count.append(count)
        self.placed.clear()
        for b in range(len(self.b_mean)):
            for _ in range(self.b_count[b]):
                var k = len(self.placed)
                self.placed.append(self.b_mean[b] + self.t_gap[k])


def _drawn(node: LNode) -> Bool:
    return node.drawn()


def positions(
    g: Graph,
    sp: Spacing,
    nodes: List[LNode],
    preds: Csr,
    succs: Csr,
    layers: FlatLayers,
    node_chains: List[List[Int]],
    pad: List[Rect],
    held_on: Bool,
    held: SteadyMemo,
    n: Int,
    mut solver: Solver,
) -> Tuple[List[Float32], FlatSeps]:
    """Positions along each layer: pack, then pull each node toward its neighbours."""
    var ranks = layers.count()
    var seps = FlatSeps()
    if ranks > 0:
        seps.offs.append(0)
        for r in range(ranks):
            var len_r = layers.layer_len(r)
            for i in range(len_r - 1):
                var a_v = layers.nodes[layers.offs[r] + i]
                var b_v = layers.nodes[layers.offs[r] + i + 1]
                var a = nodes[a_v]
                var b = nodes[b_v]
                var gap = sp.node if (_drawn(a) and _drawn(b)) else sp.node / Float32(2.0)
                var ca = node_chains[a_v].copy()
                var cb = node_chains[b_v].copy()
                var common = 0
                while common < len(ca) and common < len(cb) and ca[common] == cb[common]:
                    common += 1
                var closing = Float32(len(ca) - common) * sp.cluster
                var opening = Float32(0.0)
                for k in range(common, len(cb)):
                    opening = opening + (sp.cluster + g.clusters[cb[k]].lead[0])
                var pad_a = pad[a_v][2] if a_v < len(pad) else Float32(0.0)
                var pad_b = pad[b_v][0] if b_v < len(pad) else Float32(0.0)
                var sep_v = (a.size[0] + b.size[0]) / Float32(2.0) + pad_a + pad_b + gap + closing + opening
                seps.data.append(sep_v)
            seps.offs.append(len(seps.data))
    var x = List[Float32](length=len(nodes), fill=Float32(0.0))
    for r in range(ranks):
        var at = Float32(0.0)
        for i in range(layers.layer_len(r)):
            if i > 0:
                at = at + seps.data[seps.offs[r] + i - 1]
            x[layers.nodes[layers.offs[r] + i]] = at
    for it in range(24):
        for step in range(ranks):
            var r = step if it % 2 == 0 else ranks - 1 - step
            var len_r = layers.layer_len(r)
            var aims = List[Float32]()
            var weights = List[Float32]()
            var floor_has = List[Bool]()
            var floor_val = List[Float32]()
            for i in range(len_r):
                var v = layers.nodes[layers.offs[r] + i]
                var fh = _along_has(held_on, held, v, n)
                if fh:
                    aims.append(_along_value(held, v))
                    weights.append(HOLD)
                    floor_has.append(True)
                    floor_val.append(_along_value(held, v))
                    continue
                var use_preds = it % 3 != 1
                var use_succs = it % 3 != 0
                var count = 0
                if use_preds:
                    count += preds.row_len(v)
                if use_succs:
                    count += succs.row_len(v)
                if count == 0:
                    aims.append(x[v])
                    weights.append(Float32(0.1))
                    floor_has.append(False)
                    floor_val.append(Float32(0.0))
                    continue
                var total = Float32(0.0)
                if use_preds:
                    for k in range(preds.row_len(v)):
                        total = total + x[preds.at(v, k)]
                if use_succs:
                    for k in range(succs.row_len(v)):
                        total = total + x[succs.at(v, k)]
                var w = Float32(1.0) if nodes[v].real else Float32(4.0)
                aims.append(total / Float32(count))
                weights.append(w * Float32(count))
                floor_has.append(False)
                floor_val.append(Float32(0.0))
            var sep_row = seps.row(r)
            var placed = solver.solve(aims, weights, floor_has, floor_val, sep_row)
            for i in range(len_r):
                x[layers.nodes[layers.offs[r] + i]] = placed[i]
    return (x^, seps^)


def _along_has(held_on: Bool, m: SteadyMemo, v: Int, n: Int) -> Bool:
    """Rust `floor(v)`: a held along value for a real node `v < n` when streaming."""
    return held_on and v < n and v < len(m.along_has) and m.along_has[v]


def _along_value(m: SteadyMemo, v: Int) -> Float32:
    return m.along[v]
