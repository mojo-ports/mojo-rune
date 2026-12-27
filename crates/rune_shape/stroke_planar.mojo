# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/planar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Planar arrangement for self-intersecting and overlapping compound shape contours."""
from std.math import atan2, floor, hypot, isfinite
from rune_alloc.alloc_sort import Sortable, small_sort_unstable_erased
from rune_shape.stroke_core import (
    P2, FillRule, Key2, f64_to_int, fmin, fmax, clamp64, total_key, sort_order_by_key,
)

comptime FLOAT64_MAX: Float64 = 1.7976931348623157e308


struct Range(Copyable, ImplicitlyCopyable):
    var lo: Int
    var hi: Int

    def __init__(out self, lo: Int, hi: Int):
        self.lo = lo
        self.hi = hi

    def len(self) -> Int:
        return self.hi - self.lo


struct FlatLoops(Copyable):
    var vertices: List[P2]
    var indices: List[Int]
    var outer_ranges: List[Range]
    var hole_ranges: List[Range]

    def __init__(out self):
        self.vertices = List[P2]()
        self.indices = List[Int]()
        self.outer_ranges = List[Range]()
        self.hole_ranges = List[Range]()

    def clear(mut self):
        self.vertices.clear()
        self.indices.clear()
        self.outer_ranges.clear()
        self.hole_ranges.clear()


def cross2(a: P2, b: P2, c: P2) -> Float64:
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def signed_area2(pts: List[P2], start: Int, n: Int) -> Float64:
    """Twice the signed area of pts[start..start+n] closed polygon (sequential f64 sum)."""
    if n < 3:
        return 0.0
    var total = Float64(0.0)
    for i in range(n):
        var a = pts[start + i]
        var b = pts[start + (i + 1) % n]
        total += a[0] * b[1] - b[0] * a[1]
    return total


def loop_area2(verts: List[P2], ring: List[Int], start: Int, n: Int) -> Float64:
    if n < 3:
        return 0.0
    var total = Float64(0.0)
    for i in range(n):
        var a = verts[ring[start + i]]
        var b = verts[ring[start + (i + 1) % n]]
        total += a[0] * b[1] - b[0] * a[1]
    return total


def is_filled(wn: Int, rule: FillRule) -> Bool:
    if rule == FillRule.NonZero:
        return wn != 0
    return (wn & 1) != 0


def winding_number(pts: List[P2], start: Int, n: Int, q: P2) -> Int:
    var wn = 0
    for i in range(n):
        var a = pts[start + i]
        var b = pts[start + (i + 1) % n]
        if a[1] <= q[1]:
            if b[1] > q[1] and cross2(a, b, q) > 0.0:
                wn += 1
        elif b[1] <= q[1] and cross2(a, b, q) < 0.0:
            wn -= 1
    return wn


def winding_number_indexed(verts: List[P2], ring: List[Int], start: Int, n: Int, q: P2) -> Int:
    var wn = 0
    for i in range(n):
        var a = verts[ring[start + i]]
        var b = verts[ring[start + (i + 1) % n]]
        if a[1] <= q[1]:
            if b[1] > q[1] and cross2(a, b, q) > 0.0:
                wn += 1
        elif b[1] <= q[1] and cross2(a, b, q) < 0.0:
            wn -= 1
    return wn


struct Seg(Copyable, ImplicitlyCopyable):
    var a: P2
    var b: P2
    var min_x: Float64
    var max_x: Float64
    var min_y: Float64
    var max_y: Float64
    var contour: Int
    var edge: Int
    var contour_len: Int

    def __init__(
        out self, a: P2, b: P2, min_x: Float64, max_x: Float64, min_y: Float64, max_y: Float64,
        contour: Int, edge: Int, contour_len: Int,
    ):
        self.a = a
        self.b = b
        self.min_x = min_x
        self.max_x = max_x
        self.min_y = min_y
        self.max_y = max_y
        self.contour = contour
        self.edge = edge
        self.contour_len = contour_len


