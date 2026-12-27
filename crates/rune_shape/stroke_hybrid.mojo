# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/hybrid.rs
# and crates/rune-shape/src/stroke/hybrid/mask.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Localized hybrid direct-ribbon + local-patch expansion for large polylines."""
from std.math import isfinite, sin
from rune_shape.stroke_core import (
    P2, F2, Tri, LineCap, LineJoin, GEOM_EPS, PI, SQRT_2, dist2_sq, fmin, fmax, total_key,
    sort_order_by_key, Key2, eq2f,
)
from rune_shape.stroke_joins import offset_pt
from rune_shape.stroke_ribbon import (
    Corner, RibbonScratch, MIN_HYBRID_SEGS, classify_corner, corner_end_u, corner_start_u,
    emit_cap_arc, emit_join_arc, push_outer_pair, push_tri_checked, push_vert, to_world_f32,
)
from rune_shape.stroke_simple import point_seg_dist2, segments_touch_or_cross, traced_aa_boundary_is_simple
from rune_shape.stroke_contours import expand_piece_contours_capped_into, triangulate_snapped_contours

comptime MIN_MARGIN_SEGS: Int = 2
comptime MAX_PATCHES: Int = 16
comptime MAX_SINGLE_PATCH_SEGS: Int = 128
comptime MAX_TOTAL_PATCH_SEGS: Int = 256
comptime B4 = SIMD[DType.float64, 4]


struct CutPoint(Copyable, ImplicitlyCopyable):
    var p_cut: P2
    var r_f64: P2
    var l_f64: P2
    var r_f32: F2
    var l_f32: F2
    var r_idx: Int
    var l_idx: Int

    def __init__(out self, p_cut: P2, r_f64: P2, l_f64: P2, r_f32: F2, l_f32: F2):
        self.p_cut = p_cut
        self.r_f64 = r_f64
        self.l_f64 = l_f64
        self.r_f32 = r_f32
        self.l_f32 = l_f32
        self.r_idx = -1
        self.l_idx = -1


struct DirectRun(Copyable, ImplicitlyCopyable):
    var start_seg: Int
    var len: Int
    var start_cut: Int  # -1 = None
    var end_cut: Int

    def __init__(out self, start_seg: Int, len: Int, start_cut: Int, end_cut: Int):
        self.start_seg = start_seg
        self.len = len
        self.start_cut = start_cut
        self.end_cut = end_cut


struct PatchRun(Copyable, ImplicitlyCopyable):
    var first_bad: Int
    var bad_len: Int
    var start_cut: Int
    var end_cut: Int

    def __init__(out self, first_bad: Int, bad_len: Int, start_cut: Int, end_cut: Int):
        self.first_bad = first_bad
        self.bad_len = bad_len
        self.start_cut = start_cut
        self.end_cut = end_cut


struct ExpectedCut(Copyable, ImplicitlyCopyable):
    var u_pos: F2
    var v_pos: F2
    var u_idx: Int
    var v_idx: Int

    def __init__(out self, u_pos: F2, v_pos: F2, u_idx: Int, v_idx: Int):
        self.u_pos = u_pos
        self.v_pos = v_pos
        self.u_idx = u_idx
        self.v_idx = v_idx


struct HybridScratch(Copyable):
    var corner_opt: List[Optional[Corner]]
    var seg_ok: List[Bool]
    var cut_has: List[Bool]
    var cut_u: List[Float64]
    var in_patch: List[Bool]
    var cuts: List[CutPoint]
    var direct_runs: List[DirectRun]
    var patch_runs: List[PatchRun]
    var raw: List[List[P2]]

    def __init__(out self):
        self.corner_opt = List[Optional[Corner]]()
        self.seg_ok = List[Bool]()
        self.cut_has = List[Bool]()
        self.cut_u = List[Float64]()
        self.in_patch = List[Bool]()
        self.cuts = List[CutPoint]()
        self.direct_runs = List[DirectRun]()
        self.patch_runs = List[PatchRun]()
        self.raw = List[List[P2]]()


struct HybridSpec(Copyable, ImplicitlyCopyable):
    var closed: Bool
    var anchor: P2
    var hw: Float64
    var cap: LineCap
    var join: LineJoin
    var miter_limit: Float64

    def __init__(out self, closed: Bool, anchor: P2, hw: Float64, cap: LineCap, join: LineJoin, miter_limit: Float64):
        self.closed = closed
        self.anchor = anchor
        self.hw = hw
        self.cap = cap
        self.join = join
        self.miter_limit = miter_limit


def seg_end(sc: RibbonScratch, closed: Bool, m: Int, s: Int) -> P2:
    if s + 1 < m:
        return sc.starts[s + 1]
    if closed:
        return sc.starts[0]
    return sc.clean[len(sc.clean) - 1]


def seg_seg_dist2(a1: P2, b1: P2, a2: P2, b2: P2) -> Float64:
    if segments_touch_or_cross(a1, b1, a2, b2):
        return 0.0
    return fmin(
        fmin(point_seg_dist2(a1, a2, b2), point_seg_dist2(b1, a2, b2)),
        fmin(point_seg_dist2(a2, a1, b1), point_seg_dist2(b2, a1, b1)),
    )


