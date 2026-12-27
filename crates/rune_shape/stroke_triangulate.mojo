# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/triangulate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# (also crates/rune-shape/src/triangulate/{bvh,ring,fallback}.rs)
"""Polygon triangulation for simple and compound fills (ear clipping, hole bridging, BVH rings).

Deviations: thread-local scratch pools are not ported; the usize fallback for rings with at least
u32::MAX vertices is not ported (unreachable in memory).
"""
from std.math import isfinite, isnan, hypot, inf
from std.memory import bitcast
from rune_shape.stroke_core import (
    P2, F2, Tri, FillRule, Key2, fmin, fmax, clamp64, total_key, sort_order_by_key,
)
from rune_shape.stroke_planar import (
    Range, FlatLoops, cross2, signed_area2, loop_area2, is_filled, winding_number,
    winding_number_indexed, scale_eps, has_intersections_or_touches, extract_boundary_loops_into,
)

comptime B4 = SIMD[DType.float64, 4]
comptime MAX_FAST_COORD: Float32 = 1e14
comptime X_INDEX_MIN_N: Int = 20
comptime REMOVED: Int = 4294967295
comptime NO_HOLE: Int = -1
comptime BVH_MIN_RING: Int = 32
comptime MAX_BVH_RING: Int = 1 << 30
comptime NO_WATCHER: Int = -1
comptime EMPTY_ITEM: Int = -1
comptime F64_EPSILON: Float64 = 2.220446049250313e-16
comptime F32_EPSILON: Float32 = 1.1920929e-07


def _inf() -> Float64:
    return inf[DType.float64]()


def next_up64(x: Float64) -> Float64:
    if isnan(x) or x == _inf():
        return x
    if x == 0.0:
        return bitcast[DType.float64](UInt64(1))
    var b = bitcast[DType.uint64](x)
    if x > 0.0:
        return bitcast[DType.float64](b + 1)
    return bitcast[DType.float64](b - 1)


def next_down64(x: Float64) -> Float64:
    if isnan(x) or x == -_inf():
        return x
    if x == 0.0:
        return -bitcast[DType.float64](UInt64(1))
    var b = bitcast[DType.uint64](x)
    if x > 0.0:
        return bitcast[DType.float64](b - 1)
    return bitcast[DType.float64](b + 1)


def dist2(a: P2, b: P2) -> Float64:
    var dx = a[0] - b[0]
    var dy = a[1] - b[1]
    return dx * dx + dy * dy


# ---------------------------------------------------------------- FlatBvh


def _empty_aabb() -> B4:
    return B4(_inf(), -_inf(), _inf(), -_inf())


def _full_aabb() -> B4:
    return B4(-_inf(), _inf(), -_inf(), _inf())


def overlaps(a: B4, b: B4) -> Bool:
    return (
        a[0] <= a[1] and b[0] <= b[1] and a[2] <= a[3] and b[2] <= b[3]
        and a[0] <= b[1] and b[0] <= a[1] and a[2] <= b[3] and b[2] <= a[3]
    )


def union_box(a: B4, b: B4) -> B4:
    return B4(fmin(a[0], b[0]), fmax(a[1], b[1]), fmin(a[2], b[2]), fmax(a[3], b[3]))


def quantize_morton(v: Float64, lo: Float64, span: Float64) -> UInt32:
    if span <= 0.0 or not isfinite(span):
        return 0
    var t = clamp64((v - lo) / span, 0.0, 1.0)
    if isfinite(t):
        return UInt32(t * Float64(4294967295))
    return 0


def spread_u32(v: UInt32) -> UInt64:
    var x = UInt64(v)
    x = (x | (x << 16)) & 0x0000FFFF0000FFFF
    x = (x | (x << 8)) & 0x00FF00FF00FF00FF
    x = (x | (x << 4)) & 0x0F0F0F0F0F0F0F0F
    x = (x | (x << 2)) & 0x3333333333333333
    return (x | (x << 1)) & 0x5555555555555555


struct FlatBvh(Copyable):
    var cap: Int
    var boxes: List[B4]
    var leaf_of: List[Int]
    var leaf_to_item: List[Int]

    def __init__(out self):
        self.cap = 0
        self.boxes = List[B4]()
        self.leaf_of = List[Int]()
        self.leaf_to_item = List[Int]()

    def rebuild_into(mut self, item_boxes: List[B4]):
        self.boxes.clear()
        self.leaf_of.clear()
        self.leaf_to_item.clear()
        var m = len(item_boxes)
        var cap = 1
        while cap < m:
            cap *= 2
        self.cap = cap
        self.boxes.resize(cap * 2, _empty_aabb())
        self.leaf_to_item.resize(cap, EMPTY_ITEM)
        if m == 0:
            return
        var min_x = _inf()
        var max_x = -_inf()
        var min_y = _inf()
        var max_y = -_inf()
        for i in range(m):
            var bb = item_boxes[i]
            if bb[0] <= bb[1] and bb[2] <= bb[3]:
                var cx = bb[0] + 0.5 * (bb[1] - bb[0])
                var cy = bb[2] + 0.5 * (bb[3] - bb[2])
                min_x = fmin(min_x, cx)
                max_x = fmax(max_x, cx)
                min_y = fmin(min_y, cy)
                max_y = fmax(max_y, cy)
        var span_x = max_x - min_x
        var span_y = max_y - min_y
        var codes = List[UInt64]()
        for i in range(m):
            var bb = item_boxes[i]
            var code = UInt64(0)
            if bb[0] <= bb[1] and bb[2] <= bb[3]:
                var nx = quantize_morton(bb[0] + 0.5 * (bb[1] - bb[0]), min_x, span_x)
                var ny = quantize_morton(bb[2] + 0.5 * (bb[3] - bb[2]), min_y, span_y)
                code = spread_u32(nx) | (spread_u32(ny) << 1)
            codes.append(code)
        # (code, index) keys are unique, so any correct sort gives upstream's order.
        var order = List[Int]()
        for i in range(m):
            order.append(i)
        _sort_by_u64(order, codes)
        self.leaf_of.resize(m, 0)
        for slot in range(m):
            var item = order[slot]
            var leaf = cap + slot
            self.boxes[leaf] = item_boxes[item]
            self.leaf_of[item] = leaf
            self.leaf_to_item[slot] = item
        var p = cap - 1
        while p >= 1:
            self.boxes[p] = union_box(self.boxes[p * 2], self.boxes[p * 2 + 1])
            p -= 1

    def set_box(mut self, item: Int, bb: B4):
        var p = self.leaf_of[item]
        if self.boxes[p] == bb:
            return
        self.boxes[p] = bb
        while p > 1:
            p >>= 1
            var u = union_box(self.boxes[p * 2], self.boxes[p * 2 + 1])
            if self.boxes[p] == u:
                break
            self.boxes[p] = u

    def remove(mut self, item: Int):
        self.set_box(item, _empty_aabb())

    def find_first_any(self, query: B4) -> Int:
        """Returns the lowest-numbered-leaf live item whose box overlaps `query`, or EMPTY_ITEM.
        Upstream `find_first` with an always-true predicate (the port has no closure argument)."""
        if self.cap == 0 or not overlaps(self.boxes[1], query):
            return EMPTY_ITEM
        var stack = List[Int]()
        stack.append(1)
        while len(stack) > 0:
            var node = stack.pop()
            if node >= self.cap:
                var item = self.leaf_to_item[node - self.cap]
                if item != EMPTY_ITEM:
                    return item
            else:
                var left = node * 2
                var right = left + 1
                if overlaps(self.boxes[right], query):
                    stack.append(right)
                if overlaps(self.boxes[left], query):
                    stack.append(left)
        return EMPTY_ITEM


