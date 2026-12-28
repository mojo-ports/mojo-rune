# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build/bounded.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Budget checks and packing for closed diagram outlines (`build_bounded_closed`).

Deviations (correctness-only rule):
- The thread-local scratch pool (`BOUNDED_SCRATCH`, its trim and rest hooks) is not ported: every
  call allocates fresh lists. Results are identical; only allocation churn differs.
- Errors are returned as `rune_shape` fallback codes (`FB_*`, with `FB_NONE` = -1 for success)
  instead of `Result<_, PathFallbackReason>`; the codes follow upstream's enum order.
"""
from std.math import cbrt, ceil, floor, isfinite, sqrt
from rune_font.hint.sort import LessKey, small_sort_unstable
from rune_svg.geom import Command, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE
from rune_shape.shape_diagram import (
    DiagramPathSpec, PathBudget, FB_NONE, FB_EMPTY_PATH, FB_NON_FINITE_GEOMETRY, FB_OPEN_CONTOUR,
    FB_SELF_INTERSECTING, FB_TOTAL_CURVE_BUDGET, FB_BAND_CURVE_BUDGET, FB_PROJECTED_AREA_BUDGET,
    FB_RECORD_OFFSET_OVERFLOW,
)
from rune_text_raster.outline.build.mod import (
    Built, Element, Quad, Span, Texel, TARGET_PER_BAND, MAX_BANDS, SORT_MIN, code, quad,
    cubic_quad_error, cubic_quads_step, monotone_array, reverse_contours, signed_area_quads,
    total_key, _sort_bucket, _f, _band,
)

comptime HARD_MAX_RAW_SEGMENTS: Int = 4096
comptime V4 = SIMD[DType.float32, 4]
comptime F4 = SIMD[DType.float32, 4]
comptime Point2 = SIMD[DType.float64, 2]


@fieldwise_init
struct BoundedOutcome(Movable):
    """`Ok(BoundedBuilt)` when `reason == FB_NONE`; otherwise `reason` is the fallback code."""
    var reason: Int
    var built: Built
    var band_count: Int
    var total_curves: Int
    var max_curves_in_band: Int
    var texel_count: Int


@fieldwise_init
struct Seg(Copyable, ImplicitlyCopyable):
    var a: Point2
    var b: Point2
    var bbox: SIMD[DType.float64, 4]
    var contour: Int
    var index: Int


@fieldwise_init
struct SegKey(LessKey, Copyable, ImplicitlyCopyable):
    """A segment's left edge (`bbox[0].total_cmp`) and its index in the unsorted segment list."""
    var x: Int64
    var at: Int

    def lt(self, other: Self) -> Bool:
        return self.x < other.x


def _empty_built() -> Built:
    return Built(List[Texel](), V4(0.0), 0.0)


def _outcome_err(reason: Int) -> BoundedOutcome:
    return BoundedOutcome(reason, _empty_built(), 0, 0, 0, 0)


def _finite_point(x: Float32, y: Float32) -> Optional[Point2]:
    if isfinite(x) and isfinite(y):
        return Point2(Float64(x), Float64(y))
    return None


def _count_raw(mut raw: Int, max_raw: Int) -> Bool:
    """False when the raw segment count is spent (`TotalCurveBudgetExceeded`)."""
    if raw >= max_raw:
        return False
    raw += 1
    return True