def outer_miter_of(c: Optional[Corner]) -> Optional[P2]:
    if c:
        var k = c.value()
        if k.is_turn and k.has_miter:
            return Optional[P2](k.outer_miter)
    return None


def classify_segments(sc: RibbonScratch, spec: HybridSpec, mut hy: HybridScratch):
    var m = len(sc.dirs)
    var closed = spec.closed
    var hw = spec.hw
    hy.corner_opt.clear()
    for _ in range(m):
        hy.corner_opt.append(Optional[Corner](Corner()))
    for i in range(0 if closed else 1, m):
        var prev = m - 1 if i == 0 else i - 1
        hy.corner_opt[i] = classify_corner(
            sc.starts[i], sc.dirs[prev], sc.dirs[i], sc.left_n[prev], sc.left_n[i], sc.right_n[prev],
            sc.right_n[i], min(sc.lens[prev], sc.lens[i]), hw, spec.join, spec.miter_limit,
        )
    hy.seg_ok.clear()
    hy.seg_ok.resize(m, False)
    hy.cut_has.clear()
    hy.cut_has.resize(m, False)
    hy.cut_u.clear()
    hy.cut_u.resize(m, 0.0)
    for s in range(m):
        var length = sc.lens[s]
        var u0: P2
        if not closed and s == 0:
            var ext = -hw if spec.cap == LineCap.Square else 0.0
            u0 = P2(ext, ext)
        else:
            if not hy.corner_opt[s]:
                continue
            u0 = corner_start_u(hy.corner_opt[s].value())
        var u1: P2
        if not closed and s + 1 == m:
            var ext = length + hw if spec.cap == LineCap.Square else length
            u1 = P2(ext, ext)
        else:
            var nx = 0 if s + 1 == m else s + 1
            if not hy.corner_opt[nx]:
                continue
            u1 = corner_end_u(hy.corner_opt[nx].value(), length)
        var min_gap = fmax(length * 1e-3, GEOM_EPS)
        if u1[0] - u0[0] <= min_gap or u1[1] - u0[1] <= min_gap:
            continue
        hy.seg_ok[s] = True
        var u_lo = fmax(u0[0], u0[1])
        var u_hi = fmin(u1[0], u1[1])
        if u_hi - u_lo > 2.0 * min_gap:
            var u = 0.5 * (u_lo + u_hi)
            var p_cut = P2(sc.starts[s][0] + sc.dirs[s][0] * u, sc.starts[s][1] + sc.dirs[s][1] * u)
            var rw = to_world_f32(offset_pt(p_cut, sc.right_n[s], hw), spec.anchor)
            var lw = to_world_f32(offset_pt(p_cut, sc.left_n[s], hw), spec.anchor)
            if rw and lw:
                var r = rw.value()
                var l = lw.value()
                if not eq2f(r, l):
                    hy.cut_has[s] = True
                    hy.cut_u[s] = u