def build_segs_sorted(pts: List[P2], ranges: List[Range], mut segs: List[Seg], mut order: List[Int]):
    segs.clear()
    for ci in range(len(ranges)):
        var r = ranges[ci]
        var n = r.len()
        for ei in range(n):
            var a = pts[r.lo + ei]
            var b = pts[r.lo + (ei + 1) % n]
            segs.append(Seg(
                a, b, fmin(a[0], b[0]), fmax(a[0], b[0]), fmin(a[1], b[1]), fmax(a[1], b[1]), ci, ei, n,
            ))
    order.clear()
    var keys = List[Int64]()
    for i in range(len(segs)):
        order.append(i)
        keys.append(total_key(segs[i].min_x))
    sort_order_by_key(order, keys)


def scale_eps(pts: List[P2]) -> Float64:
    var x0 = FLOAT64_MAX
    var y0 = FLOAT64_MAX
    var x1 = -FLOAT64_MAX
    var y1 = -FLOAT64_MAX
    for i in range(len(pts)):
        x0 = fmin(x0, pts[i][0])
        y0 = fmin(y0, pts[i][1])
        x1 = fmax(x1, pts[i][0])
        y1 = fmax(y1, pts[i][1])
    return fmax(fmax(x1 - x0, y1 - y0), 1.0) * 1e-6


def point_seg_dist2(p: P2, a: P2, b: P2) -> Float64:
    var abx = b[0] - a[0]
    var aby = b[1] - a[1]
    var apx = p[0] - a[0]
    var apy = p[1] - a[1]
    var len2 = abx * abx + aby * aby
    if len2 == 0.0:
        return apx * apx + apy * apy
    var t = clamp64((apx * abx + apy * aby) / len2, 0.0, 1.0)
    var px = a[0] + abx * t
    var py = a[1] + aby * t
    var dx = p[0] - px
    var dy = p[1] - py
    return dx * dx + dy * dy


def segments_touch_or_cross(a1: P2, b1: P2, a2: P2, b2: P2, eps: Float64) -> Bool:
    var d1x = b1[0] - a1[0]
    var d1y = b1[1] - a1[1]
    var d2x = b2[0] - a2[0]
    var d2y = b2[1] - a2[1]
    var l1 = hypot(d1x, d1y)
    var l2 = hypot(d2x, d2y)
    if l1 <= eps or l2 <= eps:
        return True
    var denom = d1x * d2y - d1y * d2x
    if abs(denom) > 1e-12 * l1 * l2:
        var diffx = a2[0] - a1[0]
        var diffy = a2[1] - a1[1]
        var t1 = (diffx * d2y - diffy * d2x) / denom
        var t2 = (diffx * d1y - diffy * d1x) / denom
        var dt1 = eps / l1
        var dt2 = eps / l2
        if t1 >= -dt1 and t1 <= 1.0 + dt1 and t2 >= -dt2 and t2 <= 1.0 + dt2:
            return True
    return (
        point_seg_dist2(a2, a1, b1) <= eps * eps
        or point_seg_dist2(b2, a1, b1) <= eps * eps
        or point_seg_dist2(a1, a2, b2) <= eps * eps
        or point_seg_dist2(b1, a2, b2) <= eps * eps
    )


def adjacent_fold_back(s1: Seg, s2: Seg, eps: Float64) -> Bool:
    var shared: P2
    var other1: P2
    var other2: P2
    if (s1.edge + 1) % s1.contour_len == s2.edge:
        shared = s1.b
        other1 = s1.a
        other2 = s2.b
    else:
        shared = s2.b
        other1 = s2.a
        other2 = s1.b
    var v1x = other1[0] - shared[0]
    var v1y = other1[1] - shared[1]
    var v2x = other2[0] - shared[0]
    var v2y = other2[1] - shared[1]
    var l1 = hypot(v1x, v1y)
    var l2 = hypot(v2x, v2y)
    if l1 <= eps or l2 <= eps:
        return True
    var dot = v1x * v2x + v1y * v2y
    var cross = abs(v1x * v2y - v1y * v2x)
    return dot > 0.0 and cross <= eps * fmax(l1, l2)


