# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/dash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG 2 / Canvas 2D polyline dashing for StrokeStyle."""
from std.math import floor, hypot, isfinite, isnan
from rune_shape.stroke_core import (
    P2, F2, LineCap, DASH_EPS, GEOM_EPS, MAX_STROKE_DASH_SEGMENTS, dist2_sq, lerp2, rem_euclid,
    fmin, fmax, clamp64,
)

comptime B4 = SIMD[DType.float64, 4]
comptime DASH_SOLID: Int = 0
comptime DASH_EMPTY: Int = 1
comptime DASH_PIECES: Int = 2
comptime STRAIGHT_SOLID: Int = 0
comptime STRAIGHT_DONE: Int = 1
comptime MAX_PTS: Int = 1 << 28


struct DashPiece(Copyable, ImplicitlyCopyable):
    var start: Int
    var len: Int
    var closed: Bool
    var dot_dir: P2

    def __init__(out self, start: Int, len: Int, closed: Bool, dot_dir: P2):
        self.start = start
        self.len = len
        self.closed = closed
        self.dot_dir = dot_dir


struct DashScratch(Copyable):
    var pts: List[P2]
    var pieces: List[DashPiece]
    var boxes: List[B4]
    var parent: List[Int]
    var order: List[Int]
    var group_members: List[Int]
    var group_ranges: List[Tuple[Int, Int]]
    var group_counts: List[Int]

    def __init__(out self):
        self.pts = List[P2]()
        self.pieces = List[DashPiece]()
        self.boxes = List[B4]()
        self.parent = List[Int]()
        self.order = List[Int]()
        self.group_members = List[Int]()
        self.group_ranges = List[Tuple[Int, Int]]()
        self.group_counts = List[Int]()


def _on(i: Int) -> Bool:
    return i % 2 == 0


def clip_segment_t_range(a: P2, b: P2, rect: B4) -> Optional[Tuple[Float64, Float64]]:
    var rx0 = rect[0]
    var ry0 = rect[1]
    var rx1 = rect[2]
    var ry1 = rect[3]
    if not (rx0 < rx1 and ry0 < ry1) or not isfinite(rx0) or not isfinite(ry0) or not isfinite(rx1) or not isfinite(ry1):
        return None
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    if not isfinite(dx) or not isfinite(dy):
        return None
    var t0 = Float64(0.0)
    var t1 = Float64(1.0)
    for k in range(4):
        var p: Float64
        var q: Float64
        if k == 0:
            p = -dx
            q = a[0] - rx0
        elif k == 1:
            p = dx
            q = rx1 - a[0]
        elif k == 2:
            p = -dy
            q = a[1] - ry0
        else:
            p = dy
            q = ry1 - a[1]
        if not isfinite(q):
            return None
        if p == 0.0:
            if q < 0.0:
                return None
            continue
        var r = q / p
        if isnan(r):
            return None
        if p < 0.0:
            if r > t1:
                return None
            t0 = fmax(t0, r)
        else:
            if r < t0:
                return None
            t1 = fmin(t1, r)
    return Optional[Tuple[Float64, Float64]]((clamp64(t0, 0.0, 1.0), clamp64(t1, 0.0, 1.0)))


def prefix_period_jump(s0: Float64, edge_len: Float64, period: Float64) -> Optional[Float64]:
    var lead = 2.0 * period
    if not isfinite(lead) or not isfinite(s0):
        return None
    if s0 <= lead:
        return Optional[Float64](0.0)
    if s0 + period <= s0:
        return None
    var periods = floor((s0 - lead) / period)
    var jump = Float64(0.0)
    if periods >= 1.0:
        jump = periods * period
    if (
        not isfinite(jump)
        or jump >= edge_len - DASH_EPS
        or (jump > 0.0 and jump + period <= jump)
        or s0 - jump > 4.0 * period
    ):
        return None
    return Optional[Float64](jump)


def advance_dash_offscreen(
    dash: List[Float32], period: Float64, mut dash_idx: Int, mut rem: Float64, dist: Float64
):
    if not isfinite(dist) or dist <= DASH_EPS or not isfinite(period) or period <= 0.0:
        return
    var left = rem_euclid(dist, period)
    if not isfinite(left) or left <= DASH_EPS or left >= period - DASH_EPS:
        return
    for _ in range(len(dash) + 1):
        if left < rem - DASH_EPS:
            rem -= left
            return
        left -= rem
        dash_idx = (dash_idx + 1) % len(dash)
        rem = Float64(dash[dash_idx])
        if left <= DASH_EPS:
            return


