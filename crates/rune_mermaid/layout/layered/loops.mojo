# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/layered/loops.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Choose an unobstructed screen-space side for each visible self-loop, stack extras concentrically
when every side of a node is taken, relax cross-face collisions, and reserve per-node layout-axis
margins.

Deviations: Rust `LoopSide` is an enum; here a side is an `Int` (`LOOP_RIGHT` … `LOOP_BOTTOM` from
the package file, in the same order as the Rust `index`). Rust `Option<[f32; 2]>` is a `has_` flag
beside the `Point`. The `Entry` methods are free functions. `relax` takes the group as a list and
returns the relaxed copy, since Rust mutates a slice of the caller's vector in place.
"""
from rune_mermaid.layout.layered import (
    GCluster, Graph, LNode, LOOP_BOTTOM, LOOP_LEFT, LOOP_RIGHT, LOOP_TOP, LoopSlot,
)
from rune_mermaid.layout.order import FlatLayers
from rune_mermaid.canvas.cut import Point, Rect

comptime NEG_X: Int = 0
comptime NEG_Y: Int = 1
comptime POS_X: Int = 2
comptime POS_Y: Int = 3

comptime BASE_OUT: Float32 = 28.0
comptime CURVE_OUT: Float32 = 26.0
comptime BASE_FLARE: Float32 = 4.0
comptime BASE_CROSS_PAD: Float32 = 5.0
comptime STACK_GAP: Float32 = 10.0
comptime RAIL_GAP: Float32 = 8.0
comptime CLEAR_GAP: Float32 = 4.0


def is_horiz(side: Int) -> Bool:
    return side == LOOP_RIGHT or side == LOOP_LEFT


def layout_face(side: Int, across: Bool) -> Int:
    """Layout-axis face index of `side` (Rust `LoopSide::layout_face`)."""
    if (side == LOOP_LEFT and not across) or (side == LOOP_TOP and across):
        return NEG_X
    if (side == LOOP_TOP and not across) or (side == LOOP_LEFT and across):
        return NEG_Y
    if (side == LOOP_RIGHT and not across) or (side == LOOP_BOTTOM and across):
        return POS_X
    return POS_Y


def label_gap(side: Int) -> Float32:
    return Float32(30.0) if is_horiz(side) else Float32(28.0)


def loop_span(side: Int, size_scr: Point) -> Float32:
    """Half-distance between a self-loop's two attachment anchors along `side` (screen axes)."""
    if is_horiz(side):
        return size_scr[1] / Float32(4.0)
    var s = size_scr[0] / Float32(4.0)
    return s if s < Float32(18.0) else Float32(18.0)


def label_center(ctr_scr: Point, size_scr: Point, slot: LoopSlot, b_scr: Point) -> Point:
    """Screen-space centre of a self-loop's label box `b_scr = [width, height]`."""
    var gap = label_gap(slot.side)
    if slot.side == LOOP_RIGHT:
        return Point(
            ctr_scr[0] + size_scr[0] / Float32(2.0) + slot.offset + gap + b_scr[0] / Float32(2.0),
            ctr_scr[1],
        )
    if slot.side == LOOP_LEFT:
        return Point(
            ctr_scr[0] - size_scr[0] / Float32(2.0) - slot.offset - gap - b_scr[0] / Float32(2.0),
            ctr_scr[1],
        )
    if slot.side == LOOP_BOTTOM:
        return Point(
            ctr_scr[0],
            ctr_scr[1] + size_scr[1] / Float32(2.0) + slot.offset + gap + b_scr[1] / Float32(2.0),
        )
    return Point(
        ctr_scr[0],
        ctr_scr[1] - size_scr[1] / Float32(2.0) - slot.offset - gap - b_scr[1] / Float32(2.0),
    )