def _sort_by_u64(mut order: List[Int], keys: List[UInt64]):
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
                if keys[src[r]] < keys[src[l]]:
                    dst[k] = src[r]
                    r += 1
                else:
                    dst[k] = src[l]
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


# ------------------------------------------------------------- simple polygon ear clipping


def cross_f32(a: F2, b: F2, c: F2, ccw: Bool) -> Float32:
    var v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    return v if ccw else -v


def cross_f64_from32(a: F2, b: F2, c: F2) -> Float64:
    return (Float64(b[0]) - Float64(a[0])) * (Float64(c[1]) - Float64(a[1])) - (
        Float64(b[1]) - Float64(a[1])
    ) * (Float64(c[0]) - Float64(a[0]))


def in_ear(a: F2, b: F2, c: F2, p: F2, ccw: Bool) -> Bool:
    return cross_f32(a, b, p, ccw) >= 0.0 and cross_f32(b, c, p, ccw) >= 0.0 and cross_f32(c, a, p, ccw) >= 0.0


def lex_lt(a: F2, b: F2) -> Bool:
    return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1])


def _abs_diff(a: Int, b: Int) -> Int:
    return a - b if a > b else b - a


def simple_mask(n: Int, a: Int, b: Int, c: Int) -> UInt32:
    var d1 = _abs_diff(a, b)
    var d2 = _abs_diff(b, c)
    var d3 = _abs_diff(c, a)
    var m: UInt32 = 0
    if d1 == 1 or d1 == n - 1:
        m |= 1
    if d2 == 1 or d2 == n - 1:
        m |= 2
    if d3 == 1 or d3 == n - 1:
        m |= 4
    return m


def try_triangulate_strictly_convex(points: List[F2], ccw: Bool, dx: Float64, dy: Float64) -> Optional[List[Tri]]:
    var n = len(points)
    var sign = Float64(1.0) if ccw else Float64(-1.0)
    var lex_mins = 0
    for i in range(n):
        var a = points[n - 1 if i == 0 else i - 1]
        var b = points[i]
        var c = points[0 if i + 1 == n else i + 1]
        var e1x = Float64(b[0]) - Float64(a[0])
        var e1y = Float64(b[1]) - Float64(a[1])
        var e2x = Float64(c[0]) - Float64(a[0])
        var e2y = Float64(c[1]) - Float64(a[1])
        var tol = 8.0 * F64_EPSILON * (abs(e1x * e2y) + abs(e1y * e2x)) + 1e-200
        if sign * (e1x * e2y - e1y * e2x) <= tol:
            return None
        if lex_lt(b, a) and lex_lt(b, c):
            lex_mins += 1
    if lex_mins != 1:
        return None
    var a = points[n - 1]
    var p_last = points[n - 2]
    var ax = Float64(a[0])
    var ay = Float64(a[1])
    for k in range(n - 3):
        var b = points[k]
        var c = points[k + 1]
        if cross_f32(a, b, c, ccw) <= 0.0:
            return None
        var err_k = 8.0 * Float64(F32_EPSILON) * (
            abs(ax - Float64(c[0])) * dy + abs(ay - Float64(c[1])) * dx
        ) + 1e-24
        if -sign * cross_f64_from32(c, a, points[k + 2]) <= err_k or (
            k + 2 != n - 2 and -sign * cross_f64_from32(c, a, p_last) <= err_k
        ):
            return None
    var out = List[Tri]()
    out.append(Tri(n - 1, 0, 1, 0b011))
    for k in range(1, n - 3):
        out.append(Tri(n - 1, k, k + 1, 0b010))
    out.append(Tri(n - 3, n - 2, n - 1, 0b011))
    return Optional[List[Tri]](out^)


def _partition_point_lt(xs: List[Float32], idx: List[Int], n: Int, bound: Float64, le: Bool) -> Int:
    """Number of leading entries with (x < bound) or, when `le`, (x <= bound)."""
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = (lo + hi) // 2
        var x = Float64(xs[mid])
        var pred = (x <= bound) if le else (x < bound)
        if pred:
            lo = mid + 1
        else:
            hi = mid
    return lo


def ear_clip_simple(points: List[F2], ccw: Bool, dx: Float64, dy: Float64, use_x_index: Bool) -> List[Tri]:
    var n = len(points)
    var links_prev = List[Int]()
    var links_next = List[Int]()
    for i in range(n):
        links_prev.append(n - 1 if i == 0 else i - 1)
        links_next.append(0 if i + 1 == n else i + 1)
    var xs = List[Float32]()
    var xi = List[Int]()
    if use_x_index:
        var keys = List[Int64]()
        var ord = List[Int]()
        for i in range(n):
            ord.append(i)
            keys.append(total_key(Float64(points[i][0])))
        sort_order_by_key(ord, keys)
        for i in range(n):
            xs.append(points[ord[i]][0])
            xi.append(ord[i])
    var sign = Float64(1.0) if ccw else Float64(-1.0)
    var x_len = n
    var m = n
    var head = 0
    var curr = 0
    var misses = 0
    var out = List[Tri]()
    while m > 3:
        var ia = links_prev[curr]
        var ib = curr
        var ic = links_next[curr]
        var a = points[ia]
        var b = points[ib]
        var c = points[ic]
        var tri_cross = cross_f32(a, b, c, ccw)
        var empty = tri_cross > 0.0
        if empty and not use_x_index:
            var k = links_next[ic]
            while k != ia:
                if in_ear(a, b, c, points[k], ccw):
                    empty = False
                    break
                k = links_next[k]
        elif empty:
            var min_x64 = Float64(fmin32(a[0], fmin32(b[0], c[0])))
            var max_x64 = Float64(fmax32(a[0], fmax32(b[0], c[0])))
            var min_y64 = Float64(fmin32(a[1], fmin32(b[1], c[1])))
            var max_y64 = Float64(fmax32(a[1], fmax32(b[1], c[1])))
            var w = max_x64 - min_x64
            var h = max_y64 - min_y64
            var a_lo = sign * cross_f64_from32(a, b, c) - 8.0 * F64_EPSILON * (w * h) - 1e-300
            var e_max = 8.0 * Float64(F32_EPSILON) * (w * dy + h * dx) + 1e-24
            var lo = 0
            var hi = x_len
            var lo_y = -_inf()
            var hi_y = _inf()
            if a_lo > 0.0:
                var inv_a = (2.0 * e_max) / a_lo
                var pad_x = inv_a * w
                var pad_y = inv_a * h
                if isfinite(pad_x) and isfinite(pad_y):
                    lo_y = min_y64 - pad_y
                    hi_y = max_y64 + pad_y
                    if pad_x < dx:
                        lo = _partition_point_lt(xs, xi, x_len, min_x64 - pad_x, False)
                        var rest_xs = List[Float32]()
                        for q in range(lo, x_len):
                            rest_xs.append(xs[q])
                        hi = lo + _partition_point_lt(rest_xs, xi, len(rest_xs), max_x64 + pad_x, True)
            var found = False
            for q in range(lo, hi):
                var k = xi[q]
                if (
                    links_next[k] != REMOVED and k != ia and k != ib and k != ic
                    and Float64(points[k][1]) >= lo_y and Float64(points[k][1]) <= hi_y
                    and in_ear(a, b, c, points[k], ccw)
                ):
                    found = True
                    break
            empty = not found
        if empty or (misses >= m and tri_cross == 0.0):
            if empty:
                out.append(Tri(ia, ib, ic, simple_mask(n, ia, ib, ic)))
            links_next[ia] = ic
            links_prev[ic] = ia
            links_next[ib] = REMOVED
            if head == ib:
                head = ic
            curr = ic
            m -= 1
            misses = 0
            if use_x_index and x_len >= 2 * m and x_len >= 16:
                var w2 = 0
                for r in range(x_len):
                    if links_next[xi[r]] != REMOVED:
                        xs[w2] = xs[r]
                        xi[w2] = xi[r]
                        w2 += 1
                x_len = w2
        else:
            misses += 1
            if misses > 2 * m:
                var x = head
                var y = links_next[head]
                var z = links_next[y]
                while z != head:
                    out.append(Tri(x, y, z, simple_mask(n, x, y, z)))
                    y = z
                    z = links_next[z]
                return out^
            curr = ic
    var a = head
    var b = links_next[head]
    var c = links_next[b]
    out.append(Tri(a, b, c, simple_mask(n, a, b, c)))
    return out^