def dash_budget_exceeded(
    budget_len: Float64, period: Float64, dash: List[Float32], pos_gaps: Int, cap: LineCap
) -> Bool:
    var zero_on = 0
    if cap != LineCap.Butt:
        var i = 0
        while i < len(dash):
            if Float64(dash[i]) <= DASH_EPS:
                zero_on += 1
            i += 2
    var pieces_per_period = max(max(pos_gaps, zero_on), 1)
    var est = (budget_len / period) * Float64(pieces_per_period)
    return not isfinite(est) or est > Float64(MAX_STROKE_DASH_SEGMENTS)


def initial_dash_state(dash: List[Float32], period: Float64, offset: Float64) -> Tuple[Int, Float64]:
    var phase = rem_euclid(offset, period)
    if not isfinite(phase) or phase >= period:
        phase = 0.0
    if phase == 0.0:
        return (0, Float64(dash[0]))
    for idx in range(len(dash)):
        var ln = Float64(dash[idx])
        if phase < ln:
            return (idx, ln - phase)
        phase -= ln
        if phase <= DASH_EPS:
            var nxt = (idx + 1) % len(dash)
            return (nxt, Float64(dash[nxt]))
    return (0, Float64(dash[0]))


def flush_dash_piece(
    mut cur_start: Int, mut cur_visible: Bool, dir: P2, mut out: DashScratch
) -> Bool:
    if cur_start < 0:
        return True
    var start = cur_start
    cur_start = -1
    var visible = cur_visible
    cur_visible = False
    var ln = len(out.pts) - start
    if visible and ln >= 2:
        if len(out.pieces) >= MAX_STROKE_DASH_SEGMENTS:
            return False
        out.pieces.append(DashPiece(start, ln, False, dir))
    else:
        out.pts.shrink(start)
    return True


def _w32(p: P2, anchor: P2) -> F2:
    return F2(Float32(p[0] + anchor[0]), Float32(p[1] + anchor[1]))


def flush_straight_piece(
    mut has_start: Bool, cur_start: P2, cur_end: P2, mut cur_visible: Bool, anchor: P2,
    mut pieces: Int, mut segs: List[F2],
) -> Bool:
    if not has_start:
        return True
    has_start = False
    var vis = cur_visible
    cur_visible = False
    if vis and dist2_sq(cur_start, cur_end) > DASH_EPS * DASH_EPS:
        if pieces >= MAX_STROKE_DASH_SEGMENTS:
            return False
        segs.append(_w32(cur_start, anchor))
        segs.append(_w32(cur_end, anchor))
        pieces += 1
    return True


def normalize_period(dash: List[Float32]) -> Float64:
    var period = Float64(0.0)
    for i in range(len(dash)):
        period += Float64(dash[i])
    return period


