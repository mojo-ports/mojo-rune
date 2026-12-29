# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/grid.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Uniform 2D CSR spatial grid over axis-aligned boxes `[x0, y0, x1, y1]`.

Deviations: a box is `Rect` (SIMD[float32, 4]); a point is `Point`. Mojo 1.3 has no closures, so
the Rust `impl Fn(usize) -> [f32; 4]` rect callback of `new_mapped` and `try_new_indexed` is a
`List[Rect]` the caller maps first, and `new` / `try_new` take that list. The Rust `query`
callback is replaced by `query`, which returns the candidate indices as a `List[Int]` in the
order the callback would have seen them, duplicates included. Rust `query_any` is not ported:
its predicate is a closure, so a caller scans the list from `query` and stops at the first
accepted index, the same result. Rust `as` casts are clamped in f32 before the conversion to
Int, and NaN maps to 0 as Rust's saturating cast does. Fields `min` and `max` are `lo` and `hi`,
so they do not shadow the builtin `min` and `max`. The Rust file has no tests of its own.
"""
from std.math import ceil, floor, isfinite, isnan
from rune_mermaid.canvas.cut import Point, Rect

comptime FLAT_LIMIT: Int = 16
"""Item count at or below which a grid skips building cells and yields `0..len` directly."""
comptime MAX_NX: Int = 64
"""Maximum grid resolution along `x`."""
comptime MAX_NY: Int = 128
"""Maximum grid resolution along `y`."""
comptime MAX_ENTRIES_PER_ITEM: Int = 16
"""Maximum ratio of cell entries to indexed items for a strict grid."""
comptime F32_MAX = Float32(3.4028234663852886e38)
comptime F32_MIN_NORMAL = Float32(1.1754943508222875e-38)


def overlaps(a: Rect, b: Rect) -> Bool:
    return a[0] <= b[2] and a[2] >= b[0] and a[1] <= b[3] and a[3] >= b[1]


def _is_finite_rect(b: Rect) -> Bool:
    return isfinite(b[0]) and isfinite(b[1]) and isfinite(b[2]) and isfinite(b[3])


def _clamp_cells(x: Float32, hi: Int) -> Int:
    """Rust `(x.ceil() as usize).clamp(1, hi)` for a finite `x`."""
    return Int(min(max(x, Float32(1.0)), Float32(hi)))


def _grid_dims(w: Float32, h: Float32, count: Int) -> Tuple[Int, Int]:
    var nx = _clamp_cells(ceil(w / Float32(128.0)), MAX_NX)
    var ny = _clamp_cells(ceil(h / Float32(128.0)), MAX_NY)
    var max_cells = min(max(count * 4, 16), MAX_NX * MAX_NY)
    while nx * ny > max_cells:
        if ny >= nx and ny > 1:
            ny = (ny + 1) // 2
        else:
            nx = (nx + 1) // 2
    return (nx, ny)


def _cell_index(v: Float32, hi: Float32) -> Int:
    """Rust `(v.floor() as isize).clamp(0, hi)`: NaN gives 0, infinities saturate."""
    if isnan(v):
        return 0
    return Int(min(max(floor(v), Float32(0.0)), hi))


def _cell_range(
    b: Rect, lo: Point, inv: Point, nx: Int, ny: Int
) -> Tuple[Int, Int, Int, Int]:
    var max_x = Float32(nx - 1)
    var max_y = Float32(ny - 1)
    var cx0 = _cell_index((b[0] - lo[0]) * inv[0], max_x)
    var cx1 = _cell_index((b[2] - lo[0]) * inv[0], max_x)
    var cy0 = _cell_index((b[1] - lo[1]) * inv[1], max_y)
    var cy1 = _cell_index((b[3] - lo[1]) * inv[1], max_y)
    return (cx0, cx1, cy0, cy1)


def _is_normal_pos(x: Float32) -> Bool:
    """Rust `x.is_normal() && x > 0.0`."""
    return isfinite(x) and x >= F32_MIN_NORMAL


@fieldwise_init
struct QuerySpan(Copyable, ImplicitlyCopyable):
    """Rows, cells and raw cell entries covered by one `Grid.query_span` rectangle."""

    var rows: Int
    var cells: Int
    var entries: Int


struct Grid(Copyable, Movable):
    """Uniform 2D CSR grid over axis-aligned boxes `[x0, y0, x1, y1]`.

    When `nx == 0` the grid is either empty (`flat_len == 0`) or stores no cell arrays and
    yields `0..flat_len` directly.
    """

    var lo: Point
    var hi: Point
    var inv_cell: Point
    var nx: Int
    var ny: Int
    var flat_len: Int
    var offsets: List[Int]
    var entries: List[Int]

    def __init__(
        out self,
        lo: Point,
        hi: Point,
        inv_cell: Point,
        nx: Int,
        ny: Int,
        flat_len: Int,
        var offsets: List[Int],
        var entries: List[Int],
    ):
        self.lo = lo
        self.hi = hi
        self.inv_cell = inv_cell
        self.nx = nx
        self.ny = ny
        self.flat_len = flat_len
        self.offsets = offsets^
        self.entries = entries^

    @staticmethod
    def empty() -> Grid:
        return Grid(
            Point(0.0), Point(0.0), Point(1.0), 0, 0, 0, List[Int](), List[Int]()
        )

    @staticmethod
    def new(boxes: List[Rect]) -> Grid:
        """Lenient grid: non-finite and inverted boxes are kept out of the cells."""
        var g = Grid.empty()
        _ = Grid._build(boxes, False, g)
        return g^

    @staticmethod
    def try_new(boxes: List[Rect]) -> Optional[Grid]:
        """Strict indexed grid. None when a box is non-finite or inverted, the domain span
        overflows f32, or overlapping boxes exceed `len * 16` cell entries, so the caller falls
        back to a linear scan."""
        var g = Grid.empty()
        if Grid._build(boxes, True, g):
            return Optional[Grid](g^)
        return None

    @staticmethod
    def _build(boxes: List[Rect], strict: Bool, mut g: Grid) -> Bool:
        """Fills `g` and returns True, or returns False for a strict grid that is refused."""
        var n = len(boxes)
        if n == 0:
            g = Grid.empty()
            return True
        var lo = Point(F32_MAX)
        var hi = Point(-F32_MAX)
        var finite = 0
        var flat_ok = not strict and n <= FLAT_LIMIT
        for idx in range(n):
            var b = boxes[idx]
            if not _is_finite_rect(b):
                if strict:
                    return False
                flat_ok = False
                continue
            if b[0] > b[2] or b[1] > b[3]:
                if strict:
                    return False
                flat_ok = False
            lo = Point(min(lo[0], b[0]), min(lo[1], b[1]))
            hi = Point(max(hi[0], b[2]), max(hi[1], b[3]))
            finite += 1
        if finite == 0 or lo[0] > hi[0]:
            g = Grid.empty()
            return True
        if flat_ok:
            g = Grid(lo, hi, Point(1.0), 0, 0, n, List[Int](), List[Int]())
            return True
        var w = max(hi[0] - lo[0], Float32(1.0))
        var h = max(hi[1] - lo[1], Float32(1.0))
        var nx = 1
        var ny = 1
        if isfinite(w) and isfinite(h):
            var dims = _grid_dims(w, h, finite)
            nx = dims[0]
            ny = dims[1]
        var inv = Point(
            Float32(1.0) / max(w / Float32(nx), Float32(1.0)),
            Float32(1.0) / max(h / Float32(ny), Float32(1.0)),
        )
        var usable = (
            isfinite(w)
            and isfinite(h)
            and _is_normal_pos(inv[0])
            and _is_normal_pos(inv[1])
        )
        if not usable:
            if strict:
                return False
            nx = 1
            ny = 1
            inv = Point(0.0)
        var cells = nx * ny
        var offsets = List[Int](length=cells + 1, fill=0)
        for idx in range(n):
            var b = boxes[idx]
            if not _is_finite_rect(b):
                continue
            var cr = _cell_range(b, lo, inv, nx, ny)
            if cr[0] > cr[1] or cr[2] > cr[3]:
                continue
            for cy in range(cr[2], cr[3] + 1):
                var row = cy * nx
                for i in range(row + cr[0] + 1, row + cr[1] + 2):
                    offsets[i] += 1
        for i in range(1, cells + 1):
            offsets[i] += offsets[i - 1]
        var total = offsets[cells]
        if strict and total > n * MAX_ENTRIES_PER_ITEM:
            return False
        var entries = List[Int](length=total, fill=0)
        if total > 0:
            for idx in range(n):
                var b = boxes[idx]
                if not _is_finite_rect(b):
                    continue
                var cr = _cell_range(b, lo, inv, nx, ny)
                if cr[0] > cr[1] or cr[2] > cr[3]:
                    continue
                for cy in range(cr[2], cr[3] + 1):
                    var row = cy * nx
                    for slot in range(row + cr[0], row + cr[1] + 1):
                        entries[offsets[slot]] = idx
                        offsets[slot] += 1
            # Shift the fill cursors one cell right, so `offsets[c]` is where cell `c` starts.
            var i = cells
            while i > 0:
                offsets[i] = offsets[i - 1]
                i -= 1
            offsets[0] = 0
        g = Grid(lo, hi, inv, nx, ny, 0, offsets^, entries^)
        return True

    def _misses(self, q: Rect) -> Bool:
        return (
            (self.nx == 0 and self.flat_len == 0)
            or q[2] < self.lo[0]
            or q[0] > self.hi[0]
            or q[3] < self.lo[1]
            or q[1] > self.hi[1]
        )

    def max_abs(self) -> Float32:
        """Largest absolute coordinate among the grid's indexed bounds (0.0 when empty)."""
        return max(
            max(abs(self.lo[0]), abs(self.lo[1])),
            max(abs(self.hi[0]), abs(self.hi[1])),
        )

    def query_span(self, q: Rect) -> QuerySpan:
        """Counts rows, cells and raw cell entries overlapped by `q`. `entries` matches the
        number of indices `query` returns."""
        if self._misses(q):
            return QuerySpan(0, 0, 0)
        if self.nx == 0:
            return QuerySpan(0, 0, self.flat_len)
        var cr = _cell_range(q, self.lo, self.inv_cell, self.nx, self.ny)
        if cr[0] > cr[1] or cr[2] > cr[3]:
            return QuerySpan(0, 0, 0)
        var rows = cr[3] - cr[2] + 1
        var cells = rows * (cr[1] - cr[0] + 1)
        var entries = 0
        for cy in range(cr[2], cr[3] + 1):
            var row = cy * self.nx
            entries += self.offsets[row + cr[1] + 1] - self.offsets[row + cr[0]]
        return QuerySpan(rows, cells, entries)

    def query(self, q: Rect) -> List[Int]:
        """Candidate indices overlapped by `q`, in cell order, duplicates included."""
        var out = List[Int]()
        if self._misses(q):
            return out^
        if self.nx == 0:
            for idx in range(self.flat_len):
                out.append(idx)
            return out^
        var cr = _cell_range(q, self.lo, self.inv_cell, self.nx, self.ny)
        if cr[0] > cr[1] or cr[2] > cr[3]:
            return out^
        for cy in range(cr[2], cr[3] + 1):
            var row = cy * self.nx
            for k in range(self.offsets[row + cr[0]], self.offsets[row + cr[1] + 1]):
                out.append(self.entries[k])
        return out^
