# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src (canvas/hover.rs
# Regions; canvas/curves.rs; chart/mod.rs bold and small; layout/connector.rs label_box and
# title_box; layout/draw.rs Line, Head and Edge; layout/fan.rs FanEnd, departure and spread;
# layout/route.rs PORT_GAP)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-mermaid import cycle (step 152.7, "shared types" rule).

Ported here: `Regions` (canvas/hover.rs), `bold` and `small` (chart/mod.rs), `label_box` and
`title_box` (layout/connector.rs), `Line`, `Head` and `Edge` (layout/draw.rs), `FanEnd`,
`departure` and `spread` (layout/fan.rs), and the `PORT_GAP` constant (layout/route.rs).
The ellipse and rounded_rect builders live in `shared/curves.mojo`.

Not ported here, with the reason:
- `Trace` (canvas/hover.rs) holds a `Part` (canvas/parts.rs), which is not ported yet.
- `flatten` and the other items of canvas/ink.rs take `Trace` and `Op` mutably, so they wait for `Trace`.
- `node_fill_with_radius` (canvas/curves.rs) needs `NodeShape` from canvas/shape.rs, not ported yet.

Deviations: Rust enums `Line` and `Head` are `Int` tags with `LINE_*` and `HEAD_*` constants.
Rust `Option<T>` is `Optional[T]`. Rust `(usize, i8, f32, [f32; 2], usize, usize)` FanEnd is a
struct. Rust `f32::min` and `f32::max` ignore NaN; here `min` and `max` do not, so callers keep
their inputs finite. `spread` sorts with an insertion sort, which is stable; Rust uses
`small_sort_unstable_by`, so elements that compare equal may come out in a different order.
"""
from rune_core.tok import TextStyle
from rune_mermaid.canvas.cut import Rect
from rune_mermaid.canvas.measure import Measured
from rune_mermaid.canvas.model import F2, sanitize_font
from rune_mermaid.sheet import EdgeStyle
from rune_mermaid.style import DiagramStyle

comptime PORT_GAP: Float32 = 14.0

comptime LINE_SOLID: Int = 0
comptime LINE_DOTTED: Int = 1
comptime LINE_THICK: Int = 2
comptime LINE_INVISIBLE: Int = 3

comptime HEAD_NONE: Int = 0
comptime HEAD_ARROW: Int = 1
comptime HEAD_CIRCLE: Int = 2
comptime HEAD_CROSS: Int = 3
comptime HEAD_OPEN_TRIANGLE: Int = 4
comptime HEAD_DIAMOND_FILLED: Int = 5
comptime HEAD_DIAMOND_OPEN: Int = 6
comptime HEAD_ONLY_ONE: Int = 7
comptime HEAD_ZERO_OR_ONE: Int = 8
comptime HEAD_ONE_OR_MORE: Int = 9
comptime HEAD_ZERO_OR_MORE: Int = 10
comptime HEAD_CONTAINS: Int = 11


struct Edge(Copyable, Movable):
    """One edge of a laid-out graph (layout/draw.rs `Edge`).

    `on_cluster_start` and `on_cluster_end` are the subgraphs whose border the start and end
    stop on, when the source linked the subgraph itself (Rust `on_cluster: [Option<usize>; 2]`).
    """

    var from_node: Int
    var to_node: Int
    var label: Optional[String]
    var line: Int
    var start: Int
    var end: Int
    var minlen: Int
    var style: EdgeStyle
    var on_cluster_start: Optional[Int]
    var on_cluster_end: Optional[Int]

    def __init__(out self, from_node: Int, to_node: Int, line: Int, start: Int, end: Int, minlen: Int):
        self.from_node = from_node
        self.to_node = to_node
        self.label = None
        self.line = line
        self.start = start
        self.end = end
        self.minlen = minlen
        self.style = EdgeStyle()
        self.on_cluster_start = None
        self.on_cluster_end = None


struct RegionSlot(Copyable):
    """One node's outline inside `Regions.pts`: its first point, its count, and its box."""

    var start: Int
    var count: Int
    var lo: F2
    var hi: F2

    def __init__(out self):
        self.start = 0
        self.count = 0
        self.lo = F2(Float32.max, Float32.max)
        self.hi = F2(Float32.min_finite, Float32.min_finite)