def has_intersections_or_touches(pts: List[P2], ranges: List[Range], eps: Float64) -> Bool:
    if len(ranges) == 0:
        return False
    var segs = List[Seg]()
    var order = List[Int]()
    build_segs_sorted(pts, ranges, segs, order)
    for idx_a in range(len(order)):
        var si = segs[order[idx_a]]
        for k in range(idx_a + 1, len(order)):
            var sj = segs[order[k]]
            if sj.min_x > si.max_x + eps:
                break
            if sj.min_y > si.max_y + eps or si.min_y > sj.max_y + eps:
                continue
            if si.contour == sj.contour:
                var n = si.contour_len
                var adj = (si.edge + 1) % n == sj.edge or (sj.edge + 1) % n == si.edge
                if adj:
                    if adjacent_fold_back(si, sj, eps):
                        return True
                    continue
            if segments_touch_or_cross(si.a, si.b, sj.a, sj.b, eps):
                return True
    return False


struct VertexPool:
    var verts: List[P2]
    var next: List[Int]
    var grid: Dict[Key2, Int]
    var cell: Float64
    var eps2: Float64

    def __init__(out self, eps: Float64):
        self.verts = List[P2]()
        self.next = List[Int]()
        self.grid = Dict[Key2, Int]()
        self.cell = fmax(eps * 2.0, 1e-12)
        self.eps2 = eps * eps

    def intern(mut self, p: P2) -> Int:
        var gx = f64_to_int(floor(p[0] / self.cell))
        var gy = f64_to_int(floor(p[1] / self.cell))
        var best = -1
        var best_d = 0.0
        for dx in range(-1, 2):
            for dy in range(-1, 2):
                var cur = -1
                var found = self.grid.get(Key2(gx + dx, gy + dy))
                if found:
                    cur = found.value()
                while cur != -1:
                    var q = self.verts[cur]
                    var rx = p[0] - q[0]
                    var ry = p[1] - q[1]
                    var d2 = rx * rx + ry * ry
                    if d2 <= self.eps2 and (best == -1 or d2 < best_d):
                        best = cur
                        best_d = d2
                    cur = self.next[cur]
        if best != -1:
            return best
        var idx = len(self.verts)
        self.verts.append(p)
        var prev = -1
        var old = self.grid.get(Key2(gx, gy))
        if old:
            prev = old.value()
        self.grid[Key2(gx, gy)] = idx
        self.next.append(prev)
        return idx


struct SweepEdge(Copyable, ImplicitlyCopyable):
    var idx: Int
    var y_lo: Float64
    var y_hi: Float64
    var x_max: Float64
    var ea: P2
    var eb: P2
    var ek: Int

    def __init__(out self, idx: Int, y_lo: Float64, y_hi: Float64, x_max: Float64, ea: P2, eb: P2, ek: Int):
        self.idx = idx
        self.y_lo = y_lo
        self.y_hi = y_hi
        self.x_max = x_max
        self.ea = ea
        self.eb = eb
        self.ek = ek


struct QuerySort(Sortable):
    """Exact upstream `small_sort_unstable_by` over (y, idx) queries, comparing y only."""
    var ys: List[Float64]
    var idx: List[Int]

    def __init__(out self):
        self.ys = List[Float64]()
        self.idx = List[Int]()

    def lt(mut self, a: Int, b: Int) -> Bool:
        return total_key(self.ys[a]) < total_key(self.ys[b])

    def swap(mut self, a: Int, b: Int):
        var ty = self.ys[a]
        self.ys[a] = self.ys[b]
        self.ys[b] = ty
        var ti = self.idx[a]
        self.idx[a] = self.idx[b]
        self.idx[b] = ti


def _add_directed_edge(mut map: Dict[Key2, Int], u: Int, v: Int):
    if u < v:
        var k = Key2(u, v)
        var cur = map.get(k)
        map[k] = (cur.value() if cur else 0) + 1
    else:
        var k = Key2(v, u)
        var cur = map.get(k)
        map[k] = (cur.value() if cur else 0) - 1