def fmin32(a: Float32, b: Float32) -> Float32:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a < b else b


def fmax32(a: Float32, b: Float32) -> Float32:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a > b else b


def triangulate(points: List[F2]) -> List[Tri]:
    var n = len(points)
    if n < 3:
        return List[Tri]()
    if n == 3:
        var t = List[Tri]()
        t.append(Tri(0, 1, 2, 0b111))
        return t^
    var area = Float32(0.0)
    var well_conditioned = True
    var min_x = inf[DType.float32]()
    var max_x = -inf[DType.float32]()
    var min_y = inf[DType.float32]()
    var max_y = -inf[DType.float32]()
    for i in range(n):
        var a = points[i]
        var b = points[0 if i + 1 == n else i + 1]
        area += a[0] * b[1] - b[0] * a[1]
        if not isfinite(a[0]) or not isfinite(a[1]) or abs(a[0]) > MAX_FAST_COORD or abs(a[1]) > MAX_FAST_COORD:
            well_conditioned = False
        else:
            min_x = fmin32(min_x, a[0])
            max_x = fmax32(max_x, a[0])
            min_y = fmin32(min_y, a[1])
            max_y = fmax32(max_y, a[1])
    var use_fast = well_conditioned and isfinite(area) and area != 0.0
    var ccw = area > 0.0
    var dx = Float64(max_x) - Float64(min_x)
    var dy = Float64(max_y) - Float64(min_y)
    if use_fast:
        var r = try_triangulate_strictly_convex(points, ccw, dx, dy)
        if r:
            return r.take()
    var use_x = use_fast and n >= X_INDEX_MIN_N
    return ear_clip_simple(points, ccw, dx, dy, use_x)


# ------------------------------------------------------------------- ring (holes, ear clip)


def _canon(a: Int, b: Int) -> Key2:
    if a < b:
        return Key2(a, b)
    return Key2(b, a)


def insert_loop_edges(mut s: Dict[Key2, Int], ring: List[Int], start: Int, n: Int):
    for i in range(n):
        s[_canon(ring[start + i], ring[start + (i + 1) % n])] = 1


def _edge_mask(s: Dict[Key2, Int], a: Int, b: Int, c: Int) -> UInt32:
    var m: UInt32 = 0
    if _canon(a, b) in s:
        m |= 1
    if _canon(b, c) in s:
        m |= 2
    if _canon(c, a) in s:
        m |= 4
    return m


def _ring_corner(verts: List[P2], ring: List[Int], i: Int) -> Tuple[P2, P2, P2]:
    var n = len(ring)
    return (verts[ring[(i + n - 1) % n]], verts[ring[i % n]], verts[ring[(i + 1) % n]])


def in_cone(prev: P2, p: P2, nxt: P2, target: P2) -> Bool:
    if cross2(prev, p, nxt) >= 0.0:
        return cross2(prev, p, target) >= 0.0 and cross2(p, nxt, target) >= 0.0
    return not (cross2(nxt, p, target) > 0.0 and cross2(p, prev, target) > 0.0)


def point_in_triangle_any_winding(q: P2, a: P2, b: P2, c: P2, eps: Float64) -> Bool:
    var area2 = cross2(a, b, c)
    var tol = eps * eps
    if abs(area2) <= tol:
        var min_x = fmin(fmin(a[0], b[0]), c[0]) - eps
        var max_x = fmax(fmax(a[0], b[0]), c[0]) + eps
        var min_y = fmin(fmin(a[1], b[1]), c[1]) - eps
        var max_y = fmax(fmax(a[1], b[1]), c[1]) + eps
        return q[0] >= min_x and q[0] <= max_x and q[1] >= min_y and q[1] <= max_y
    var sign = Float64(1.0) if area2 > 0.0 else Float64(-1.0)
    return (
        cross2(a, b, q) * sign >= -tol
        and cross2(b, c, q) * sign >= -tol
        and cross2(c, a, q) * sign >= -tol
    )


def pick_cone_occurrence(verts: List[P2], ring: List[Int], fallback: Int, target: P2, eps2: Float64) -> Int:
    var v = ring[fallback]
    var pv = verts[v]
    for i in range(len(ring)):
        if ring[i] == v or dist2(verts[ring[i]], pv) <= eps2:
            var c = _ring_corner(verts, ring, i)
            if in_cone(c[0], c[1], c[2], target):
                return i
    return fallback