def mark_overlapping_segments(
    sc: RibbonScratch, closed: Bool, hw: Float64, endpoints_overlap: Bool, mut hy: HybridScratch
) -> Bool:
    var m = len(hy.seg_ok)
    if m < (4 if closed else 3):
        return True
    if not isfinite(hw) or hw <= 0.0:
        return False
    var prefix = List[Float64]()
    prefix.append(0.0)
    var total_len = Float64(0.0)
    for i in range(len(sc.lens)):
        total_len += sc.lens[i]
        prefix.append(total_len)
    if not isfinite(total_len):
        return False
    var pad = hw + 1e-3
    var boxes = List[B4]()
    var min_x = Float64.max_finite * 10.0
    var max_x = -Float64.max_finite * 10.0
    var min_y = Float64.max_finite * 10.0
    var max_y = -Float64.max_finite * 10.0
    var sum_x = Float64(0.0)
    var sum_y = Float64(0.0)
    for s in range(m):
        var a = sc.starts[s]
        var b = seg_end(sc, closed, m, s)
        var x0 = fmin(a[0], b[0])
        var x1 = fmax(a[0], b[0])
        var y0 = fmin(a[1], b[1])
        var y1 = fmax(a[1], b[1])
        var mp = outer_miter_of(hy.corner_opt[s])
        if mp:
            var mpt = mp.value()
            x0 = fmin(x0, mpt[0])
            x1 = fmax(x1, mpt[0])
            y0 = fmin(y0, mpt[1])
            y1 = fmax(y1, mpt[1])
        var bb = B4(x0 - pad, x1 + pad, y0 - pad, y1 + pad)
        if not (isfinite(bb[0]) and isfinite(bb[1]) and isfinite(bb[2]) and isfinite(bb[3])):
            return False
        min_x = fmin(min_x, bb[0])
        max_x = fmax(max_x, bb[1])
        min_y = fmin(min_y, bb[2])
        max_y = fmax(max_y, bb[3])
        sum_x += bb[1] - bb[0]
        sum_y += bb[3] - bb[2]
        boxes.append(bb)
    var use_y = sum_y * fmax(max_x - min_x, 1e-6) < sum_x * fmax(max_y - min_y, 1e-6)
    var pri_lo = 2 if use_y else 0
    var pri_hi = 3 if use_y else 1
    var sec_lo = 0 if use_y else 2
    var sec_hi = 1 if use_y else 3
    var order = List[Int]()
    var keys = List[Int64]()
    for i in range(m):
        order.append(i)
        keys.append(total_key(boxes[i][pri_lo]))
    sort_order_by_key(order, keys)

    var max_checks = m * 64 + 512
    var checks = 0
    var pi_hw = PI * hw
    var far_thresh2 = (2.0 * hw + 2e-3) * (2.0 * hw + 2e-3)
    var miter_thresh2 = (hw + 2e-3) * (hw + 2e-3)
    var cover = List[Int]()
    cover.resize(m + 1, 0)
    var any_covered = False
    for k1 in range(m):
        var idx1 = order[k1]
        var b1 = boxes[idx1]
        for k2 in range(k1 + 1, m):
            var idx2 = order[k2]
            var b2 = boxes[idx2]
            if b2[pri_lo] > b1[pri_hi]:
                break
            checks += 1
            if checks > max_checks:
                return False
            if b2[sec_lo] > b1[sec_hi] or b1[sec_lo] > b2[sec_hi]:
                continue
            var i = idx1 if idx1 < idx2 else idx2
            var j = idx2 if idx1 < idx2 else idx1
            if j == i + 1 or (closed and i == 0 and j == m - 1):
                continue
            var fwd = fmax(prefix[j] - prefix[i + 1], 0.0)
            var gap = fwd
            if closed:
                var wrap = fmax((total_len - prefix[j + 1]) + prefix[i], 0.0)
                gap = fmin(fwd, wrap)
            var far = gap >= pi_hw
            var thresh2: Float64
            if far:
                thresh2 = far_thresh2
            else:
                var t = 1.96 * hw * sin(gap / (2.0 * hw))
                thresh2 = t * t
            var a_i = sc.starts[i]
            var b_i = seg_end(sc, closed, m, i)
            var a_j = sc.starts[j]
            var b_j = seg_end(sc, closed, m, j)
            var hit = seg_seg_dist2(a_i, b_i, a_j, b_j) <= thresh2
            if not hit and far:
                var mi = outer_miter_of(hy.corner_opt[i])
                var mj = outer_miter_of(hy.corner_opt[j])
                if mi and point_seg_dist2(mi.value(), a_j, b_j) <= miter_thresh2:
                    hit = True
                elif mj and point_seg_dist2(mj.value(), a_i, b_i) <= miter_thresh2:
                    hit = True
            if not hit:
                continue
            var fwd_len = j - i + 1
            var wrap_len = (i + 1) + (m - j)
            var use_wrap = (closed or endpoints_overlap) and wrap_len < fwd_len
            var span_len = wrap_len if use_wrap else fwd_len
            if span_len > MAX_SINGLE_PATCH_SEGS:
                return False
            any_covered = True
            if use_wrap:
                cover[j] += 1
                cover[m] -= 1
                cover[0] += 1
                cover[i + 1] -= 1
            else:
                cover[i] += 1
                cover[j + 1] -= 1
    if any_covered:
        var active = 0
        for s in range(m):
            active += cover[s]
            if active > 0:
                hy.seg_ok[s] = False
    return True


def expand_patch_dir(
    sc: RibbonScratch, closed: Bool, margin_dist: Float64, aabb_pad2: Float64, bad_a: P2, bad_b: P2,
    start: Int, forward: Bool, hy_cut_has: List[Bool], mut in_patch: List[Bool],
) -> Bool:
    var m = len(in_patch)
    var dist = Float64(0.0)
    var steps = 0
    var cur = start
    while steps < MAX_SINGLE_PATCH_SEGS:
        var nxt: Int
        if forward:
            if not closed and cur + 1 == m:
                break
            nxt = 0 if cur + 1 == m else cur + 1
        else:
            if not closed and cur == 0:
                break
            nxt = m - 1 if cur == 0 else cur - 1
        var nxt_a = sc.starts[nxt]
        var nxt_b = seg_end(sc, closed, m, nxt)
        var need = (
            steps < MIN_MARGIN_SEGS
            or dist < margin_dist
            or not hy_cut_has[nxt]
            or seg_seg_dist2(nxt_a, nxt_b, bad_a, bad_b) <= aabb_pad2
        )
        if not need:
            break
        in_patch[nxt] = True
        dist += sc.lens[nxt]
        steps += 1
        cur = nxt
    return steps < MAX_SINGLE_PATCH_SEGS