def extract_boundary_loops_into(
    pts: List[P2], ranges: List[Range], rule: FillRule, eps: Float64, mut out: FlatLoops
):
    out.clear()
    if len(ranges) == 0:
        return
    var segs = List[Seg]()
    var order = List[Int]()
    build_segs_sorted(pts, ranges, segs, order)
    var split_seg = List[Int]()
    var split_t = List[Float64]()

    for idx_a in range(len(order)):
        var i = order[idx_a]
        var si = segs[i]
        var d1x = si.b[0] - si.a[0]
        var d1y = si.b[1] - si.a[1]
        var l1 = hypot(d1x, d1y)
        if l1 <= eps:
            continue
        var dt1 = fmin(eps / l1, 0.49)
        for k in range(idx_a + 1, len(order)):
            var j = order[k]
            var sj = segs[j]
            if sj.min_x > si.max_x + eps:
                break
            if sj.min_y > si.max_y + eps or si.min_y > sj.max_y + eps:
                continue
            var d2x = sj.b[0] - sj.a[0]
            var d2y = sj.b[1] - sj.a[1]
            var l2 = hypot(d2x, d2y)
            if l2 <= eps:
                continue
            var dt2 = fmin(eps / l2, 0.49)
            var denom = d1x * d2y - d1y * d2x
            if abs(denom) > 1e-12 * l1 * l2:
                var diffx = sj.a[0] - si.a[0]
                var diffy = sj.a[1] - si.a[1]
                var t1 = (diffx * d2y - diffy * d2x) / denom
                var t2 = (diffx * d1y - diffy * d1x) / denom
                if t1 >= -dt1 and t1 <= 1.0 + dt1 and t2 >= -dt2 and t2 <= 1.0 + dt2:
                    if t1 > dt1 and t1 < 1.0 - dt1:
                        split_seg.append(i)
                        split_t.append(t1)
                    if t2 > dt2 and t2 < 1.0 - dt2:
                        split_seg.append(j)
                        split_t.append(t2)
            else:
                for pi in range(2):
                    var p = sj.a if pi == 0 else sj.b
                    if point_seg_dist2(p, si.a, si.b) <= eps * eps:
                        var t = ((p[0] - si.a[0]) * d1x + (p[1] - si.a[1]) * d1y) / (l1 * l1)
                        if t > dt1 and t < 1.0 - dt1:
                            split_seg.append(i)
                            split_t.append(t)
                for pi in range(2):
                    var p = si.a if pi == 0 else si.b
                    if point_seg_dist2(p, sj.a, sj.b) <= eps * eps:
                        var t = ((p[0] - sj.a[0]) * d2x + (p[1] - sj.a[1]) * d2y) / (l2 * l2)
                        if t > dt2 and t < 1.0 - dt2:
                            split_seg.append(j)
                            split_t.append(t)

    # Sort splits by (segment, t); equal pairs are indistinguishable.
    var sorder = List[Int]()
    for i in range(len(split_seg)):
        sorder.append(i)
    _sort_splits(sorder, split_seg, split_t)

    # Step 2: subdivide segments, snap vertices, aggregate edge multiplicities.
    var pool = VertexPool(eps)
    var edge_mult = Dict[Key2, Int]()
    var split_cursor = 0
    for i in range(len(segs)):
        var seg = segs[i]
        while split_cursor < len(sorder) and split_seg[sorder[split_cursor]] < i:
            split_cursor += 1
        var split_start = split_cursor
        while split_cursor < len(sorder) and split_seg[sorder[split_cursor]] == i:
            split_cursor += 1
        var length = hypot(seg.b[0] - seg.a[0], seg.b[1] - seg.a[1])
        if length <= eps:
            continue
        var dt = fmin(eps / length, 0.49)
        var prev_t = Float64(0.0)
        var prev_v = pool.intern(seg.a)
        for sidx in range(split_start, split_cursor):
            var t = split_t[sorder[sidx]]
            if t <= prev_t + dt or t >= 1.0 - dt:
                continue
            var p = P2(
                seg.a[0] + (seg.b[0] - seg.a[0]) * t,
                seg.a[1] + (seg.b[1] - seg.a[1]) * t,
            )
            var v = pool.intern(p)
            if v != prev_v:
                _add_directed_edge(edge_mult, prev_v, v)
                prev_v = v
                prev_t = t
        var end_v = pool.intern(seg.b)
        if end_v != prev_v:
            _add_directed_edge(edge_mult, prev_v, end_v)

    var e_u = List[Int]()
    var e_v = List[Int]()
    var e_k = List[Int]()
    var e_key = List[Int64]()
    for item in edge_mult.items():
        if item.value != 0:
            e_u.append(item.key.a)
            e_v.append(item.key.b)
            e_k.append(item.value)
            e_key.append(Int64(item.key.a) * 4294967296 + Int64(item.key.b))
    var eorder = List[Int]()
    for i in range(len(e_u)):
        eorder.append(i)
    sort_order_by_key(eorder, e_key)
    var eu = List[Int]()
    var ev = List[Int]()
    var ek = List[Int]()
    for i in range(len(eorder)):
        eu.append(e_u[eorder[i]])
        ev.append(e_v[eorder[i]])
        ek.append(e_k[eorder[i]])
    if len(eu) == 0:
        return

    # Step 3: midpoint winding numbers via Y-sweep.
    var verts = pool.verts.copy()
    var sweep = List[SweepEdge]()
    var q = QuerySort()
    for idx in range(len(eu)):
        var a = verts[eu[idx]]
        var b = verts[ev[idx]]
        q.ys.append((a[1] + b[1]) * 0.5)
        q.idx.append(idx)
        if a[1] != b[1]:
            sweep.append(SweepEdge(idx, fmin(a[1], b[1]), fmax(a[1], b[1]), fmax(a[0], b[0]), a, b, ek[idx]))
    var sw_order = List[Int]()
    var sw_keys = List[Int64]()
    for i in range(len(sweep)):
        sw_order.append(i)
        sw_keys.append(total_key(sweep[i].y_lo))
    sort_order_by_key(sw_order, sw_keys)
    var sweep_sorted = List[SweepEdge]()
    for i in range(len(sw_order)):
        sweep_sorted.append(sweep[sw_order[i]])
    small_sort_unstable_erased(len(q.ys), q)

    var active = List[SweepEdge]()
    var dir_u = List[Int]()
    var dir_v = List[Int]()
    var next_add = 0
    for qi in range(len(q.ys)):
        var my = q.ys[qi]
        var idx = q.idx[qi]
        while next_add < len(sweep_sorted) and sweep_sorted[next_add].y_lo <= my:
            var se = sweep_sorted[next_add]
            next_add += 1
            if se.y_hi > my:
                active.append(se)
        var kept = List[SweepEdge]()
        for ai in range(len(active)):
            if active[ai].y_hi > my:
                kept.append(active[ai])
        active = kept^

        var u = eu[idx]
        var v = ev[idx]
        var k = ek[idx]
        var a = verts[u]
        var b = verts[v]
        var m = P2((a[0] + b[0]) * 0.5, my)
        var w_other = 0
        for ai in range(len(active)):
            var se = active[ai]
            if se.idx == idx or se.x_max < m[0]:
                continue
            if se.ea[1] <= my:
                if cross2(se.ea, se.eb, m) > 0.0:
                    w_other += se.ek
            elif cross2(se.ea, se.eb, m) < 0.0:
                w_other -= se.ek
        var w_left: Int
        var w_right: Int
        if a[1] == b[1]:
            if a[0] < b[0]:
                w_left = w_other
                w_right = w_other - k
            else:
                w_left = w_other + k
                w_right = w_other
        elif a[1] < b[1]:
            w_left = w_other + k
            w_right = w_other
        else:
            w_left = w_other
            w_right = w_other - k
        var fl = is_filled(w_left, rule)
        var fr = is_filled(w_right, rule)
        if fl and not fr:
            dir_u.append(u)
            dir_v.append(v)
        elif not fl and fr:
            dir_u.append(v)
            dir_v.append(u)

    if len(dir_u) == 0:
        return
    for i in range(len(verts)):
        out.vertices.append(verts[i])
    _trace_cycles(eps * eps, dir_u, dir_v, out)