def find_bridge_vertex(verts: List[P2], ring: List[Int], m_vert: Int, hole_next: P2, eps: Float64) -> Int:
    """Returns the ring index of a mutually visible vertex, or -1."""
    var m = verts[m_vert]
    var n = len(ring)
    var eps2 = eps * eps
    var touch_fallback = -1
    for i in range(n):
        if ring[i] == m_vert or dist2(verts[ring[i]], m) <= eps2:
            var c = _ring_corner(verts, ring, i)
            if in_cone(c[0], c[1], c[2], hole_next):
                return i
            touch_fallback = i
    if touch_fallback != -1:
        return touch_fallback

    var best_x = _inf()
    var best_i = -1
    var best_j = -1
    for i in range(n):
        var j = (i + 1) % n
        var a = verts[ring[i]]
        var b = verts[ring[j]]
        if a[1] == m[1] and b[1] == m[1]:
            var hi_x = fmax(a[0], b[0])
            if hi_x >= m[0] - eps:
                var x_hit = fmax(fmin(a[0], b[0]), m[0])
                if x_hit < best_x - eps:
                    best_x = x_hit
                    best_i = i
                    best_j = j
            continue
        if a[1] <= m[1] and b[1] >= m[1] and a[1] < b[1]:
            var t = (m[1] - a[1]) / (b[1] - a[1])
            var x_hit = a[0] + t * (b[0] - a[0])
            if x_hit >= m[0] - eps and x_hit < best_x - eps:
                best_x = x_hit
                best_i = i
                best_j = j
    if best_i == -1:
        return -1
    var a = verts[ring[best_i]]
    var b = verts[ring[best_j]]
    var hit = P2(best_x, m[1])
    if dist2(hit, a) <= eps2:
        return pick_cone_occurrence(verts, ring, best_i, m, eps2)
    if dist2(hit, b) <= eps2:
        return pick_cone_occurrence(verts, ring, best_j, m, eps2)
    var p_idx = best_i if a[0] >= b[0] else best_j
    var p = verts[ring[p_idx]]
    var best_k = -1
    var best_tan = 0.0
    var best_d2 = 0.0
    for k in range(n):
        var cc = _ring_corner(verts, ring, k)
        var prev = cc[0]
        var q = cc[1]
        var nxt = cc[2]
        if ring[k] == ring[p_idx] or dist2(q, p) <= eps2 or dist2(q, m) <= eps2:
            continue
        if cross2(prev, q, nxt) > eps2 or not point_in_triangle_any_winding(q, m, hit, p, eps) or not in_cone(prev, q, nxt, m):
            continue
        var dx = fmax(q[0] - m[0], 0.0)
        var dy = abs(q[1] - m[1])
        var tan_v = dy / dx if dx > 1e-12 else _inf()
        var d2 = dist2(m, q)
        var better = best_k == -1 or tan_v < best_tan - 1e-12 or (abs(tan_v - best_tan) <= 1e-12 and d2 < best_d2)
        if better:
            best_k = k
            best_tan = tan_v
            best_d2 = d2
    var chosen = p_idx if best_k == -1 else best_k
    return pick_cone_occurrence(verts, ring, chosen, m, eps2)


struct HoleKey(Copyable, ImplicitlyCopyable):
    var max_x: Float64
    var min_y: Float64
    var orig: Int
    var m_idx: Int
    var hi: Int

    def __init__(out self, max_x: Float64, min_y: Float64, orig: Int, m_idx: Int, hi: Int):
        self.max_x = max_x
        self.min_y = min_y
        self.orig = orig
        self.m_idx = m_idx
        self.hi = hi


def _hole_less(a: HoleKey, b: HoleKey) -> Bool:
    var ka = total_key(a.max_x)
    var kb = total_key(b.max_x)
    if ka != kb:
        return kb < ka  # descending max_x
    var ya = total_key(a.min_y)
    var yb = total_key(b.min_y)
    if ya != yb:
        return ya < yb
    return a.orig < b.orig


def stitch_holes(loops: FlatLoops, mut ring: List[Int], hole_indices: List[Int], eps: Float64):
    var verts = loops.vertices.copy()
    var keyed = List[HoleKey]()
    for orig in range(len(hole_indices)):
        var hi = hole_indices[orig]
        var hr = loops.hole_ranges[hi]
        var best_i = 0
        var best_p = verts[loops.indices[hr.lo]]
        for i in range(1, hr.len()):
            var p = verts[loops.indices[hr.lo + i]]
            if p[0] > best_p[0] or (p[0] == best_p[0] and p[1] < best_p[1]):
                best_i = i
                best_p = p
        keyed.append(HoleKey(best_p[0], best_p[1], orig, best_i, hi))
    for i in range(1, len(keyed)):
        var x = keyed[i]
        var j = i
        while j > 0 and _hole_less(x, keyed[j - 1]):
            keyed[j] = keyed[j - 1]
            j -= 1
        keyed[j] = x
    for ki in range(len(keyed)):
        var hk = keyed[ki]
        var hr = loops.hole_ranges[hk.hi]
        var h_len = hr.len()
        var m_idx = hk.m_idx
        var m_vert = loops.indices[hr.lo + m_idx]
        var h_next = verts[loops.indices[hr.lo + (m_idx + 1) % h_len]]
        var r_idx = find_bridge_vertex(verts, ring, m_vert, h_next, eps)
        if r_idx == -1:
            continue
        var p_vert = ring[r_idx]
        var touching = p_vert == m_vert or dist2(verts[p_vert], verts[m_vert]) <= eps * eps
        var pos = r_idx + 1
        var old_len = len(ring)
        var start = m_idx + (1 if touching else 0)
        var tail = h_len - start
        var new_ring = List[Int]()
        for i in range(pos):
            new_ring.append(ring[i])
        for i in range(tail):
            new_ring.append(loops.indices[hr.lo + start + i])
        for i in range(start):
            new_ring.append(loops.indices[hr.lo + i])
        if not touching:
            new_ring.append(m_vert)
            new_ring.append(p_vert)
        for i in range(pos, old_len):
            new_ring.append(ring[i])
        ring = new_ring^


def diagonal_crosses_ring(verts: List[P2], ring: List[Int], ia_pos: Int, ic_pos: Int, eps2: Float64) -> Bool:
    var m = len(ring)
    var ia = ring[ia_pos]
    var ic = ring[ic_pos]
    var ca = _ring_corner(verts, ring, ia_pos)
    var cc = _ring_corner(verts, ring, ic_pos)
    var a = ca[1]
    var c = cc[1]
    if not in_cone(ca[0], a, ca[2], c) or not in_cone(cc[0], c, cc[2], a):
        return True
    for k in range(m):
        var u = ring[k]
        var v = ring[(k + 1) % m]
        if u == ia or u == ic or v == ia or v == ic:
            continue
        var pu = verts[u]
        var pv = verts[v]
        if dist2(pu, a) <= eps2 or dist2(pu, c) <= eps2 or dist2(pv, a) <= eps2 or dist2(pv, c) <= eps2:
            continue
        var d1 = cross2(a, c, pu)
        var d2 = cross2(a, c, pv)
        var d3 = cross2(pu, pv, a)
        var d4 = cross2(pu, pv, c)
        if ((d1 > eps2 and d2 < -eps2) or (d1 < -eps2 and d2 > eps2)) and (
            (d3 > eps2 and d4 < -eps2) or (d3 < -eps2 and d4 > eps2)
        ):
            return True
    return False


