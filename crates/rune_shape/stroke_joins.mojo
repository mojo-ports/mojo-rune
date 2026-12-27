# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/joins.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stroke cap dots, corner joins, circular arc tessellation, and boundary-loop tracing."""
from std.math import acos, atan2, ceil, cos, hypot, inf, isfinite, sin
from rune_shape.stroke_core import (
    P2, F2, LineCap, LineJoin, GEOM_EPS, PI, TAU, Tri, fmax, clamp64, f32_next_up, total_key,
    sort_order_by_key,
)
from rune_shape.stroke_dash import DashScratch

comptime ARC_TOLERANCE: Float64 = 0.15
comptime MAX_CIRCLE_STEPS: Int = 64
comptime NO_EDGE: Int = -1


def offset_pt(p: P2, n: P2, hw: Float64) -> P2:
    return P2(p[0] + n[0] * hw, p[1] + n[1] * hw)


def try_push_miter(mut out: List[P2], p: P2, n1: P2, n2: P2, denom: Float64, hw: Float64) -> Bool:
    var k = hw / denom
    var mx = p[0] + (n1[0] + n2[0]) * k
    var my = p[1] + (n1[1] + n2[1]) * k
    if isfinite(mx) and isfinite(my):
        out.append(P2(mx, my))
        return True
    return False


def arc_steps(r: Float64, sweep: Float64) -> Int:
    if not isfinite(r) or r <= 0.0 or not isfinite(sweep) or sweep <= 1e-4:
        return 1
    var min_steps = Int(fmax(ceil(sweep / (PI * 0.25)), 1.0))
    var max_steps = Int(fmax(ceil((sweep / TAU) * Float64(MAX_CIRCLE_STEPS)), 1.0))
    var dtheta = 2.0 * acos(clamp64(1.0 - ARC_TOLERANCE / r, -1.0, 1.0))
    var tol_steps = max_steps
    if dtheta > 1e-4:
        tol_steps = Int(ceil(sweep / dtheta))
    var hi = min(max(max_steps, min_steps), MAX_CIRCLE_STEPS)
    return min(max(tol_steps, min_steps), hi)


def expand_dot_into(center: P2, dir: P2, hw: Float64, cap: LineCap, mut out: List[List[P2]]):
    if cap == LineCap.Butt:
        return
    if cap == LineCap.Square:
        var length = hypot(dir[0], dir[1])
        var d = P2(1.0, 0.0)
        if length > GEOM_EPS:
            d = P2(dir[0] / length, dir[1] / length)
        var n = P2(-d[1], d[0])
        var ring = List[P2]()
        ring.append(offset_pt(center, P2(-d[0] - n[0], -d[1] - n[1]), hw))
        ring.append(offset_pt(center, P2(d[0] - n[0], d[1] - n[1]), hw))
        ring.append(offset_pt(center, P2(d[0] + n[0], d[1] + n[1]), hw))
        ring.append(offset_pt(center, P2(-d[0] + n[0], -d[1] + n[1]), hw))
        out.append(ring^)
        return
    var steps = max(arc_steps(hw, TAU), 8)
    var ring = List[P2]()
    for i in range(steps):
        var ang = TAU * Float64(i) / Float64(steps)
        var s = sin(ang)
        var c = cos(ang)
        ring.append(offset_pt(center, P2(c, s), hw))
    out.append(ring^)


def push_ccw_arc(mut out: List[P2], center: P2, u: P2, sweep: Float64, hw: Float64):
    var steps = arc_steps(hw, sweep)
    if steps <= 1:
        return
    var a0 = atan2(u[1], u[0])
    for i in range(1, steps):
        var ang = a0 + sweep * Float64(i) / Float64(steps)
        var s = sin(ang)
        var c = cos(ang)
        out.append(offset_pt(center, P2(c, s), hw))


