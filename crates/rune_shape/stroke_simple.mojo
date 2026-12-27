# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/simple.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded 2D uniform spatial-grid boundary simplicity verifier for stroke ribbons."""
from std.math import ceil, floor, hypot, inf, isfinite
from rune_shape.stroke_core import P2, F2, Tri, fmin, fmax, clamp64, total_key, sort_order_by_key

comptime EMPTY_LINK: Int = -1
comptime DIRECT_PAIR_MAX_V: Int = 24
comptime TOUCH_EPS: Float64 = 1e-9
comptime MIN_AREA2: Float64 = 1e-12
comptime FOLDBACK_SIN_EPS: Float64 = 1e-6
comptime MAX_CELL_BUCKET: Int = 64
comptime MAX_GRID_COORD: Float64 = 1_000_000_000.0
comptime F64_EPSILON: Float64 = 2.220446049250313e-16
comptime U32_MAX: Int = 4294967295

comptime VISIT_OK: Int = 0
comptime VISIT_CROSSED: Int = 1
comptime VISIT_BUDGET: Int = 2


struct BndSeg(Copyable, ImplicitlyCopyable):
    var min_x: Float64
    var max_x: Float64
    var min_y: Float64
    var max_y: Float64
    var a: P2
    var b: P2
    var contour: Int
    var edge: Int
    var contour_len: Int

    def __init__(
        out self, min_x: Float64, max_x: Float64, min_y: Float64, max_y: Float64, a: P2, b: P2,
        contour: Int, edge: Int, contour_len: Int,
    ):
        self.min_x = min_x
        self.max_x = max_x
        self.min_y = min_y
        self.max_y = max_y
        self.a = a
        self.b = b
        self.contour = contour
        self.edge = edge
        self.contour_len = contour_len


def indexed_area2(verts: List[F2], ring: List[Int], start: Int, n: Int) -> Float64:
    if n < 3:
        return 0.0
    var p0 = verts[ring[start]]
    var ox = Float64(p0[0])
    var oy = Float64(p0[1])
    var total = Float64(0.0)
    for i in range(1, n - 1):
        var a = verts[ring[start + i]]
        var b = verts[ring[start + i + 1]]
        total += (Float64(a[0]) - ox) * (Float64(b[1]) - oy) - (Float64(b[0]) - ox) * (Float64(a[1]) - oy)
    return total


def ring_has_fold_back(verts: List[F2], ring: List[Int], start: Int, n: Int) -> Bool:
    for i in range(n):
        var va = verts[ring[start + i]]
        var vb = verts[ring[start + (0 if i + 1 == n else i + 1)]]
        var vc = verts[ring[start + (i + 2) % n]]
        var v1x = Float64(va[0]) - Float64(vb[0])
        var v1y = Float64(va[1]) - Float64(vb[1])
        var v2x = Float64(vc[0]) - Float64(vb[0])
        var v2y = Float64(vc[1]) - Float64(vb[1])
        var l1 = hypot(v1x, v1y)
        var l2 = hypot(v2x, v2y)
        if l1 <= 1e-12 or l2 <= 1e-12:
            return True
        var dot = v1x * v2x + v1y * v2y
        var cross = abs(v1x * v2y - v1y * v2x)
        if dot > 0.0 and cross <= FOLDBACK_SIN_EPS * l1 * l2:
            return True
    return False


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


def orient2d_sign(p: P2, q: P2, r: P2, seg_len: Float64, local_eps: Float64) -> Int:
    var ax = q[0] - p[0]
    var ay = q[1] - p[1]
    var bx = r[0] - p[0]
    var by = r[1] - p[1]
    var det_left = ax * by
    var det_right = ay * bx
    var det = det_left - det_right
    var err = 16.0 * F64_EPSILON * (abs(det_left) + abs(det_right))
    var tol = err + seg_len * local_eps
    if not isfinite(det) or not isfinite(tol) or abs(det) <= tol:
        return 0
    if det > 0.0:
        return 1
    return -1


def _near(p: P2, a: P2, b: P2, local_eps2: Float64) -> Bool:
    var d2 = point_seg_dist2(p, a, b)
    return not isfinite(d2) or d2 <= local_eps2


