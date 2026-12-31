# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/morph.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Path primitives, affine path transform, arc-length-aligned path morphing (`MorphPath`,
`morph_paths`) and per-stroke trim slicing (`trim_path`) with wrap-around offsets.

Scratch is pooled per pthread through `rune_thread.ThreadKey`; trim and rest hooks are explicit
calls because the port's `RestHooks` registry is host-owned. The `*_into` helpers also take an
explicit `spare` list and a `mut` out-parameter. `Track<Path>::is_constant` and
`activity_at` are `path_track_is_constant` / `path_track_activity_at` (through `PathValue`, a wrapper
with `==`). The json-only `vertex_count` / `key_count` are deferred (json feature).
`Path.__eq__` is used where Rust compares `PartialEq` on paths.
"""

from std.math import isfinite, isnan
from rune_shape.path import Path, Subpath, V2, dist
from rune_shape.shape_gradient import F4
from rune_shape.shape import slice_polyline
from rune_vector.morph.scratch import (
    AlignedSubpath,
    MorphScratchGuard,
    TrimScratch,
    clear_and_cap_vec,
    recycle_path,
    recycle_aligned,
    recycle_points,
    take_points,
)
from rune_vector.track import (
    TIME_EPS,
    Track,
    TrackActivity,
    TrackEasing,
    TrackKey,
    f32_time_eps,
    last_active_key,
    norm_time_f64,
    track_activity_at,
    track_is_constant,
)
from rune_vector.lottie.shapes.rect_points import rounded_rect_points_libm
from rune_vector.transform import Affine2, libm_sin_cos

comptime TAU32: Float32 = 6.28318548202514648
comptime FRAC_PI_2_32: Float32 = 1.57079637050628662
# Optimal cubic Bezier handle ratio for a 90 degree elliptical arc (4 * (sqrt(2) - 1) / 3).
comptime KAPPA: Float32 = 0.5522848
# Upper bound on resampled vertices per subpath when morphing two arbitrary paths.
comptime MAX_MORPH_SAMPLES: Int = 512
# Exact cyclic alignment threshold; larger rings use coarse-to-fine search.
comptime EXACT_SHIFT_LIMIT: Int = 128


def _all_finite4(a: Float32, b: Float32, c: Float32, d: Float32) -> Bool:
    return isfinite(a) and isfinite(b) and isfinite(c) and isfinite(d)


def ellipse_path(center: V2, radius: V2) -> Path:
    """Closed ellipse at `center` with radii `radius`. Empty when an input is non-finite or a radius <= 0."""
    var scratch_state = MorphScratchGuard()
    var out = Path()
    ellipse_path_into(center, radius, scratch_state.scratch.spare, out)
    return out^


def ellipse_path_into(center: V2, radius: V2, mut spare: List[List[V2]], mut out: Path):
    """Writes an ellipse into `out`, taking and returning point buffers through `spare`."""
    recycle_path(out, spare)
    var cx = center[0]
    var cy = center[1]
    var rx = radius[0]
    var ry = radius[1]
    if not _all_finite4(cx, cy, rx, ry) or rx <= 0.0 or ry <= 0.0:
        return
    var kx = rx * KAPPA
    var ky = ry * KAPPA
    var start = take_points(spare, 64)
    start.append(V2(cx, cy - ry))
    var sub = Subpath()
    sub.points = start^
    sub.closed = False
    out.subpaths.append(sub^)
    out = (
        out^.cubic_to(V2(cx + kx, cy - ry), V2(cx + rx, cy - ky), V2(cx + rx, cy))
        .cubic_to(V2(cx + rx, cy + ky), V2(cx + kx, cy + ry), V2(cx, cy + ry))
        .cubic_to(V2(cx - kx, cy + ry), V2(cx - rx, cy + ky), V2(cx - rx, cy))
        .cubic_to(V2(cx - rx, cy - ky), V2(cx - kx, cy - ry), V2(cx, cy - ry))
        .close()
    )


def circle_path(center: V2, radius: Float32) -> Path:
    return ellipse_path(center, V2(radius, radius))


def rounded_rect_path(rect: F4, radii: F4) -> Path:
    """Closed rounded rectangle for `rect = [x, y, w, h]` and corner `radii = [tl, tr, br, bl]`."""
    var scratch_state = MorphScratchGuard()
    var out = Path()
    rounded_rect_path_into(rect, radii, scratch_state.scratch.spare, out)
    return out^


def rounded_rect_path_into(rect: F4, radii: F4, mut spare: List[List[V2]], mut out: Path):
    """Writes a rounded rectangle into `out`, recycling sharp-rectangle points through `spare`."""
    recycle_path(out, spare)
    var x = rect[0]
    var y = rect[1]
    var w = rect[2]
    var h = rect[3]
    if not (w > 0.0 and h > 0.0 and _all_finite4(x, y, w, h)):
        return
    var any_radius = False
    for i in range(4):
        if isfinite(radii[i]) and radii[i] > 0.0:
            any_radius = True
    if not any_radius:
        var pts = take_points(spare, 4)
        pts.append(V2(x, y))
        pts.append(V2(x + w, y))
        pts.append(V2(x + w, y + h))
        pts.append(V2(x, y + h))
        var sub = Subpath()
        sub.points = pts^
        sub.closed = True
        out.subpaths.append(sub^)
        return
    var pts = rounded_rect_points_libm(rect, radii)
    if len(pts) >= 3:
        var sub = Subpath()
        sub.points = pts^
        sub.closed = True
        out.subpaths.append(sub^)


def _ring(center: V2, count: Int, start: Float32, r_even: Float32, r_odd: Float32) -> Path:
    """Closed polygon of `count` points spaced evenly from `start`; even points at `r_even`, odd at `r_odd`."""
    var pts = List[V2]()
    for i in range(count):
        var ang = start + TAU32 * (Float32(i) / Float32(count))
        var sc = libm_sin_cos(ang)
        var s = sc[0]
        var c = sc[1]
        var r = r_even if i % 2 == 0 else r_odd
        pts.append(V2(center[0] + r * c, center[1] + r * s))
    return Path().polygon(pts^)


def regular_polygon_path(center: V2, radius: Float32, sides: Int, start_angle: Float32) -> Path:
    """Closed regular polygon with `sides >= 3`; `start_angle = -pi/2` puts the first vertex at 12 o'clock."""
    if sides < 3 or not _all_finite4(center[0], center[1], radius, start_angle) or radius <= 0.0:
        return Path()
    var n = sides
    if n > MAX_MORPH_SAMPLES:
        n = MAX_MORPH_SAMPLES
    return _ring(center, n, start_angle, radius, radius)


