# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/contours.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Builds and triangulates stroke contours when a direct ribbon cannot be used."""
from std.math import hypot, isfinite, floor
from rune_shape.stroke_core import (
    P2, F2, Tri, LineCap, LineJoin, FillRule, GEOM_EPS, PI, dist2_sq, tri_area2_f64, total_key,
    sort_order_by_key, fmin, fmax, eq2f,
)
from rune_shape.stroke_joins import (
    collapse_collinear_vertices, expand_dot_into, extract_snapped_boundary_loops_into, offset_pt,
    push_ccw_arc, push_inner_join, push_outer_join,
)
from rune_shape.stroke_triangulate import triangulate_compound

comptime F64_EPSILON: Float64 = 2.220446049250313e-16


def _round_half_away(x: Float64) -> Float64:
    """Rust f64::round (half away from zero)."""
    if not isfinite(x):
        return x
    var ax = abs(x)
    if ax >= 4503599627370496.0:
        return x
    var f = floor(ax)
    var r = f
    if ax - f >= 0.5:
        r = f + 1.0
    return -r if x < 0.0 else r


def edge_separates_tri(u: P2, v: P2, o0: P2, o1: P2, o2: P2) -> Bool:
    var ax = v[0] - u[0]
    var ay = v[1] - u[1]
    for k in range(3):
        var p = o0 if k == 0 else (o1 if k == 1 else o2)
        if (p[0] == u[0] and p[1] == u[1]) or (p[0] == v[0] and p[1] == v[1]):
            continue
        var dl = ax * (p[1] - u[1])
        var dr = ay * (p[0] - u[0])
        var det = dl - dr
        var err = 16.0 * F64_EPSILON * (abs(dl) + abs(dr))
        if not (isfinite(det) and isfinite(err) and det <= -err):
            return False
    return True


struct Tri3(Copyable, ImplicitlyCopyable):
    var a: P2
    var b: P2
    var c: P2

    def __init__(out self, a: P2, b: P2, c: P2):
        self.a = a
        self.b = b
        self.c = c


def tris_provably_disjoint(t1: Tri3, t2: Tri3) -> Bool:
    return (
        edge_separates_tri(t1.a, t1.b, t2.a, t2.b, t2.c)
        or edge_separates_tri(t1.b, t1.c, t2.a, t2.b, t2.c)
        or edge_separates_tri(t1.c, t1.a, t2.a, t2.b, t2.c)
        or edge_separates_tri(t2.a, t2.b, t1.a, t1.b, t1.c)
        or edge_separates_tri(t2.b, t2.c, t1.a, t1.b, t1.c)
        or edge_separates_tri(t2.c, t2.a, t1.a, t1.b, t1.c)
    )


def _p64(v: F2) -> P2:
    return P2(Float64(v[0]), Float64(v[1]))


def _tri3(verts: List[F2], t: Tri) -> Tri3:
    return Tri3(_p64(verts[t.a]), _p64(verts[t.b]), _p64(verts[t.c]))


def positive_tris_are_disjoint(verts: List[F2], tris: List[Tri], start: Int) -> Bool:
    """Checks tris[start..] for interior-disjointness (X-sweep + SAT, bounded probes)."""
    var n = len(tris) - start
    if n <= 1:
        return True
    var minx = List[Float64]()
    var maxx = List[Float64]()
    var miny = List[Float64]()
    var maxy = List[Float64]()
    for ti in range(n):
        var t = tris[start + ti]
        var pa = _p64(verts[t.a])
        var pb = _p64(verts[t.b])
        var pc = _p64(verts[t.c])
        var mnx = fmin(fmin(pa[0], pb[0]), pc[0])
        var mxx = fmax(fmax(pa[0], pb[0]), pc[0])
        var mny = fmin(fmin(pa[1], pb[1]), pc[1])
        var mxy = fmax(fmax(pa[1], pb[1]), pc[1])
        if not isfinite(mnx) or not isfinite(mxx) or not isfinite(mny) or not isfinite(mxy):
            return False
        minx.append(mnx)
        maxx.append(mxx)
        miny.append(mny)
        maxy.append(mxy)
    var order = List[Int]()
    var keys = List[Int64]()
    for i in range(n):
        order.append(i)
        keys.append(total_key(minx[i]))
    sort_order_by_key(order, keys)  # ties broken by triangle index (stable on ascending input)
    var max_checks = n * 128 + 1024
    var checks = 0
    for i in range(n):
        var ti = order[i]
        var t1 = _tri3(verts, tris[start + ti])
        for jj in range(i + 1, n):
            var tj = order[jj]
            if minx[tj] >= maxx[ti]:
                break
            checks += 1
            if checks > max_checks:
                return False
            if miny[tj] >= maxy[ti] or miny[ti] >= maxy[tj]:
                continue
            var t2 = _tri3(verts, tris[start + tj])
            if not tris_provably_disjoint(t1, t2):
                return False
    return True