def segments_touch_or_cross(a1: P2, b1: P2, a2: P2, b2: P2) -> Bool:
    var d1x = b1[0] - a1[0]
    var d1y = b1[1] - a1[1]
    var d2x = b2[0] - a2[0]
    var d2y = b2[1] - a2[1]
    var l1 = hypot(d1x, d1y)
    var l2 = hypot(d2x, d2y)
    if not isfinite(l1) or not isfinite(l2):
        return True
    var local_eps = clamp64(fmin(l1, l2) * 1e-4, 1e-12, TOUCH_EPS)
    if (
        fmin(a2[0], b2[0]) - fmax(a1[0], b1[0]) > local_eps
        or fmin(a1[0], b1[0]) - fmax(a2[0], b2[0]) > local_eps
        or fmin(a2[1], b2[1]) - fmax(a1[1], b1[1]) > local_eps
        or fmin(a1[1], b1[1]) - fmax(a2[1], b2[1]) > local_eps
    ):
        return False
    if l1 <= 1e-12 or l2 <= 1e-12:
        var le2 = local_eps * local_eps
        return _near(a2, a1, b1, le2) or _near(b2, a1, b1, le2) or _near(a1, a2, b2, le2) or _near(b1, a2, b2, le2)
    var s1 = orient2d_sign(a1, b1, a2, l1, local_eps)
    var s2 = orient2d_sign(a1, b1, b2, l1, local_eps)
    if (s1 > 0 and s2 > 0) or (s1 < 0 and s2 < 0):
        return False
    var s3 = orient2d_sign(a2, b2, a1, l2, local_eps)
    var s4 = orient2d_sign(a2, b2, b1, l2, local_eps)
    if (s3 > 0 and s4 > 0) or (s3 < 0 and s4 < 0):
        return False
    return True


def are_adjacent(a: BndSeg, b: BndSeg) -> Bool:
    return a.contour == b.contour and (
        (a.edge + 1) % a.contour_len == b.edge or (b.edge + 1) % b.contour_len == a.edge
    )


def pair_touches(a: BndSeg, b: BndSeg) -> Bool:
    var apart = (
        a.min_x - b.max_x > TOUCH_EPS
        or b.min_x - a.max_x > TOUCH_EPS
        or a.min_y - b.max_y > TOUCH_EPS
        or b.min_y - a.max_y > TOUCH_EPS
    )
    return not (apart or are_adjacent(a, b)) and segments_touch_or_cross(a.a, a.b, b.a, b.b)


def cell_hash(gx: Int, gy: Int, mask: Int) -> Int:
    var h = UInt32(gx & 0xFFFFFFFF) * UInt32(0x9E3779B1) ^ UInt32(gy & 0xFFFFFFFF) * UInt32(0x85EBCA77)
    return Int((h ^ (h >> 16))) & mask


struct Grid(Copyable):
    var heads: List[Int]
    var e_gx: List[Int]
    var e_gy: List[Int]
    var e_seg: List[Int]
    var e_next: List[Int]
    var mask: Int
    var max_entries: Int
    var max_checks: Int
    var checks: Int

    def __init__(out self, table_len: Int, max_entries: Int, max_checks: Int):
        self.heads = List[Int]()
        self.heads.resize(table_len, EMPTY_LINK)
        self.e_gx = List[Int]()
        self.e_gy = List[Int]()
        self.e_seg = List[Int]()
        self.e_next = List[Int]()
        self.mask = table_len - 1
        self.max_entries = max_entries
        self.max_checks = max_checks
        self.checks = 0

    def visit(mut self, segs: List[BndSeg], i: Int, gx: Int, gy: Int) -> Int:
        if len(self.e_gx) >= self.max_entries:
            return VISIT_BUDGET
        var slot = cell_hash(gx, gy, self.mask)
        var cur = self.heads[slot]
        var bucket_len = 0
        while cur != EMPTY_LINK:
            self.checks += 1
            if self.checks > self.max_checks:
                return VISIT_BUDGET
            if self.e_gx[cur] == gx and self.e_gy[cur] == gy:
                bucket_len += 1
                if bucket_len >= MAX_CELL_BUCKET:
                    return VISIT_BUDGET
                if pair_touches(segs[i], segs[self.e_seg[cur]]):
                    return VISIT_CROSSED
            cur = self.e_next[cur]
        var new_idx = len(self.e_gx)
        self.e_gx.append(gx)
        self.e_gy.append(gy)
        self.e_seg.append(i)
        self.e_next.append(self.heads[slot])
        self.heads[slot] = new_idx
        return VISIT_OK

    def visit_rect(
        mut self, segs: List[BndSeg], i: Int, x0: Int, x1: Int, y0: Int, y1: Int, cells: Int
    ) -> Int:
        var remaining = self.max_entries - len(self.e_gx)
        if cells > remaining:
            return VISIT_BUDGET
        for gy in range(y0, y1 + 1):
            for gx in range(x0, x1 + 1):
                var st = self.visit(segs, i, gx, gy)
                if st != VISIT_OK:
                    return st
        return VISIT_OK