def _push_line(mut quads: List[Quad], mut raw: Int, max_raw: Int, a: Point2, b: Point2, count_zero: Bool) -> Int:
    if a[0] == b[0] and a[1] == b[1]:
        if count_zero and not _count_raw(raw, max_raw):
            return FB_TOTAL_CURVE_BUDGET
        return FB_NONE
    if not _count_raw(raw, max_raw):
        return FB_TOTAL_CURVE_BUDGET
    quads.append(quad(a[0], a[1], (a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5, b[0], b[1]))
    return FB_NONE


def _cubic_quads_bounded(p: List[Point2], tolerance: Float64, max_raw: Int, mut raw_total: Int,
                         mut out: List[Quad]) -> Int:
    var err = cubic_quad_error(p)
    if not isfinite(err):
        return FB_NON_FINITE_GEOMETRY
    var needed = ceil(cbrt(err / tolerance))
    if not isfinite(needed):
        return FB_NON_FINITE_GEOMETRY
    if needed > Float64(max_raw):
        return FB_TOTAL_CURVE_BUDGET
    var n = Int(needed) if needed >= 1.0 else 1
    if raw_total + n > max_raw:
        return FB_TOTAL_CURVE_BUDGET
    raw_total += n
    cubic_quads_step(p, n, out)
    return FB_NONE


def contours_bounded_into(
    commands: List[Command],
    tolerance: Float64,
    max_raw: Int,
    mut quads: List[Quad],
    mut ranges: List[Span],
) -> Int:
    """Strict contour conversion: open contours and non-finite points are rejected."""
    quads.clear()
    ranges.clear()
    var cur = Point2(0.0)
    var start = Point2(0.0)
    var open = False
    var has_seg = False
    var contour_start = 0
    var raw_total = 0
    for cmd in commands:
        if cmd.kind == CMD_MOVE_TO:
            if open and has_seg:
                return FB_OPEN_CONTOUR
            var p = _finite_point(cmd.p0.x, cmd.p0.y)
            if not p:
                return FB_NON_FINITE_GEOMETRY
            var a = p.value()
            if open:
                if not _count_raw(raw_total, max_raw):
                    return FB_TOTAL_CURVE_BUDGET
            else:
                contour_start = len(quads)
            cur = a
            start = a
            open = True
            has_seg = False
        elif cmd.kind == CMD_LINE_TO:
            if not open:
                return FB_OPEN_CONTOUR
            var p = _finite_point(cmd.p0.x, cmd.p0.y)
            if not p:
                return FB_NON_FINITE_GEOMETRY
            var a = p.value()
            has_seg = True
            var r = _push_line(quads, raw_total, max_raw, cur, a, True)
            if r != FB_NONE:
                return r
            cur = a
        elif cmd.kind == CMD_QUAD_TO:
            if not open:
                return FB_OPEN_CONTOUR
            var c1o = _finite_point(cmd.p0.x, cmd.p0.y)
            if not c1o:
                return FB_NON_FINITE_GEOMETRY
            var ao = _finite_point(cmd.p1.x, cmd.p1.y)
            if not ao:
                return FB_NON_FINITE_GEOMETRY
            var c1 = c1o.value()
            var a = ao.value()
            has_seg = True
            if not _count_raw(raw_total, max_raw):
                return FB_TOTAL_CURVE_BUDGET
            if a[0] != cur[0] or a[1] != cur[1] or c1[0] != cur[0] or c1[1] != cur[1]:
                quads.append(quad(cur[0], cur[1], c1[0], c1[1], a[0], a[1]))
            cur = a
        elif cmd.kind == CMD_CURVE_TO:
            if not open:
                return FB_OPEN_CONTOUR
            var c1o = _finite_point(cmd.p0.x, cmd.p0.y)
            if not c1o:
                return FB_NON_FINITE_GEOMETRY
            var c2o = _finite_point(cmd.p1.x, cmd.p1.y)
            if not c2o:
                return FB_NON_FINITE_GEOMETRY
            var ao = _finite_point(cmd.p2.x, cmd.p2.y)
            if not ao:
                return FB_NON_FINITE_GEOMETRY
            var c1 = c1o.value()
            var c2 = c2o.value()
            var a = ao.value()
            has_seg = True
            if a[0] == cur[0] and a[1] == cur[1] and c1[0] == cur[0] and c1[1] == cur[1] and c2[0] == cur[0] and c2[1] == cur[1]:
                if not _count_raw(raw_total, max_raw):
                    return FB_TOTAL_CURVE_BUDGET
            else:
                var pts: List[Point2] = [cur, c1, c2, a]
                var r = _cubic_quads_bounded(pts, tolerance, max_raw, raw_total, quads)
                if r != FB_NONE:
                    return r
            cur = a
        elif cmd.kind == CMD_CLOSE:
            if open and has_seg:
                var r = _push_line(quads, raw_total, max_raw, cur, start, False)
                if r != FB_NONE:
                    return r
            if open and len(quads) > contour_start:
                ranges.append(Span(contour_start, len(quads)))
            cur = start
            open = False
            has_seg = False
    if open and has_seg:
        return FB_OPEN_CONTOUR
    if len(ranges) == 0:
        return FB_EMPTY_PATH
    return FB_NONE


def _bin_bands_bounded(
    elements: List[Element],
    y0: Float64,
    y1: Float64,
    budget: PathBudget,
    mut offsets: List[Int],
    mut items: List[Int],
    mut r_out: Int,
    mut inv_h_out: Float64,
) -> Tuple[Int, Int, Int]:
    """Returns (reason, max curves in band, texel count) and fills the band CSR and the band
    count `r_out`, height reciprocal `inv_h_out`. `reason` is `FB_NONE` on success."""
    var max_per_band = budget.max_curves_per_band
    if max_per_band == 0:
        return (FB_BAND_CURVE_BUDGET, 0, 0)
    var n = len(elements)
    var r = 1 if n <= TARGET_PER_BAND else min((n + TARGET_PER_BAND - 1) // TARGET_PER_BAND, MAX_BANDS)
    var raw_inv_h: Float64 = 0.0
    if r > 1 and y1 > y0:
        raw_inv_h = Float64(r) / (y1 - y0)
    var inv_h = raw_inv_h
    if raw_inv_h == 0.0 or not isfinite(raw_inv_h) or not isfinite(Float32(raw_inv_h)):
        r = 1
        inv_h = 0.0
    var counts: List[Int] = []
    for _ in range(r):
        counts.append(0)
    var max_in_band = 0
    var total_refs = 0
    for e in elements:
        var b_lo = _band(e.y_lo(), y0, inv_h, r)
        var b_hi = _band(e.y_hi(), y0, inv_h, r)
        for b in range(b_lo, b_hi + 1):
            if counts[b] >= max_per_band:
                return (FB_BAND_CURVE_BUDGET, 0, 0)
            counts[b] += 1
            max_in_band = max(max_in_band, counts[b])
            total_refs += 1
    var texel_count = 1 + r + total_refs * 2
    if texel_count > budget.effective_max_record_texels():
        return (FB_RECORD_OFFSET_OVERFLOW, 0, 0)
    offsets.clear()
    offsets.append(0)
    var cursor = 0
    for b in range(r):
        cursor += counts[b]
        offsets.append(cursor)
    var write: List[Int] = []
    for b in range(r):
        write.append(offsets[b])
    items.clear()
    for _ in range(total_refs):
        items.append(0)
    for k in range(n):
        var e = elements[k]
        var b_lo = _band(e.y_lo(), y0, inv_h, r)
        var b_hi = _band(e.y_hi(), y0, inv_h, r)
        for b in range(b_lo, b_hi + 1):
            items[write[b]] = k
            write[b] += 1
    r_out = r
    inv_h_out = inv_h
    return (FB_NONE, max_in_band, texel_count)


def _is_retrace(a: Point2, b: Point2, c: Point2, eps: Float64) -> Bool:
    var ux = b[0] - a[0]
    var uy = b[1] - a[1]
    var vx = c[0] - b[0]
    var vy = c[1] - b[1]
    var prod = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
    if prod <= 1.0e-18:
        return False
    var cross = abs(ux * vy - uy * vx)
    var dot = ux * vx + uy * vy
    return cross <= eps * prod and dot < -eps * prod


def _cross2(o: Point2, a: Point2, b: Point2) -> Float64:
    return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])