def push_outer_join(
    mut out: List[P2], p: P2, o1: P2, o2: P2, dot: Float64, hw: Float64, join: LineJoin,
    miter_limit: Float64,
):
    if join == LineJoin.Miter:
        var denom = 1.0 + dot
        if denom > 1e-12 and denom * miter_limit * miter_limit >= 2.0 and try_push_miter(out, p, o1, o2, denom, hw):
            return
    out.append(offset_pt(p, o1, hw))
    if join == LineJoin.Round:
        var sweep = atan2(o1[0] * o2[1] - o1[1] * o2[0], o1[0] * o2[0] + o1[1] * o2[1])
        if sweep < 0.0:
            sweep += TAU
        if sweep > 1e-4:
            push_ccw_arc(out, p, o1, sweep, hw)
    out.append(offset_pt(p, o2, hw))


def push_inner_join(
    mut out: List[P2], p: P2, in_first: P2, in_second: P2, abs_cross: Float64, dot: Float64,
    len1: Float64, len2: Float64, hw: Float64,
):
    var denom = 1.0 + dot
    if (
        denom > 1e-12
        and (hw * abs_cross) / denom < 0.49 * min(len1, len2)
        and try_push_miter(out, p, in_first, in_second, denom, hw)
    ):
        return
    out.append(offset_pt(p, in_first, hw))
    out.append(p)
    out.append(offset_pt(p, in_second, hw))


def f32_ulp_at(max_abs: Float64) -> Float64:
    if not isfinite(max_abs) or max_abs <= 0.0:
        return 0.0
    var m = abs(Float32(max_abs))
    if not isfinite(m):
        return inf[DType.float64]()
    var nxt = f32_next_up(m)
    if isfinite(nxt):
        return Float64(nxt) - Float64(m)
    return inf[DType.float64]()


def is_collinear_forward_interior(a: P2, b: P2, c: P2) -> Bool:
    var d0 = P2(b[0] - a[0], b[1] - a[1])
    var d1 = P2(c[0] - b[0], c[1] - b[1])
    var l0 = hypot(d0[0], d0[1])
    var l1 = hypot(d1[0], d1[1])
    if l0 <= GEOM_EPS or l1 <= GEOM_EPS:
        return False
    var u0 = P2(d0[0] / l0, d0[1] / l0)
    var u1 = P2(d1[0] / l1, d1[1] / l1)
    var cross = abs(u0[0] * u1[1] - u0[1] * u1[0])
    var dot = u0[0] * u1[0] + u0[1] * u1[1]
    if cross > GEOM_EPS or dot <= 0.0:
        return False
    var ac = P2(c[0] - a[0], c[1] - a[1])
    var ac_len = hypot(ac[0], ac[1])
    if ac_len <= GEOM_EPS:
        return False
    var perp = abs((b[0] - a[0]) * ac[1] - (b[1] - a[1]) * ac[0]) / ac_len
    return perp <= 1e-6


def collapse_collinear_vertices(mut clean: List[P2], closed: Bool):
    if len(clean) < 3:
        return
    var write = 0
    for read in range(len(clean)):
        var c = clean[read]
        if write >= 2 and is_collinear_forward_interior(clean[write - 2], clean[write - 1], c):
            clean[write - 1] = c
            continue
        clean[write] = c
        write += 1
    clean.shrink(write)
    if closed:
        var head = 0
        while len(clean) - head >= 3:
            var n = len(clean)
            if is_collinear_forward_interior(clean[n - 2], clean[n - 1], clean[head]):
                _ = clean.pop()
            elif is_collinear_forward_interior(clean[n - 1], clean[head], clean[head + 1]):
                head += 1
            else:
                break
        if head > 0:
            var rest = List[P2]()
            for i in range(head, len(clean)):
                rest.append(clean[i])
            clean = rest^


