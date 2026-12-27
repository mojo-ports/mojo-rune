# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/ribbon.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Direct O(N) non-overlapping ribbon triangulation for stroke expansion."""
from std.math import atan2, cos, hypot, isfinite, sin
from rune_shape.stroke_core import (
    P2, F2, Tri, LineCap, LineJoin, GEOM_EPS, PI, TAU, dist2_sq, fmax,
)
from rune_shape.stroke_joins import arc_steps, collapse_collinear_vertices, offset_pt
from rune_shape.stroke_simple import boundary_is_simple

comptime MIN_HYBRID_SEGS: Int = 16

comptime DIRECT_DONE: Int = 0
comptime DIRECT_NEED_HYBRID: Int = 1
comptime DIRECT_FALLBACK: Int = 2


struct DirectOutcome(Copyable, ImplicitlyCopyable):
    var kind: Int
    var failed_seg: Int  # -1 = None

    def __init__(out self, kind: Int, failed_seg: Int = -1):
        self.kind = kind
        self.failed_seg = failed_seg


struct Corner(Copyable, ImplicitlyCopyable):
    """CornerKind: `is_turn == False` is Collinear; otherwise a Turn."""
    var is_turn: Bool
    var left_inner: Bool
    var t_in: Float64
    var inner: P2
    var has_miter: Bool
    var outer_miter: P2
    var sweep: Float64

    def __init__(out self):
        self.is_turn = False
        self.left_inner = False
        self.t_in = 0.0
        self.inner = P2(0.0)
        self.has_miter = False
        self.outer_miter = P2(0.0)
        self.sweep = 0.0


struct RibbonScratch(Copyable):
    var clean: List[P2]
    var starts: List[P2]
    var dirs: List[P2]
    var left_n: List[P2]
    var right_n: List[P2]
    var lens: List[Float64]
    var corners: List[Corner]
    var r_start: List[Int]
    var r_end: List[Int]
    var l_start: List[Int]
    var l_end: List[Int]
    var arc_verts: List[Int]
    var arc_start: List[Int]
    var arc_len: List[Int]
    var bnd_a: List[Int]
    var bnd_b: List[Int]
    var verts: List[F2]
    var tris: List[Tri]
    var raw: List[List[P2]]

    def __init__(out self):
        self.clean = List[P2]()
        self.starts = List[P2]()
        self.dirs = List[P2]()
        self.left_n = List[P2]()
        self.right_n = List[P2]()
        self.lens = List[Float64]()
        self.corners = List[Corner]()
        self.r_start = List[Int]()
        self.r_end = List[Int]()
        self.l_start = List[Int]()
        self.l_end = List[Int]()
        self.arc_verts = List[Int]()
        self.arc_start = List[Int]()
        self.arc_len = List[Int]()
        self.bnd_a = List[Int]()
        self.bnd_b = List[Int]()
        self.verts = List[F2]()
        self.tris = List[Tri]()
        self.raw = List[List[P2]]()


def to_world_f32(p: P2, anchor: P2) -> Optional[F2]:
    var wx = p[0] + anchor[0]
    var wy = p[1] + anchor[1]
    var fx = Float32(wx)
    var fy = Float32(wy)
    if isfinite(wx) and isfinite(wy) and isfinite(fx) and isfinite(fy):
        return Optional[F2](F2(fx, fy))
    return None


def push_vert(mut verts: List[F2], p: P2, anchor: P2) -> Int:
    """Returns the new vertex index, or -1 when the world position is not finite."""
    var v = to_world_f32(p, anchor)
    if not v:
        return -1
    verts.append(v.value())
    return len(verts) - 1