def triangulate_snapped_contours(
    raw_contours: List[List[P2]], anchor: P2, mut out_verts: List[F2], mut out_tris: List[Tri]
) -> Bool:
    if len(raw_contours) == 0:
        return True
    var rx = _round_half_away(anchor[0])
    var ry = _round_half_away(anchor[1])
    var can_snap_x = isfinite(rx) and rx != 0.0
    var can_snap_y = isfinite(ry) and ry != 0.0
    var loops = List[List[F2]]()

    for ci in range(len(raw_contours)):
        ref loop_pts = raw_contours[ci]
        if len(loop_pts) < 3:
            continue
        var world_loop = List[F2]()
        for i in range(len(loop_pts)):
            var lx = loop_pts[i][0]
            var ly = loop_pts[i][1]
            if not isfinite(lx) or not isfinite(ly):
                out_verts.clear()
                out_tris.clear()
                return False
            var wx = Float32(lx + anchor[0])
            var wy = Float32(ly + anchor[1])
            if not isfinite(wx) or not isfinite(wy):
                out_verts.clear()
                out_tris.clear()
                return False
            if len(world_loop) > 0 and eq2f(world_loop[len(world_loop) - 1], F2(wx, wy)):
                continue
            if can_snap_x:
                var vx = Float32(Float64(wx) - rx)
                if (
                    not isfinite(vx)
                    or abs(Float64(wx) - rx) > abs(Float64(wx))
                    or Float64(vx) + rx != Float64(wx)
                ):
                    can_snap_x = False
            if can_snap_y:
                var vy = Float32(Float64(wy) - ry)
                if (
                    not isfinite(vy)
                    or abs(Float64(wy) - ry) > abs(Float64(wy))
                    or Float64(vy) + ry != Float64(wy)
                ):
                    can_snap_y = False
            world_loop.append(F2(wx, wy))
        while len(world_loop) > 1 and eq2f(world_loop[0], world_loop[len(world_loop) - 1]):
            _ = world_loop.pop()
        if len(world_loop) >= 3:
            loops.append(world_loop^)

    if len(loops) == 0:
        return True

    var snap_anchor = P2(rx if can_snap_x else 0.0, ry if can_snap_y else 0.0)
    if snap_anchor[0] != 0.0 or snap_anchor[1] != 0.0:
        for li in range(len(loops)):
            for k in range(len(loops[li])):
                var p = loops[li][k]
                loops[li][k] = F2(
                    Float32(Float64(p[0]) - snap_anchor[0]), Float32(Float64(p[1]) - snap_anchor[1])
                )

    var base = len(out_verts)
    for pass_i in range(3):
        if len(loops) == 0:
            return True
        var mesh = triangulate_compound(loops, FillRule.NonZero)
        if len(mesh.tris) == 0:
            return True
        var any_shifted = False
        for k in range(len(mesh.verts)):
            var vx = mesh.verts[k][0]
            var vy = mesh.verts[k][1]
            var wx = Float32(Float64(vx) + snap_anchor[0])
            var wy = Float32(Float64(vy) + snap_anchor[1])
            if not isfinite(wx) or not isfinite(wy):
                out_verts.clear()
                out_tris.clear()
                return False
            if Float32(Float64(wx) - snap_anchor[0]) != vx or Float32(Float64(wy) - snap_anchor[1]) != vy:
                any_shifted = True
            out_verts.append(F2(wx, wy))
        var any_non_positive = False
        var any_flipped = False
        for ti in range(len(mesh.tris)):
            var t = mesh.tris[ti]
            var a2 = tri_area2_f64(out_verts[base + t.a], out_verts[base + t.b], out_verts[base + t.c])
            if not isfinite(a2) or a2 < 0.0:
                any_flipped = True
                any_non_positive = True
            elif a2 <= 0.0:
                any_non_positive = True
        if not any_non_positive:
            var tris_before = len(out_tris)
            for ti in range(len(mesh.tris)):
                var t = mesh.tris[ti]
                out_tris.append(Tri(t.a + base, t.b + base, t.c + base, t.mask))
            if not any_shifted or positive_tris_are_disjoint(out_verts, out_tris, tris_before):
                return True
            if pass_i == 2:
                out_verts.clear()
                out_tris.clear()
                return False
            out_tris.shrink(tris_before)
        elif pass_i == 2:
            var tris_before = len(out_tris)
            for ti in range(len(mesh.tris)):
                var t = mesh.tris[ti]
                var a2 = tri_area2_f64(out_verts[base + t.a], out_verts[base + t.b], out_verts[base + t.c])
                if isfinite(a2) and a2 > 0.0:
                    out_tris.append(Tri(t.a + base, t.b + base, t.c + base, t.mask))
            if (any_shifted or any_flipped) and not positive_tris_are_disjoint(out_verts, out_tris, tris_before):
                out_verts.clear()
                out_tris.clear()
                return False
            if len(out_tris) == tris_before:
                out_verts.shrink(base)
            return True
        # extract boundary loops from this pass's world mesh (re_world = out_verts[base..])
        var re_world = List[F2]()
        for k in range(base, len(out_verts)):
            re_world.append(out_verts[k])
        extract_snapped_boundary_loops_into(re_world, mesh.tris, snap_anchor, loops)
        out_verts.shrink(base)
    return True