struct Entry(Copyable, ImplicitlyCopyable):
    """One visible self-loop awaiting relaxation (Rust `Entry`)."""

    var edge: Int
    var side: Int
    var has_b: Bool
    var b: Point
    var offset: Float32
    var rail: Float32
    var curve_cross: Float32

    def __init__(
        out self,
        edge: Int,
        side: Int,
        has_b: Bool,
        b: Point,
        offset: Float32,
        rail: Float32,
        curve_cross: Float32,
    ):
        self.edge = edge
        self.side = side
        self.has_b = has_b
        self.b = b
        self.offset = offset
        self.rail = rail
        self.curve_cross = curve_cross


def _label_dims(e: Entry) -> Tuple[Bool, Float32, Float32]:
    """`(width along the rank, half-height across)` of the label, as (has, along, cross)."""
    if not e.has_b:
        return (False, Float32(0.0), Float32(0.0))
    if is_horiz(e.side):
        return (True, e.b[0], e.b[1] / Float32(2.0))
    return (True, e.b[1], e.b[0] / Float32(2.0))


def _reach(e: Entry) -> Float32:
    var d = _label_dims(e)
    if d[0]:
        return e.offset + label_gap(e.side) + d[1]
    return e.offset + BASE_OUT


def _half_cross(e: Entry) -> Float32:
    var d = _label_dims(e)
    return e.curve_cross if e.curve_cross > d[2] else d[2]


def _local_rect(side: Int, hw: Float32, hh: Float32, out_lo: Float32, out_hi: Float32, c_lo: Float32, c_hi: Float32) -> Rect:
    if side == LOOP_RIGHT:
        return Rect(hw + out_lo, c_lo, hw + out_hi, c_hi)
    if side == LOOP_LEFT:
        return Rect(-hw - out_hi, c_lo, -hw - out_lo, c_hi)
    if side == LOOP_BOTTOM:
        return Rect(c_lo, hh + out_lo, c_hi, hh + out_hi)
    return Rect(c_lo, -hh - out_hi, c_hi, -hh - out_lo)


def _curve_rect(e: Entry, hw: Float32, hh: Float32) -> Rect:
    return _local_rect(e.side, hw, hh, Float32(0.0), e.offset + CURVE_OUT, -e.curve_cross, e.curve_cross)


def _label_rect(e: Entry, hw: Float32, hh: Float32) -> Tuple[Bool, Rect]:
    var d = _label_dims(e)
    if not d[0]:
        return (False, Rect(0.0, 0.0, 0.0, 0.0))
    var lo = e.offset + label_gap(e.side)
    return (True, _local_rect(e.side, hw, hh, lo, lo + d[1], -d[2], d[2]))


def _rects_touch(a: Rect, b: Rect, gap: Float32) -> Bool:
    var eps = Float32(0.001)
    return (
        a[0] < b[2] + gap - eps
        and a[2] > b[0] - gap + eps
        and a[1] < b[3] + gap - eps
        and a[3] > b[1] - gap + eps
    )


def _shift_past(side: Int, r: Rect, obs: Rect, gap: Float32) -> Float32:
    if side == LOOP_RIGHT:
        return obs[2] + gap - r[0]
    if side == LOOP_LEFT:
        return r[2] - (obs[0] - gap)
    if side == LOOP_BOTTOM:
        return obs[3] + gap - r[1]
    return r[3] - (obs[1] - gap)