def push_tri_checked(verts: List[F2], mut tris: List[Tri], a: Int, b: Int, c: Int, mask: UInt32) -> Bool:
    var pa = verts[a]
    var pb = verts[b]
    var pc = verts[c]
    var area2 = (Float64(pb[0]) - Float64(pa[0])) * (Float64(pc[1]) - Float64(pa[1])) - (
        Float64(pb[1]) - Float64(pa[1])
    ) * (Float64(pc[0]) - Float64(pa[0]))
    if area2 <= 0.0 or not isfinite(area2):
        return False
    tris.append(Tri(a, b, c, mask))
    return True


def classify_corner(
    p: P2, d0: P2, d1: P2, l0: P2, l1: P2, r0: P2, r1: P2, min_len: Float64, hw: Float64,
    join: LineJoin, miter_limit: Float64,
) -> Optional[Corner]:
    var cross = d0[0] * d1[1] - d0[1] * d1[0]
    var dot = d0[0] * d1[0] + d0[1] * d1[1]
    if abs(cross) <= GEOM_EPS or (dot > 0.0 and hw * abs(cross) <= 1e-5):
        if dot >= 0.0:
            return Optional[Corner](Corner())
        return None
    var denom = 1.0 + dot
    if denom <= 1e-12:
        return None
    var t_in = (hw * abs(cross)) / denom
    if not isfinite(t_in) or t_in >= 0.99 * min_len:
        return None
    var left_inner = cross > 0.0
    var in0 = l0 if left_inner else r0
    var in1 = l1 if left_inner else r1
    var out0 = r0 if left_inner else l0
    var out1 = r1 if left_inner else l1
    var k = hw / denom
    var inner = P2(p[0] + (in0[0] + in1[0]) * k, p[1] + (in0[1] + in1[1]) * k)
    if not isfinite(inner[0]) or not isfinite(inner[1]):
        return None
    var c = Corner()
    c.is_turn = True
    c.left_inner = left_inner
    c.t_in = t_in
    c.inner = inner
    if join == LineJoin.Miter and denom * miter_limit * miter_limit >= 2.0:
        var mpt = P2(p[0] + (out0[0] + out1[0]) * k, p[1] + (out0[1] + out1[1]) * k)
        if isfinite(mpt[0]) and isfinite(mpt[1]):
            c.has_miter = True
            c.outer_miter = mpt
        else:
            return None
    if join == LineJoin.Round and not c.has_miter:
        var a = out0 if left_inner else out1
        var b = out1 if left_inner else out0
        var sw = atan2(a[0] * b[1] - a[1] * b[0], a[0] * b[0] + a[1] * b[1])
        if sw < 0.0:
            sw += TAU
        c.sweep = sw
    return Optional[Corner](c)


def corner_start_u(k: Corner) -> P2:
    if not k.is_turn:
        return P2(0.0, 0.0)
    var m = -k.t_in if k.has_miter else 0.0
    if k.left_inner:
        return P2(m, k.t_in)
    return P2(k.t_in, m)


def corner_end_u(k: Corner, length: Float64) -> P2:
    if not k.is_turn:
        return P2(length, length)
    var m = length + k.t_in if k.has_miter else length
    if k.left_inner:
        return P2(m, length - k.t_in)
    return P2(length - k.t_in, m)


def push_outer_pair(
    mut verts: List[F2], p: P2, n_prev: P2, n_cur: P2, hw: Float64, join: LineJoin, sweep: Float64,
    anchor: P2,
) -> Optional[Tuple[Int, Int]]:
    var va = push_vert(verts, offset_pt(p, n_prev, hw), anchor)
    if va < 0:
        return None
    var vb_opt = to_world_f32(offset_pt(p, n_cur, hw), anchor)
    if not vb_opt:
        return None
    var vb_pt = vb_opt.value()
    var steps = 1
    if join == LineJoin.Round and sweep > 1e-4:
        steps = arc_steps(hw, sweep)
    var vb: Int
    if steps <= 1 and vb_pt[0] == verts[va][0] and vb_pt[1] == verts[va][1]:
        vb = va
    else:
        vb = len(verts)
        verts.append(vb_pt)
    return Optional[Tuple[Int, Int]]((va, vb))