def ear_clip_ring_direct(
    verts: List[P2], mut ring: List[Int], mut boundary_edges: Dict[Key2, Int], has_bridges: Bool,
    eps: Float64, mut out: List[Tri],
):
    var eps2 = eps * eps
    var misses = 0
    var i = 0
    while len(ring) > 3:
        var m = len(ring)
        var idx_prev = (i + m - 1) % m
        var idx_curr = i % m
        var idx_next = (i + 1) % m
        var ia = ring[idx_prev]
        var ib = ring[idx_curr]
        var ic = ring[idx_next]
        if ia == ib or ib == ic or ia == ic:
            _ = ring.pop(idx_curr)
            misses = 0
            i %= len(ring)
            continue
        var a = verts[ia]
        var b = verts[ib]
        var c = verts[ic]
        var area2 = cross2(a, b, c)
        var strict_inside = misses < 2 * m
        var is_ear = False
        if area2 > 0.0:
            var no_point_inside = True
            for q in range(m):
                var k = ring[q]
                if k == ia or k == ib or k == ic:
                    continue
                var p = verts[k]
                if dist2(p, a) <= eps2 or dist2(p, b) <= eps2 or dist2(p, c) <= eps2:
                    continue
                var inside: Bool
                if strict_inside:
                    inside = cross2(a, b, p) >= 0.0 and cross2(b, c, p) >= 0.0 and cross2(c, a, p) >= 0.0
                else:
                    inside = cross2(a, b, p) > eps2 and cross2(b, c, p) > eps2 and cross2(c, a, p) > eps2
                if inside:
                    no_point_inside = False
                    break
            is_ear = no_point_inside and (not has_bridges or not diagonal_crosses_ring(verts, ring, idx_prev, idx_next, eps2))
        if is_ear:
            out.append(Tri(ia, ib, ic, _edge_mask(boundary_edges, ia, ib, ic)))
        elif misses >= m and abs(area2) <= eps2:
            if _canon(ia, ib) in boundary_edges and _canon(ib, ic) in boundary_edges:
                boundary_edges[_canon(ia, ic)] = 1
        else:
            misses += 1
            if misses > 3 * m:
                for k in range(1, len(ring) - 1):
                    var x = ring[0]
                    var y = ring[k]
                    var z = ring[k + 1]
                    if x != y and y != z and x != z and abs(cross2(verts[x], verts[y], verts[z])) > eps2:
                        out.append(Tri(x, y, z, _edge_mask(boundary_edges, x, y, z)))
                return
            i = (i + 1) % m
            continue
        _ = ring.pop(idx_curr)
        misses = 0
        i %= len(ring)
    if len(ring) == 3:
        var a = ring[0]
        var b = ring[1]
        var c = ring[2]
        if a != b and b != c and a != c and abs(cross2(verts[a], verts[b], verts[c])) > eps2:
            out.append(Tri(a, b, c, _edge_mask(boundary_edges, a, b, c)))


def point_aabb(p: P2) -> B4:
    return B4(p[0], p[0], p[1], p[1])


def seg_aabb(a: P2, b: P2) -> B4:
    return B4(fmin(a[0], b[0]), fmax(a[0], b[0]), fmin(a[1], b[1]), fmax(a[1], b[1]))


def _all_finite(bb: B4) -> Bool:
    return isfinite(bb[0]) and isfinite(bb[1]) and isfinite(bb[2]) and isfinite(bb[3])


def tri_query_box(a: P2, b: P2, c: P2, area2: Float64, dx: Float64, dy: Float64) -> B4:
    var min_x = fmin(fmin(a[0], b[0]), c[0])
    var max_x = fmax(fmax(a[0], b[0]), c[0])
    var min_y = fmin(fmin(a[1], b[1]), c[1])
    var max_y = fmax(fmax(a[1], b[1]), c[1])
    var w = max_x - min_x
    var h = max_y - min_y
    var a_lo = area2 - 16.0 * F64_EPSILON * (w * h) - 1e-300
    var e_max = 16.0 * F64_EPSILON * (w * dy + h * dx) + 1e-300
    if a_lo > 0.0 and isfinite(a_lo) and isfinite(e_max):
        var inv_a = (4.0 * e_max) / a_lo
        var pad_x = inv_a * w
        var pad_y = inv_a * h
        var bb = B4(
            next_down64(min_x - pad_x), next_up64(max_x + pad_x),
            next_down64(min_y - pad_y), next_up64(max_y + pad_y),
        )
        if _all_finite(bb):
            return bb
    return _full_aabb()


def chord_query_box(a: P2, c: P2, dx: Float64, dy: Float64, eps: Float64, eps2: Float64) -> B4:
    var err = 16.0 * F64_EPSILON * dx * dy + 1e-300
    if isfinite(err) and eps2 > err:
        var pad = fmax(eps, 0.0)
        var bb = B4(
            next_down64(fmin(a[0], c[0]) - pad), next_up64(fmax(a[0], c[0]) + pad),
            next_down64(fmin(a[1], c[1]) - pad), next_up64(fmax(a[1], c[1]) + pad),
        )
        if _all_finite(bb):
            return bb
    return _full_aabb()


# EarCheck result kinds
comptime EAR_COLLAPSED: Int = 0
comptime EAR_EAR: Int = 1
comptime EAR_NONCONVEX: Int = 2
comptime EAR_BLOCKED1: Int = 3
comptime EAR_BLOCKED2: Int = 4


struct EarCheck(Copyable, ImplicitlyCopyable):
    var kind: Int
    var u: Int
    var v: Int

    def __init__(out self, kind: Int, u: Int = 0, v: Int = 0):
        self.kind = kind
        self.u = u
        self.v = v