def _relax(group: List[Entry], size_scr: Point) -> List[Entry]:
    """Pushes self-loops on one node outward until no pair of orthogonal labels, or curve and
    label, overlap within `CLEAR_GAP`, and every same-face stacked loop stays past its inner
    neighbour."""
    var list = group.copy()
    var hw = size_scr[0] / Float32(2.0)
    var hh = size_scr[1] / Float32(2.0)
    var max_passes = len(list) * 4 + 8
    if max_passes > 64:
        max_passes = 64
    for _ in range(max_passes):
        var changed = False
        for i in range(len(list)):
            var a = list[i]
            for j in range(i + 1, len(list)):
                var b = list[j]
                if a.side == b.side:
                    var need = _reach(a) + STACK_GAP
                    if b.offset < need - Float32(0.001):
                        b.offset = need
                        changed = True
                    list[j] = b
                    continue
                if is_horiz(a.side) == is_horiz(b.side):
                    list[j] = b
                    continue
                var la = _label_rect(a, hw, hh)
                var lb = _label_rect(b, hw, hh)
                if la[0] and lb[0] and _rects_touch(la[1], lb[1], CLEAR_GAP):
                    var da = _shift_past(a.side, la[1], lb[1], CLEAR_GAP)
                    var db = _shift_past(b.side, lb[1], la[1], CLEAR_GAP)
                    if da < db:
                        a.offset += da
                    else:
                        b.offset += db
                    changed = True
                var ca = _curve_rect(a, hw, hh)
                var lb2 = _label_rect(b, hw, hh)
                if lb2[0] and _rects_touch(ca, lb2[1], CLEAR_GAP):
                    b.offset += _shift_past(b.side, lb2[1], ca, CLEAR_GAP)
                    changed = True
                var cb = _curve_rect(b, hw, hh)
                var la2 = _label_rect(a, hw, hh)
                if la2[0] and _rects_touch(la2[1], cb, CLEAR_GAP):
                    a.offset += _shift_past(a.side, la2[1], cb, CLEAR_GAP)
                    changed = True
                list[i] = a
                list[j] = b
        if not changed:
            break
    return list^


def _prefs(flipped: Bool) -> List[Int]:
    """Side preference order: the screen-left side first when the diagram is mirrored."""
    if flipped:
        return [LOOP_LEFT, LOOP_RIGHT, LOOP_TOP, LOOP_BOTTOM]
    return [LOOP_RIGHT, LOOP_LEFT, LOOP_TOP, LOOP_BOTTOM]