def push_ring_segs(
    verts: List[F2], ring: List[Int], start: Int, n: Int, contour: Int, mut out: List[BndSeg],
    mut bounds: SIMD[DType.float64, 4], mut sums: P2,
):
    for ei in range(n):
        var va = verts[ring[start + ei]]
        var vb = verts[ring[start + (0 if ei + 1 == n else ei + 1)]]
        var a = P2(Float64(va[0]), Float64(va[1]))
        var b = P2(Float64(vb[0]), Float64(vb[1]))
        var min_x = fmin(a[0], b[0])
        var max_x = fmax(a[0], b[0])
        var min_y = fmin(a[1], b[1])
        var max_y = fmax(a[1], b[1])
        bounds[0] = fmin(bounds[0], min_x)
        bounds[1] = fmax(bounds[1], max_x)
        bounds[2] = fmin(bounds[2], min_y)
        bounds[3] = fmax(bounds[3], max_y)
        sums[0] += max_x - min_x
        sums[1] += max_y - min_y
        out.append(BndSeg(min_x, max_x, min_y, max_y, a, b, contour, ei, n))


def _next_pow2(n: Int) -> Int:
    var p = 1
    while p < n:
        p *= 2
    return p


def sweep_1d_is_simple(segs: List[BndSeg], use_y: Bool, max_checks: Int) -> Bool:
    var order = List[Int]()
    var keys = List[Int64]()
    for i in range(len(segs)):
        order.append(i)
        keys.append(total_key(segs[i].min_y if use_y else segs[i].min_x))
    sort_order_by_key(order, keys)
    var checks = 0
    for idx_a in range(len(order)):
        var si = segs[order[idx_a]]
        var hi_a = si.max_y if use_y else si.max_x
        for k in range(idx_a + 1, len(order)):
            var sj = segs[order[k]]
            var lo_b = sj.min_y if use_y else sj.min_x
            if lo_b - hi_a > TOUCH_EPS:
                break
            checks += 1
            if checks > max_checks or pair_touches(si, sj):
                return False
    return True


def _cell(v: Float64, origin: Float64, inv: Float64, eps: Float64) -> Float64:
    return floor((v - origin + eps) * inv)