def expand_piece_contours(
    points: List[P2], closed: Bool, dot_dir: P2, hw: Float64, cap: LineCap, join: LineJoin,
    miter_limit: Float64, mut out: List[List[P2]],
):
    expand_piece_contours_capped_into(
        points, closed, dot_dir, hw, cap, cap, False, P2(0.0), P2(0.0), False, P2(0.0), P2(0.0),
        join, miter_limit, out,
    )


def _push_right(
    mut out: List[P2], prev: Int, cur: Int, p: P2, dirs: List[P2], right_n: List[P2], lens: List[Float64],
    hw: Float64, join: LineJoin, miter_limit: Float64,
):
    var cross = dirs[prev][0] * dirs[cur][1] - dirs[prev][1] * dirs[cur][0]
    var dot = dirs[prev][0] * dirs[cur][0] + dirs[prev][1] * dirs[cur][1]
    if cross > GEOM_EPS:
        push_outer_join(out, p, right_n[prev], right_n[cur], dot, hw, join, miter_limit)
    elif cross < -GEOM_EPS:
        push_inner_join(out, p, right_n[prev], right_n[cur], -cross, dot, lens[prev], lens[cur], hw)
    elif dot < 0.0:
        out.append(offset_pt(p, right_n[prev], hw))
        if join == LineJoin.Round:
            push_ccw_arc(out, p, right_n[prev], PI, hw)
        out.append(offset_pt(p, right_n[cur], hw))


def _push_left(
    mut out: List[P2], prev: Int, cur: Int, p: P2, dirs: List[P2], left_n: List[P2], lens: List[Float64],
    hw: Float64, join: LineJoin, miter_limit: Float64,
):
    var cross = dirs[prev][0] * dirs[cur][1] - dirs[prev][1] * dirs[cur][0]
    var dot = dirs[prev][0] * dirs[cur][0] + dirs[prev][1] * dirs[cur][1]
    if cross < -GEOM_EPS:
        push_outer_join(out, p, left_n[cur], left_n[prev], dot, hw, join, miter_limit)
    elif cross > GEOM_EPS:
        push_inner_join(out, p, left_n[cur], left_n[prev], cross, dot, lens[prev], lens[cur], hw)
    elif dot < 0.0:
        out.append(offset_pt(p, left_n[cur], hw))
        out.append(p)
        out.append(offset_pt(p, left_n[prev], hw))