def star_path(
    center: V2, outer_radius: Float32, inner_radius: Float32, points: Int, start_angle: Float32
) -> Path:
    """Closed star with `points >= 2` outer spikes; non-finite `start_angle` means the top."""
    var ok = points >= 2 and outer_radius > 0.0 and inner_radius >= 0.0
    if not ok or not _all_finite4(center[0], center[1], outer_radius, inner_radius):
        return Path()
    var start = start_angle if isfinite(start_angle) else -FRAC_PI_2_32
    var half = points
    if half > MAX_MORPH_SAMPLES // 2:
        half = MAX_MORPH_SAMPLES // 2
    return _ring(center, half * 2, start, outer_radius, inner_radius)


def transform_path(path: Path, affine: Affine2) -> Path:
    """Copy of `path` with every point mapped through `affine`."""
    if not affine.is_finite() or affine.is_identity():
        return path.copy()
    var out = Path()
    for sub in path.subpaths:
        var pts = List[V2]()
        for p in sub.points:
            pts.append(affine.transform_point(p))
        var s = Subpath()
        s.points = pts^
        s.closed = sub.closed
        out.subpaths.append(s^)
    return out^


def subpath_length(points: List[V2], closed: Bool) -> Float32:
    """Open polyline length, plus the closing edge for closed subpaths with more than 2 points."""
    if len(points) < 2:
        return 0.0
    var open: Float32 = 0.0
    for i in range(len(points) - 1):
        open += dist(points[i], points[i + 1])
    if closed and len(points) > 2:
        open += dist(points[len(points) - 1], points[0])
    return open


def centroid(points: List[V2]) -> V2:
    """Mean of the finite points (origin when none are finite), summed in f64."""
    var sx: Float64 = 0.0
    var sy: Float64 = 0.0
    var count: Int = 0
    for p in points:
        if isfinite(p[0]) and isfinite(p[1]):
            sx += Float64(p[0])
            sy += Float64(p[1])
            count += 1
    var n = Float64(count)
    if count == 0:
        n = 1.0
    return V2(Float32(sx / n), Float32(sy / n))