def _hypot(x: Float64, y: Float64) -> Float64:
    return sqrt(x * x + y * y)


def _point_on_segment(p: Point2, a: Point2, b: Point2, eps: Float64) -> Bool:
    if p[0] < min(a[0], b[0]) - eps or p[0] > max(a[0], b[0]) + eps:
        return False
    if p[1] < min(a[1], b[1]) - eps or p[1] > max(a[1], b[1]) + eps:
        return False
    var length = _hypot(b[0] - a[0], b[1] - a[1])
    if length <= eps:
        return _hypot(p[0] - a[0], p[1] - a[1]) <= eps
    return abs(_cross2(a, b, p)) <= eps * length


def _segments_intersect(a: Point2, b: Point2, c: Point2, d: Point2, eps: Float64) -> Bool:
    var tab = eps * _hypot(b[0] - a[0], b[1] - a[1])
    var tcd = eps * _hypot(d[0] - c[0], d[1] - c[1])
    var o1 = _cross2(a, b, c)
    var o2 = _cross2(a, b, d)
    var o3 = _cross2(c, d, a)
    var o4 = _cross2(c, d, b)
    if ((o1 > tab and o2 < -tab) or (o1 < -tab and o2 > tab)) and ((o3 > tcd and o4 < -tcd) or (o3 < -tcd and o4 > tcd)):
        return True
    return (
        _point_on_segment(c, a, b, eps)
        or _point_on_segment(d, a, b, eps)
        or _point_on_segment(a, c, d, eps)
        or _point_on_segment(b, c, d, eps)
    )