def segs_are_simple(
    total: Int, bounds: SIMD[DType.float64, 4], sums: P2, segs: List[BndSeg]
) -> Bool:
    if total <= DIRECT_PAIR_MAX_V:
        for i in range(len(segs)):
            for j in range(i + 1, len(segs)):
                if pair_touches(segs[i], segs[j]):
                    return False
        return True

    var min_x = bounds[0]
    var max_x = bounds[1]
    var min_y = bounds[2]
    var max_y = bounds[3]
    var v_f64 = Float64(total)
    var cell_x = fmax(fmax((sums[0] / v_f64) * 1.5, fmax(max_x - min_x, 1e-6) / v_f64), 1e-6)
    var cell_y = fmax(fmax((sums[1] / v_f64) * 1.5, fmax(max_y - min_y, 1e-6) / v_f64), 1e-6)
    var origin = P2(min_x, min_y)
    var size = P2(cell_x, cell_y)
    var inv = P2(1.0 / cell_x, 1.0 / cell_y)

    var table_len = _next_pow2(min(max(total * 4, 64), 1 << 22))
    var max_entries = min(total * 12 + 256, U32_MAX - 1)
    var max_checks = total * 64 + 512
    var grid = Grid(table_len, max_entries, max_checks)
    var status = VISIT_OK
    var done = False
    for i in range(len(segs)):
        if done:
            break
        var si = segs[i]
        var e = TOUCH_EPS
        var c0 = _cell(si.min_x, origin[0], inv[0], -e)
        var c1 = _cell(si.max_x, origin[0], inv[0], e)
        var c2 = _cell(si.min_y, origin[1], inv[1], -e)
        var c3 = _cell(si.max_y, origin[1], inv[1], e)
        if (
            not isfinite(c0) or abs(c0) > MAX_GRID_COORD
            or not isfinite(c1) or abs(c1) > MAX_GRID_COORD
            or not isfinite(c2) or abs(c2) > MAX_GRID_COORD
            or not isfinite(c3) or abs(c3) > MAX_GRID_COORD
        ):
            status = VISIT_BUDGET
            break
        var x0 = Int(c0)
        var x1 = Int(c1)
        var y0 = Int(c2)
        var y1 = Int(c3)
        var nx = x1 - x0 + 1
        var ny = y1 - y0 + 1
        var dx = si.b[0] - si.a[0]
        var dy = si.b[1] - si.a[1]
        var rows = ny <= nx and abs(dy) > 1e-18
        var point = abs(dx) <= 1e-18 and abs(dy) <= 1e-18
        var rect = nx <= 1 or ny <= 1 or nx * ny <= 16 or point
        if rect or not (rows or abs(dx) > 1e-18):
            status = grid.visit_rect(segs, i, x0, x1, y0, y1, nx * ny)
            if status != VISIT_OK:
                break
            continue
        var k = 1 if rows else 0
        var j = 0 if rows else 1
        var lo_k = y0 if rows else x0
        var hi_k = y1 if rows else x1
        var lo_j = x0 if rows else y0
        var hi_j = x1 if rows else y1
        var d_k = dy if rows else dx
        var d_j = dx if rows else dy
        var a_rel = si.a[k] - origin[k]
        var s = lo_k
        while s <= hi_k:
            var slab_lo = Float64(s) * size[k] - TOUCH_EPS
            var slab_hi = Float64(s + 1) * size[k] + TOUCH_EPS
            var t0 = clamp64((slab_lo - a_rel) / d_k, 0.0, 1.0)
            var t1 = clamp64((slab_hi - a_rel) / d_k, 0.0, 1.0)
            var pa = si.a[j] + d_j * t0
            var pb = si.a[j] + d_j * t1
            var p0 = max(Int(_cell(fmin(pa, pb), origin[j], inv[j], -TOUCH_EPS)), lo_j)
            var p1 = min(Int(_cell(fmax(pa, pb), origin[j], inv[j], TOUCH_EPS)), hi_j)
            var p = p0
            while p <= p1:
                var gx = s if not rows else p
                var gy = p if not rows else s
                status = grid.visit(segs, i, gx, gy)
                if status != VISIT_OK:
                    done = True
                    break
                p += 1
            if done:
                break
            s += 1

    if status == VISIT_OK:
        return True
    if status == VISIT_CROSSED:
        return False
    var use_y = sums[1] * fmax(max_x - min_x, 1e-6) < sums[0] * fmax(max_y - min_y, 1e-6)
    var sweep_checks = total * 128 + 1024
    return sweep_1d_is_simple(segs, use_y, sweep_checks)