def build_patch_mask(
    sc: RibbonScratch, closed: Bool, hw: Float64, pad_scale: Float64, mut hy: HybridScratch
) -> Int:
    """Returns the patch segment count, or -1 for None."""
    var m = len(hy.seg_ok)
    var max_total = min(m // 3, MAX_TOTAL_PATCH_SEGS)
    var raw_bad = 0
    for i in range(m):
        if not hy.seg_ok[i]:
            raw_bad += 1
    if raw_bad == 0 or raw_bad > max_total:
        return -1
    hy.in_patch.clear()
    hy.in_patch.resize(m, False)
    var aabb_pad = hw * fmin(pad_scale, 4.0) + 1e-3
    var aabb_pad2 = aabb_pad * aabb_pad
    var margin_dist = hw * 2.5
    for s in range(m):
        if hy.seg_ok[s]:
            continue
        hy.in_patch[s] = True
        var bad_a = sc.starts[s]
        var bad_b = seg_end(sc, closed, m, s)
        if not expand_patch_dir(sc, closed, margin_dist, aabb_pad2, bad_a, bad_b, s, False, hy.cut_has, hy.in_patch):
            return -1
        if not expand_patch_dir(sc, closed, margin_dist, aabb_pad2, bad_a, bad_b, s, True, hy.cut_has, hy.in_patch):
            return -1
    var changed = True
    while changed:
        changed = False
        for s in range(m):
            if hy.in_patch[s]:
                continue
            var prev_p = hy.in_patch[s - 1] if s > 0 else (closed and hy.in_patch[m - 1])
            var next_p = hy.in_patch[s + 1] if s + 1 < m else (closed and hy.in_patch[0])
            if (prev_p and next_p) or ((prev_p or next_p) and not hy.cut_has[s]):
                hy.in_patch[s] = True
                changed = True
    var patch_segs = 0
    for s in range(m):
        if hy.in_patch[s]:
            patch_segs += 1
    if patch_segs > 0 and patch_segs <= max_total and m - patch_segs >= 2:
        return patch_segs
    return -1


def make_cut(sc: RibbonScratch, seg: Int, u: Float64, hw: Float64, anchor: P2) -> Optional[CutPoint]:
    var p_cut = P2(sc.starts[seg][0] + sc.dirs[seg][0] * u, sc.starts[seg][1] + sc.dirs[seg][1] * u)
    var r_f64 = offset_pt(p_cut, sc.right_n[seg], hw)
    var l_f64 = offset_pt(p_cut, sc.left_n[seg], hw)
    var r32 = to_world_f32(r_f64, anchor)
    var l32 = to_world_f32(l_f64, anchor)
    if not r32 or not l32:
        return None
    if eq2f(r32.value(), l32.value()):
        return None
    return Optional[CutPoint](CutPoint(p_cut, r_f64, l_f64, r32.value(), l32.value()))


def partition_runs(sc: RibbonScratch, spec: HybridSpec, mut hy: HybridScratch) -> Bool:
    var closed = spec.closed
    var anchor = spec.anchor
    var hw = spec.hw
    hy.cuts.clear()
    hy.direct_runs.clear()
    hy.patch_runs.clear()
    var m = len(hy.in_patch)
    if closed:
        var anchor_seg = -1
        for s in range(m):
            if not hy.in_patch[s] and hy.in_patch[m - 1 if s == 0 else s - 1]:
                anchor_seg = s
                break
        if anchor_seg == -1:
            return False
        var pos = 0
        while pos < m:
            var s_start = (anchor_seg + pos) % m
            var start_pos = pos
            var is_patch = hy.in_patch[s_start]
            while pos < m and hy.in_patch[(anchor_seg + pos) % m] == is_patch:
                pos += 1
            var run_len = pos - start_pos
            if not is_patch:
                var s_end = (anchor_seg + pos - 1) % m
                var c_start = len(hy.cuts)
                if not hy.cut_has[s_start]:
                    return False
                var c0 = make_cut(sc, s_start, hy.cut_u[s_start], hw, anchor)
                if not c0:
                    return False
                hy.cuts.append(c0.value())
                var c_end = len(hy.cuts)
                if not hy.cut_has[s_end]:
                    return False
                var c1 = make_cut(sc, s_end, hy.cut_u[s_end], hw, anchor)
                if not c1:
                    return False
                hy.cuts.append(c1.value())
                hy.direct_runs.append(DirectRun(s_start, run_len, c_start, c_end))
            else:
                if run_len > MAX_SINGLE_PATCH_SEGS:
                    return False
                hy.patch_runs.append(PatchRun(s_start, run_len, -1, -1))
        var k = len(hy.direct_runs)
        if k == 0 or k != len(hy.patch_runs) or k > MAX_PATCHES:
            return False
        for i in range(k):
            hy.patch_runs[i].start_cut = hy.direct_runs[i].end_cut
            hy.patch_runs[i].end_cut = hy.direct_runs[(i + 1) % k].start_cut
    else:
        var pos = 0
        var last_direct_end_cut = -1
        while pos < m:
            var s_start = pos
            var is_patch = hy.in_patch[pos]
            while pos < m and hy.in_patch[pos] == is_patch:
                pos += 1
            var run_len = pos - s_start
            if not is_patch:
                var s_end = pos - 1
                var start_cut = -1
                if s_start > 0:
                    if not hy.cut_has[s_start]:
                        return False
                    var c0 = make_cut(sc, s_start, hy.cut_u[s_start], hw, anchor)
                    if not c0:
                        return False
                    start_cut = len(hy.cuts)
                    hy.cuts.append(c0.value())
                var end_cut = -1
                if s_end + 1 < m:
                    if not hy.cut_has[s_end]:
                        return False
                    var c1 = make_cut(sc, s_end, hy.cut_u[s_end], hw, anchor)
                    if not c1:
                        return False
                    end_cut = len(hy.cuts)
                    hy.cuts.append(c1.value())
                if len(hy.patch_runs) > 0:
                    var lp = len(hy.patch_runs) - 1
                    if hy.patch_runs[lp].end_cut == -1 and s_start > 0:
                        hy.patch_runs[lp].end_cut = start_cut
                hy.direct_runs.append(DirectRun(s_start, run_len, start_cut, end_cut))
                last_direct_end_cut = end_cut
            else:
                if run_len > MAX_SINGLE_PATCH_SEGS:
                    return False
                var start_cut = last_direct_end_cut if s_start > 0 else -1
                hy.patch_runs.append(PatchRun(s_start, run_len, start_cut, -1))
        if len(hy.direct_runs) == 0 or len(hy.patch_runs) == 0 or len(hy.patch_runs) > MAX_PATCHES:
            return False
    return True


def _ext_n(cap: LineCap, n: P2, d: P2, s: Float64) -> P2:
    if cap == LineCap.Square:
        return P2(n[0] + d[0] * s, n[1] + d[1] * s)
    return n


def emit_direct_run(
    run: DirectRun, hy: HybridScratch, mut cuts: List[CutPoint], spec: HybridSpec, sc: RibbonScratch,
    mut r_start: List[Int], mut r_end: List[Int], mut l_start: List[Int], mut l_end: List[Int],
    mut arc_verts: List[Int], mut verts: List[F2], mut tris: List[Tri],
) -> Bool:
    var m = len(sc.dirs)
    var closed = spec.closed
    var anchor = spec.anchor
    var hw = spec.hw
    var cap = spec.cap
    var join = spec.join
    var n_pts = len(sc.clean)
    var s0 = run.start_seg
    var sl = (run.start_seg + run.len - 1) % m

    if run.start_cut != -1:
        var cid = run.start_cut
        var r_idx = len(verts)
        var l_idx = len(verts) + 1
        verts.append(cuts[cid].r_f32)
        verts.append(cuts[cid].l_f32)
        cuts[cid].r_idx = r_idx
        cuts[cid].l_idx = l_idx
        r_start[s0] = r_idx
        l_start[s0] = l_idx
    else:
        if closed or s0 != 0:
            return False
        var p0 = sc.clean[0]
        var rs0 = push_vert(verts, offset_pt(p0, _ext_n(cap, sc.right_n[0], sc.dirs[0], -1.0), hw), anchor)
        if rs0 < 0:
            return False
        var ls0 = push_vert(verts, offset_pt(p0, _ext_n(cap, sc.left_n[0], sc.dirs[0], -1.0), hw), anchor)
        if ls0 < 0:
            return False
        r_start[0] = rs0
        l_start[0] = ls0

    if run.end_cut != -1:
        var cid = run.end_cut
        var r_idx = len(verts)
        var l_idx = len(verts) + 1
        verts.append(cuts[cid].r_f32)
        verts.append(cuts[cid].l_f32)
        cuts[cid].r_idx = r_idx
        cuts[cid].l_idx = l_idx
        r_end[sl] = r_idx
        l_end[sl] = l_idx
    else:
        if closed or sl + 1 != m:
            return False
        var pm = sc.clean[n_pts - 1]
        var re1 = push_vert(verts, offset_pt(pm, _ext_n(cap, sc.right_n[sl], sc.dirs[sl], 1.0), hw), anchor)
        if re1 < 0:
            return False
        var le1 = push_vert(verts, offset_pt(pm, _ext_n(cap, sc.left_n[sl], sc.dirs[sl], 1.0), hw), anchor)
        if le1 < 0:
            return False
        r_end[sl] = re1
        l_end[sl] = le1

    for t in range(1, run.len):
        var prev = (run.start_seg + t - 1) % m
        var cur = (run.start_seg + t) % m
        var p = sc.starts[cur]
        if not hy.corner_opt[cur]:
            return False
        var k = hy.corner_opt[cur].value()
        if not k.is_turn:
            var rv = push_vert(verts, offset_pt(p, sc.right_n[cur], hw), anchor)
            if rv < 0:
                return False
            var lv = push_vert(verts, offset_pt(p, sc.left_n[cur], hw), anchor)
            if lv < 0:
                return False
            r_end[prev] = rv
            r_start[cur] = rv
            l_end[prev] = lv
            l_start[cur] = lv
        else:
            var iv = push_vert(verts, k.inner, anchor)
            if iv < 0:
                return False
            var o_prev: Int
            var o_cur: Int
            if k.has_miter:
                var ov = push_vert(verts, k.outer_miter, anchor)
                if ov < 0:
                    return False
                o_prev = ov
                o_cur = ov
            else:
                var n_a = sc.right_n[prev] if k.left_inner else sc.left_n[prev]
                var n_b = sc.right_n[cur] if k.left_inner else sc.left_n[cur]
                var pair = push_outer_pair(verts, p, n_a, n_b, hw, join, k.sweep, anchor)
                if not pair:
                    return False
                o_prev = pair.value()[0]
                o_cur = pair.value()[1]
            if k.left_inner:
                l_end[prev] = iv
                l_start[cur] = iv
                r_end[prev] = o_prev
                r_start[cur] = o_cur
            else:
                r_end[prev] = iv
                r_start[cur] = iv
                l_end[prev] = o_prev
                l_start[cur] = o_cur

    var flat_cap = cap != LineCap.Round
    for t in range(run.len):
        var s = (run.start_seg + t) % m
        var r0 = r_start[s]
        var r1 = r_end[s]
        var l1 = l_end[s]
        var l0 = l_start[s]
        var m1: UInt32 = 0b010 | (UInt32(1) if (t == 0 and run.start_cut == -1 and flat_cap) else UInt32(0))
        var m2: UInt32 = 0b010 | (UInt32(1) if (t + 1 == run.len and run.end_cut == -1 and flat_cap) else UInt32(0))
        if not push_tri_checked(verts, tris, l0, r0, r1, m1) or not push_tri_checked(verts, tris, r1, l1, l0, m2):
            return False

    arc_verts.clear()
    for t in range(1, run.len):
        var prev = (run.start_seg + t - 1) % m
        var cur = (run.start_seg + t) % m
        var ko = hy.corner_opt[cur]
        if ko:
            var k = ko.value()
            if k.is_turn and not k.has_miter:
                var u_start: P2
                var m_in: Int
                var first_v: Int
                var last_v: Int
                if k.left_inner:
                    u_start = sc.right_n[prev]
                    m_in = l_end[prev]
                    first_v = r_end[prev]
                    last_v = r_start[cur]
                else:
                    u_start = sc.left_n[cur]
                    m_in = r_end[prev]
                    first_v = l_start[cur]
                    last_v = l_end[prev]
                var rr = emit_join_arc(
                    sc.starts[cur], u_start, k.sweep, hw, join, m_in, first_v, last_v, anchor, verts, tris,
                    arc_verts,
                )
                if not rr:
                    return False
    if run.start_cut == -1 and cap == LineCap.Round and not emit_cap_arc(
        sc.clean[0], sc.left_n[0], hw, l_start[0], r_start[0], anchor, verts, tris, arc_verts
    ):
        return False
    if run.end_cut == -1 and cap == LineCap.Round and not emit_cap_arc(
        sc.clean[n_pts - 1], sc.right_n[sl], hw, r_end[sl], l_end[sl], anchor, verts, tris, arc_verts
    ):
        return False
    return True


def append_patch_contours(
    pr: PatchRun, cuts: List[CutPoint], spec: HybridSpec, sc: RibbonScratch, mut raw: List[List[P2]]
):
    var m = len(sc.dirs)
    var patch_pts = List[P2]()
    if pr.start_cut != -1:
        patch_pts.append(cuts[pr.start_cut].p_cut)
    for step in range(pr.bad_len):
        patch_pts.append(sc.starts[(pr.first_bad + step) % m])
    patch_pts.append(seg_end(sc, spec.closed, m, (pr.first_bad + pr.bad_len - 1) % m))
    if pr.end_cut != -1:
        patch_pts.append(cuts[pr.end_cut].p_cut)
    var start_cap = LineCap.Butt if pr.start_cut != -1 else spec.cap
    var end_cap = LineCap.Butt if pr.end_cut != -1 else spec.cap
    var has_s = pr.start_cut != -1
    var has_e = pr.end_cut != -1
    var sr = cuts[pr.start_cut].r_f64 if has_s else P2(0.0)
    var sl = cuts[pr.start_cut].l_f64 if has_s else P2(0.0)
    var er = cuts[pr.end_cut].r_f64 if has_e else P2(0.0)
    var el = cuts[pr.end_cut].l_f64 if has_e else P2(0.0)
    expand_piece_contours_capped_into(
        patch_pts, False, P2(1.0, 0.0), spec.hw, start_cap, end_cap, has_s, sr, sl, has_e, er, el,
        spec.join, spec.miter_limit, raw,
    )


def push_expected_cuts(pr: PatchRun, cuts: List[CutPoint], mut out: List[ExpectedCut]):
    if pr.start_cut != -1:
        var c = cuts[pr.start_cut]
        out.append(ExpectedCut(c.l_f32, c.r_f32, c.l_idx, c.r_idx))
    if pr.end_cut != -1:
        var c = cuts[pr.end_cut]
        out.append(ExpectedCut(c.r_f32, c.l_f32, c.r_idx, c.l_idx))


struct PtKey(Copyable, ImplicitlyCopyable):
    var x: UInt32
    var y: UInt32

    def __init__(out self, x: UInt32, y: UInt32):
        self.x = x
        self.y = y

    def eq(self, o: PtKey) -> Bool:
        return self.x == o.x and self.y == o.y

    def lt(self, o: PtKey) -> Bool:
        return self.x < o.x or (self.x == o.x and self.y < o.y)


def pt_key(p: F2) -> PtKey:
    var nx = UInt32(0) if p[0] == 0.0 else bitcast_u32(p[0])
    var ny = UInt32(0) if p[1] == 0.0 else bitcast_u32(p[1])
    return PtKey(nx, ny)


def bitcast_u32(v: Float32) -> UInt32:
    from std.memory import bitcast
    return bitcast[DType.uint32](v)


def _edge_key(ku: PtKey, kv: PtKey) -> Key2:
    return Key2(Int(ku.x) * 4294967296 + Int(ku.y), Int(kv.x) * 4294967296 + Int(kv.y))


def add_edge_balance(mut bal: Dict[Key2, Int], ku: PtKey, kv: PtKey) -> Bool:
    if ku.eq(kv):
        return False
    if ku.lt(kv):
        var k = _edge_key(ku, kv)
        var c = bal.get(k)
        bal[k] = (c.value() if c else 0) + 1
    else:
        var k = _edge_key(kv, ku)
        var c = bal.get(k)
        bal[k] = (c.value() if c else 0) - 1
    return True


def resolve_and_weld_patch(
    anchor: P2, raw: List[List[P2]], expected_cuts: List[ExpectedCut], mut verts: List[F2], mut tris: List[Tri]
) -> Bool:
    var patch_verts = List[F2]()
    var patch_tris = List[Tri]()
    if len(raw) == 0 or not triangulate_snapped_contours(raw, anchor, patch_verts, patch_tris) or len(patch_tris) == 0:
        return False
    for ei in range(len(expected_cuts)):
        var ec = expected_cuts[ei]
        if ec.u_idx == -1 or ec.v_idx == -1:
            return False
        var ku = pt_key(ec.u_pos)
        var kv = pt_key(ec.v_pos)
        var found_ti = -1
        var found_bit = UInt32(0)
        for ti in range(len(patch_tris)):
            var t = patch_tris[ti]
            for e in range(3):
                var u = t.a
                var v = t.b
                var bit = UInt32(1)
                if e == 1:
                    u = t.b
                    v = t.c
                    bit = UInt32(2)
                elif e == 2:
                    u = t.c
                    v = t.a
                    bit = UInt32(4)
                var pu = pt_key(patch_verts[u])
                var pv = pt_key(patch_verts[v])
                if pu.eq(ku) and pv.eq(kv):
                    if (t.mask & bit) == 0 or found_ti != -1:
                        return False
                    found_ti = ti
                    found_bit = bit
                elif pu.eq(kv) and pv.eq(ku):
                    return False
        if found_ti == -1:
            return False
        patch_tris[found_ti].mask &= ~found_bit
    var edge_bal = Dict[Key2, Int]()
    for ti in range(len(patch_tris)):
        var t = patch_tris[ti]
        for e in range(3):
            var u = t.a
            var v = t.b
            var bit = UInt32(1)
            if e == 1:
                u = t.b
                v = t.c
                bit = UInt32(2)
            elif e == 2:
                u = t.c
                v = t.a
                bit = UInt32(4)
            if (t.mask & bit) == 0 and not add_edge_balance(edge_bal, pt_key(patch_verts[u]), pt_key(patch_verts[v])):
                return False
    for ei in range(len(expected_cuts)):
        var ec = expected_cuts[ei]
        if not add_edge_balance(edge_bal, pt_key(ec.v_pos), pt_key(ec.u_pos)):
            return False
    for item in edge_bal.items():
        if item.value != 0:
            return False
    var remap = List[Int]()
    for pi in range(len(patch_verts)):
        var pv = patch_verts[pi]
        var kp = pt_key(pv)
        var welded = -1
        for ei in range(len(expected_cuts)):
            var ec = expected_cuts[ei]
            if kp.eq(pt_key(ec.u_pos)):
                welded = ec.u_idx
                break
            elif kp.eq(pt_key(ec.v_pos)):
                welded = ec.v_idx
                break
        if welded == -1:
            welded = len(verts)
            verts.append(pv)
        remap.append(welded)
    for ti in range(len(patch_tris)):
        var t = patch_tris[ti]
        tris.append(Tri(remap[t.a], remap[t.b], remap[t.c], t.mask))
    return True


def try_expand_hybrid_ribbon(
    closed: Bool, anchor: P2, hw: Float64, cap: LineCap, join: LineJoin, miter_limit: Float64,
    failed_seg: Int, mut sc: RibbonScratch, mut hy: HybridScratch,
) -> Optional[Tuple[Int, Int]]:
    """Returns Some((direct_segs, patch_segs)); on None, sc.verts/tris are cleared."""
    sc.verts.clear()
    sc.tris.clear()
    hy.raw.clear()
    var m = len(sc.dirs)
    var n_pts = len(sc.clean)
    var expected_m = n_pts if closed else (n_pts - 1 if n_pts > 0 else 0)
    if m < MIN_HYBRID_SEGS or m != expected_m or (closed and m < 3):
        return None
    var pad_scale = Float64(1.0)
    if join == LineJoin.Miter:
        pad_scale = fmax(miter_limit, SQRT_2)
    elif cap == LineCap.Square:
        pad_scale = SQRT_2
    var spec = HybridSpec(closed, anchor, hw, cap, join, miter_limit)
    classify_segments(sc, spec, hy)
    if failed_seg != -1 and failed_seg < m:
        hy.seg_ok[failed_seg] = False
        if closed or failed_seg > 0:
            hy.seg_ok[m - 1 if failed_seg == 0 else failed_seg - 1] = False
    var endpoints_overlap = False
    if not closed:
        var end_pad = 2.5 * hw * pad_scale
        if dist2_sq(sc.clean[0], sc.clean[n_pts - 1]) <= end_pad * end_pad:
            hy.seg_ok[0] = False
            hy.seg_ok[m - 1] = False
            endpoints_overlap = True
    if not mark_overlapping_segments(sc, closed, hw, endpoints_overlap, hy):
        return None
    var all_ok = True
    for i in range(m):
        if not hy.seg_ok[i]:
            all_ok = False
    if all_ok:
        return None
    var patch_segs = build_patch_mask(sc, closed, hw, pad_scale, hy)
    if patch_segs == -1:
        return None
    if not partition_runs(sc, spec, hy):
        return None
    var np = len(hy.patch_runs)
    var merge_ends = (
        not closed and endpoints_overlap and np >= 2 and hy.patch_runs[0].start_cut == -1
        and hy.patch_runs[np - 1].end_cut == -1
    )
    if merge_ends and hy.patch_runs[0].bad_len + hy.patch_runs[np - 1].bad_len > MAX_SINGLE_PATCH_SEGS:
        return None

    sc.r_start.clear()
    sc.r_end.clear()
    sc.l_start.clear()
    sc.l_end.clear()
    sc.r_start.resize(m, 0)
    sc.r_end.resize(m, 0)
    sc.l_start.resize(m, 0)
    sc.l_end.resize(m, 0)

    var cuts = hy.cuts.copy()
    var corner_copy = HybridScratch()
    corner_copy.corner_opt = hy.corner_opt.copy()
    var r_start = sc.r_start.copy()
    var r_end = sc.r_end.copy()
    var l_start = sc.l_start.copy()
    var l_end = sc.l_end.copy()
    var arc_verts = sc.arc_verts.copy()
    var verts = sc.verts.copy()
    var tris = sc.tris.copy()
    for ri in range(len(hy.direct_runs)):
        var run = hy.direct_runs[ri]
        if not emit_direct_run(
            run, corner_copy, cuts, spec, sc, r_start, r_end, l_start, l_end, arc_verts, verts, tris,
        ):
            sc.verts.clear()
            sc.tris.clear()
            return None
    hy.cuts = cuts^
    sc.verts = verts^
    sc.tris = tris^
    sc.r_start = r_start^
    sc.r_end = r_end^
    sc.l_start = l_start^
    sc.l_end = l_end^
    sc.arc_verts = arc_verts^

    if merge_ends:
        var last = np - 1
        var raw = List[List[P2]]()
        append_patch_contours(hy.patch_runs[0], hy.cuts, spec, sc, raw)
        append_patch_contours(hy.patch_runs[last], hy.cuts, spec, sc, raw)
        var expected = List[ExpectedCut]()
        push_expected_cuts(hy.patch_runs[0], hy.cuts, expected)
        push_expected_cuts(hy.patch_runs[last], hy.cuts, expected)
        if not resolve_and_weld_patch(anchor, raw, expected, sc.verts, sc.tris):
            sc.verts.clear()
            sc.tris.clear()
            return None
    var range_start = 1 if merge_ends else 0
    var range_end = np - 1 if merge_ends else np
    for idx in range(range_start, range_end):
        var pr = hy.patch_runs[idx]
        var raw = List[List[P2]]()
        append_patch_contours(pr, hy.cuts, spec, sc, raw)
        var expected = List[ExpectedCut]()
        push_expected_cuts(pr, hy.cuts, expected)
        if not resolve_and_weld_patch(anchor, raw, expected, sc.verts, sc.tris):
            sc.verts.clear()
            sc.tris.clear()
            return None
    if not traced_aa_boundary_is_simple(sc.verts, sc.tris):
        sc.verts.clear()
        sc.tris.clear()
        return None
    return Optional[Tuple[Int, Int]]((m - patch_segs, patch_segs))