struct EarRingState(Copyable):
    var verts: List[P2]
    var vert_of: List[Int]
    var prev: List[Int]
    var next: List[Int]
    var alive: List[Bool]
    var in_queue: List[Bool]
    var watch_epoch: List[Int]
    var watcher_head: List[Int]
    var watcher_tail: List[Int]
    var wn_pos: List[Int]
    var wn_epoch: List[Int]
    var wn_next: List[Int]
    var queue: List[Int]
    var q_head: Int
    var vert_bvh: FlatBvh
    var edge_bvh: FlatBvh
    var has_bridges: Bool
    var head: Int
    var remaining: Int
    var dx: Float64
    var dy: Float64
    var eps: Float64
    var eps2: Float64

    def __init__(out self, verts: List[P2], vert_of: List[Int], has_bridges: Bool, dx: Float64, dy: Float64, eps: Float64):
        self.verts = verts.copy()
        self.vert_of = vert_of.copy()
        var m = len(vert_of)
        self.prev = List[Int]()
        self.next = List[Int]()
        self.alive = List[Bool]()
        self.in_queue = List[Bool]()
        self.watch_epoch = List[Int]()
        self.watcher_head = List[Int]()
        self.watcher_tail = List[Int]()
        self.wn_pos = List[Int]()
        self.wn_epoch = List[Int]()
        self.wn_next = List[Int]()
        self.queue = List[Int]()
        self.q_head = 0
        self.vert_bvh = FlatBvh()
        self.edge_bvh = FlatBvh()
        var vert_boxes = List[B4]()
        for i in range(m):
            self.prev.append(m - 1 if i == 0 else i - 1)
            self.next.append(0 if i + 1 == m else i + 1)
            vert_boxes.append(point_aabb(verts[vert_of[i]]))
            self.alive.append(True)
            self.in_queue.append(True)
            self.watch_epoch.append(0)
            self.watcher_head.append(NO_WATCHER)
            self.watcher_tail.append(NO_WATCHER)
            self.queue.append(i)
        self.vert_bvh.rebuild_into(vert_boxes)
        if has_bridges:
            var edge_boxes = List[B4]()
            for i in range(m):
                edge_boxes.append(seg_aabb(verts[vert_of[i]], verts[vert_of[0 if i + 1 == m else i + 1]]))
            self.edge_bvh.rebuild_into(edge_boxes)
        self.has_bridges = has_bridges
        self.head = 0
        self.remaining = m
        self.dx = dx
        self.dy = dy
        self.eps = eps
        self.eps2 = eps * eps

    def wake(mut self, pos: Int):
        if self.alive[pos]:
            self.watch_epoch[pos] = (self.watch_epoch[pos] + 1) & 0xFFFFFFFF
            if not self.in_queue[pos]:
                self.in_queue[pos] = True
                self.queue.append(pos)

    def watch(mut self, pos: Int, blocker: Int):
        var epoch = self.watch_epoch[pos]
        var node = len(self.wn_pos)
        self.wn_pos.append(pos)
        self.wn_epoch.append(epoch)
        self.wn_next.append(NO_WATCHER)
        var tail = self.watcher_tail[blocker]
        if tail == NO_WATCHER:
            self.watcher_head[blocker] = node
        else:
            self.wn_next[tail] = node
        self.watcher_tail[blocker] = node

    def unlink(mut self, b_pos: Int):
        var a_pos = self.prev[b_pos]
        var c_pos = self.next[b_pos]
        self.alive[b_pos] = False
        self.next[a_pos] = c_pos
        self.prev[c_pos] = a_pos
        if self.head == b_pos:
            self.head = c_pos
        self.remaining -= 1
        self.vert_bvh.remove(b_pos)
        if self.has_bridges:
            self.edge_bvh.remove(b_pos)
            var pa = self.verts[self.vert_of[a_pos]]
            var pc = self.verts[self.vert_of[c_pos]]
            self.edge_bvh.set_box(a_pos, seg_aabb(pa, pc))
        self.wake(a_pos)
        self.wake(c_pos)
        var node = self.watcher_head[b_pos]
        self.watcher_head[b_pos] = NO_WATCHER
        self.watcher_tail[b_pos] = NO_WATCHER
        while node != NO_WATCHER:
            var wp = self.wn_pos[node]
            var we = self.wn_epoch[node]
            var nx = self.wn_next[node]
            if self.alive[wp] and self.watch_epoch[wp] == we:
                self.wake(wp)
            node = nx

    def emit_and_unlink(mut self, pos: Int, boundary_edges: Dict[Key2, Int], mut out: List[Tri]):
        var ia = self.vert_of[self.prev[pos]]
        var ib = self.vert_of[pos]
        var ic = self.vert_of[self.next[pos]]
        out.append(Tri(ia, ib, ic, _edge_mask(boundary_edges, ia, ib, ic)))
        self.unlink(pos)

    def _find_vert_blocker(self, query: B4, a_pos: Int, pos: Int, c_pos: Int, ia: Int, ib: Int, ic: Int,
                           a: P2, b: P2, c: P2, strict_inside: Bool) -> Int:
        var bv = self.vert_bvh.copy()
        if bv.cap == 0 or not overlaps(bv.boxes[1], query):
            return -1
        var stack = List[Int]()
        stack.append(1)
        var cap = bv.cap
        var eps2 = self.eps2
        while len(stack) > 0:
            var node = stack.pop()
            if node >= cap:
                var item = bv.leaf_to_item[node - cap]
                if item != EMPTY_ITEM:
                    var k_pos = item
                    var ok = True
                    if k_pos == a_pos or k_pos == pos or k_pos == c_pos:
                        ok = False
                    if ok:
                        var kv = self.vert_of[k_pos]
                        if kv == ia or kv == ib or kv == ic:
                            ok = False
                        if ok:
                            var p = self.verts[kv]
                            if dist2(p, a) <= eps2 or dist2(p, b) <= eps2 or dist2(p, c) <= eps2:
                                ok = False
                            if ok:
                                var hit: Bool
                                if strict_inside:
                                    hit = cross2(a, b, p) >= 0.0 and cross2(b, c, p) >= 0.0 and cross2(c, a, p) >= 0.0
                                else:
                                    hit = cross2(a, b, p) > eps2 and cross2(b, c, p) > eps2 and cross2(c, a, p) > eps2
                                if hit:
                                    return item
            else:
                var left = node * 2
                var right = left + 1
                if overlaps(bv.boxes[right], query):
                    stack.append(right)
                if overlaps(bv.boxes[left], query):
                    stack.append(left)
        return -1

    def check_ear(self, pos: Int, strict_inside: Bool) -> EarCheck:
        var a_pos = self.prev[pos]
        var c_pos = self.next[pos]
        var ia = self.vert_of[a_pos]
        var ib = self.vert_of[pos]
        var ic = self.vert_of[c_pos]
        if ia == ib or ib == ic or ia == ic:
            return EarCheck(EAR_COLLAPSED)
        var a = self.verts[ia]
        var b = self.verts[ib]
        var c = self.verts[ic]
        var area2 = cross2(a, b, c)
        if area2 <= 0.0 or isnan(area2):
            return EarCheck(EAR_NONCONVEX)
        if self.has_bridges:
            var a_prev_pos = self.prev[a_pos]
            if not in_cone(self.verts[self.vert_of[a_prev_pos]], a, b, c):
                return EarCheck(EAR_BLOCKED1, a_prev_pos)
            var c_next_pos = self.next[c_pos]
            if not in_cone(b, c, self.verts[self.vert_of[c_next_pos]], a):
                return EarCheck(EAR_BLOCKED1, c_next_pos)
        var eps2 = self.eps2
        var tri_bb = tri_query_box(a, b, c, area2, self.dx, self.dy)
        var blocker = self._find_vert_blocker(tri_bb, a_pos, pos, c_pos, ia, ib, ic, a, b, c, strict_inside)
        if blocker != -1:
            return EarCheck(EAR_BLOCKED1, blocker)
        if self.has_bridges:
            var chord_bb = chord_query_box(a, c, self.dx, self.dy, self.eps, eps2)
            var u_found = self._find_edge_blocker(chord_bb, a, c, ia, ic)
            if u_found != -1:
                return EarCheck(EAR_BLOCKED2, u_found, self.next[u_found])
        return EarCheck(EAR_EAR)

    def _find_edge_blocker(self, query: B4, a: P2, c: P2, ia: Int, ic: Int) -> Int:
        var bv = self.edge_bvh.copy()
        if bv.cap == 0 or not overlaps(bv.boxes[1], query):
            return -1
        var stack = List[Int]()
        stack.append(1)
        var cap = bv.cap
        var eps2 = self.eps2
        while len(stack) > 0:
            var node = stack.pop()
            if node >= cap:
                var item = bv.leaf_to_item[node - cap]
                if item != EMPTY_ITEM:
                    var u_pos = item
                    var v_pos = self.next[u_pos]
                    var u = self.vert_of[u_pos]
                    var v = self.vert_of[v_pos]
                    var skip = u == ia or u == ic or v == ia or v == ic
                    if not skip:
                        var pu = self.verts[u]
                        var pv = self.verts[v]
                        if dist2(pu, a) <= eps2 or dist2(pu, c) <= eps2 or dist2(pv, a) <= eps2 or dist2(pv, c) <= eps2:
                            skip = True
                        if not skip:
                            var d1 = cross2(a, c, pu)
                            var d2 = cross2(a, c, pv)
                            var d3 = cross2(pu, pv, a)
                            var d4 = cross2(pu, pv, c)
                            if ((d1 > eps2 and d2 < -eps2) or (d1 < -eps2 and d2 > eps2)) and (
                                (d3 > eps2 and d4 < -eps2) or (d3 < -eps2 and d4 > eps2)
                            ):
                                return item
            else:
                var left = node * 2
                var right = left + 1
                if overlaps(bv.boxes[right], query):
                    stack.append(right)
                if overlaps(bv.boxes[left], query):
                    stack.append(left)
        return -1

    def find_collinear(self) -> Int:
        var cur = self.head
        for _ in range(self.remaining):
            var a = self.verts[self.vert_of[self.prev[cur]]]
            var b = self.verts[self.vert_of[cur]]
            var c = self.verts[self.vert_of[self.next[cur]]]
            if abs(cross2(a, b, c)) <= self.eps2:
                return cur
            cur = self.next[cur]
        return -1

    def find_relaxed_ear(self) -> Int:
        var cur = self.head
        for _ in range(self.remaining):
            if self.check_ear(cur, False).kind == EAR_EAR:
                return cur
            cur = self.next[cur]
        return -1