def lerp(a: V2, b: V2, t: Float32) -> V2:
    return V2(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def _repeat(p: V2, count: Int) -> List[V2]:
    var out = List[V2]()
    for _ in range(count):
        out.append(p)
    return out^


def resample_subpath(points: List[V2], closed: Bool, count: Int) -> List[V2]:
    """Resamples a polyline to `count` points spaced uniformly by arc length.

    Open polylines put their last sample on their end point. Per-segment lengths are summed in the
    same order as `subpath_length`.
    """
    if count == 0 or len(points) == 0:
        return List[V2]()
    if len(points) == 1 or count == 1:
        return _repeat(points[0], count)
    var open = 0 if closed else 1
    var seg_count = len(points) - open
    var denom = Float32(count - open)
    var seg_dists = List[Float32]()
    var total: Float32 = 0.0
    for i in range(len(points) - 1):
        var d = dist(points[i], points[i + 1])
        seg_dists.append(d)
        total += d
    if closed:
        var wrap = dist(points[len(points) - 1], points[0])
        seg_dists.append(wrap)
        if len(points) > 2:
            total += wrap
    if not isfinite(total) or total <= 1e-6:
        return _repeat(points[0], count)
    var out = List[V2]()
    var seg_idx = 0
    var acc: Float32 = 0.0
    var seg_a = points[0]
    var seg_b = points[1]
    var seg_len = seg_dists[0]
    for i in range(count):
        var target = total * (Float32(i) / denom)
        while seg_idx + 1 < seg_count and acc + seg_len < target:
            acc += seg_len
            seg_idx += 1
            seg_a = points[seg_idx]
            seg_b = points[seg_idx + 1] if seg_idx + 1 < len(points) else points[0]
            seg_len = seg_dists[seg_idx]
        var f: Float32 = 0.0
        if seg_len > 1e-6:
            f = (target - acc) / seg_len
            if f < 0.0:
                f = 0.0
            if f > 1.0:
                f = 1.0
        out.append(lerp(seg_a, seg_b, f))
    return out^


def _resample_subpath_into(
    points: List[V2], closed: Bool, count: Int, mut seg_dists: List[Float32], mut out: List[V2]
):
    """Resamples into a recycled buffer while retaining segment-distance capacity in scratch."""
    out.clear()
    if count == 0 or len(points) == 0:
        return
    if len(points) == 1 or count == 1:
        for _ in range(count):
            out.append(points[0])
        return
    var open = 0 if closed else 1
    var seg_count = len(points) - open
    var denom = Float32(count - open)
    seg_dists.clear()
    var total: Float32 = 0.0
    for i in range(len(points) - 1):
        var d = dist(points[i], points[i + 1])
        seg_dists.append(d)
        total += d
    if closed:
        var wrap = dist(points[len(points) - 1], points[0])
        seg_dists.append(wrap)
        if len(points) > 2:
            total += wrap
    if not isfinite(total) or total <= 1e-6:
        for _ in range(count):
            out.append(points[0])
        return
    var seg_idx = 0
    var acc: Float32 = 0.0
    var seg_a = points[0]
    var seg_b = points[1]
    var seg_len = seg_dists[0]
    for i in range(count):
        var target = total * (Float32(i) / denom)
        while seg_idx + 1 < seg_count and acc + seg_len < target:
            acc += seg_len
            seg_idx += 1
            seg_a = points[seg_idx]
            seg_b = points[seg_idx + 1] if seg_idx + 1 < len(points) else points[0]
            seg_len = seg_dists[seg_idx]
        var f: Float32 = 0.0
        if seg_len > 1e-6:
            f = min(max((target - acc) / seg_len, 0.0), 1.0)
        out.append(lerp(seg_a, seg_b, f))


def _points_finite(points: List[V2]) -> Bool:
    for p in points:
        if not (isfinite(p[0]) and isfinite(p[1])):
            return False
    return True


def shift_cost(a: List[V2], b: List[V2], shift: Int) -> Float64:
    """Squared distance for `b` rotated left by `shift`, summed in f64 (differences taken in f32, as Rust)."""
    var n = len(a)
    if n == 0:
        return 0.0
    var split = n - shift
    var total: Float64 = 0.0
    for i in range(split):
        var dx = Float64(a[i][0] - b[shift + i][0])
        var dy = Float64(a[i][1] - b[shift + i][1])
        total += dx * dx + dy * dy
    for j in range(shift):
        var dx = Float64(a[split + j][0] - b[j][0])
        var dy = Float64(a[split + j][1] - b[j][1])
        total += dx * dx + dy * dy
    return total


def shift_cost_bounded(a: List[V2], b: List[V2], shift: Int, limit: Float64) -> Float64:
    """`shift_cost`, stopping once the sum reaches `limit` (only callers' `< best` decisions matter).

    Requires finite coordinates so every term is non-negative.
    """
    var n = len(a)
    if n == 0:
        return 0.0
    var split = n - shift
    var total: Float64 = 0.0
    for i in range(split):
        var dx = Float64(a[i][0] - b[shift + i][0])
        var dy = Float64(a[i][1] - b[shift + i][1])
        total += dx * dx + dy * dy
        if total >= limit:
            return total
    for j in range(shift):
        var dx = Float64(a[split + j][0] - b[j][0])
        var dy = Float64(a[split + j][1] - b[j][1])
        total += dx * dx + dy * dy
        if total >= limit:
            return total
    return total


def _cheapest(
    a: List[V2], b: List[V2], finite: Bool, best_in: Tuple[Int, Float64], shifts: List[Int]
) -> Tuple[Int, Float64]:
    """Folds `shifts` into `best_in`, keeping the earlier shift on ties."""
    var best = best_in
    for shift in shifts:
        var cost: Float64
        if finite:
            cost = shift_cost_bounded(a, b, shift, best[1])
        else:
            cost = shift_cost(a, b, shift)
        if cost < best[1]:
            best = (shift, cost)
    return best


def best_cyclic_shift(a: List[V2], b: List[V2]) -> Int:
    """Cyclic rotation of `b` minimizing squared distance to `a`, so closed contours do not twist."""
    var n = len(a)
    if n <= 1 or len(b) != n:
        return 0
    var finite = _points_finite(a) and _points_finite(b)
    var zero = (0, shift_cost(a, b, 0))
    if finite and zero[1] == 0.0:
        return 0
    if n <= EXACT_SHIFT_LIMIT:
        var all = List[Int]()
        for s in range(1, n):
            all.append(s)
        return _cheapest(a, b, finite, zero, all)[0]
    var stride = n // 64
    if stride < 2:
        stride = 2
    var coarse_list = List[Int]()
    var s = stride
    while s < n:
        coarse_list.append(s)
        s += stride
    var coarse = _cheapest(a, b, finite, zero, coarse_list)
    var c = coarse[0]
    var near = List[Int]()
    for d in range(1, stride + 1):
        near.append((c + d) % n)
        near.append((c + n - (d % n)) % n)
    return _cheapest(a, b, finite, coarse, near)[0]


def _resample_or_centroid(sub: Subpath, other: Subpath, n: Int) -> List[V2]:
    if len(sub.points) == 0:
        return _repeat(centroid(other.points), n)
    return resample_subpath(sub.points, sub.closed, n)


def _lone(sub: Subpath, grow: Bool) -> AlignedSubpath:
    """A subpath with no counterpart: its own samples against copies of its centroid."""
    var n = len(sub.points)
    if n > MAX_MORPH_SAMPLES:
        n = MAX_MORPH_SAMPLES
    var c = centroid(sub.points)
    var own = resample_subpath(sub.points, sub.closed, n)
    var collapsed = _repeat(c, n)
    if grow:
        return AlignedSubpath(collapsed^, own^, sub.closed)
    return AlignedSubpath(own^, collapsed^, sub.closed)


def align_paths(src: Path, dst: Path) -> List[AlignedSubpath]:
    """Aligns subpaths pairwise: equal vertex counts, cyclic-shift aligned when closed."""
    var out = List[AlignedSubpath]()
    var count = len(src.subpaths)
    if len(dst.subpaths) > count:
        count = len(dst.subpaths)
    for i in range(count):
        var has_a = i < len(src.subpaths)
        var has_b = i < len(dst.subpaths)
        if has_a and has_b:
            var sa = src.subpaths[i].copy()
            var sb = dst.subpaths[i].copy()
            if len(sa.points) == 0 and len(sb.points) == 0:
                continue
            var closed = sa.closed or sb.closed
            var min_pts = 2
            if closed:
                min_pts = 3
            var n = len(sa.points)
            if len(sb.points) > n:
                n = len(sb.points)
            if n < min_pts:
                n = min_pts
            if n > MAX_MORPH_SAMPLES:
                n = MAX_MORPH_SAMPLES
            var ra = _resample_or_centroid(sa, sb, n)
            var rb = _resample_or_centroid(sb, sa, n)
            if closed:
                var shift = best_cyclic_shift(ra, rb)
                var rotated = List[V2]()
                for k in range(len(rb)):
                    rotated.append(rb[(k + shift) % len(rb)])
                rb = rotated^
            out.append(AlignedSubpath(ra^, rb^, closed))
        elif has_a and len(src.subpaths[i].points) > 0:
            out.append(_lone(src.subpaths[i].copy(), False))
        elif has_b and len(dst.subpaths[i].points) > 0:
            out.append(_lone(dst.subpaths[i].copy(), True))
    return out^


def _resample_or_centroid_into(
    sub: Subpath, other: Subpath, n: Int, mut seg_dists: List[Float32], mut spare: List[List[V2]]
) -> List[V2]:
    var out = take_points(spare, n)
    if len(sub.points) == 0:
        var c = centroid(other.points)
        for _ in range(n):
            out.append(c)
    else:
        _resample_subpath_into(sub.points, sub.closed, n, seg_dists, out)
    return out^


def _lone_into(sub: Subpath, grow: Bool, mut seg_dists: List[Float32], mut spare: List[List[V2]]) -> AlignedSubpath:
    var n = min(len(sub.points), MAX_MORPH_SAMPLES)
    var c = centroid(sub.points)
    var own = take_points(spare, n)
    _resample_subpath_into(sub.points, sub.closed, n, seg_dists, own)
    var collapsed = take_points(spare, n)
    for _ in range(n):
        collapsed.append(c)
    if grow:
        return AlignedSubpath(collapsed^, own^, sub.closed)
    return AlignedSubpath(own^, collapsed^, sub.closed)


def _rotate_left(mut points: List[V2], shift: Int):
    """Rotates a point ring in place, preserving the pooled allocation."""
    var n = len(points)
    if n <= 1 or shift == 0:
        return
    var k = shift % n
    if k == 0:
        return
    var lo = 0
    var hi = k - 1
    while lo < hi:
        var tmp = points[lo]
        points[lo] = points[hi]
        points[hi] = tmp
        lo += 1
        hi -= 1
    lo = k
    hi = n - 1
    while lo < hi:
        var tmp = points[lo]
        points[lo] = points[hi]
        points[hi] = tmp
        lo += 1
        hi -= 1
    lo = 0
    hi = n - 1
    while lo < hi:
        var tmp = points[lo]
        points[lo] = points[hi]
        points[hi] = tmp
        lo += 1
        hi -= 1


def _align_paths_into(
    src: Path,
    dst: Path,
    mut seg_dists: List[Float32],
    mut spare: List[List[V2]],
    mut out: List[AlignedSubpath],
):
    """Writes pairwise-resampled subpaths into reusable scratch rings."""
    recycle_aligned(out, spare)
    var count = max(len(src.subpaths), len(dst.subpaths))
    for i in range(count):
        var has_a = i < len(src.subpaths)
        var has_b = i < len(dst.subpaths)
        if has_a and has_b:
            var sa = src.subpaths[i].copy()
            var sb = dst.subpaths[i].copy()
            if len(sa.points) == 0 and len(sb.points) == 0:
                continue
            var closed = sa.closed or sb.closed
            var min_pts = 3 if closed else 2
            var n = max(len(sa.points), len(sb.points))
            if n < min_pts:
                n = min_pts
            n = min(n, MAX_MORPH_SAMPLES)
            var ra = _resample_or_centroid_into(sa, sb, n, seg_dists, spare)
            var rb = _resample_or_centroid_into(sb, sa, n, seg_dists, spare)
            if closed:
                var shift = best_cyclic_shift(ra, rb)
                _rotate_left(rb, shift)
            out.append(AlignedSubpath(ra^, rb^, closed))
        elif has_a and len(src.subpaths[i].points) > 0:
            out.append(_lone_into(src.subpaths[i].copy(), False, seg_dists, spare))
        elif has_b and len(dst.subpaths[i].points) > 0:
            out.append(_lone_into(dst.subpaths[i].copy(), True, seg_dists, spare))


def _blend_aligned(aligned: List[AlignedSubpath], t_in: Float32) -> Path:
    var t = t_in
    if t < -0.5:
        t = -0.5
    if t > 1.5:
        t = 1.5
    var out = Path()
    for sub in aligned:
        var pts = List[V2]()
        var n = len(sub.from_pts)
        if len(sub.to_pts) < n:
            n = len(sub.to_pts)
        for k in range(n):
            pts.append(lerp(sub.from_pts[k], sub.to_pts[k], t))
        var s = Subpath()
        s.points = pts^
        s.closed = sub.closed
        out.subpaths.append(s^)
    return out^


def _blend_aligned_into(
    aligned: List[AlignedSubpath], t_in: Float32, mut spare: List[List[V2]], mut out: Path
):
    """Blends aligned subpaths into `out`, reusing any recycled result buffers."""
    recycle_path(out, spare)
    var t = min(max(t_in, -0.5), 1.5)
    for sub in aligned:
        var n = min(len(sub.from_pts), len(sub.to_pts))
        var pts = take_points(spare, n)
        for k in range(n):
            pts.append(lerp(sub.from_pts[k], sub.to_pts[k], t))
        var result = Subpath()
        result.points = pts^
        result.closed = sub.closed
        out.subpaths.append(result^)


def _copy_path_into(src: Path, mut spare: List[List[V2]], mut out: Path):
    """Copies a path into `out` using recycled point buffers when available."""
    recycle_path(out, spare)
    for source in src.subpaths:
        var points = take_points(spare, len(source.points))
        for p in source.points:
            points.append(p)
        var sub = Subpath()
        sub.points = points^
        sub.closed = source.closed
        out.subpaths.append(sub^)


def morph_paths(src: Path, dst: Path, t: Float32) -> Path:
    """Morph between two flattened paths by arc-length resampling and shortest-shift alignment.

    Extra subpaths collapse to or grow from their own centroid. Overshoot `t` in -0.5..=1.5 is kept.
    """
    if not isfinite(t) or t == 0.0 or src == dst:
        return src.copy()
    if t == 1.0:
        return dst.copy()
    var scratch_state = MorphScratchGuard()
    _align_paths_into(
        src,
        dst,
        scratch_state.scratch.seg_dists,
        scratch_state.scratch.spare,
        scratch_state.scratch.aligned,
    )
    var out = Path()
    _blend_aligned_into(scratch_state.scratch.aligned, t, scratch_state.scratch.spare, out)
    recycle_aligned(scratch_state.scratch.aligned, scratch_state.scratch.spare)
    return out^


def _trim_unit(v: Float32, nan: Float32) -> Float32:
    if isnan(v):
        return nan
    if v < 0.0:
        return 0.0
    if v > 1.0:
        return 1.0
    return v


def _rem_euclid1(v: Float32) -> Float32:
    """`v.rem_euclid(1.0)`: result in [0, 1); NaN for infinities."""
    var r = v % 1.0
    if r < 0.0:
        r += 1.0
    return r


def _append_length_slice(
    path: Path,
    lengths: List[Float32],
    mut ring: List[V2],
    from_d: Float32,
    to_d: Float32,
    mut out: Path,
):
    if to_d <= from_d + 1e-6:
        return
    var done: Float32 = 0.0
    for i in range(len(path.subpaths)):
        var len_i = lengths[i]
        if len_i > 0.0:
            var lo = from_d if from_d > done else done
            var hi = to_d if to_d < done + len_i else done + len_i
            if lo <= done + 1e-6 and hi >= done + len_i - 1e-6:
                out.subpaths.append(path.subpaths[i].copy())
            elif hi > lo + 1e-6:
                var src = path.subpaths[i].points.copy()
                if path.subpaths[i].closed and len(src) > 0:
                    ring.clear()
                    for pt in src:
                        ring.append(pt)
                    ring.append(src[0])
                    src = ring.copy()
                var cut = slice_polyline(src, lo - done, hi - done)
                if len(cut) >= 2:
                    var s = Subpath()
                    s.points = cut^
                    s.closed = False
                    out.subpaths.append(s^)
            done += len_i


def trim_path_into(
    path: Path, start: Float32, end: Float32, offset: Float32, mut scratch: TrimScratch, mut out: Path
):
    """Writes the trimmed `[start, end]` slice of `path` (shifted by wrapping `offset`) into `out`.
    Caches each subpath length once in `scratch.lengths` and recycles `out`'s buffers into `scratch.spare`."""
    _trim_path_into_lists(path, start, end, offset, scratch.lengths, scratch.ring, scratch.spare, out)


def _trim_path_into_lists(
    path: Path,
    start: Float32,
    end: Float32,
    offset: Float32,
    mut lengths: List[Float32],
    mut ring: List[V2],
    mut spare: List[List[V2]],
    mut out: Path,
):
    lengths.clear()
    ring.clear()
    recycle_path(out, spare)
    var s_in = _trim_unit(start, 0.0)
    var e_in = _trim_unit(end, 1.0)
    var span = e_in - s_in
    if span <= 1e-6 or len(path.subpaths) == 0:
        return
    if span >= 1.0 - 1e-6:
        out = path.copy()
        return
    var off = _rem_euclid1(offset)
    if not isfinite(off):
        off = 0.0
    var total: Float32 = 0.0
    for sub in path.subpaths:
        var l = subpath_length(sub.points, sub.closed)
        lengths.append(l)
        total += l
    if not isfinite(total) or total <= 1e-6:
        return
    var s0 = _rem_euclid1(s_in + off)
    var e0 = s0 + span
    if e0 <= 1.0:
        _append_length_slice(path, lengths, ring, s0 * total, e0 * total, out)
    else:
        _append_length_slice(path, lengths, ring, s0 * total, total, out)
        _append_length_slice(path, lengths, ring, 0.0, (e0 - 1.0) * total, out)


def trim_path(path: Path, start: Float32, end: Float32, offset: Float32) -> Path:
    """The normalized `[start, end]` slice (0..1) shifted by `offset` (wrapping modulo 1) along the arc length."""
    var scratch_state = MorphScratchGuard()
    var out = Path()
    _trim_path_into_lists(
        path,
        start,
        end,
        offset,
        scratch_state.scratch.lengths,
        scratch_state.scratch.ring,
        scratch_state.scratch.spare,
        out,
    )
    return out^


struct MorphSegment(Copyable):
    """Pre-aligned pose pair between two adjacent keyframes."""

    var t0: Float32
    var t1: Float32
    var easing: TrackEasing
    var aligned: List[AlignedSubpath]

    def __init__(out self, t0: Float32, t1: Float32, var easing: TrackEasing, var aligned: List[AlignedSubpath]):
        self.t0 = t0
        self.t1 = t1
        self.easing = easing^
        self.aligned = aligned^


def sample_path(track: Track[Path], time_secs: Float64) -> Path:
    """`Track::sample` for `Path`: holds at both ends, else lerps the segment via `morph_paths`."""
    var constant = track.as_constant()
    if constant:
        return constant.value().copy()
    var n = track.key_count()
    if n == 0:
        return Path()
    if n == 1:
        return track.keys[0].value.copy()
    var t = norm_time_f64(time_secs)
    var first_t = Float64(track.keys[0].time)
    var last_t = Float64(track.keys[n - 1].time)
    if t + f32_time_eps(first_t) <= first_t:
        return track.keys[0].value.copy()
    if t + f32_time_eps(last_t) >= last_t:
        return track.keys[n - 1].value.copy()
    var seg = last_active_key(track.keys, t)
    if seg + 1 >= n:
        return track.keys[n - 1].value.copy()
    var t0 = Float64(track.keys[seg].time)
    var t1 = Float64(track.keys[seg + 1].time)
    var seg_span = t1 - t0
    if seg_span <= TIME_EPS:
        return track.keys[seg + 1].value.copy()
    var u = (t - t0) / seg_span
    if u < 0.0:
        u = 0.0
    if u > 1.0:
        u = 1.0
    var eased = track.keys[seg].easing.eval(u, seg_span)
    return morph_paths(track.keys[seg].value, track.keys[seg + 1].value, eased)


struct PathValue(Copyable, Deinitable, Equatable):
    """`Path` wrapped with `==` so the generic `track_*` helpers accept `Track[Path]` (rune_shape gives
    `Path` no `Equatable` conformance, and Mojo 1.3 has no retroactive conformance)."""

    var path: Path

    def __init__(out self, var path: Path):
        self.path = path^

    def __eq__(self, other: Self) -> Bool:
        return self.path == other.path


def _as_value_track(track: Track[Path]) -> Track[PathValue]:
    var keys = List[TrackKey[PathValue]]()
    for i in range(len(track.keys)):
        keys.append(
            TrackKey[PathValue](
                track.keys[i].time, PathValue(track.keys[i].value.copy()), track.keys[i].easing.copy()
            )
        )
    var constant = Optional[PathValue](None)
    if track.const_value:
        constant = Optional[PathValue](PathValue(track.const_value.value().copy()))
    return Track[PathValue](constant^, keys^)


def path_track_is_constant(track: Track[Path]) -> Bool:
    """Upstream `Track<Path>::is_constant`: true when every pose is identical."""
    return track_is_constant(_as_value_track(track))


def path_track_activity_at(track: Track[Path], time_secs: Float64, forward: Bool) -> TrackActivity:
    """Upstream `Track<Path>::activity_at`: changing, flat-hold until a wake time, or static."""
    return track_activity_at(_as_value_track(track), time_secs, forward)


struct MorphPath(Copyable):
    """Keyframed path morph with per-segment alignment done once at construction."""

    var track: Track[Path]
    var segments: List[MorphSegment]

    def __init__(out self, var track: Track[Path], var segments: List[MorphSegment]):
        self.track = track^
        self.segments = segments^

    @staticmethod
    def from_track(var track: Track[Path]) -> MorphPath:
        """Compiles a `Track[Path]`: each adjacent pair is aligned unless it holds."""
        var segments = List[MorphSegment]()
        var n = track.key_count()
        for i in range(n - 1):
            var k0 = track.keys[i].copy()
            var k1 = track.keys[i + 1].copy()
            var hold = k0.value == k1.value or k0.easing.is_hold()
            var aligned = List[AlignedSubpath]()
            if not hold:
                aligned = align_paths(k0.value, k1.value)
            segments.append(MorphSegment(k0.time, k1.time, k0.easing.copy(), aligned^))
        return MorphPath(track^, segments^)

    @staticmethod
    def between(var src: Path, var dst: Path, duration: Float32, var easing: TrackEasing) -> MorphPath:
        """Morph from `src` at `t = 0` to `dst` at `t = duration`."""
        return MorphPath.from_track(Track[Path].at(0.0, src^).to(duration, dst^, easing^))

    def duration(self) -> Float32:
        return self.track.duration()

    def sample(self, time_secs: Float64) -> Path:
        """The morphed path at `time_secs`, using this thread's reusable point buffers."""
        var scratch_state = MorphScratchGuard()
        var out = Path()
        self.sample_into(time_secs, scratch_state.scratch.spare, out)
        return out^

    def sample_into(self, time_secs: Float64, mut spare: List[List[V2]], mut out: Path):
        """Samples into `out`, taking and returning its point buffers through `spare`."""
        recycle_path(out, spare)
        var n = len(self.segments)
        if n == 0:
            var sampled = sample_path(self.track, time_secs)
            _copy_path_into(sampled, spare, out)
            return
        var t = norm_time_f64(time_secs)
        var first_t = Float64(self.segments[0].t0)
        var last_t = Float64(self.segments[n - 1].t1)
        if t <= first_t + f32_time_eps(first_t) or t + f32_time_eps(last_t) >= last_t:
            var sampled = sample_path(self.track, t)
            _copy_path_into(sampled, spare, out)
            return
        var idx = 0
        var j = 1
        while j < n:
            var start_t = Float64(self.segments[j].t0)
            if start_t <= t + f32_time_eps(start_t):
                idx = j
                j += 1
            else:
                break
        var t0 = Float64(self.segments[idx].t0)
        var t1 = Float64(self.segments[idx].t1)
        var span = t1 - t0
        if span <= TIME_EPS or len(self.segments[idx].aligned) == 0:
            var sampled = sample_path(self.track, t)
            _copy_path_into(sampled, spare, out)
            return
        var u = (t - t0) / span
        if u < 0.0:
            u = 0.0
        if u > 1.0:
            u = 1.0
        var eased = self.segments[idx].easing.eval(u, span)
        if eased == 0.0 or eased == 1.0:
            var endpoint = t0 if eased == 0.0 else t1
            var sampled = sample_path(self.track, endpoint)
            _copy_path_into(sampled, spare, out)
            return
        _blend_aligned_into(self.segments[idx].aligned, eased, spare, out)

    def is_constant(self) -> Bool:
        """True when every pose is identical."""
        return path_track_is_constant(self.track)

    def activity_at(self, time_secs: Float64, forward: Bool) -> TrackActivity:
        """Flat-hold activity query used by the player for idle sleep."""
        return path_track_activity_at(self.track, time_secs, forward)