def dash_polyline_into(
    points: List[P2], closed: Bool, dash: List[Float32], offset: Float32, cap: LineCap,
    has_clip: Bool, padded_clip: B4, mut clipped_any: Bool, mut out: DashScratch,
) -> Int:
    out.pts.clear()
    out.pieces.clear()
    clipped_any = False
    if len(dash) < 2 or len(dash) % 2 != 0 or not isfinite(offset):
        return DASH_SOLID
    var period = normalize_period(dash)
    if not isfinite(period) or period <= 0.0:
        return DASH_SOLID
    var all_on_zero = True
    var pos_gaps = 0
    for i in range(len(dash)):
        if i % 2 == 0:
            if dash[i] != 0.0:
                all_on_zero = False
        else:
            if Float64(dash[i]) > DASH_EPS:
                pos_gaps += 1
    if all_on_zero and cap == LineCap.Butt:
        return DASH_EMPTY

    var n = len(points)
    var edge_count = n if closed else (n - 1 if n > 0 else 0)
    var total_len = Float64(0.0)
    var visible_len = Float64(0.0)
    var any_hit = not has_clip
    for i in range(edge_count):
        var a = points[i]
        var b = points[(i + 1) % n]
        var d = hypot(b[0] - a[0], b[1] - a[1])
        if not isfinite(d):
            clipped_any = False
            return DASH_SOLID
        total_len += d
        if not isfinite(total_len):
            clipped_any = False
            return DASH_SOLID
        if has_clip:
            var r = clip_segment_t_range(a, b, padded_clip)
            if r:
                var tt = r.value()
                any_hit = True
                visible_len += (tt[1] - tt[0]) * d
                clipped_any = clipped_any or tt[0] > 0.0 or tt[1] < 1.0
            else:
                clipped_any = True

    var st = initial_dash_state(dash, period, Float64(offset))
    var dash_idx = st[0]
    var rem = st[1]
    if total_len <= DASH_EPS:
        var is_on = _on(dash_idx)
        if is_on and cap != LineCap.Butt:
            if any_hit:
                clipped_any = False
                return DASH_SOLID
            clipped_any = True
            return DASH_EMPTY
        clipped_any = False
        return DASH_EMPTY
    if not any_hit:
        return DASH_EMPTY
    if pos_gaps == 0:
        clipped_any = False
        return DASH_SOLID

    var budget_len = visible_len if has_clip else total_len
    if dash_budget_exceeded(budget_len, period, dash, pos_gaps, cap):
        clipped_any = False
        if all_on_zero and cap == LineCap.Butt:
            return DASH_EMPTY
        return DASH_SOLID

    var started_on = _on(dash_idx) and rem > DASH_EPS
    var cur_start = -1
    var cur_visible = False
    var last_dir = P2(1.0, 0.0)
    var last_pt = points[0]
    var last_edge_clipped_end = False

    for i in range(edge_count):
        var a = points[i]
        var b = points[(i + 1) % n]
        var edge_len = hypot(b[0] - a[0], b[1] - a[1])
        if edge_len <= DASH_EPS:
            continue
        var dir = P2((b[0] - a[0]) / edge_len, (b[1] - a[1]) / edge_len)
        var walked = Float64(0.0)
        var s0 = Float64(0.0)
        var s1 = edge_len
        var clipped_end = False
        if has_clip:
            var r = clip_segment_t_range(a, b, padded_clip)
            if not r:
                clipped_any = True
                last_edge_clipped_end = True
                if not flush_dash_piece(cur_start, cur_visible, last_dir, out):
                    clipped_any = False
                    return DASH_SOLID
                advance_dash_offscreen(dash, period, dash_idx, rem, edge_len)
                last_dir = dir
                last_pt = b
                continue
            var tt = r.value()
            clipped_any = clipped_any or tt[0] > 0.0 or tt[1] < 1.0
            s0 = tt[0] * edge_len
            s1 = tt[1] * edge_len
            if s0 > 0.0:
                var jr = prefix_period_jump(s0, edge_len, period)
                if not jr:
                    clipped_any = False
                    return DASH_SOLID
                var jump = jr.value()
                if jump > 0.0:
                    if not flush_dash_piece(cur_start, cur_visible, last_dir, out):
                        clipped_any = False
                        return DASH_SOLID
                    walked = jump
            clipped_end = tt[1] < 1.0
        last_dir = dir
        last_pt = b
        last_edge_clipped_end = clipped_end

        while walked < edge_len - DASH_EPS:
            if clipped_end and walked > s1 + DASH_EPS and cur_start < 0:
                advance_dash_offscreen(dash, period, dash_idx, rem, edge_len - walked)
                break
            var is_on = _on(dash_idx)
            if rem <= DASH_EPS:
                var zero_guard = 0
                while rem <= DASH_EPS and zero_guard < len(dash):
                    if (
                        _on(dash_idx)
                        and cur_start < 0
                        and cap != LineCap.Butt
                        and (not has_clip or (walked >= s0 - DASH_EPS and walked <= s1 + DASH_EPS))
                    ):
                        if len(out.pieces) >= MAX_STROKE_DASH_SEGMENTS or len(out.pts) >= MAX_PTS:
                            clipped_any = False
                            return DASH_SOLID
                        var start = len(out.pts)
                        out.pts.append(lerp2(a, b, walked / edge_len))
                        out.pieces.append(DashPiece(start, 1, False, dir))
                    dash_idx = (dash_idx + 1) % len(dash)
                    rem = Float64(dash[dash_idx])
                    zero_guard += 1
                if rem <= DASH_EPS:
                    clipped_any = False
                    return DASH_SOLID
                if not _on(dash_idx) and not flush_dash_piece(cur_start, cur_visible, dir, out):
                    clipped_any = False
                    return DASH_SOLID
                continue

            var step = fmin(rem, edge_len - walked)
            var nxt = walked + step
            if not isfinite(nxt) or nxt <= walked:
                clipped_any = False
                return DASH_SOLID
            var p0 = lerp2(a, b, walked / edge_len)
            var p1 = lerp2(a, b, nxt / edge_len)
            if is_on:
                if cur_start < 0:
                    if len(out.pts) >= MAX_PTS:
                        clipped_any = False
                        return DASH_SOLID
                    cur_start = len(out.pts)
                    cur_visible = False
                    out.pts.append(p0)
                if not has_clip or (nxt >= s0 and walked <= s1):
                    cur_visible = True
                if len(out.pts) == 0 or dist2_sq(out.pts[len(out.pts) - 1], p1) > DASH_EPS * DASH_EPS:
                    if len(out.pts) >= MAX_PTS:
                        clipped_any = False
                        return DASH_SOLID
                    out.pts.append(p1)
            walked = nxt
            rem -= step

            if rem <= DASH_EPS:
                var finished_on = is_on
                dash_idx = (dash_idx + 1) % len(dash)
                rem = Float64(dash[dash_idx])
                if finished_on and rem > DASH_EPS and not flush_dash_piece(cur_start, cur_visible, dir, out):
                    clipped_any = False
                    return DASH_SOLID

    var ended_on = cur_visible and cur_start >= 0 and len(out.pts) - cur_start >= 2
    if cur_start >= 0:
        if not flush_dash_piece(cur_start, cur_visible, last_dir, out):
            clipped_any = False
            return DASH_SOLID
    elif (
        not closed
        and not last_edge_clipped_end
        and _on(dash_idx)
        and rem <= DASH_EPS
        and Float64(dash[dash_idx]) <= DASH_EPS
        and cap != LineCap.Butt
        and len(out.pieces) < MAX_STROKE_DASH_SEGMENTS
        and len(out.pts) < MAX_PTS
    ):
        var start = len(out.pts)
        out.pts.append(last_pt)
        out.pieces.append(DashPiece(start, 1, False, last_dir))

    if closed and started_on and ended_on:
        if len(out.pieces) == 1:
            var st0 = out.pieces[0].start
            var en = st0 + out.pieces[0].len
            if out.pieces[0].len >= 3 and dist2_sq(out.pts[st0], out.pts[en - 1]) <= GEOM_EPS * GEOM_EPS:
                out.pieces[0].len -= 1
                out.pieces[0].closed = True
        elif len(out.pieces) >= 2:
            var first = out.pieces[0]
            var last_idx = len(out.pieces) - 1
            var last = out.pieces[last_idx]
            if first.len >= 2 and last.len >= 2:
                var f_st = first.start
                var f_en = f_st + first.len
                var l_en = last.start + last.len
                if dist2_sq(out.pts[l_en - 1], out.pts[f_st]) <= GEOM_EPS * GEOM_EPS and (
                    not clipped_any or dist2_sq(out.pts[f_st], points[0]) <= GEOM_EPS * GEOM_EPS
                ):
                    var added = f_en - (f_st + 1)
                    for k in range(f_st + 1, f_en):
                        out.pts.append(out.pts[k])
                    out.pieces[last_idx].len += added
                    _ = out.pieces.pop(0)

    if len(out.pieces) == 0:
        return DASH_EMPTY
    return DASH_PIECES