def ear_clip_ring(
    verts: List[P2], mut ring: List[Int], mut boundary_edges: Dict[Key2, Int], has_bridges: Bool,
    eps: Float64, mut out: List[Tri],
):
    var m = len(ring)
    var eps2 = eps * eps
    if m < BVH_MIN_RING or m > MAX_BVH_RING or not isfinite(eps) or not isfinite(eps2):
        ear_clip_ring_direct(verts, ring, boundary_edges, has_bridges, eps, out)
        return
    var min_x = _inf()
    var max_x = -_inf()
    var min_y = _inf()
    var max_y = -_inf()
    for i in range(m):
        var p = verts[ring[i]]
        if not isfinite(p[0]) or not isfinite(p[1]):
            ear_clip_ring_direct(verts, ring, boundary_edges, has_bridges, eps, out)
            return
        min_x = fmin(min_x, p[0])
        max_x = fmax(max_x, p[0])
        min_y = fmin(min_y, p[1])
        max_y = fmax(max_y, p[1])
    var dx = max_x - min_x
    var dy = max_y - min_y
    if not isfinite(dx) or not isfinite(dy):
        ear_clip_ring_direct(verts, ring, boundary_edges, has_bridges, eps, out)
        return
    var state = EarRingState(verts, ring, has_bridges, dx, dy, eps)
    while state.remaining > 3:
        while state.remaining > 3:
            if state.q_head >= len(state.queue):
                break
            var pos = state.queue[state.q_head]
            state.q_head += 1
            state.in_queue[pos] = False
            if not state.alive[pos]:
                continue
            var chk = state.check_ear(pos, True)
            if chk.kind == EAR_COLLAPSED:
                state.unlink(pos)
            elif chk.kind == EAR_EAR:
                state.emit_and_unlink(pos, boundary_edges, out)
            elif chk.kind == EAR_BLOCKED1:
                state.watch(pos, chk.u)
            elif chk.kind == EAR_BLOCKED2:
                state.watch(pos, chk.u)
                state.watch(pos, chk.v)
        if state.remaining <= 3:
            break
        var cp = state.find_collinear()
        if cp != -1:
            var ia = state.vert_of[state.prev[cp]]
            var ib = state.vert_of[cp]
            var ic = state.vert_of[state.next[cp]]
            if _canon(ia, ib) in boundary_edges and _canon(ib, ic) in boundary_edges:
                boundary_edges[_canon(ia, ic)] = 1
            state.head = cp
            state.unlink(cp)
            continue
        var rp = state.find_relaxed_ear()
        if rp != -1:
            state.head = rp
            state.emit_and_unlink(rp, boundary_edges, out)
            continue
        var x = state.vert_of[state.head]
        var y_pos = state.next[state.head]
        var z_pos = state.next[y_pos]
        while z_pos != state.head:
            var y = state.vert_of[y_pos]
            var z = state.vert_of[z_pos]
            if x != y and y != z and x != z and abs(cross2(verts[x], verts[y], verts[z])) > eps2:
                out.append(Tri(x, y, z, _edge_mask(boundary_edges, x, y, z)))
            y_pos = z_pos
            z_pos = state.next[z_pos]
        return
    if state.remaining == 3:
        var p0 = state.head
        var p1 = state.next[p0]
        var p2 = state.next[p1]
        var a = state.vert_of[p0]
        var b = state.vert_of[p1]
        var c = state.vert_of[p2]
        if a != b and b != c and a != c and abs(cross2(verts[a], verts[b], verts[c])) > eps2:
            out.append(Tri(a, b, c, _edge_mask(boundary_edges, a, b, c)))


# ---------------------------------------------------------------- compound triangulation


struct Mesh(Copyable):
    var verts: List[F2]
    var tris: List[Tri]

    def __init__(out self):
        self.verts = List[F2]()
        self.tris = List[Tri]()


def _bbox_pts(pts: List[P2], start: Int, n: Int) -> B4:
    var bb = B4(Float64.max_finite, Float64.max_finite, -Float64.max_finite, -Float64.max_finite)
    for i in range(n):
        var p = pts[start + i]
        bb[0] = fmin(bb[0], p[0])
        bb[1] = fmin(bb[1], p[1])
        bb[2] = fmax(bb[2], p[0])
        bb[3] = fmax(bb[3], p[1])
    return bb


def _is_collinear(pts: List[P2], start: Int, n: Int, eps: Float64) -> Bool:
    var a = pts[start]
    # b = max_by dist2(a, p) over pts[1..] (last maximum wins on ties)
    var b = pts[start + 1]
    var best = total_key(dist2(a, b))
    for i in range(2, n):
        var d = total_key(dist2(a, pts[start + i]))
        if d >= best:
            best = d
            b = pts[start + i]
    var c = pts[start]
    var best2 = total_key(dist2(b, c))
    for i in range(1, n):
        var d = total_key(dist2(b, pts[start + i]))
        if d >= best2:
            best2 = d
            c = pts[start + i]
    var length = hypot(c[0] - b[0], c[1] - b[1])
    if length <= eps:
        return True
    var tol = eps * length
    for i in range(n):
        if abs(cross2(b, c, pts[start + i])) > tol:
            return False
    return True


def sanitize_contours(contours: List[List[F2]], mut pts: List[P2], mut ranges: List[Range]):
    pts.clear()
    ranges.clear()
    var x0 = Float64.max_finite
    var y0 = Float64.max_finite
    var x1 = Float64.min_finite
    var y1 = Float64.min_finite
    var valid_count = 0
    for ci in range(len(contours)):
        ref c = contours[ci]
        var ok = len(c) >= 3
        if ok:
            for i in range(len(c)):
                if not isfinite(c[i][0]) or not isfinite(c[i][1]):
                    ok = False
                    break
        if ok:
            valid_count += 1
            for i in range(len(c)):
                var x = Float64(c[i][0])
                var y = Float64(c[i][1])
                x0 = fmin(x0, x)
                y0 = fmin(y0, y)
                x1 = fmax(x1, x)
                y1 = fmax(y1, y)
    if valid_count == 0:
        return
    var eps = fmax(fmax(x1 - x0, y1 - y0), 1.0) * 1e-6
    var eps2 = eps * eps
    for ci in range(len(contours)):
        ref c = contours[ci]
        var ok = len(c) >= 3
        if ok:
            for i in range(len(c)):
                if not isfinite(c[i][0]) or not isfinite(c[i][1]):
                    ok = False
                    break
        if not ok:
            continue
        var start = len(pts)
        for i in range(len(c)):
            var p = P2(Float64(c[i][0]), Float64(c[i][1]))
            if len(pts) == start or dist2(pts[len(pts) - 1], p) > eps2:
                pts.append(p)
        while len(pts) - start >= 2 and dist2(pts[start], pts[len(pts) - 1]) <= eps2:
            _ = pts.pop()
        if len(pts) - start >= 3 and not _is_collinear(pts, start, len(pts) - start, eps):
            ranges.append(Range(start, len(pts)))
        else:
            pts.shrink(start)


