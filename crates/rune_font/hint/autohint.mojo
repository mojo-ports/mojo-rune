# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/autohint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Light vertical-only stem and blue-zone autohinter.

Matches FreeType/skrifa `Target::Smooth { mode: Light }`: horizontal coordinates (`x`), linear
advances, and side bearings stay untouched while vertical blue zones and dominant horizontal stems
snap to integer pixels with monotone interpolation between aligned anchors.

Deviations:
- Rust `HSegment.edge_idx: u16` with `u16::MAX` as "no edge" is `Int` with `NO_EDGE = 65535`.
- Rust fixed arrays `[HEdge; 64]`, `[HStem; 32]`, `[Anchor; 64]` are `List`s of the same length;
  the `n_*` counts give the used prefix, as in the Rust slices.
- Rust `small_sort_unstable_by` calls are `small_sort_unstable` over index-carrying keys (sort.mojo),
  which give the same order as Rust's comparator for every input this file sorts.
- `outline_glyph_autohinted` takes the `GlyphScratch` and `AutoHintScratch` explicitly (no
  `HintScratch` embedding); the `CffScratch` used by the outline call is local.
- `apply_autohint` returns no `Result`: the only failure in Rust is allocation (`try_push`).
- `autohint_points` takes `List[XY]` points and contour start/end lists.
"""
from std.math import isfinite
from rune_font.be import *
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.outline import OutlineSink, Rect, GlyphMetrics
from rune_font.outline_glyph import outline_glyph_scaled
from rune_font.sfnt import FontRef
from rune_font.hint.blues import AutoHintMetrics, BlueZone, MAX_BLUE_ZONES, autohint_snap_blue
from rune_font.hint.record import RecordSink, RecordedOutline, XY, emit_recorded
from rune_font.hint.sort import LessKey, small_sort_unstable, total_lt_f32

comptime FLAT_TOL_Y: Float32 = 0.05
comptime HORIZ_SLOPE: Float32 = 0.125
comptime MIN_SEG_LEN_X: Float32 = 0.1
comptime EDGE_MERGE_TOL: Float32 = 0.125
comptime MIN_STEM_PX: Float32 = 0.05
comptime MAX_STEM_EM_FRAC: Float32 = 0.35
comptime EXTREMUM_HALF_PAD: Float32 = 0.25
comptime MAX_SEGMENTS = 512
comptime MAX_EDGES = 64
comptime MAX_STEMS = 32
comptime NO_EDGE = 65535


@fieldwise_init
struct HSegment(Copyable, ImplicitlyCopyable):
    var y: Float32
    var x_min: Float32
    var x_max: Float32
    var is_top: Bool
    var is_extremum: Bool
    var edge_idx: Int


@fieldwise_init
struct HEdge(Copyable, ImplicitlyCopyable):
    var orig_y: Float32
    var min_y: Float32
    var max_y: Float32
    var weight_sum: Float32
    var y_weighted: Float32
    var fitted_y: Float32
    var is_top: Bool
    var aligned: Bool
    var blue_snapped: Bool


def hedge_default() -> HEdge:
    return HEdge(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, False, False, False)


@fieldwise_init
struct HStem(Copyable, ImplicitlyCopyable):
    var bottom: Int
    var top: Int
    var weight: Float32


@fieldwise_init
struct Anchor(Copyable, ImplicitlyCopyable):
    var orig_y: Float32
    var fitted_y: Float32
    var blue_snapped: Bool


struct WorkScratch(Copyable):
    var contour_buf: List[Int]
    var segments: List[HSegment]

    def __init__(out self):
        self.contour_buf = List[Int]()
        self.segments = List[HSegment]()


struct AutoHintScratch(Copyable):
    """Recorded outline and work lists reused across autohinted glyphs."""
    var recorded: RecordedOutline
    var work: WorkScratch

    def __init__(out self):
        self.recorded = RecordedOutline()
        self.work = WorkScratch()


@fieldwise_init
struct StemKey(Copyable, ImplicitlyCopyable, LessKey):
    """Sort key of a stem: blue-snapped edge count, weight, bottom edge height, and stem index."""
    var blue: Int
    var weight: Float32
    var bottom_y: Float32
    var idx: Int

    def lt(self, other: Self) -> Bool:
        if self.blue != other.blue:
            return self.blue > other.blue
        if total_lt_f32(other.weight, self.weight):
            return True
        if total_lt_f32(self.weight, other.weight):
            return False
        return total_lt_f32(self.bottom_y, other.bottom_y)


@fieldwise_init
struct OrderKey(Copyable, ImplicitlyCopyable, LessKey):
    var orig_y: Float32
    var idx: Int

    def lt(self, other: Self) -> Bool:
        return total_lt_f32(self.orig_y, other.orig_y)


def _same_pt(ax: Float32, ay: Float32, bx: Float32, by: Float32) -> Bool:
    var dx = ax - bx
    var dy = ay - by
    if dx < 0.0:
        dx = -dx
    if dy < 0.0:
        dy = -dy
    return dx <= 1e-5 and dy <= 1e-5


def _abs(v: Float32) -> Float32:
    return -v if v < 0.0 else v


def _min_f(a: Float32, b: Float32) -> Float32:
    return a if a <= b else b


def _max_f(a: Float32, b: Float32) -> Float32:
    return a if a >= b else b


def signed_area(points: List[XY], start: List[Int], end: List[Int]) -> Float32:
    var sum: Float64 = 0.0
    for c in range(len(start)):
        var s = start[c]
        var hi = min(end[c], len(points))
        if hi - s < 3:
            continue
        for i in range(s, hi):
            var p0 = points[i]
            var p1 = points[s if i + 1 == hi else i + 1]
            if isfinite(p0.x) and isfinite(p0.y) and isfinite(p1.x) and isfinite(p1.y):
                sum += Float64(p0.x) * Float64(p1.y) - Float64(p1.x) * Float64(p0.y)
    return Float32(sum)


def _push_seg(mut segs: List[HSegment], y: Float32, x0: Float32, x1: Float32, is_top: Bool, is_extremum: Bool):
    if len(segs) < MAX_SEGMENTS:
        segs.append(
            HSegment(y, _min_f(x0, x1), _max_f(x0, x1), is_top, is_extremum, NO_EDGE)
        )


def collect_segments(
    points: List[XY],
    on_curve: List[Bool],
    start: Int,
    end: Int,
    cw_outer: Bool,
    mut work: WorkScratch,
):
    if len(work.segments) >= MAX_SEGMENTS:
        return
    work.contour_buf.clear()
    var hi = min(end, len(points))
    for i in range(start, hi):
        var p = points[i]
        if isfinite(p.x) and isfinite(p.y):
            var dup = False
            if len(work.contour_buf) > 0:
                var q = points[work.contour_buf[len(work.contour_buf) - 1]]
                dup = _same_pt(p.x, p.y, q.x, q.y)
            if not dup:
                work.contour_buf.append(i)
    while len(work.contour_buf) >= 2:
        var f = points[work.contour_buf[0]]
        var l = points[work.contour_buf[len(work.contour_buf) - 1]]
        if not _same_pt(f.x, f.y, l.x, l.y):
            break
        _ = work.contour_buf.pop()
    var n = len(work.contour_buf)
    for k in range(n):
        if n < 2 or len(work.segments) >= MAX_SEGMENTS:
            break
        var i0 = work.contour_buf[k]
        var i1 = work.contour_buf[(k + 1) % n]
        var p0 = points[i0]
        var p1 = points[i1]
        var dx = p1.x - p0.x
        var dy = p1.y - p0.y
        if _abs(dx) > MIN_SEG_LEN_X and (_abs(dy) <= FLAT_TOL_Y or _abs(dy) <= _abs(dx) * HORIZ_SLOPE):
            var y: Float32
            if _abs(dy) <= 1e-6:
                y = p0.y
            else:
                y = 0.5 * (p0.y + p1.y)
            _push_seg(work.segments, y, p0.x, p1.x, (dx > 0.0) == cw_outer, False)
        var oc = True
        if i0 < len(on_curve):
            oc = on_curve[i0]
        if n >= 3 and oc:
            var prev = points[work.contour_buf[(k + n - 1) % n]]
            var ext = (p0.y > prev.y + 1e-4 and p0.y > p1.y + 1e-4) or (
                p0.y < prev.y - 1e-4 and p0.y < p1.y - 1e-4
            )
            var span_dx = p1.x - prev.x
            if ext and _abs(span_dx) > 1e-4:
                _push_seg(
                    work.segments,
                    p0.y,
                    p0.x - EXTREMUM_HALF_PAD,
                    p0.x + EXTREMUM_HALF_PAD,
                    (span_dx > 0.0) == cw_outer,
                    True,
                )


def cluster_edges(mut segments: List[HSegment], mut edges: List[HEdge]) -> Int:
    var count = 0
    for si in range(len(segments)):
        var seg = segments[si]
        var w = _max_f(seg.x_max - seg.x_min, 0.25)
        var found = -1
        var best = EDGE_MERGE_TOL
        for ei in range(count):
            var e = edges[ei]
            var diff = _abs(seg.y - e.orig_y)
            if e.is_top == seg.is_top and diff <= best:
                best = diff
                found = ei
        if found >= 0:
            var e = edges[found]
            e.min_y = _min_f(e.min_y, seg.y)
            e.max_y = _max_f(e.max_y, seg.y)
            e.weight_sum += w
            e.y_weighted += seg.y * w
            if e.max_y - e.min_y <= 1e-6:
                e.orig_y = e.min_y
            else:
                e.orig_y = e.y_weighted / e.weight_sum
            edges[found] = e
            seg.edge_idx = found
        elif count < MAX_EDGES:
            var e = hedge_default()
            e.orig_y = seg.y
            e.min_y = seg.y
            e.max_y = seg.y
            e.weight_sum = w
            e.y_weighted = seg.y * w
            e.fitted_y = seg.y
            e.is_top = seg.is_top
            edges[count] = e
            seg.edge_idx = count
            count += 1
        else:
            seg.edge_idx = NO_EDGE
        segments[si] = seg
    return count


def edges_overlap(segments: List[HSegment], bot: Int, top: Int) -> Float32:
    var best: Float32 = -3.0e38
    var any_ext = False
    for a in range(len(segments)):
        var sb = segments[a]
        if sb.edge_idx != bot:
            continue
        for b in range(len(segments)):
            var st = segments[b]
            if st.edge_idx != top:
                continue
            var ov = _min_f(sb.x_max, st.x_max) - _max_f(sb.x_min, st.x_min)
            if ov > best:
                best = ov
                any_ext = sb.is_extremum or st.is_extremum
    var cut: Float32 = -0.25 if any_ext else 0.05
    if best > cut:
        return best
    return -1.0


def pair_stems(segments: List[HSegment], edges: List[HEdge], n_edges: Int, ppem: Float32, mut stems: List[HStem]) -> Int:
    var max_stem = _max_f(ppem * MAX_STEM_EM_FRAC, 3.0)
    var used = List[Bool](length=MAX_EDGES, fill=False)
    var count = 0
    while count < MAX_STEMS:
        var found = False
        var best_b = -1
        var best_t = -1
        var best_score: Float32 = 3.0e38
        for b in range(n_edges):
            if used[b] or edges[b].is_top:
                continue
            for t in range(n_edges):
                var dist = edges[t].orig_y - edges[b].orig_y
                if used[t] or not edges[t].is_top or dist <= MIN_STEM_PX or dist > max_stem:
                    continue
                var ov = edges_overlap(segments, b, t)
                var score = dist - 0.1 * _max_f(ov, 0.0)
                if ov >= -0.5 and score < best_score:
                    best_score = score
                    best_b = b
                    best_t = t
                    found = True
        if not found:
            break
        used[best_b] = True
        used[best_t] = True
        var w = edges[best_b].weight_sum + edges[best_t].weight_sum
        var st = HStem(best_b, best_t, w)
        if count < len(stems):
            stems[count] = st
        else:
            stems.append(st)
        count += 1
    return count


def interpolate_aligned(y: Float32, edges: List[HEdge], n_edges: Int) -> Float32:
    var has_b = False
    var b_o: Float32 = 0.0
    var b_f: Float32 = 0.0
    var has_a = False
    var a_o: Float32 = 0.0
    var a_f: Float32 = 0.0
    for ei in range(n_edges):
        var e = edges[ei]
        if not e.aligned:
            continue
        if e.orig_y <= y and (not has_b or e.orig_y > b_o):
            has_b = True
            b_o = e.orig_y
            b_f = e.fitted_y
        if e.orig_y >= y and (not has_a or e.orig_y < a_o):
            has_a = True
            a_o = e.orig_y
            a_f = e.fitted_y
    if has_b and has_a and a_o - b_o > 1e-6:
        return b_f + (y - b_o) / (a_o - b_o) * (a_f - b_f)
    if has_b:
        return y + (b_f - b_o)
    if has_a:
        return y + (a_f - a_o)
    return y


def align_edges_and_stems(
    metrics: AutoHintMetrics, mut edges: List[HEdge], n_edges: Int, mut stems: List[HStem], n_stems: Int
):
    for ei in range(n_edges):
        var e = edges[ei]
        var target = autohint_snap_blue(metrics, e.orig_y, e.is_top)
        if target:
            e.fitted_y = target.value()
            e.aligned = True
            e.blue_snapped = True
            edges[ei] = e

    var keys = List[StemKey]()
    for si in range(n_stems):
        var st = stems[si]
        var blue = 0
        if edges[st.bottom].blue_snapped:
            blue += 1
        if edges[st.top].blue_snapped:
            blue += 1
        keys.append(StemKey(blue, st.weight, edges[st.bottom].orig_y, si))
    small_sort_unstable(keys)
    var ordered = List[HStem]()
    for k in range(n_stems):
        ordered.append(stems[keys[k].idx])
    for k in range(n_stems):
        stems[k] = ordered[k]

    for si in range(n_stems):
        var stem = stems[si]
        var b = stem.bottom
        var t = stem.top
        var orig_w = edges[t].orig_y - edges[b].orig_y
        var target_w = _max_f(round_f32(orig_w), 1.0)
        var eb = edges[b]
        var et = edges[t]
        if eb.aligned and et.aligned and et.fitted_y - eb.fitted_y < 1.0:
            if _abs(eb.orig_y) <= 0.25 or not et.blue_snapped or eb.blue_snapped:
                et.fitted_y = eb.fitted_y + 1.0
            else:
                eb.fitted_y = et.fitted_y - 1.0
            edges[b] = eb
            edges[t] = et
        elif eb.aligned and not et.aligned:
            et.fitted_y = eb.fitted_y + target_w
            et.aligned = True
            edges[t] = et
        elif (not eb.aligned) and et.aligned:
            eb.fitted_y = et.fitted_y - target_w
            eb.aligned = True
            edges[b] = eb
        elif (not eb.aligned) and (not et.aligned):
            var ref_b = interpolate_aligned(eb.orig_y, edges, n_edges)
            var ref_mid = ref_b + 0.5 * orig_w
            var fb_a = round_f32(ref_b)
            var ft_b = round_f32(ref_b + orig_w)
            var d1 = _abs(fb_a + 0.5 * target_w - ref_mid)
            var d2 = _abs(ft_b - 0.5 * target_w - ref_mid)
            var fb: Float32
            var ft: Float32
            if d1 <= d2:
                fb = fb_a
                ft = fb_a + target_w
            else:
                fb = ft_b - target_w
                ft = ft_b
            eb.fitted_y = fb
            eb.aligned = True
            et.fitted_y = ft
            et.aligned = True
            edges[b] = eb
            edges[t] = et


def build_anchors(
    edges: List[HEdge], n_edges: Int, stems: List[HStem], n_stems: Int, mut anchors: List[Anchor]
) -> Int:
    var order_keys = List[OrderKey]()
    for ei in range(n_edges):
        var e = edges[ei]
        if e.aligned and isfinite(e.orig_y) and isfinite(e.fitted_y):
            order_keys.append(OrderKey(e.orig_y, ei))
    small_sort_unstable(order_keys)

    var edge_to_anchor = List[Int](length=MAX_EDGES, fill=NO_EDGE)
    var write = 0
    for k in range(len(order_keys)):
        var ei = order_keys[k].idx
        var e = edges[ei]
        if write > 0 and e.orig_y - anchors[write - 1].orig_y <= 1e-4:
            var prev = anchors[write - 1]
            if e.blue_snapped and not prev.blue_snapped:
                prev.fitted_y = e.fitted_y
                prev.blue_snapped = True
            elif e.blue_snapped == prev.blue_snapped:
                prev.fitted_y = 0.5 * (prev.fitted_y + e.fitted_y)
            anchors[write - 1] = prev
            edge_to_anchor[ei] = write - 1
        else:
            anchors[write] = Anchor(e.orig_y, e.fitted_y, e.blue_snapped)
            edge_to_anchor[ei] = write
            write += 1

    var stem_bot = List[Int](length=MAX_EDGES, fill=NO_EDGE)
    for si in range(n_stems):
        var s = stems[si]
        var ab = edge_to_anchor[s.bottom]
        var at = edge_to_anchor[s.top]
        if ab != NO_EDGE and at != NO_EDGE and ab < at:
            var slot = stem_bot[at]
            if slot == NO_EDGE or ab > slot:
                stem_bot[at] = ab

    for i in range(1, write):
        var y = _max_f(anchors[i].fitted_y, anchors[i - 1].fitted_y)
        if stem_bot[i] != NO_EDGE:
            y = _max_f(y, anchors[stem_bot[i]].fitted_y + 1.0)
        var a = anchors[i]
        a.fitted_y = y
        anchors[i] = a
    return write


def map_y(y: Float32, anchors: List[Anchor], n: Int) -> Float32:
    var idx = 0
    while idx < n and anchors[idx].orig_y < y:
        idx += 1
    if idx == 0:
        return y + (anchors[0].fitted_y - anchors[0].orig_y)
    if idx >= n:
        var last = anchors[n - 1]
        return y + (last.fitted_y - last.orig_y)
    var a0 = anchors[idx - 1]
    var a1 = anchors[idx]
    var span = a1.orig_y - a0.orig_y
    if span <= 1e-6:
        return a0.fitted_y
    return a0.fitted_y + (y - a0.orig_y) / span * (a1.fitted_y - a0.fitted_y)


def apply_autohint(
    metrics: AutoHintMetrics,
    mut points: List[XY],
    on_curve: List[Bool],
    start: List[Int],
    end: List[Int],
    mut work: WorkScratch,
):
    """Applies vertical-only light autohinting in place; `x` coordinates are untouched."""
    var ppem = metrics.ppem
    var area = signed_area(points, start, end)
    if len(points) < 2 or not isfinite(ppem) or ppem <= 0.0 or not isfinite(area):
        return
    if _abs(area) <= 1e-4:
        return
    work.segments.clear()
    for c in range(len(start)):
        collect_segments(points, on_curve, start[c], end[c], area < 0.0, work)

    var edges = List[HEdge](length=MAX_EDGES, fill=hedge_default())
    var stems = List[HStem](length=MAX_STEMS, fill=HStem(0, 0, 0.0))
    var anchors = List[Anchor](length=MAX_EDGES, fill=Anchor(0.0, 0.0, False))
    var n_edges = cluster_edges(work.segments, edges)
    var n_stems = pair_stems(work.segments, edges, n_edges, ppem, stems)
    align_edges_and_stems(metrics, edges, n_edges, stems, n_stems)
    var n_anchors = build_anchors(edges, n_edges, stems, n_stems, anchors)
    if n_anchors > 0:
        for i in range(len(points)):
            var p = points[i]
            if isfinite(p.y):
                points[i] = XY(p.x, map_y(p.y, anchors, n_anchors))


def autohint_points(
    metrics: AutoHintMetrics,
    mut points: List[XY],
    on_curve: List[Bool],
    start: List[Int],
    end: List[Int],
):
    """Public entry point: light autohinting over scaled points grouped by contours."""
    var work = WorkScratch()
    apply_autohint(metrics, points, on_curve, start, end, work)


def outline_glyph_autohinted[S: OutlineSink](
    font: FontRef,
    ppem: Float32,
    upem: UInt16,
    coords: List[Int16],
    metrics: AutoHintMetrics,
    gid: UInt16,
    mut glyf: GlyphScratch,
    mut auto: AutoHintScratch,
    mut sink: S,
) raises -> GlyphMetrics:
    """Emits a scaled glyph outline with light vertical-only autohinting."""
    var scale = ppem / Float32(max(Int(upem), 1))
    var rec = RecordSink()
    var cff = CffScratch()
    var gm = outline_glyph_scaled(font, gid, coords, scale, glyf, cff, rec)
    rec.flush()
    auto.recorded = rec.buf.copy()
    apply_autohint(metrics, auto.recorded.points, auto.recorded.on_curve, auto.recorded.contour_start, auto.recorded.contour_end, auto.work)
    gm.bbox = emit_recorded(auto.recorded, sink)
    return gm^