def _sort_splits(mut order: List[Int], seg: List[Int], t: List[Float64]):
    var n = len(order)
    if n < 2:
        return
    var src = order.copy()
    var dst = List[Int]()
    dst.resize(n, 0)
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var l = i
            var r = mid
            var k = i
            while l < mid and r < hi:
                var a = src[l]
                var b = src[r]
                var take_r = seg[b] < seg[a] or (seg[b] == seg[a] and total_key(t[b]) < total_key(t[a]))
                if take_r:
                    dst[k] = b
                    r += 1
                else:
                    dst[k] = a
                    l += 1
                k += 1
            while l < mid:
                dst[k] = src[l]
                l += 1
                k += 1
            while r < hi:
                dst[k] = src[r]
                r += 1
                k += 1
            i += 2 * width
        var tmp = src^
        src = dst^
        dst = tmp^
        width *= 2
    order = src^


def _entry_less(
    a: Int, b: Int, ang: List[Float64], is_out: List[Bool], eidx: List[Int]
) -> Bool:
    # descending angle, then is_out (false < true), then edge index
    var ka = total_key(ang[a])
    var kb = total_key(ang[b])
    if kb != ka:
        return kb < ka
    if is_out[a] != is_out[b]:
        return not is_out[a]
    return eidx[a] < eidx[b]