def outline_bounds(pts: List[F2]) -> Tuple[F2, F2]:
    """The componentwise min and max of `pts`, or the empty box when `pts` is empty."""
    var lo = F2(Float32.max, Float32.max)
    var hi = F2(Float32.min_finite, Float32.min_finite)
    for p in pts:
        lo = F2(min(lo[0], p[0]), min(lo[1], p[1]))
        hi = F2(max(hi[0], p[0]), max(hi[1], p[1]))
    return (lo, hi)


struct Regions(Copyable, Movable, Sized):
    """Flat store of per-node hover outlines indexed by node id (canvas/hover.rs `Regions`).

    Each outline's pre-map bounding box is cached so the hover lookup reads it without
    rescanning the points.
    """

    var pts: List[F2]
    var slots: List[RegionSlot]

    def __init__(out self):
        self.pts = List[F2]()
        self.slots = List[RegionSlot]()

    def set(mut self, i: Int, outline: List[F2]):
        """Stores `outline` as node `i`'s region, growing the slot table to cover `i`."""
        while len(self.slots) <= i:
            self.slots.append(RegionSlot())
        if len(outline) == 0:
            self.slots[i] = RegionSlot()
            return
        var slot = RegionSlot()
        slot.start = len(self.pts)
        slot.count = len(outline)
        var b = outline_bounds(outline)
        slot.lo = b[0]
        slot.hi = b[1]
        for p in outline:
            self.pts.append(p)
        self.slots[i] = slot^

    def slice(self, i: Int) -> List[F2]:
        """A copy of node `i`'s outline points; empty when `i` was never set."""
        var out = List[F2]()
        var slot = self.slots[i].copy()
        for k in range(slot.start, slot.start + slot.count):
            out.append(self.pts[k])
        return out^

    def __len__(self) -> Int:
        return len(self.slots)

    def get(self, i: Int) -> Optional[List[F2]]:
        """Node `i`'s outline, or None when there is no such slot."""
        if i < len(self.slots):
            return self.slice(i)
        return None

    def bounds(self, i: Int) -> Tuple[F2, F2]:
        """Node `i`'s cached bounding box as (lo, hi)."""
        return (self.slots[i].lo, self.slots[i].hi)


def small(paint: DiagramStyle) -> TextStyle:
    """The diagram's type a point smaller: axis ticks, legends, notes (chart/mod.rs `small`)."""
    var base = sanitize_font(paint.font)
    var out = base.copy()
    out.size = max(base.size - 1.0, 0.5)
    if base.line_height > 0.0:
        out.line_height = max(base.line_height - 2.0, 0.5)
    else:
        out.line_height = 0.0
    return out^


def bold(font: TextStyle) -> TextStyle:
    """`font` at weight 600 (chart/mod.rs `bold`)."""
    var out = font.copy()
    out.weight = 600.0
    return out^


def label_box(m: Measured) -> F2:
    """The box an edge label takes: its text plus 12 across and 6 down (connector.rs)."""
    return F2(m.size[0] + 12.0, m.size[1] + 6.0)


def title_box(m: Measured, at: F2) -> Rect:
    """A subgraph's title drawn from `at`, with 4 points of air on each side (connector.rs)."""
    return Rect(at[0] - 4.0, at[1] - 4.0, at[0] + m.size[0] + 4.0, at[1] + m.size[1] + 4.0)


struct FanEnd(Copyable, Movable):
    """One edge endpoint on a node face (layout/fan.rs `FanEnd`).

    `face` is -1 or 1. `port` is the natural port x from the pre-fan route. `depart` is
    `[x, |dy|]` to the first anchor off that port. `edge` is the edge index. `end` is 0 for the
    start and 1 for the end.
    """

    var node: Int
    var face: Int
    var port: Float32
    var depart: F2
    var edge: Int
    var end: Int

    def __init__(out self, node: Int, face: Int, port: Float32, depart: F2, edge: Int, end: Int):
        self.node = node
        self.face = face
        self.port = port
        self.depart = depart
        self.edge = edge
        self.end = end