def boundary_is_simple(verts: List[F2], bnd_a: List[Int], bnd_b: List[Int]) -> Bool:
    var total = len(bnd_a) + len(bnd_b)
    if len(bnd_a) < 3 or (len(bnd_b) > 0 and len(bnd_b) < 3) or total >= U32_MAX:
        return False
    var area_a = indexed_area2(verts, bnd_a, 0, len(bnd_a))
    var areas_ok: Bool
    if len(bnd_b) == 0:
        areas_ok = area_a > MIN_AREA2
    else:
        var area_b = indexed_area2(verts, bnd_b, 0, len(bnd_b))
        areas_ok = (
            isfinite(area_b)
            and area_a * area_b < 0.0
            and abs(area_a) > MIN_AREA2
            and abs(area_b) > MIN_AREA2
            and area_a + area_b > MIN_AREA2
        )
    if not isfinite(area_a) or not areas_ok:
        return False
    if len(bnd_a) > 0 and ring_has_fold_back(verts, bnd_a, 0, len(bnd_a)):
        return False
    if len(bnd_b) > 0 and ring_has_fold_back(verts, bnd_b, 0, len(bnd_b)):
        return False
    var segs = List[BndSeg]()
    var bounds = SIMD[DType.float64, 4](inf[DType.float64](), -inf[DType.float64](), inf[DType.float64](), -inf[DType.float64]())
    var sums = P2(0.0, 0.0)
    push_ring_segs(verts, bnd_a, 0, len(bnd_a), 0, segs, bounds, sums)
    if len(bnd_b) > 0:
        push_ring_segs(verts, bnd_b, 0, len(bnd_b), 1, segs, bounds, sums)
    return segs_are_simple(total, bounds, sums, segs)


def traced_aa_boundary_is_simple(verts: List[F2], tris: List[Tri]) -> Bool:
    var v_count = len(verts)
    var next_v = List[Int]()
    next_v.resize(v_count, -1)
    var in_seen = List[Bool]()
    in_seen.resize(v_count, False)
    var aa_edge_count = 0
    for ti in range(len(tris)):
        var t = tris[ti]
        if t.mask == 0:
            continue
        for k in range(3):
            var bit = UInt32(1) << UInt32(k)
            if (t.mask & bit) != 0:
                var u = t.a
                var v = t.b
                if k == 1:
                    u = t.b
                    v = t.c
                elif k == 2:
                    u = t.c
                    v = t.a
                if u == v or next_v[u] != -1 or in_seen[v]:
                    return False
                next_v[u] = v
                in_seen[v] = True
                aa_edge_count += 1
    if aa_edge_count < 3:
        return False
    var visited = List[Bool]()
    visited.resize(v_count, False)
    var rings = List[Int]()
    var range_start = List[Int]()
    var range_len = List[Int]()
    var consumed = 0
    for start in range(v_count):
        if next_v[start] == -1 or visited[start]:
            continue
        var r_start = len(rings)
        var cur = start
        while True:
            if visited[cur]:
                return False
            visited[cur] = True
            rings.append(cur)
            consumed += 1
            var nxt = next_v[cur]
            if nxt == -1:
                return False
            if nxt == start:
                break
            cur = nxt
        var r_len = len(rings) - r_start
        if r_len < 3:
            return False
        range_start.append(r_start)
        range_len.append(r_len)
    if consumed != aa_edge_count or len(range_start) == 0:
        return False

    if len(range_start) > 65535:
        return False
    var total = 0
    var outer_count = 0
    var total_area = Float64(0.0)
    for ri in range(len(range_start)):
        var start = range_start[ri]
        var ln = range_len[ri]
        if ln < 3:
            return False
        total += ln
        if total >= U32_MAX:
            return False
        var area = indexed_area2(verts, rings, start, ln)
        if not isfinite(area) or abs(area) <= MIN_AREA2 or ring_has_fold_back(verts, rings, start, ln):
            return False
        if area > 0.0:
            outer_count += 1
        total_area += area
    if outer_count != 1 or not isfinite(total_area) or total_area <= MIN_AREA2:
        return False
    var segs = List[BndSeg]()
    var bounds = SIMD[DType.float64, 4](inf[DType.float64](), -inf[DType.float64](), inf[DType.float64](), -inf[DType.float64]())
    var sums = P2(0.0, 0.0)
    for ri in range(len(range_start)):
        push_ring_segs(verts, rings, range_start[ri], range_len[ri], ri, segs, bounds, sums)
    return segs_are_simple(total, bounds, sums, segs)