def emit_join_arc(
    center: P2, u_start: P2, sweep: Float64, hw: Float64, join: LineJoin, m_in: Int, first_v: Int,
    last_v: Int, anchor: P2, mut verts: List[F2], mut tris: List[Tri], mut arc_verts: List[Int],
) -> Optional[Tuple[Int, Int]]:
    var arc_start = len(arc_verts)
    var prev_v = first_v
    if join == LineJoin.Round and sweep > 1e-4:
        var steps = arc_steps(hw, sweep)
        if steps > 1:
            var a0 = atan2(u_start[1], u_start[0])
            for i in range(1, steps):
                var ang = a0 + sweep * Float64(i) / Float64(steps)
                var s = sin(ang)
                var c = cos(ang)
                var vo = to_world_f32(offset_pt(center, P2(c, s), hw), anchor)
                if not vo:
                    return None
                var v = vo.value()
                if (v[0] == verts[prev_v][0] and v[1] == verts[prev_v][1]) or (
                    v[0] == verts[last_v][0] and v[1] == verts[last_v][1]
                ):
                    continue
                var cur_v = len(verts)
                verts.append(v)
                arc_verts.append(cur_v)
                if not push_tri_checked(verts, tris, m_in, prev_v, cur_v, 0b010):
                    return None
                prev_v = cur_v
    if prev_v != last_v and not push_tri_checked(verts, tris, m_in, prev_v, last_v, 0b010):
        return None
    var arc_len = len(arc_verts) - arc_start
    return Optional[Tuple[Int, Int]]((arc_start, arc_len))


def emit_cap_arc(
    center: P2, u_start: P2, hw: Float64, start_v: Int, end_v: Int, anchor: P2,
    mut verts: List[F2], mut tris: List[Tri], mut bnd: List[Int],
) -> Bool:
    var steps = arc_steps(hw, PI)
    if steps <= 1:
        return False
    var a0 = atan2(u_start[1], u_start[0])
    var prev_v = start_v
    var first_arc = True
    for i in range(1, steps):
        var ang = a0 + PI * Float64(i) / Float64(steps)
        var s = sin(ang)
        var c = cos(ang)
        var vo = to_world_f32(offset_pt(center, P2(c, s), hw), anchor)
        if not vo:
            return False
        var v = vo.value()
        if (v[0] == verts[prev_v][0] and v[1] == verts[prev_v][1]) or (
            v[0] == verts[end_v][0] and v[1] == verts[end_v][1]
        ):
            continue
        var cur_v = len(verts)
        verts.append(v)
        bnd.append(cur_v)
        if prev_v != start_v:
            var mask: UInt32 = 0b011 if first_arc else 0b010
            first_arc = False
            if not push_tri_checked(verts, tris, start_v, prev_v, cur_v, mask):
                return False
        prev_v = cur_v
    if prev_v == start_v:
        return False
    var mask2: UInt32 = 0b011 if first_arc else 0b010
    return push_tri_checked(verts, tris, start_v, prev_v, end_v, mask2)


def _reject(m: Int, failed_seg: Int) -> DirectOutcome:
    if m >= MIN_HYBRID_SEGS:
        return DirectOutcome(DIRECT_NEED_HYBRID, failed_seg)
    return DirectOutcome(DIRECT_FALLBACK)


def _ext_n(cap: LineCap, n: P2, d: P2, s: Float64) -> P2:
    if cap == LineCap.Square:
        return P2(n[0] + d[0] * s, n[1] + d[1] * s)
    return n