def _ext(n: P2, d: P2, s: Float64, c: LineCap) -> P2:
    if c == LineCap.Square:
        return P2(n[0] + d[0] * s, n[1] + d[1] * s)
    return n


def expand_piece_contours_capped_into(
    points: List[P2], closed: Bool, dot_dir: P2, hw: Float64, start_cap: LineCap, end_cap: LineCap,
    has_start_cut: Bool, start_r: P2, start_l: P2, has_end_cut: Bool, end_r: P2, end_l: P2,
    join: LineJoin, miter_limit: Float64, mut out: List[List[P2]],
):
    if len(points) == 0:
        return
    var clean = List[P2]()
    for i in range(len(points)):
        var p = points[i]
        if len(clean) == 0 or dist2_sq(clean[len(clean) - 1], p) > GEOM_EPS * GEOM_EPS:
            clean.append(p)
    if closed:
        while len(clean) > 1 and dist2_sq(clean[0], clean[len(clean) - 1]) <= GEOM_EPS * GEOM_EPS:
            _ = clean.pop()
    collapse_collinear_vertices(clean, closed)
    if len(clean) == 0:
        return
    if len(clean) == 1:
        expand_dot_into(clean[0], dot_dir, hw, start_cap, out)
        return
    var n_pts = len(clean)
    var m_raw = n_pts if closed else n_pts - 1
    var starts = List[P2]()
    var dirs = List[P2]()
    var left_n = List[P2]()
    var right_n = List[P2]()
    var lens = List[Float64]()
    for i in range(m_raw):
        var a = clean[i]
        var b = clean[(i + 1) % n_pts]
        var l = hypot(b[0] - a[0], b[1] - a[1])
        if l <= GEOM_EPS:
            continue
        var d = P2((b[0] - a[0]) / l, (b[1] - a[1]) / l)
        starts.append(a)
        dirs.append(d)
        left_n.append(P2(-d[1], d[0]))
        right_n.append(P2(d[1], -d[0]))
        lens.append(l)
    var m = len(dirs)
    if m == 0:
        expand_dot_into(clean[0], dot_dir, hw, start_cap, out)
        return

    if closed:
        var right = List[P2]()
        for i in range(m):
            _push_right(right, (i + m - 1) % m, i, starts[i], dirs, right_n, lens, hw, join, miter_limit)
        out.append(right^)
        var left = List[P2]()
        for i in range(m - 1, -1, -1):
            _push_left(left, (i + m - 1) % m, i, starts[i], dirs, left_n, lens, hw, join, miter_limit)
        out.append(left^)
    else:
        var poly = List[P2]()
        var p0 = clean[0]
        var pm = clean[n_pts - 1]
        var last = m - 1
        var r0 = offset_pt(p0, _ext(right_n[0], dirs[0], -1.0, start_cap), hw)
        var l0 = offset_pt(p0, _ext(left_n[0], dirs[0], -1.0, start_cap), hw)
        if has_start_cut:
            r0 = start_r
            l0 = start_l
        var r1 = offset_pt(pm, _ext(right_n[last], dirs[last], 1.0, end_cap), hw)
        var l1 = offset_pt(pm, _ext(left_n[last], dirs[last], 1.0, end_cap), hw)
        if has_end_cut:
            r1 = end_r
            l1 = end_l
        poly.append(r0)
        for i in range(1, m):
            _push_right(poly, i - 1, i, starts[i], dirs, right_n, lens, hw, join, miter_limit)
        poly.append(r1)
        if end_cap == LineCap.Round and not has_end_cut:
            push_ccw_arc(poly, pm, right_n[last], PI, hw)
        poly.append(l1)
        for i in range(m - 1, 0, -1):
            _push_left(poly, i - 1, i, starts[i], dirs, left_n, lens, hw, join, miter_limit)
        poly.append(l0)
        if start_cap == LineCap.Round and not has_start_cut:
            push_ccw_arc(poly, p0, left_n[0], PI, hw)
        out.append(poly^)