def assign(
    g: Graph,
    nodes: List[LNode],
    reversed: List[Bool],
    layers: FlatLayers,
    node_chains: List[List[Int]],
) -> Tuple[List[Optional[LoopSlot]], List[Rect]]:
    """Assigns a `LoopSlot` to every visible self-loop and returns per-real-node layout-axis
    padding `[neg_x, neg_y, pos_x, pos_y]` (both empty when the graph has no visible self-loops)."""
    var loop_count = 0
    for e in g.edges:
        if e.src == e.dst and not e.invisible:
            loop_count += 1
    var slots_out = List[Optional[LoopSlot]]()
    var pad_out = List[Rect]()
    if loop_count == 0:
        return (slots_out^, pad_out^)
    var n = len(g.sizes)
    var ranks = layers.count()
    var pos = List[Int](length=n, fill=0)
    for r in range(ranks):
        for i in range(layers.layer_len(r)):
            var v = layers.nodes[layers.offs[r] + i]
            if v < n:
                pos[v] = i
    # ports[v * 4 + face]: edges that leave a node's face without a cluster border.
    var ports = List[Int](length=n * 4, fill=0)
    for i in range(len(g.edges)):
        var e = g.edges[i]
        if e.src == e.dst or e.invisible:
            continue
        var top: Int
        var top_c: Bool
        var bot: Int
        var bot_c: Bool
        if reversed[i]:
            top = e.dst
            top_c = e.on_cluster1
            bot = e.src
            bot_c = e.on_cluster0
        else:
            top = e.src
            top_c = e.on_cluster0
            bot = e.dst
            bot_c = e.on_cluster1
        if not top_c:
            ports[top * 4 + POS_Y] += 1
        if not bot_c:
            ports[bot * 4 + NEG_Y] += 1
    var prefs = _prefs(g.across and g.flip)
    var count = List[Int](length=n * 4, fill=0)
    var extent = List[Float32](length=n * 4, fill=Float32(0.0))
    var cross = List[Float32](length=n * 4, fill=Float32(0.0))
    var entries_v = List[Int]()
    var entries = List[Entry]()

    for i in range(len(g.edges)):
        var e = g.edges[i]
        if e.src != e.dst or e.invisible:
            continue
        var v = e.src
        var r = nodes[v].rank
        var lead_x = False
        var lead_y = False
        for c in node_chains[v]:
            if g.clusters[c].lead[0] > Float32(0.0):
                lead_x = True
            if g.clusters[c].lead[1] > Float32(0.0):
                lead_y = True
        var crowded = List[Bool]()
        crowded.append(pos[v] > 0 or lead_x)
        crowded.append(r > 0 or lead_y)
        crowded.append(pos[v] + 1 < layers.layer_len(r))
        crowded.append(r + 1 < ranks)
        var best_k = -1
        var best_key = (0, 0, 0, 0)
        for k in range(4):
            var s = prefs[k]
            var face = layout_face(s, g.across)
            var key = (ports[v * 4 + face], count[v * 4 + s], 1 if crowded[face] else 0, k)
            if best_k < 0 or key < best_key:
                best_k = k
                best_key = key
        var side = prefs[best_k]
        var size_scr = g.sizes[v]
        if g.across:
            size_scr = Point(size_scr[1], size_scr[0])
        var span = loop_span(side, size_scr)
        var offset: Float32
        var rail: Float32
        var curve_cross: Float32
        if count[v * 4 + side] == 0:
            offset = Float32(0.0)
            rail = span + BASE_FLARE
            curve_cross = span + BASE_CROSS_PAD
        else:
            rail = cross[v * 4 + side] + RAIL_GAP
            offset = extent[v * 4 + side] + STACK_GAP
            curve_cross = rail
        var has_b = e.has_label
        var b = e.label
        if g.across:
            b = Point(b[1], b[0])
        var entry = Entry(i, side, has_b, b, offset, rail, curve_cross)
        count[v * 4 + side] += 1
        extent[v * 4 + side] = _reach(entry)
        cross[v * 4 + side] = _half_cross(entry)
        entries_v.append(v)
        entries.append(entry)

    # Sort by (node, edge); the order is total because each edge appears once.
    for i in range(1, len(entries)):
        var xv = entries_v[i]
        var xe = entries[i]
        var j = i
        while j > 0 and (entries_v[j - 1] > xv or (entries_v[j - 1] == xv and entries[j - 1].edge > xe.edge)):
            entries_v[j] = entries_v[j - 1]
            entries[j] = entries[j - 1]
            j -= 1
        entries_v[j] = xv
        entries[j] = xe

    var slots = List[Optional[LoopSlot]](length=len(g.edges), fill=None)
    var pad = List[Rect](length=n, fill=Rect(0.0, 0.0, 0.0, 0.0))
    var start = 0
    while start < len(entries):
        var stop = start + 1
        while stop < len(entries) and entries_v[stop] == entries_v[start]:
            stop += 1
        var v = entries_v[start]
        var size_scr = g.sizes[v]
        if g.across:
            size_scr = Point(size_scr[1], size_scr[0])
        var group = List[Entry]()
        for k in range(start, stop):
            group.append(entries[k])
        if len(group) > 1:
            group = _relax(group, size_scr)
        for k in range(len(group)):
            var e = group[k]
            var node_half_cross = size_scr[1] / Float32(2.0) if is_horiz(e.side) else size_scr[0] / Float32(2.0)
            var overhang = _half_cross(e) - node_half_cross
            if overhang < Float32(0.0):
                overhang = Float32(0.0)
            var face = layout_face(e.side, g.across)
            var p = pad[v]
            var reach = _reach(e)
            if reach > p[face]:
                p[face] = reach
            var f1 = (face + 1) % 4
            var f3 = (face + 3) % 4
            if overhang > p[f1]:
                p[f1] = overhang
            if overhang > p[f3]:
                p[f3] = overhang
            pad[v] = p
            slots[e.edge] = Optional(LoopSlot(e.side, e.offset, e.rail))
        start = stop
    return (slots^, pad^)