def departure(anchors: List[F2], from_start: Bool) -> F2:
    """The first anchor away from the port that departs across the rank axis by at least 0.5 pt,
    or the farthest anchor when the edge runs straight along it, as `[x, |dy|]`.

    `anchors` must not be empty.
    """
    var n = len(anchors)
    var p: F2
    var far: F2
    var target: F2
    if from_start:
        p = anchors[0]
        far = anchors[n - 1]
        target = far
        for k in range(1, n):
            if abs(anchors[k][0] - p[0]) >= 0.5:
                target = anchors[k]
                break
    else:
        p = anchors[n - 1]
        far = anchors[0]
        target = far
        for k in range(n - 2, -1, -1):
            if abs(anchors[k][0] - p[0]) >= 0.5:
                target = anchors[k]
                break
    return F2(target[0], max(abs(target[1] - p[1]), 1e-3))


def _fan_before(group: List[FanEnd], mid: Float32, a: Int, b: Int) -> Bool:
    """The sort order inside a run: by departure slope, then natural port, then edge index."""
    var sa = (group[a].depart[0] - mid) / group[a].depart[1]
    var sb = (group[b].depart[0] - mid) / group[b].depart[1]
    if sa != sb:
        return sa < sb
    if group[a].port != group[b].port:
        return group[a].port < group[b].port
    return group[a].edge < group[b].edge


def spread(group: List[FanEnd], c: Float32, reach: Float32) -> List[Float32]:
    """Port offsets for the ends on one side of a node, in the order of `group`.

    `group` must not be empty and is sorted by natural port `x` by the caller. Runs closer than
    `PORT_GAP` spread about their middle, ordered by departure slope so short and long edges
    leaving one face do not cross. The result is pushed apart left to right and clamped within
    `c +- reach`.
    """
    var n = len(group)
    var order = List[Int]()
    for k in range(n):
        order.append(k)
    var runs = List[Tuple[Int, Int]]()
    for k in range(n):
        if len(runs) > 0 and group[k].port - group[k - 1].port < PORT_GAP:
            runs[len(runs) - 1] = (runs[len(runs) - 1][0], k + 1)
        else:
            runs.append((k, k + 1))
    var xs = List[Float32]()
    for _ in range(n):
        xs.append(0.0)
    for r in range(len(runs)):
        var s = runs[r][0]
        var e = runs[r][1]
        var total: Float32 = 0.0
        for k in range(s, e):
            total += group[k].port
        var mid = total / Float32(e - s)
        # Insertion sort of this run's slice of `order`, stable, by `_fan_before`.
        for i in range(s + 1, e):
            var j = i
            while j > s and _fan_before(group, mid, order[j], order[j - 1]):
                var t = order[j]
                order[j] = order[j - 1]
                order[j - 1] = t
                j -= 1
        for k in range(s, e):
            var pos = Float32(k - s)
            xs[k] = mid + (pos - Float32(e - s - 1) / 2.0) * PORT_GAP
    for k in range(1, n):
        xs[k] = max(xs[k], xs[k - 1] + PORT_GAP)
    var lo = c - reach
    var hi = c + reach
    var span = xs[n - 1] - xs[0]
    if span > hi - lo:
        var denom = max(Float32(n - 1), 1.0)
        for k in range(n):
            xs[k] = lo + (hi - lo) * Float32(k) / denom
    else:
        var shift = max(lo - xs[0], 0.0) + min(hi - xs[n - 1], 0.0)
        for k in range(n):
            xs[k] += shift
    # Back in the group's order: `xs[k]` is the slot of `group[order[k]]`.
    var out = List[Float32]()
    for _ in range(n):
        out.append(0.0)
    for k in range(n):
        out[order[k]] = xs[k]
    return out^