def extract_snapped_boundary_loops_into(
    world_verts: List[F2], tris: List[Tri], snap_anchor: P2, mut out: List[List[F2]]
):
    """Traces closed oriented boundary loops from AA-flagged edges, recentered by `snap_anchor`."""
    out.clear()
    if len(tris) == 0:
        return
    var head = List[Int]()
    head.resize(len(world_verts), NO_EDGE)
    var edge_to = List[Int]()
    var edge_next = List[Int]()
    for ti in range(len(tris)):
        var t = tris[ti]
        for k in range(3):
            var bit = UInt32(1) << UInt32(k)
            if (t.mask & bit) != 0:
                var f = t.a
                var to = t.b
                if k == 1:
                    f = t.b
                    to = t.c
                elif k == 2:
                    f = t.c
                    to = t.a
                edge_to.append(to)
                edge_next.append(head[f])
                head[f] = len(edge_to) - 1
    var edge_count = len(edge_to)
    if edge_count < 3:
        return
    var step_guard = edge_count
    for start in range(len(world_verts)):
        while head[start] != NO_EDGE:
            var idx = head[start]
            var cur = edge_to[idx]
            head[start] = edge_next[idx]
            var ring = List[F2]()
            var prev = start
            _push_snapped(ring, world_verts, prev, snap_anchor)
            var broke = False
            while cur != start and step_guard > 0:
                step_guard -= 1
                _push_snapped(ring, world_verts, cur, snap_anchor)
                prev = cur
                var e2 = head[prev]
                if e2 == NO_EDGE:
                    broke = True
                    break
                head[prev] = edge_next[e2]
                cur = edge_to[e2]
            _ = broke
            if cur != start or len(ring) < 3:
                pass
            else:
                out.append(ring^)


def _push_snapped(mut ring: List[F2], world_verts: List[F2], idx: Int, snap_anchor: P2):
    var p = world_verts[idx]
    var x = Float32(Float64(p[0]) - snap_anchor[0])
    var y = Float32(Float64(p[1]) - snap_anchor[1])
    if isfinite(x) and isfinite(y):
        ring.append(F2(x, y))


def _uf_find(mut parent: List[Int], x0: Int) -> Int:
    var x = x0
    while parent[x] != x:
        parent[x] = parent[parent[x]]
        x = parent[x]
    return x


def _uf_union(mut parent: List[Int], a: Int, b: Int):
    var ra = _uf_find(parent, a)
    var rb = _uf_find(parent, b)
    if ra != rb:
        parent[rb] = ra


def _pad_of(b: SIMD[DType.float64, 4], extra_pad: Float64) -> Float64:
    return fmax(fmax(b[2] - b[0], b[3] - b[1]), 1.0) * 1e-5 + extra_pad


def cluster_aabbs_into(mut dash: DashScratch, extra_pad: Float64):
    var count = len(dash.boxes)
    dash.parent.clear()
    dash.order.clear()
    for i in range(count):
        dash.parent.append(i)
        dash.order.append(i)
    var keys = List[Int64]()
    for i in range(count):
        keys.append(total_key(dash.boxes[i][0]))
    sort_order_by_key(dash.order, keys)
    var max_pad = extra_pad
    for i in range(count):
        max_pad = fmax(max_pad, _pad_of(dash.boxes[i], extra_pad))
    for idx_a in range(count):
        var i = dash.order[idx_a]
        var bi = dash.boxes[i]
        var pad_i = _pad_of(bi, extra_pad)
        for jj in range(idx_a + 1, count):
            var j = dash.order[jj]
            var bj = dash.boxes[j]
            if bj[0] > bi[2] + max_pad:
                break
            var pad = fmax(pad_i, _pad_of(bj, extra_pad))
            if bj[0] <= bi[2] + pad and bj[1] <= bi[3] + pad and bi[1] <= bj[3] + pad:
                _uf_union(dash.parent, i, j)
    dash.group_counts.clear()
    dash.group_counts.resize(count, 0)
    for i in range(count):
        var root = _uf_find(dash.parent, i)
        dash.parent[i] = root
        dash.group_counts[root] += 1
    dash.group_ranges.clear()
    var offset = 0
    for ci in range(len(dash.group_counts)):
        var ln = dash.group_counts[ci]
        dash.group_counts[ci] = offset
        if ln > 0:
            dash.group_ranges.append((offset, ln))
            offset += ln
    dash.group_members.clear()
    dash.group_members.resize(count, 0)
    for i in range(count):
        var root = dash.parent[i]
        var pos = dash.group_counts[root]
        dash.group_members[pos] = i
        dash.group_counts[root] += 1