def classify_disjoint_contours(pts: List[P2], ranges: List[Range], rule: FillRule, eps2: Float64, mut loops: FlatLoops):
    loops.clear()
    var count = len(ranges)
    var areas = List[Float64]()
    var aabbs = List[B4]()
    for i in range(count):
        areas.append(signed_area2(pts, ranges[i].lo, ranges[i].len()))
        aabbs.append(_bbox_pts(pts, ranges[i].lo, ranges[i].len()))
    for i in range(count):
        if abs(areas[i]) <= eps2:
            continue
        var ri = ranges[i]
        var probe = pts[ri.lo]
        var w_out = 0
        for j in range(count):
            if j == i:
                continue
            var bb = aabbs[j]
            if probe[0] < bb[0] or probe[0] > bb[2] or probe[1] < bb[1] or probe[1] > bb[3]:
                continue
            w_out += winding_number(pts, ranges[j].lo, ranges[j].len(), probe)
        var sign = 1 if areas[i] > 0.0 else -1
        var f_out = is_filled(w_out, rule)
        var f_in = is_filled(w_out + sign, rule)
        if f_out == f_in:
            continue
        var base = len(loops.vertices)
        for k in range(ri.len()):
            loops.vertices.append(pts[ri.lo + k])
        var lo = len(loops.indices)
        for k in range(ri.len()):
            loops.indices.append(base + k)
        if (areas[i] > 0.0) != f_in:
            var a = lo
            var b = len(loops.indices) - 1
            while a < b:
                var t = loops.indices[a]
                loops.indices[a] = loops.indices[b]
                loops.indices[b] = t
                a += 1
                b -= 1
        if f_in:
            loops.outer_ranges.append(Range(lo, len(loops.indices)))
        else:
            loops.hole_ranges.append(Range(lo, len(loops.indices)))


def triangulate_compound(contours: List[List[F2]], rule: FillRule) -> Mesh:
    if len(contours) == 0:
        return Mesh()
    var cpts = List[P2]()
    var cranges = List[Range]()
    sanitize_contours(contours, cpts, cranges)
    if len(cranges) == 0:
        return Mesh()
    var eps = scale_eps(cpts)
    var eps2 = eps * eps
    var loops = FlatLoops()
    if not has_intersections_or_touches(cpts, cranges, eps):
        if len(cranges) == 1:
            var r = cranges[0]
            if abs(signed_area2(cpts, r.lo, r.len())) <= eps2:
                return Mesh()
            var mesh = Mesh()
            for i in range(r.len()):
                mesh.verts.append(F2(Float32(cpts[r.lo + i][0]), Float32(cpts[r.lo + i][1])))
            mesh.tris = triangulate(mesh.verts)
            return mesh^
        classify_disjoint_contours(cpts, cranges, rule, eps2, loops)
    else:
        extract_boundary_loops_into(cpts, cranges, rule, eps, loops)
    if len(loops.outer_ranges) == 0:
        return Mesh()

    var has_any_holes = len(loops.hole_ranges) > 0
    var outer_area = List[Float64]()
    var outer_bb = List[B4]()
    var hole_head = List[Int]()
    var hole_tail = List[Int]()
    var hole_next = List[Int]()
    if has_any_holes:
        for oi in range(len(loops.outer_ranges)):
            var r = loops.outer_ranges[oi]
            outer_area.append(loop_area2(loops.vertices, loops.indices, r.lo, r.len()))
            var bb = B4(Float64.max_finite, Float64.max_finite, -Float64.max_finite, -Float64.max_finite)
            for k in range(r.len()):
                var p = loops.vertices[loops.indices[r.lo + k]]
                bb[0] = fmin(bb[0], p[0])
                bb[1] = fmin(bb[1], p[1])
                bb[2] = fmax(bb[2], p[0])
                bb[3] = fmax(bb[3], p[1])
            outer_bb.append(bb)
        hole_head.resize(len(loops.outer_ranges), NO_HOLE)
        hole_tail.resize(len(loops.outer_ranges), NO_HOLE)
        hole_next.resize(len(loops.hole_ranges), NO_HOLE)
        for hi in range(len(loops.hole_ranges)):
            var hr = loops.hole_ranges[hi]
            if hr.len() < 3:
                continue
            var a = loops.vertices[loops.indices[hr.lo]]
            var b = loops.vertices[loops.indices[hr.lo + 1]]
            var mid = P2((a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5)
            var parent = -1
            var parent_area = 0.0
            for oi in range(len(loops.outer_ranges)):
                var area = outer_area[oi]
                var bb = outer_bb[oi]
                if mid[0] < bb[0] - eps or mid[0] > bb[2] + eps or mid[1] < bb[1] - eps or mid[1] > bb[3] + eps:
                    continue
                var orr = loops.outer_ranges[oi]
                if winding_number_indexed(loops.vertices, loops.indices, orr.lo, orr.len(), mid) != 0 and (
                    parent == -1 or area < parent_area
                ):
                    parent = oi
                    parent_area = area
            if parent != -1:
                var tail = hole_tail[parent]
                if tail == NO_HOLE:
                    hole_head[parent] = hi
                else:
                    hole_next[tail] = hi
                hole_tail[parent] = hi

    var mesh = Mesh()
    for oi in range(len(loops.outer_ranges)):
        var orr = loops.outer_ranges[oi]
        var boundary_edges = Dict[Key2, Int]()
        insert_loop_edges(boundary_edges, loops.indices, orr.lo, orr.len())
        var hole_indices = List[Int]()
        if has_any_holes:
            var cur = hole_head[oi]
            while cur != NO_HOLE:
                var hr = loops.hole_ranges[cur]
                insert_loop_edges(boundary_edges, loops.indices, hr.lo, hr.len())
                hole_indices.append(cur)
                cur = hole_next[cur]
        var has_holes = len(hole_indices) > 0
        var ring = List[Int]()
        for k in range(orr.len()):
            ring.append(loops.indices[orr.lo + k])
        if has_holes:
            stitch_holes(loops, ring, hole_indices, eps)
        ear_clip_ring(loops.vertices, ring, boundary_edges, has_holes, eps, mesh.tris)
    for i in range(len(loops.vertices)):
        mesh.verts.append(F2(Float32(loops.vertices[i][0]), Float32(loops.vertices[i][1])))
    return mesh^