def try_expand_direct_ribbon(
    points: List[P2], closed: Bool, anchor: P2, hw: Float64, cap: LineCap, join: LineJoin,
    miter_limit: Float64, mut sc: RibbonScratch,
) -> DirectOutcome:
    sc.verts.clear()
    sc.tris.clear()
    sc.clean.clear()
    for i in range(len(points)):
        var p = points[i]
        if len(sc.clean) == 0 or dist2_sq(sc.clean[len(sc.clean) - 1], p) > GEOM_EPS * GEOM_EPS:
            sc.clean.append(p)
    if closed:
        while len(sc.clean) > 1 and dist2_sq(sc.clean[0], sc.clean[len(sc.clean) - 1]) <= GEOM_EPS * GEOM_EPS:
            _ = sc.clean.pop()
    collapse_collinear_vertices(sc.clean, closed)
    if len(sc.clean) == 0:
        return DirectOutcome(DIRECT_DONE)
    if len(sc.clean) == 1:
        return DirectOutcome(DIRECT_FALLBACK)

    var n_pts = len(sc.clean)
    var raw_m = n_pts if closed else n_pts - 1
    sc.starts.clear()
    sc.dirs.clear()
    sc.left_n.clear()
    sc.right_n.clear()
    sc.lens.clear()
    for i in range(raw_m):
        var a = sc.clean[i]
        var b = sc.clean[(i + 1) % n_pts]
        var l = hypot(b[0] - a[0], b[1] - a[1])
        if l <= GEOM_EPS:
            continue
        var d = P2((b[0] - a[0]) / l, (b[1] - a[1]) / l)
        sc.starts.append(a)
        sc.dirs.append(d)
        sc.left_n.append(P2(-d[1], d[0]))
        sc.right_n.append(P2(d[1], -d[0]))
        sc.lens.append(l)

    var m = len(sc.dirs)
    if m == 0 or (closed and m < 3):
        return DirectOutcome(DIRECT_FALLBACK)

    # Step 1: classify interior corners.
    sc.corners.clear()
    for _ in range(m):
        sc.corners.append(Corner())
    var corner_start = 0 if closed else 1
    for i in range(corner_start, m):
        var prev = m - 1 if i == 0 else i - 1
        var kind = classify_corner(
            sc.starts[i], sc.dirs[prev], sc.dirs[i], sc.left_n[prev], sc.left_n[i], sc.right_n[prev],
            sc.right_n[i], min(sc.lens[prev], sc.lens[i]), hw, join, miter_limit,
        )
        if not kind:
            return _reject(m, i)
        sc.corners[i] = kind.value()

    # Step 2: verify every segment quad has strictly positive clearance on both offset edges.
    for s in range(m):
        var length = sc.lens[s]
        var u0: P2
        if not closed and s == 0:
            var ext = -hw if cap == LineCap.Square else 0.0
            u0 = P2(ext, ext)
        else:
            u0 = corner_start_u(sc.corners[s])
        var u1: P2
        if not closed and s + 1 == m:
            var ext = length + hw if cap == LineCap.Square else length
            u1 = P2(ext, ext)
        else:
            var nxt = 0 if s + 1 == m else s + 1
            u1 = corner_end_u(sc.corners[nxt], length)
        var min_gap = fmax(length * 1e-3, GEOM_EPS)
        if u1[0] - u0[0] <= min_gap or u1[1] - u0[1] <= min_gap:
            return _reject(m, s)

    # Step 3: allocate shared seam vertices.
    sc.r_start.clear()
    sc.r_end.clear()
    sc.l_start.clear()
    sc.l_end.clear()
    sc.r_start.resize(m, 0)
    sc.r_end.resize(m, 0)
    sc.l_start.resize(m, 0)
    sc.l_end.resize(m, 0)

    if not closed:
        var p0 = sc.clean[0]
        var pm = sc.clean[n_pts - 1]
        var last = m - 1
        var rs0 = push_vert(sc.verts, offset_pt(p0, _ext_n(cap, sc.right_n[0], sc.dirs[0], -1.0), hw), anchor)
        if rs0 < 0:
            return DirectOutcome(DIRECT_FALLBACK)
        var ls0 = push_vert(sc.verts, offset_pt(p0, _ext_n(cap, sc.left_n[0], sc.dirs[0], -1.0), hw), anchor)
        if ls0 < 0:
            return DirectOutcome(DIRECT_FALLBACK)
        var re1 = push_vert(sc.verts, offset_pt(pm, _ext_n(cap, sc.right_n[last], sc.dirs[last], 1.0), hw), anchor)
        if re1 < 0:
            return DirectOutcome(DIRECT_FALLBACK)
        var le1 = push_vert(sc.verts, offset_pt(pm, _ext_n(cap, sc.left_n[last], sc.dirs[last], 1.0), hw), anchor)
        if le1 < 0:
            return DirectOutcome(DIRECT_FALLBACK)
        sc.r_start[0] = rs0
        sc.l_start[0] = ls0
        sc.r_end[last] = re1
        sc.l_end[last] = le1

    for i in range(corner_start, m):
        var prev = m - 1 if i == 0 else i - 1
        var p = sc.starts[i]
        var k = sc.corners[i]
        if not k.is_turn:
            var rv = push_vert(sc.verts, offset_pt(p, sc.right_n[i], hw), anchor)
            if rv < 0:
                return DirectOutcome(DIRECT_FALLBACK)
            var lv = push_vert(sc.verts, offset_pt(p, sc.left_n[i], hw), anchor)
            if lv < 0:
                return DirectOutcome(DIRECT_FALLBACK)
            sc.r_end[prev] = rv
            sc.r_start[i] = rv
            sc.l_end[prev] = lv
            sc.l_start[i] = lv
        else:
            var iv = push_vert(sc.verts, k.inner, anchor)
            if iv < 0:
                return DirectOutcome(DIRECT_FALLBACK)
            var o_prev: Int
            var o_cur: Int
            if k.has_miter:
                var ov = push_vert(sc.verts, k.outer_miter, anchor)
                if ov < 0:
                    return DirectOutcome(DIRECT_FALLBACK)
                o_prev = ov
                o_cur = ov
            else:
                var n_a = sc.right_n[prev] if k.left_inner else sc.left_n[prev]
                var n_b = sc.right_n[i] if k.left_inner else sc.left_n[i]
                var pair = push_outer_pair(sc.verts, p, n_a, n_b, hw, join, k.sweep, anchor)
                if not pair:
                    return DirectOutcome(DIRECT_FALLBACK)
                o_prev = pair.value()[0]
                o_cur = pair.value()[1]
            if k.left_inner:
                sc.l_end[prev] = iv
                sc.l_start[i] = iv
                sc.r_end[prev] = o_prev
                sc.r_start[i] = o_cur
            else:
                sc.r_end[prev] = iv
                sc.r_start[i] = iv
                sc.l_end[prev] = o_prev
                sc.l_start[i] = o_cur

    # Step 4: segment quads.
    var flat_cap = cap != LineCap.Round
    for s in range(m):
        var r0 = sc.r_start[s]
        var r1 = sc.r_end[s]
        var l1 = sc.l_end[s]
        var l0 = sc.l_start[s]
        var start_cap = not closed and s == 0 and flat_cap
        var end_cap = not closed and s + 1 == m and flat_cap
        var m1: UInt32 = 0b010 | (UInt32(0b001) if start_cap else UInt32(0))
        var m2: UInt32 = 0b010 | (UInt32(0b001) if end_cap else UInt32(0))
        if not push_tri_checked(sc.verts, sc.tris, l0, r0, r1, m1) or not push_tri_checked(
            sc.verts, sc.tris, r1, l1, l0, m2
        ):
            return _reject(m, s)

    # Step 5: outer bevel / round join wedges.
    sc.arc_verts.clear()
    sc.arc_start.clear()
    sc.arc_len.clear()
    sc.arc_start.resize(m, 0)
    sc.arc_len.resize(m, 0)
    for i in range(corner_start, m):
        var prev = m - 1 if i == 0 else i - 1
        var k = sc.corners[i]
        if k.is_turn and not k.has_miter:
            var u_start: P2
            var m_in: Int
            var first_v: Int
            var last_v: Int
            if k.left_inner:
                u_start = sc.right_n[prev]
                m_in = sc.l_end[prev]
                first_v = sc.r_end[prev]
                last_v = sc.r_start[i]
            else:
                u_start = sc.left_n[i]
                m_in = sc.r_end[prev]
                first_v = sc.l_start[i]
                last_v = sc.l_end[prev]
            var rng = emit_join_arc(
                sc.starts[i], u_start, k.sweep, hw, join, m_in, first_v, last_v, anchor, sc.verts,
                sc.tris, sc.arc_verts,
            )
            if not rng:
                return _reject(m, i)
            sc.arc_start[i] = rng.value()[0]
            sc.arc_len[i] = rng.value()[1]

    # Step 6: boundary loops and open round caps.
    sc.bnd_a.clear()
    sc.bnd_b.clear()
    if not closed:
        sc.bnd_a.append(sc.r_start[0])
        for s in range(m):
            if s > 0 and sc.corners[s].is_turn and sc.corners[s].left_inner and not sc.corners[s].has_miter:
                var st = sc.arc_start[s]
                for q in range(st, st + sc.arc_len[s]):
                    sc.bnd_a.append(sc.arc_verts[q])
                if sc.r_start[s] != sc.r_end[s - 1]:
                    sc.bnd_a.append(sc.r_start[s])
            sc.bnd_a.append(sc.r_end[s])
        var last = m - 1
        if cap == LineCap.Round and not emit_cap_arc(
            sc.clean[n_pts - 1], sc.right_n[last], hw, sc.r_end[last], sc.l_end[last], anchor,
            sc.verts, sc.tris, sc.bnd_a,
        ):
            return _reject(m, last)
        sc.bnd_a.append(sc.l_end[last])
        for s in range(m - 1, -1, -1):
            if s + 1 < m and sc.corners[s + 1].is_turn and not sc.corners[s + 1].left_inner and not sc.corners[s + 1].has_miter:
                var st = sc.arc_start[s + 1]
                for q in range(st, st + sc.arc_len[s + 1]):
                    sc.bnd_a.append(sc.arc_verts[q])
                if sc.l_end[s] != sc.l_start[s + 1]:
                    sc.bnd_a.append(sc.l_end[s])
            sc.bnd_a.append(sc.l_start[s])
        if cap == LineCap.Round and not emit_cap_arc(
            sc.clean[0], sc.left_n[0], hw, sc.l_start[0], sc.r_start[0], anchor, sc.verts, sc.tris,
            sc.bnd_a,
        ):
            return _reject(m, 0)
    else:
        for s in range(m):
            sc.bnd_a.append(sc.r_start[s])
            var nxt = 0 if s + 1 == m else s + 1
            if sc.corners[nxt].is_turn and sc.corners[nxt].left_inner and not sc.corners[nxt].has_miter:
                if sc.r_end[s] != sc.r_start[nxt]:
                    sc.bnd_a.append(sc.r_end[s])
                var st = sc.arc_start[nxt]
                for q in range(st, st + sc.arc_len[nxt]):
                    sc.bnd_a.append(sc.arc_verts[q])
        for s in range(m - 1, -1, -1):
            sc.bnd_b.append(sc.l_end[s])
            var prev = m - 1 if s == 0 else s - 1
            if sc.corners[s].is_turn and not sc.corners[s].left_inner and not sc.corners[s].has_miter:
                if sc.l_start[s] != sc.l_end[prev]:
                    sc.bnd_b.append(sc.l_start[s])
                var st = sc.arc_start[s]
                for q in range(st, st + sc.arc_len[s]):
                    sc.bnd_b.append(sc.arc_verts[q])

    # Step 7: topological simplicity proof.
    if boundary_is_simple(sc.verts, sc.bnd_a, sc.bnd_b):
        return DirectOutcome(DIRECT_DONE)
    return _reject(m, -1)
