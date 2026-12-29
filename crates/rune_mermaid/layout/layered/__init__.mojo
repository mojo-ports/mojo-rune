# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/layered.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the layered (Sugiyama) layout package.

The Rust `layered` module owns these types, and its submodules and `order` use them. Mojo 1.3
has no cyclic imports, and `layered`, `order`, `ranking`, `along` and `loops` all need the same
types, so the types live here. Submodules import from this package and never from `mod`, and
`mod` imports the submodules. Rust `Option<T>` fields are a `has_` flag beside the value, or an
`Optional` where a whole record is absent. Rust `usize::MAX` sentinels are `-1` in `Int`.
"""
from rune_mermaid.canvas.cut import Point, Rect

comptime MAX_MINLEN: Int = 8
"""The most ranks one edge asks to span (`minlen`); longer links draw this long."""
comptime MAX_DUMMIES: Int = 3000
"""The most points long edges may add before a graph is left unlaid."""
comptime NO_CLUSTER: Int = -1
"""Rust `Option::None` for a cluster index, and the `-1` parent of a top-level cluster."""

comptime LOOP_RIGHT: Int = 0
comptime LOOP_LEFT: Int = 1
comptime LOOP_TOP: Int = 2
comptime LOOP_BOTTOM: Int = 3


struct Csr(Copyable):
    """Two-array CSR table: bucket `b` holds `entries[offsets[b]..offsets[b + 1]]` in the order
    its values were pushed. `offsets` is empty when there are no buckets."""

    var offsets: List[Int]
    var entries: List[Int]

    def __init__(out self):
        self.offsets = List[Int]()
        self.entries = List[Int]()

    def len(self) -> Int:
        """Number of buckets (Rust `Csr::len`)."""
        var n = len(self.offsets) - 1
        return n if n > 0 else 0

    def row_len(self, b: Int) -> Int:
        return self.offsets[b + 1] - self.offsets[b]

    def at(self, b: Int, i: Int) -> Int:
        """Entry `i` of bucket `b`."""
        return self.entries[self.offsets[b] + i]

    def row(self, b: Int) -> List[Int]:
        """Copy of bucket `b`."""
        var out = List[Int]()
        for i in range(self.offsets[b], self.offsets[b + 1]):
            out.append(self.entries[i])
        return out^


struct CsrBuilder(Copyable):
    """Collects `(bucket, value)` pairs in push order, then `finish` builds the table.

    Rust `Csr::build` runs its visitor twice, once to count and once to fill, and both passes
    push the same sequence. Collecting the pairs once and counting-sorting them gives the same
    table: each bucket keeps its values in push order."""

    var buckets: Int
    var bs: List[Int]
    var vs: List[Int]

    def __init__(out self, buckets: Int):
        self.buckets = buckets
        self.bs = List[Int]()
        self.vs = List[Int]()

    def push(mut self, bucket: Int, value: Int):
        self.bs.append(bucket)
        self.vs.append(value)

    def finish(self) -> Csr:
        var csr = Csr()
        if self.buckets == 0:
            return csr^
        csr.offsets = List[Int](length=self.buckets + 1, fill=0)
        for k in range(len(self.bs)):
            csr.offsets[self.bs[k] + 1] += 1
        for i in range(1, self.buckets + 1):
            csr.offsets[i] += csr.offsets[i - 1]
        var fill = List[Int](length=self.buckets, fill=0)
        csr.entries = List[Int](length=len(self.vs), fill=0)
        for k in range(len(self.bs)):
            var b = self.bs[k]
            csr.entries[csr.offsets[b] + fill[b]] = self.vs[k]
            fill[b] += 1
        return csr^


struct LNode(Copyable, ImplicitlyCopyable):
    """A node of the layered graph: a real node (`real`, with `idx` its index) or a dummy point
    on edge `idx` (`labeled` for the one carrying its label)."""

    var real: Bool
    var idx: Int
    var labeled: Bool
    var rank: Int
    var size: Point
    var cluster: Int

    def __init__(out self, real: Bool, idx: Int, labeled: Bool, rank: Int, size: Point, cluster: Int):
        self.real = real
        self.idx = idx
        self.labeled = labeled
        self.rank = rank
        self.size = size
        self.cluster = cluster

    def drawn(self) -> Bool:
        """Rust `Kind::Real(_) | Kind::Dummy(_, true)`."""
        return self.real or self.labeled


struct GEdge(Copyable, ImplicitlyCopyable):
    var src: Int
    var dst: Int
    var has_label: Bool
    var label: Point
    var minlen: Int
    var invisible: Bool
    var on_cluster0: Bool
    var on_cluster1: Bool

    def __init__(
        out self,
        src: Int,
        dst: Int,
        has_label: Bool,
        label: Point,
        minlen: Int,
        invisible: Bool,
        on_cluster0: Bool,
        on_cluster1: Bool,
    ):
        self.src = src
        self.dst = dst
        self.has_label = has_label
        self.label = label
        self.minlen = minlen
        self.invisible = invisible
        self.on_cluster0 = on_cluster0
        self.on_cluster1 = on_cluster1


struct GCluster(Copyable, ImplicitlyCopyable):
    var parent: Int
    var lead: Point
    var min_span: Point

    def __init__(out self, parent: Int, lead: Point, min_span: Point):
        self.parent = parent
        self.lead = lead
        self.min_span = min_span


struct Graph(Copyable):
    """What to lay out. Sizes are in the layout's own axes: `[along a layer, across layers]`.
    The Rust `ids` field is left out: it only names nodes for the streaming memo, and the
    streaming wrapper is not part of this port."""

    var sizes: List[Point]
    var edges: List[GEdge]
    var node_cluster: List[Int]
    var clusters: List[GCluster]
    var across: Bool
    var flip: Bool
    var turned: Bool

    def __init__(
        out self,
        var sizes: List[Point],
        var edges: List[GEdge],
        var node_cluster: List[Int],
        var clusters: List[GCluster],
        across: Bool,
        flip: Bool,
        turned: Bool,
    ):
        self.sizes = sizes^
        self.edges = edges^
        self.node_cluster = node_cluster^
        self.clusters = clusters^
        self.across = across
        self.flip = flip
        self.turned = turned


struct Spacing(Copyable, ImplicitlyCopyable):
    var node: Float32
    var rank: Float32
    var cluster: Float32

    def __init__(out self, node: Float32, rank: Float32, cluster: Float32):
        self.node = node
        self.rank = rank
        self.cluster = cluster


struct LoopSlot(Copyable, ImplicitlyCopyable):
    """Assigned placement for one visible self-loop (Rust `loops::LoopSlot`)."""

    var side: Int
    var offset: Float32
    var rail: Float32

    def __init__(out self, side: Int, offset: Float32, rail: Float32):
        self.side = side
        self.offset = offset
        self.rail = rail


struct Placed(Copyable):
    """Where everything went, in layout axes, with the origin at the top-left of the content.
    Rust `Option<LoopSlot>` and `Option<[f32; 2]>` are `Optional` values here."""

    var centers: List[Point]
    var paths: List[List[Point]]
    var labels: List[Optional[Point]]
    var loops: List[Optional[LoopSlot]]
    var clusters: List[Rect]

    def __init__(out self):
        self.centers = List[Point]()
        self.paths = List[List[Point]]()
        self.labels = List[Optional[Point]]()
        self.loops = List[Optional[LoopSlot]]()
        self.clusters = List[Rect]()
