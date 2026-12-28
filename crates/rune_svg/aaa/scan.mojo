# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact analytic winding scan-conversion and 5-tap LCD FIR subpixel filtering for Mask.

Deviations: per-row accumulators (accum, row_cov, slab lists) are local lists rather than
reused scratch buffers, and the stack/heap split (STACK_ROW_ACCUM) only affects storage, so
results are identical. Option<usize> pitch is an Int where 0 means None. Edge and sort
buffers live in ScanScratch; `heap_bytes` is not ported.
"""

from std.math import floor, inf, isfinite

from rune_alloc.alloc_sort import Sortable, small_sort_unstable_erased
from rune_core.sort import f32_sort_key
from rune_svg.geom import FILL_NON_ZERO, FORMAT_SUBPIXEL, ORIGIN_BOTTOM_LEFT, Placement

comptime MAX_ROW_Y_EVENTS: Int = 64
comptime MAX_ROW_CROSSING_PROBES: Int = 4096
comptime STACK_ROW_ACCUM: Int = 256


@fieldwise_init
struct Segment(Copyable, ImplicitlyCopyable, Movable):
    """One input line segment: start (sx0, sy0) and end (sx1, sy1)."""

    var sx0: Float32
    var sy0: Float32
    var sx1: Float32
    var sy1: Float32


@fieldwise_init
struct RenderPlan(Copyable, ImplicitlyCopyable, Movable):
    var placement: Placement
    var format: Int
    var origin: Int
    var fill: Int
    var shift_x: Float32
    var shift_y: Float32
    var crisp_edges: Bool
    var embolden_aux: Bool
    var cell_accumulation: Bool


@fieldwise_init
struct ClipEdge(Copyable, ImplicitlyCopyable, Movable):
    var ay: Float32
    var by: Float32
    var ax: Float32
    var dx_dy: Float32
    var dir: Int

    def x_at(self, y: Float32) -> Float32:
        return self.ax + (y - self.ay) * self.dx_dy


@fieldwise_init
struct RowEdge(Copyable, ImplicitlyCopyable, Movable):
    var edge_idx: Int
    var x0: Float32
    var x1: Float32


@fieldwise_init
struct SlabEdge(Copyable, ImplicitlyCopyable, Movable):
    var x_top: Float32
    var x_bot: Float32
    var x_mid: Float32
    var dir: Int


struct ScanScratch(Movable):
    """Reusable edge and bucket buffers (the Rust ScanScratch fields the scanner reuses)."""

    var edges: List[ClipEdge]
    var bucket_heads: List[Int]
    var edge_next: List[Int]
    var active: List[Int]
    var row_edges: List[RowEdge]

    def __init__(out self):
        self.edges = List[ClipEdge]()
        self.bucket_heads = List[Int]()
        self.edge_next = List[Int]()
        self.active = List[Int]()
        self.row_edges = List[RowEdge]()

    def clear(mut self):
        self.edges.clear()
        self.bucket_heads.clear()
        self.edge_next.clear()
        self.active.clear()
        self.row_edges.clear()


struct RowEdgeSorter(Sortable):
    """Sorts RowEdge by (f32_sort_key(x0), f32_sort_key(x1))."""

    var items: List[RowEdge]

    def __init__(out self, var items: List[RowEdge]):
        self.items = items^

    def lt(mut self, a: Int, b: Int) -> Bool:
        var a0 = f32_sort_key(self.items[a].x0)
        var b0 = f32_sort_key(self.items[b].x0)
        if a0 != b0:
            return a0 < b0
        return f32_sort_key(self.items[a].x1) < f32_sort_key(self.items[b].x1)

    def swap(mut self, a: Int, b: Int):
        var t = self.items[a]
        self.items[a] = self.items[b]
        self.items[b] = t


struct SlabEdgeSorter(Sortable):
    """Sorts SlabEdge by (f32_sort_key(x_mid), f32_sort_key(x_top))."""

    var items: List[SlabEdge]

    def __init__(out self, var items: List[SlabEdge]):
        self.items = items^

    def lt(mut self, a: Int, b: Int) -> Bool:
        var a0 = f32_sort_key(self.items[a].x_mid)
        var b0 = f32_sort_key(self.items[b].x_mid)
        if a0 != b0:
            return a0 < b0
        return f32_sort_key(self.items[a].x_top) < f32_sort_key(self.items[b].x_top)

    def swap(mut self, a: Int, b: Int):
        var t = self.items[a]
        self.items[a] = self.items[b]
        self.items[b] = t


struct F32Sorter(Sortable):
    """Sorts Float32 values by f32_sort_key."""

    var items: List[Float32]

    def __init__(out self, var items: List[Float32]):
        self.items = items^

    def lt(mut self, a: Int, b: Int) -> Bool:
        return f32_sort_key(self.items[a]) < f32_sort_key(self.items[b])

    def swap(mut self, a: Int, b: Int):
        var t = self.items[a]
        self.items[a] = self.items[b]
        self.items[b] = t


def clear_surface(mut buffer: List[UInt8], w: Int, h: Int, channels: Int, pitch: Int):
    """Zeroes the w x h region of channels-wide rows, with rows `pitch` bytes apart."""
    var row_bytes = w * channels
    var stride = max(pitch, row_bytes)
    for row in range(h):
        var start = row * stride
        var end = start + row_bytes
        if end > len(buffer):
            break
        for k in range(start, end):
            buffer[k] = 0


def add_edge_to_row(
    mut accum: List[Float32], grid_w: Int, x_top: Float32, x_bot: Float32, sdy: Float32
):
    """Distributes the signed area of one edge crossing a scanline into the accumulator."""
    var xa: Float32
    var xb: Float32
    if x_top <= x_bot:
        xa = x_top
        xb = x_bot
    else:
        xa = x_bot
        xb = x_top
    var grid_w_f = Float32(grid_w)
    if xb <= 0.0:
        accum[0] += sdy
        return
    if xa >= grid_w_f:
        return
    if xa >= 0.0:
        var ix = Int(floor(xa))
        if ix < grid_w and xb <= Float32(ix + 1):
            var area = sdy * (Float32(ix + 1) - 0.5 * (xa + xb))
            accum[ix] += area
            accum[ix + 1] += sdy - area
            return
    var inv_dx = 1.0 / (xb - xa)
    var emitted_dy: Float32 = 0.0
    var cur_x: Float32
    if xa < 0.0:
        var y_left = sdy * ((0.0 - xa) * inv_dx)
        accum[0] += y_left
        emitted_dy = y_left
        cur_x = 0.0
    else:
        cur_x = xa
    var end_x = min(xb, grid_w_f)
    var right_clamped = xb > grid_w_f
    var ix = Int(floor(cur_x))
    while cur_x < end_x and ix < grid_w:
        var next_x = min(Float32(ix + 1), end_x)
        var sub_dy: Float32
        if not right_clamped and next_x == end_x:
            sub_dy = sdy - emitted_dy
        else:
            var d = sdy * ((next_x - cur_x) * inv_dx)
            emitted_dy += d
            sub_dy = d
        var area = sub_dy * (Float32(ix + 1) - 0.5 * (cur_x + next_x))
        accum[ix] += area
        accum[ix + 1] += sub_dy - area
        cur_x = next_x
        ix += 1


def rasterize_segments(
    segments: List[Segment],
    plan: RenderPlan,
    mut scan: ScanScratch,
    mut buffer: List[UInt8],
    pitch: Int,
):
    """Scan-converts `segments` into `buffer` for the placement in `plan`."""
    var w = Int(plan.placement.width)
    var h = Int(plan.placement.height)
    if w == 0 or h == 0:
        return
    var channels = 1
    if plan.format == FORMAT_SUBPIXEL:
        channels = 3
    var row_bytes = w * channels
    var subpixel = plan.format == FORMAT_SUBPIXEL
    var x_pad = 2 if subpixel else 0
    var padded_grid_w = row_bytes + x_pad * 2
    var accum_len = padded_grid_w + 1
    var out_stride = max(pitch, row_bytes)
    var x_scale = Float32(channels)
    var x_pad_f = Float32(x_pad)
    var y_flip = plan.origin == ORIGIN_BOTTOM_LEFT
    var h_f = Float32(h)

    scan.edges.clear()
    scan.edge_next.clear()
    scan.bucket_heads.clear()
    for _ in range(h):
        scan.bucket_heads.append(-1)
    scan.active.clear()

    for si in range(len(segments)):
        var sg = segments[si]
        var x0 = (sg.sx0 + plan.shift_x) * x_scale + x_pad_f
        var x1 = (sg.sx1 + plan.shift_x) * x_scale + x_pad_f
        var y0: Float32
        var y1: Float32
        if y_flip:
            y0 = plan.shift_y - sg.sy0
            y1 = plan.shift_y - sg.sy1
        else:
            y0 = sg.sy0 + plan.shift_y
            y1 = sg.sy1 + plan.shift_y
        if y0 == y1:
            continue
        var ax: Float32
        var ay: Float32
        var bx: Float32
        var by: Float32
        var dir: Int
        if y0 < y1:
            ax = x0
            ay = y0
            bx = x1
            by = y1
            dir = 1
        else:
            ax = x1
            ay = y1
            bx = x0
            by = y0
            dir = -1
        if by <= 0.0 or ay >= h_f:
            continue
        var dx_dy = (Float64(bx) - Float64(ax)) / (Float64(by) - Float64(ay))
        if ay < 0.0:
            ax = Float32(Float64(ax) + (0.0 - Float64(ay)) * dx_dy)
            ay = 0.0
        if by > h_f:
            bx = Float32(Float64(ax) + (Float64(h_f) - Float64(ay)) * dx_dy)
            by = h_f
        if not (isfinite(ax) and isfinite(bx) and isfinite(dx_dy) and by > ay):
            continue
        var row_start = min(Int(floor(ay)), h - 1)
        var idx = len(scan.edges)
        scan.edges.append(ClipEdge(ay, by, ax, Float32(dx_dy), dir))
        scan.edge_next.append(scan.bucket_heads[row_start])
        scan.bucket_heads[row_start] = idx

    var accum = List[Float32](length=accum_len, fill=0.0)
    var row_cov = List[Float32](length=padded_grid_w if subpixel else 0, fill=0.0)

    for row in range(h):
        var start = row * out_stride
        var end = start + row_bytes
        if end > len(buffer):
            break
        var row_f = Float32(row)
        var row1_f = Float32(row + 1)

        var kept = List[Int]()
        for k in range(len(scan.active)):
            var idx = scan.active[k]
            if scan.edges[idx].by > row_f:
                kept.append(idx)
        scan.active = kept^
        var head = scan.bucket_heads[row]
        while head != -1:
            scan.active.append(head)
            head = scan.edge_next[head]
        if len(scan.active) == 0:
            for k in range(row_bytes):
                buffer[start + k] = 0
            continue

        if plan.cell_accumulation and not subpixel:
            for k in range(accum_len):
                accum[k] = 0.0
            for k in range(len(scan.active)):
                var e = scan.edges[scan.active[k]]
                var ry0 = max(e.ay, row_f)
                var ry1 = min(e.by, row1_f)
                var dy = ry1 - ry0
                if dy > 0.0:
                    add_edge_to_row(
                        accum, padded_grid_w, e.x_at(ry0), e.x_at(ry1), Float32(e.dir) * dy
                    )
            var cov: Float32 = 0.0
            for k in range(row_bytes):
                cov += accum[k]
                var a = min(abs(cov), 1.0)
                if plan.crisp_edges:
                    buffer[start + k] = UInt8(255) if a >= 0.5 else UInt8(0)
                else:
                    buffer[start + k] = UInt8(Int(a * 255.0 + 0.5))
            continue

        var slab_ys = List[Float32]()
        slab_ys.append(row_f)
        slab_ys.append(row1_f)
        scan.row_edges.clear()
        for k in range(len(scan.active)):
            var idx = scan.active[k]
            var e = scan.edges[idx]
            if e.ay > row_f and e.ay < row1_f:
                slab_ys.append(e.ay)
            if e.by > row_f and e.by < row1_f:
                slab_ys.append(e.by)
            scan.row_edges.append(RowEdge(idx, e.x_at(row_f), e.x_at(row1_f)))

        var re_sorter = RowEdgeSorter(scan.row_edges.copy())
        small_sort_unstable_erased(len(re_sorter.items), re_sorter)
        scan.row_edges = re_sorter.items.copy()

        var max_x1 = Float32(-inf[DType.float64]())
        var crossing_events = 0
        var probes = 0
        for j in range(len(scan.row_edges)):
            if crossing_events >= MAX_ROW_Y_EVENTS or probes >= MAX_ROW_CROSSING_PROBES:
                break
            var rj = scan.row_edges[j]
            if rj.x1 < max_x1:
                var ej = scan.edges[rj.edge_idx]
                var i = j - 1
                while i >= 0:
                    if probes >= MAX_ROW_CROSSING_PROBES:
                        break
                    probes += 1
                    var ri = scan.row_edges[i]
                    if ri.x1 > rj.x1:
                        var ei = scan.edges[ri.edge_idx]
                        var y_lo = max(max(ei.ay, ej.ay), row_f)
                        var y_hi = min(min(ei.by, ej.by), row1_f)
                        if y_hi > y_lo:
                            var denom = (ri.x1 - ri.x0) - (rj.x1 - rj.x0)
                            if abs(denom) > 1e-7:
                                var t = (rj.x0 - ri.x0) / denom
                                var y_x = row_f + t
                                if y_x > y_lo and y_x < y_hi:
                                    slab_ys.append(y_x)
                                    crossing_events += 1
                                    if crossing_events >= MAX_ROW_Y_EVENTS:
                                        break
                    i -= 1
            max_x1 = max(max_x1, rj.x1)

        var ys_sorter = F32Sorter(slab_ys.copy())
        small_sort_unstable_erased(len(ys_sorter.items), ys_sorter)
        var uniq = List[Float32]()
        for i in range(len(ys_sorter.items)):
            var y = ys_sorter.items[i]
            if len(uniq) == 0 or y - uniq[len(uniq) - 1] > 1e-5:
                uniq.append(y)
        if len(uniq) > 0:
            uniq[len(uniq) - 1] = row1_f

        for k in range(accum_len):
            accum[k] = 0.0

        for s in range(max(len(uniq) - 1, 0)):
            var ya = uniq[s]
            var yb = uniq[s + 1]
            var dy = yb - ya
            if dy <= 1e-6:
                continue
            var ym = 0.5 * (ya + yb)
            var slab_list = List[SlabEdge]()
            for k in range(len(scan.active)):
                var e = scan.edges[scan.active[k]]
                if e.ay <= ym and e.by >= ym:
                    var x_top = e.x_at(ya)
                    var x_bot = e.x_at(yb)
                    slab_list.append(SlabEdge(x_top, x_bot, 0.5 * (x_top + x_bot), e.dir))
            if len(slab_list) < 2:
                continue
            var se_sorter = SlabEdgeSorter(slab_list^)
            small_sort_unstable_erased(len(se_sorter.items), se_sorter)

            var winding = 0
            var inside = False
            var left_top: Float32 = 0.0
            var left_bot: Float32 = 0.0
            for m in range(len(se_sorter.items)):
                var se = se_sorter.items[m]
                winding += se.dir
                var now_inside: Bool
                if plan.fill == FILL_NON_ZERO:
                    now_inside = winding != 0
                else:
                    now_inside = (winding & 1) != 0
                if not inside and now_inside:
                    inside = True
                    left_top = se.x_top
                    left_bot = se.x_bot
                elif inside and not now_inside:
                    inside = False
                    add_edge_to_row(accum, padded_grid_w, left_top, left_bot, dy)
                    add_edge_to_row(accum, padded_grid_w, se.x_top, se.x_bot, -dy)

        if not subpixel:
            var cov: Float32 = 0.0
            if plan.crisp_edges:
                for k in range(row_bytes):
                    cov += accum[k]
                    buffer[start + k] = UInt8(255) if cov >= 0.5 else UInt8(0)
            else:
                for k in range(row_bytes):
                    cov += accum[k]
                    buffer[start + k] = UInt8(Int(min(max(cov, 0.0), 1.0) * 255.0 + 0.5))
        else:
            var cov: Float32 = 0.0
            for k in range(padded_grid_w):
                cov += accum[k]
                row_cov[k] = min(max(cov, 0.0), 1.0)
            for i in range(row_bytes):
                var v = (
                    row_cov[i]
                    + 4.0 * row_cov[i + 1]
                    + 6.0 * row_cov[i + 2]
                    + 4.0 * row_cov[i + 3]
                    + row_cov[i + 4]
                ) * (1.0 / 16.0)
                if plan.crisp_edges:
                    buffer[start + i] = UInt8(255) if v >= 0.5 else UInt8(0)
                else:
                    buffer[start + i] = UInt8(Int(min(max(v, 0.0), 1.0) * 255.0 + 0.5))