def _has_self_intersection(quads: List[Quad], ranges: List[Span]) -> Bool:
    """Crossing edges, non-adjacent vertex pinches and exact 180 degree retraces across closed
    quadratic contours, by x-sorted sweep-and-prune."""
    comptime MIN_LEN: Float64 = 1.0e-9
    comptime EPS: Float64 = 1.0e-7
    comptime CURVE_SUBDIVS: Int = 4
    var segs: List[Seg] = []
    var contour_lens: List[Int] = []
    for ci in range(len(ranges)):
        var count = 0
        for qi in range(ranges[ci].start, ranges[ci].end):
            var q = quads[qi]
            var mid = Point2((q[0] + q[4]) * 0.5, (q[1] + q[5]) * 0.5)
            var linear = _hypot(q[2] - mid[0], q[3] - mid[1]) <= MIN_LEN
            if linear:
                var a = Point2(q[0], q[1])
                var b = Point2(q[4], q[5])
                if _hypot(b[0] - a[0], b[1] - a[1]) > MIN_LEN:
                    segs.append(Seg(a, b, _bbox(a, b), ci, count))
                    count += 1
            else:
                var prev = Point2(q[0], q[1])
                for step in range(1, CURVE_SUBDIVS + 1):
                    var t = Float64(step) / Float64(CURVE_SUBDIVS)
                    var u = 1.0 - t
                    var cur = Point2(
                        u * u * q[0] + 2.0 * u * t * q[2] + t * t * q[4],
                        u * u * q[1] + 2.0 * u * t * q[3] + t * t * q[5],
                    )
                    if _hypot(cur[0] - prev[0], cur[1] - prev[1]) > MIN_LEN:
                        segs.append(Seg(prev, cur, _bbox(prev, cur), ci, count))
                        count += 1
                    prev = cur
        contour_lens.append(count)
    # Sort by the left edge with upstream's small_sort_unstable_by, so ties end up in the same
    # order (the crossing test is not symmetric in its arguments).
    var keys: List[SegKey] = []
    for i in range(len(segs)):
        keys.append(SegKey(total_key(segs[i].bbox[0]), i))
    small_sort_unstable(keys)
    var sorted_segs: List[Seg] = []
    for k in keys:
        sorted_segs.append(segs[k.at])
    var n = len(sorted_segs)
    for i in range(n):
        var si = sorted_segs[i]
        var mi = contour_lens[si.contour]
        var max_x = si.bbox[2] + EPS
        for j in range(i + 1, n):
            var sj = sorted_segs[j]
            if sj.bbox[0] > max_x:
                break
            if si.bbox[3] + EPS < sj.bbox[1] or sj.bbox[3] + EPS < si.bbox[1]:
                continue
            if si.contour == sj.contour and mi > 1:
                var adj_fwd = (si.index + 1) % mi == sj.index
                var adj_rev = (sj.index + 1) % mi == si.index
                if adj_fwd or adj_rev:
                    var first = si if adj_fwd else sj
                    var second = sj if adj_fwd else si
                    if _is_retrace(first.a, first.b, second.b, EPS):
                        return True
                    continue
            if _segments_intersect(si.a, si.b, sj.a, sj.b, EPS):
                return True
    return False


def _bbox(a: Point2, b: Point2) -> SIMD[DType.float64, 4]:
    return SIMD[DType.float64, 4](min(a[0], b[0]), min(a[1], b[1]), max(a[0], b[0]), max(a[1], b[1]))