def dash_straight_segment(
    p0: F2, p1: F2, dash: List[Float32], offset: Float32, cap: LineCap, has_clip: Bool,
    padded_clip: B4, mut clipped_any: Bool, mut segs: List[F2],
) -> Int:
    """Like upstream but appends each emitted (a, b) pair to `segs` (two entries per segment)
    instead of calling a closure."""
    clipped_any = False
    if len(dash) < 2 or len(dash) % 2 != 0 or not isfinite(offset):
        return STRAIGHT_SOLID
    var period = normalize_period(dash)
    if not isfinite(period) or period <= 0.0:
        return STRAIGHT_SOLID
    var all_on_zero = True
    var pos_gaps = 0
    for i in range(len(dash)):
        if i % 2 == 0:
            if dash[i] != 0.0:
                all_on_zero = False
        else:
            if Float64(dash[i]) > DASH_EPS:
                pos_gaps += 1
    if all_on_zero and cap == LineCap.Butt:
        return STRAIGHT_DONE

    var x0 = Float64(p0[0])
    var y0 = Float64(p0[1])
    var x1 = Float64(p1[0])
    var y1 = Float64(p1[1])
    var anchor = P2(
        fmin(x0, x1) + (fmax(x0, x1) - fmin(x0, x1)) * 0.5,
        fmin(y0, y1) + (fmax(y0, y1) - fmin(y0, y1)) * 0.5,
    )
    var a = P2(x0 - anchor[0], y0 - anchor[1])
    var b = P2(x1 - anchor[0], y1 - anchor[1])
    var edge_len = hypot(b[0] - a[0], b[1] - a[1])
    if not isfinite(edge_len):
        return STRAIGHT_SOLID

    var st = initial_dash_state(dash, period, Float64(offset))
    var dash_idx = st[0]
    var rem = st[1]
    if edge_len <= DASH_EPS:
        if _on(dash_idx) and cap != LineCap.Butt:
            if has_clip and not clip_segment_t_range(a, a, padded_clip):
                clipped_any = True
                return STRAIGHT_DONE
            segs.append(p0)
            segs.append(p0)
        return STRAIGHT_DONE
    var s0 = Float64(0.0)
    var s1 = edge_len
    var clipped_end = False
    var budget_len = edge_len
    if has_clip:
        var r = clip_segment_t_range(a, b, padded_clip)
        if not r:
            clipped_any = True
            return STRAIGHT_DONE
        var tt = r.value()
        clipped_any = tt[0] > 0.0 or tt[1] < 1.0
        s0 = tt[0] * edge_len
        s1 = tt[1] * edge_len
        clipped_end = tt[1] < 1.0
        budget_len = (tt[1] - tt[0]) * edge_len
    if pos_gaps == 0:
        clipped_any = False
        return STRAIGHT_SOLID
    var walked = Float64(0.0)
    if s0 > 0.0:
        var jr = prefix_period_jump(s0, edge_len, period)
        if not jr:
            clipped_any = False
            return STRAIGHT_SOLID
        walked = jr.value()

    if dash_budget_exceeded(budget_len, period, dash, pos_gaps, cap):
        clipped_any = False
        if all_on_zero and cap == LineCap.Butt:
            return STRAIGHT_DONE
        return STRAIGHT_SOLID

    var has_start = False
    var cur_start = P2(0.0)
    var cur_end = a
    var cur_visible = False
    var pieces = 0

    while walked < edge_len - DASH_EPS:
        if clipped_end and walked > s1 + DASH_EPS and not has_start:
            break
        var is_on = _on(dash_idx)
        if rem <= DASH_EPS:
            var zero_guard = 0
            while rem <= DASH_EPS and zero_guard < len(dash):
                if (
                    _on(dash_idx)
                    and not has_start
                    and cap != LineCap.Butt
                    and (not has_clip or (walked >= s0 - DASH_EPS and walked <= s1 + DASH_EPS))
                ):
                    if pieces >= MAX_STROKE_DASH_SEGMENTS:
                        clipped_any = False
                        return STRAIGHT_SOLID
                    var pt = lerp2(a, b, walked / edge_len)
                    var w = _w32(pt, anchor)
                    segs.append(w)
                    segs.append(w)
                    pieces += 1
                dash_idx = (dash_idx + 1) % len(dash)
                rem = Float64(dash[dash_idx])
                zero_guard += 1
            if rem <= DASH_EPS:
                clipped_any = False
                return STRAIGHT_SOLID
            if not _on(dash_idx) and not flush_straight_piece(
                has_start, cur_start, cur_end, cur_visible, anchor, pieces, segs
            ):
                clipped_any = False
                return STRAIGHT_SOLID
            continue

        var step = fmin(rem, edge_len - walked)
        var nxt = walked + step
        if not isfinite(nxt) or nxt <= walked:
            clipped_any = False
            return STRAIGHT_SOLID
        var p0_step = lerp2(a, b, walked / edge_len)
        var p1_step = lerp2(a, b, nxt / edge_len)
        if is_on:
            if not has_start:
                has_start = True
                cur_start = p0_step
                cur_end = p0_step
                cur_visible = False
            if not has_clip or (nxt >= s0 and walked <= s1):
                cur_visible = True
            if dist2_sq(cur_end, p1_step) > DASH_EPS * DASH_EPS:
                cur_end = p1_step
        walked = nxt
        rem -= step

        if rem <= DASH_EPS:
            var finished_on = is_on
            dash_idx = (dash_idx + 1) % len(dash)
            rem = Float64(dash[dash_idx])
            if finished_on and rem > DASH_EPS and not flush_straight_piece(
                has_start, cur_start, cur_end, cur_visible, anchor, pieces, segs
            ):
                clipped_any = False
                return STRAIGHT_SOLID

    if has_start:
        if not flush_straight_piece(has_start, cur_start, cur_end, cur_visible, anchor, pieces, segs):
            clipped_any = False
            return STRAIGHT_SOLID
    elif (
        not clipped_end
        and _on(dash_idx)
        and rem <= DASH_EPS
        and Float64(dash[dash_idx]) <= DASH_EPS
        and cap != LineCap.Butt
        and pieces < MAX_STROKE_DASH_SEGMENTS
    ):
        var wb = _w32(b, anchor)
        segs.append(wb)
        segs.append(wb)
    return STRAIGHT_DONE