def _trace_cycles(min_area2: Float64, dir_u: List[Int], dir_v: List[Int], mut out: FlatLoops):
    var e_count = len(dir_u)
    var v_count = len(out.vertices)
    var deg = List[Int]()
    deg.resize(v_count, 0)
    for i in range(e_count):
        deg[dir_u[i]] += 1
        deg[dir_v[i]] += 1
    var offs = List[Int]()
    var total = 0
    for i in range(v_count):
        offs.append(total)
        total += deg[i]
    offs.append(total)
    var cursor = List[Int]()
    for i in range(v_count):
        cursor.append(offs[i])
    var ent_out = List[Bool]()
    var ent_e = List[Int]()
    var ent_ang = List[Float64]()
    ent_out.resize(total, False)
    ent_e.resize(total, 0)
    ent_ang.resize(total, 0.0)
    for ei in range(e_count):
        var u = dir_u[ei]
        var v = dir_v[ei]
        var pu = out.vertices[u]
        var pv = out.vertices[v]
        var ang_in = atan2(pu[1] - pv[1], pu[0] - pv[0])
        var iv = cursor[v]
        ent_out[iv] = False
        ent_e[iv] = ei
        ent_ang[iv] = ang_in
        cursor[v] += 1
        var ang_out = atan2(pv[1] - pu[1], pv[0] - pu[0])
        var iu = cursor[u]
        ent_out[iu] = True
        ent_e[iu] = ei
        ent_ang[iu] = ang_out
        cursor[u] += 1

    var next_edge = List[Int]()
    next_edge.resize(e_count, -1)
    for v in range(v_count):
        var start = offs[v]
        var end = offs[v + 1]
        var cnt = end - start
        if cnt == 0:
            continue
        if cnt == 2:
            var in_e = -1
            var out_e = -1
            if not ent_out[start] and ent_out[start + 1]:
                in_e = ent_e[start]
                out_e = ent_e[start + 1]
            elif ent_out[start] and not ent_out[start + 1]:
                in_e = ent_e[start + 1]
                out_e = ent_e[start]
            if in_e != -1 and out_e != -1:
                next_edge[in_e] = out_e
            continue
        var ids = List[Int]()
        for i in range(start, end):
            ids.append(i)
        # insertion sort is exact here because the comparator is a strict total order
        for i in range(1, len(ids)):
            var x = ids[i]
            var j = i
            while j > 0 and _entry_less(x, ids[j - 1], ent_ang, ent_out, ent_e):
                ids[j] = ids[j - 1]
                j -= 1
            ids[j] = x
        var taken = List[Bool]()
        taken.resize(cnt, False)
        for idx in range(cnt):
            if ent_out[ids[idx]]:
                continue
            var in_e = ent_e[ids[idx]]
            for step in range(1, cnt):
                var pos = (idx + step) % cnt
                var cand = ids[pos]
                if ent_out[cand] and not taken[pos]:
                    taken[pos] = True
                    next_edge[in_e] = ent_e[cand]
                    break

    var visited = List[Bool]()
    visited.resize(e_count, False)
    for start in range(e_count):
        if visited[start]:
            continue
        var cycle = List[Int]()
        var cur = start
        var closed = False
        while not visited[cur]:
            visited[cur] = True
            cycle.append(dir_u[cur])
            var nxt = next_edge[cur]
            if nxt == -1:
                break
            if nxt == start:
                closed = True
                break
            cur = nxt
        if closed and len(cycle) >= 3:
            var area2 = loop_area2(out.vertices, cycle, 0, len(cycle))
            var is_outer = area2 > min_area2
            if not is_outer and not (area2 < -min_area2):
                continue
            var lo = len(out.indices)
            for i in range(len(cycle)):
                out.indices.append(cycle[i])
            if is_outer:
                out.outer_ranges.append(Range(lo, len(out.indices)))
            else:
                out.hole_ranges.append(Range(lo, len(out.indices)))