def build_bounded_closed(
    commands: List[Command],
    tolerance: Float64,
    scale: Float32,
    budget: PathBudget,
) -> BoundedOutcome:
    """Builds a strictly closed, non-self-intersecting, budget-bounded quadratic outline record
    from y-up commands for opt-in monochrome solid diagram fills. Open contours are rejected,
    CoreGraphics dilation connectors are omitted, cubic error is bounded by `tolerance`, every row
    band is capped at `budget.max_curves_per_band`, and the record is capped at
    `budget.effective_max_record_texels()`."""
    if not isfinite(tolerance) or tolerance <= 0.0:
        return _outcome_err(FB_NON_FINITE_GEOMETRY)
    var max_raw = min(max(budget.max_total_curves * 4, 16), HARD_MAX_RAW_SEGMENTS)
    var quads: List[Quad] = []
    var ranges: List[Span] = []
    var rc = contours_bounded_into(commands, tolerance, max_raw, quads, ranges)
    if rc != FB_NONE:
        return _outcome_err(rc)
    var area = signed_area_quads(quads)
    if not isfinite(area):
        return _outcome_err(FB_NON_FINITE_GEOMETRY)
    if area < 0.0:
        reverse_contours(quads, ranges)
    var neutral = code(0, 0) | (code(0, 0) << 4)
    var elements: List[Element] = []
    for q in quads:
        if q[0] == q[2] and q[0] == q[4] and q[1] == q[3] and q[1] == q[5]:
            continue
        var split = monotone_array(q)
        for k in range(split[1]):
            var s = split[0][k]
            if s[1] != s[3] or s[1] != s[5]:
                if len(elements) >= budget.max_total_curves:
                    return _outcome_err(FB_TOTAL_CURVE_BUDGET)
                elements.append(Element(s, neutral))
    if len(elements) == 0:
        return _outcome_err(FB_EMPTY_PATH)
    var lo_x = Float64(1.7976931348623157e308)
    var lo_y = lo_x
    var hi_x = -lo_x
    var hi_y = -lo_x
    for e in elements:
        var q = e.q
        lo_x = min(lo_x, min(q[0], min(q[2], q[4])))
        lo_y = min(lo_y, min(q[1], min(q[3], q[5])))
        hi_x = max(hi_x, max(q[0], max(q[2], q[4])))
        hi_y = max(hi_y, max(q[1], max(q[3], q[5])))
    if not (isfinite(lo_x) and isfinite(lo_y) and isfinite(hi_x) and isfinite(hi_y)):
        return _outcome_err(FB_NON_FINITE_GEOMETRY)
    var bbox_f32 = V4(Float32(lo_x), Float32(lo_y), Float32(hi_x), Float32(hi_y))
    for k in range(4):
        if not isfinite(bbox_f32[k]):
            return _outcome_err(FB_NON_FINITE_GEOMETRY)
    if (
        hi_x <= lo_x or hi_y <= lo_y
        or bbox_f32[2] <= bbox_f32[0] or bbox_f32[3] <= bbox_f32[1]
    ):
        return _outcome_err(FB_EMPTY_PATH)
    var area_px = DiagramPathSpec.projected_quad_area_px(bbox_f32, scale)
    if not isfinite(area_px) or not isfinite(budget.max_projected_area_px) or area_px > budget.max_projected_area_px:
        return _outcome_err(FB_PROJECTED_AREA_BUDGET)
    var offsets: List[Int] = []
    var items: List[Int] = []
    var r = 1
    var inv_h: Float64 = 0.0
    var bin = _bin_bands_bounded(elements, lo_y, hi_y, budget, offsets, items, r, inv_h)
    if bin[0] != FB_NONE:
        return _outcome_err(bin[0])
    var max_curves_in_band = bin[1]
    var texel_count = bin[2]
    if _has_self_intersection(quads, ranges):
        return _outcome_err(FB_SELF_INTERSECTING)
    if abs(area) <= 1.0e-9:
        return _outcome_err(FB_EMPTY_PATH)
    var texels: List[Texel] = []
    texels.append(Texel(1, UInt32(r), _f(lo_y), bitcast_f32(inv_h)))
    for _ in range(r):
        texels.append(Texel(0, 0, 0, 0))
    for b in range(r):
        var bucket: List[Int] = []
        for i in range(offsets[b], offsets[b + 1]):
            bucket.append(items[i])
        if len(bucket) > SORT_MIN:
            _sort_bucket(bucket, elements)
        texels[1 + b] = Texel(UInt32(len(texels)), UInt32(len(bucket)), 0, 0)
        for k in bucket:
            var e = elements[k]
            texels.append(Texel(_f(e.q[0]), _f(e.q[1]), _f(e.q[2]), _f(e.q[3])))
            texels.append(Texel(_f(e.q[4]), _f(e.q[5]), e.code, _f(e.x_max())))
    var built = Built(texels^, bbox_f32, 0.0)
    return BoundedOutcome(FB_NONE, built^, r, len(elements), max_curves_in_band, texel_count)


def bitcast_f32(v: Float64) -> UInt32:
    return _f(v)
