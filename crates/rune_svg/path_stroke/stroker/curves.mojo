# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/stroker/curves.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Quad, weighted conic and cubic curve stroking for PathStroker (Skia SkPathStroker), step 69.15.

The upstream methods become free functions over `mut s: PathStroker` (see core.mojo for why).
Result and intersect kinds are RES_* and INTERSECT_* constants, not enums. Several-value results
are Tuples: quad/conic/cubic perp rays return (t_point, on_point, tangent).
"""

from rune_svg.geom import JOIN_ROUND, Point
from rune_svg.path_data import SegmentsIter
from rune_svg.path_geom import pt_set_length
from rune_svg.path_stroke.bezier import (
    chop_cubic_at2,
    eval_cubic_pos_at,
    eval_cubic_tangent_at,
    eval_quad_at,
    eval_quad_tangent_at,
    find_cubic_cusp,
    find_cubic_inflections,
)
from rune_svg.path_stroke.geom import NormalizedF32, NormalizedF32Exclusive, is_nearly_zero, pt_is_zero
from rune_svg.path_stroke.stroker.core import (
    STROKE_INNER,
    STROKE_OUTER,
    PathStroker,
    set_normal_unit_normal,
    set_normal_unit_normal2,
)
from rune_svg.path_stroke.stroker.reduce import (
    QuadConstruct,
    RED_DEGENERATE2,
    RED_DEGENERATE3,
    RED_LINE,
    RED_POINT,
    RED_DEGENERATE,
    check_conic_linear,
    check_cubic_linear,
    check_quad_linear,
    conic_eval,
    conic_eval_tangent,
    degenerate_vector,
    intersect_quad_ray,
    points_within_dist,
    pt_in_quad_bounds,
    pt_to_line,
    pt_to_tangent_line,
    sharp_angle,
)

comptime RES_SPLIT: Int = 0
comptime RES_DEGENERATE: Int = 1
comptime RES_QUAD: Int = 2

comptime INTERSECT_CTRL_PT: Int = 0
comptime INTERSECT_RESULT_TYPE: Int = 1

comptime QUAD_RECURSIVE_LIMIT: Int = 3
comptime CONIC_RECURSIVE_LIMIT: Int = 2


def _recursive_limit(i: Int) -> Int:
    """RECURSIVE_LIMITS[i]: 3x limits seen in practice for cubics (5, 26) and quads/conics (11)."""
    if i == 0:
        return 15
    if i == 1:
        return 78
    return 33


def _stroke_quad_to(mut s: PathStroker, c: Point, p: Point):
    if s.stroke_type == STROKE_OUTER:
        s.outer.quad_to(c.x, c.y, p.x, p.y)
    else:
        s.inner.quad_to(c.x, c.y, p.x, p.y)


def _stroke_line_to(mut s: PathStroker, p: Point):
    if s.stroke_type == STROKE_OUTER:
        s.outer.line_to(p.x, p.y)
    else:
        s.inner.line_to(p.x, p.y)


def _add_degenerate_line(mut s: PathStroker, qp: QuadConstruct):
    _stroke_line_to(s, qp.quad[2])


def _finite(p: Point) -> Bool:
    return p.x - p.x == 0.0 and p.y - p.y == 0.0


def _fmax(a: Float32, b: Float32) -> Float32:
    """f32::max: a NaN operand yields the other operand."""
    if a != a:
        return b
    if b != b:
        return a
    return a if a > b else b


def _init_quad(mut s: PathStroker, stroke_type: Int, start: NormalizedF32, end: NormalizedF32, mut qp: QuadConstruct):
    s.stroke_type = stroke_type
    s.found_tangents = False
    _ = qp.init(start, end)


def _set_ray_points(s: PathStroker, tp: Point, dxy_in: Point) -> Tuple[Point, Point]:
    """Returns (on_point, tangent) for the offset of tp by the radius along dxy."""
    var dxy = dxy_in
    var r = pt_set_length(dxy, s.radius)
    if r[0]:
        dxy = r[1]
    else:
        dxy = Point(s.radius, 0.0)
    var flip = Float32(s.stroke_type)
    return (Point(tp.x + flip * dxy.y, tp.y - flip * dxy.x), dxy)


def _quad_perp_ray(s: PathStroker, quad: List[Point], t: NormalizedF32) -> Tuple[Point, Point, Point]:
    var tp = eval_quad_at(quad, t)
    var dxy = eval_quad_tangent_at(quad, t)
    if pt_is_zero(dxy):
        dxy = quad[2] - quad[0]
    var r = _set_ray_points(s, tp, dxy)
    return (tp, r[0], r[1])


def _conic_perp_ray(s: PathStroker, conic: List[Point], weight: Float32, t: NormalizedF32) -> Tuple[Point, Point, Point]:
    var tp = conic_eval(conic, weight, t.get())
    var dxy = conic_eval_tangent(conic, weight, t.get())
    if pt_is_zero(dxy):
        dxy = conic[2] - conic[0]
    var r = _set_ray_points(s, tp, dxy)
    return (tp, r[0], r[1])


def _cubic_perp_ray(s: PathStroker, cubic: List[Point], t: NormalizedF32) -> Tuple[Point, Point, Point]:
    var tp = eval_cubic_pos_at(cubic, t)
    var dxy = eval_cubic_tangent_at(cubic, t)
    if dxy.x == 0.0 and dxy.y == 0.0:
        var c_points = cubic.copy()
        if is_nearly_zero(t.get()):
            dxy = cubic[2] - cubic[0]
        elif is_nearly_zero(1.0 - t.get()):
            dxy = cubic[3] - cubic[1]
        else:
            var te = NormalizedF32Exclusive.new(t.get())
            if te:
                var chopped = chop_cubic_at2(cubic, te.value())
                dxy = chopped[3] - chopped[2]
                if dxy.x == 0.0 and dxy.y == 0.0:
                    dxy = chopped[3] - chopped[1]
                    c_points = chopped.copy()
        if dxy.x == 0.0 and dxy.y == 0.0:
            dxy = c_points[3] - c_points[0]
    var r = _set_ray_points(s, tp, dxy)
    return (tp, r[0], r[1])


def _stroke_close_enough(s: PathStroker, stroke: List[Point], ray0: Point, ray1: Point, qp: QuadConstruct) -> Int:
    var stroke_mid = eval_quad_at(stroke, NormalizedF32.half())
    if points_within_dist(ray0, stroke_mid, s.inv_res_scale):
        return RES_SPLIT if sharp_angle(qp.quad) else RES_QUAD
    if not pt_in_quad_bounds(stroke, ray0, s.inv_res_scale):
        return RES_SPLIT

    var roots = intersect_quad_ray([ray0, ray1], stroke)
    if len(roots) != 1:
        return RES_SPLIT

    var quad_pt = eval_quad_at(stroke, roots[0].to_normalized())
    var error = s.inv_res_scale * (1.0 - abs(roots[0].get() - 0.5) * 2.0)
    if points_within_dist(ray0, quad_pt, error):
        return RES_SPLIT if sharp_angle(qp.quad) else RES_QUAD
    return RES_SPLIT


def _intersect_ray(s: PathStroker, kind: Int, mut qp: QuadConstruct) -> Int:
    var start = qp.quad[0]
    var end = qp.quad[2]
    var a_len = qp.tangent_start
    var b_len = qp.tangent_end

    var denom = a_len.cross(b_len)
    if denom == 0.0 or denom - denom != 0.0:
        qp.opposite_tangents = a_len.dot(b_len) < 0.0
        return RES_DEGENERATE

    qp.opposite_tangents = False
    var ab0 = start - end
    var numer_a = b_len.cross(ab0)
    var numer_b = a_len.cross(ab0)
    if (numer_a >= 0.0) == (numer_b >= 0.0):
        var dist1 = pt_to_tangent_line(start, end, qp.tangent_end)
        var dist2 = pt_to_tangent_line(end, start, qp.tangent_start)
        return RES_DEGENERATE if _fmax(dist1, dist2) <= s.inv_res_scale_squared else RES_SPLIT

    numer_a = numer_a / denom
    if numer_a > numer_a - 1.0:
        if kind == INTERSECT_CTRL_PT:
            qp.quad[1] = Point(start.x + qp.tangent_start.x * numer_a, start.y + qp.tangent_start.y * numer_a)
        return RES_QUAD

    qp.opposite_tangents = a_len.dot(b_len) < 0.0
    return RES_DEGENERATE


def _cubic_quad_ends(s: PathStroker, cubic: List[Point], mut qp: QuadConstruct):
    if not qp.start_set:
        var r = _cubic_perp_ray(s, cubic, qp.start_t)
        qp.quad[0] = r[1]
        qp.tangent_start = r[2]
        qp.start_set = True
    if not qp.end_set:
        var r = _cubic_perp_ray(s, cubic, qp.end_t)
        qp.quad[2] = r[1]
        qp.tangent_end = r[2]
        qp.end_set = True


def _tangents_meet(s: PathStroker, cubic: List[Point], mut qp: QuadConstruct) -> Int:
    _cubic_quad_ends(s, cubic, qp)
    return _intersect_ray(s, INTERSECT_RESULT_TYPE, qp)


def _compare_quad_quad(s: PathStroker, quad: List[Point], mut qp: QuadConstruct) -> Int:
    if not qp.start_set:
        var r = _quad_perp_ray(s, quad, qp.start_t)
        qp.quad[0] = r[1]
        qp.tangent_start = r[2]
        qp.start_set = True
    if not qp.end_set:
        var r = _quad_perp_ray(s, quad, qp.end_t)
        qp.quad[2] = r[1]
        qp.tangent_end = r[2]
        qp.end_set = True

    var rt = _intersect_ray(s, INTERSECT_CTRL_PT, qp)
    if rt != RES_QUAD:
        return rt

    var r = _quad_perp_ray(s, quad, qp.mid_t)
    var ray1 = r[0]
    var ray0 = r[1]
    return _stroke_close_enough(s, qp.quad.copy(), ray0, ray1, qp)


def _compare_quad_conic(s: PathStroker, conic: List[Point], weight: Float32, mut qp: QuadConstruct) -> Int:
    if not qp.start_set:
        var r = _conic_perp_ray(s, conic, weight, qp.start_t)
        qp.quad[0] = r[1]
        qp.tangent_start = r[2]
        qp.start_set = True
    if not qp.end_set:
        var r = _conic_perp_ray(s, conic, weight, qp.end_t)
        qp.quad[2] = r[1]
        qp.tangent_end = r[2]
        qp.end_set = True

    var rt = _intersect_ray(s, INTERSECT_CTRL_PT, qp)
    if rt != RES_QUAD:
        return rt

    var r = _conic_perp_ray(s, conic, weight, qp.mid_t)
    var ray1 = r[0]
    var ray0 = r[1]
    return _stroke_close_enough(s, qp.quad.copy(), ray0, ray1, qp)


def _compare_quad_cubic(s: PathStroker, cubic: List[Point], mut qp: QuadConstruct) -> Int:
    _cubic_quad_ends(s, cubic, qp)
    var rt = _intersect_ray(s, INTERSECT_CTRL_PT, qp)
    if rt != RES_QUAD:
        return rt

    var r = _cubic_perp_ray(s, cubic, qp.mid_t)
    var ray1 = r[0]
    var ray0 = r[1]
    return _stroke_close_enough(s, qp.quad.copy(), ray0, ray1, qp)


def _cubic_mid_on_line(s: PathStroker, cubic: List[Point], qp: QuadConstruct) -> Bool:
    var r = _cubic_perp_ray(s, cubic, qp.mid_t)
    var stroke_mid = r[1]
    return pt_to_line(stroke_mid, qp.quad[0], qp.quad[2]) < s.inv_res_scale_squared


def _quad_stroke(mut s: PathStroker, quad: List[Point], mut qp: QuadConstruct) -> Bool:
    var result_type = _compare_quad_quad(s, quad, qp)
    if result_type == RES_QUAD:
        _stroke_quad_to(s, qp.quad[1], qp.quad[2])
        return True
    if result_type == RES_DEGENERATE:
        _add_degenerate_line(s, qp)
        return True
    if not _finite(qp.quad[2]):
        return False

    s.recursion_depth += 1
    if s.recursion_depth > _recursive_limit(QUAD_RECURSIVE_LIMIT):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True

    var half = QuadConstruct()
    if not half.init_with_start(qp):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True
    if not _quad_stroke(s, quad, half):
        return False

    if not half.init_with_end(qp):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True
    if not _quad_stroke(s, quad, half):
        return False

    s.recursion_depth -= 1
    return True


def _conic_stroke(mut s: PathStroker, conic: List[Point], weight: Float32, mut qp: QuadConstruct) -> Bool:
    var result_type = _compare_quad_conic(s, conic, weight, qp)
    if result_type == RES_QUAD:
        _stroke_quad_to(s, qp.quad[1], qp.quad[2])
        return True
    if result_type == RES_DEGENERATE:
        _add_degenerate_line(s, qp)
        return True
    if not _finite(qp.quad[2]):
        return False

    s.recursion_depth += 1
    if s.recursion_depth > _recursive_limit(CONIC_RECURSIVE_LIMIT):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True

    var half = QuadConstruct()
    if not half.init_with_start(qp):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True
    if not _conic_stroke(s, conic, weight, half):
        return False

    if not half.init_with_end(qp):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True
    if not _conic_stroke(s, conic, weight, half):
        return False

    s.recursion_depth -= 1
    return True


def _cubic_stroke(mut s: PathStroker, cubic: List[Point], mut qp: QuadConstruct) -> Bool:
    if not s.found_tangents:
        var result_type = _tangents_meet(s, cubic, qp)
        if result_type != RES_QUAD:
            var ok = points_within_dist(qp.quad[0], qp.quad[2], s.inv_res_scale)
            if (result_type == RES_DEGENERATE or ok) and _cubic_mid_on_line(s, cubic, qp):
                _add_degenerate_line(s, qp)
                return True
        else:
            s.found_tangents = True

    if s.found_tangents:
        var result_type = _compare_quad_cubic(s, cubic, qp)
        if result_type == RES_QUAD:
            _stroke_quad_to(s, qp.quad[1], qp.quad[2])
            return True
        if result_type == RES_DEGENERATE and not qp.opposite_tangents:
            _add_degenerate_line(s, qp)
            return True

    if not _finite(qp.quad[2]):
        return False

    s.recursion_depth += 1
    if s.recursion_depth > _recursive_limit(1 if s.found_tangents else 0):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True

    var half = QuadConstruct()
    if not half.init_with_start(qp):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True
    if not _cubic_stroke(s, cubic, half):
        return False

    if not half.init_with_end(qp):
        _add_degenerate_line(s, qp)
        s.recursion_depth -= 1
        return True
    if not _cubic_stroke(s, cubic, half):
        return False

    s.recursion_depth -= 1
    return True


def _set_cubic_end_normal(s: PathStroker, cubic: List[Point], normal_ab: Point, unit_ab: Point) -> Tuple[Point, Point]:
    var degenerate_ab = degenerate_vector(cubic[1] - cubic[0])
    var degenerate_cb = degenerate_vector(cubic[3] - cubic[2])

    if degenerate_ab and degenerate_cb:
        return (normal_ab, unit_ab)
    var cd = cubic[3] - cubic[2]
    if degenerate_ab:
        degenerate_ab = degenerate_vector(cubic[2] - cubic[0])
    if degenerate_cb:
        cd = cubic[3] - cubic[1]
        degenerate_cb = degenerate_vector(cd)
    if degenerate_ab or degenerate_cb:
        return (normal_ab, unit_ab)
    var r = set_normal_unit_normal2(cd, s.radius)
    return (r[1], r[2])


def quad_to(mut s: PathStroker, p1: Point, p2: Point, use_iter: Bool, mut iter: SegmentsIter):
    var quad = List[Point]()
    quad.append(s.prev_pt)
    quad.append(p1)
    quad.append(p2)
    var reduced = check_quad_linear(quad)
    var reduction = reduced[0]
    var reduction_type = reduced[1]
    if reduction_type == RED_POINT or reduction_type == RED_LINE:
        s.line_to(p2, use_iter, iter)
        return
    if reduction_type == RED_DEGENERATE:
        s.line_to_none(reduction)
        var save_join = s.join
        s.join = JOIN_ROUND
        s.line_to_none(p2)
        s.join = save_join
        return

    var pre = s.pre_join_to(p1, False)
    if not pre[0]:
        s.line_to(p2, use_iter, iter)
        return
    var unit_ab = pre[2]
    var normal_ab = pre[1]

    var qp = QuadConstruct()
    _init_quad(s, STROKE_OUTER, NormalizedF32.zero(), NormalizedF32.one(), qp)
    _ = _quad_stroke(s, quad, qp)
    _init_quad(s, STROKE_INNER, NormalizedF32.zero(), NormalizedF32.one(), qp)
    _ = _quad_stroke(s, quad, qp)

    var bc = set_normal_unit_normal(quad[1], quad[2], s.res_scale, s.radius)
    var normal_bc = bc[1]
    var unit_bc = bc[2]
    if not bc[0]:
        normal_bc = normal_ab
        unit_bc = unit_ab
    s.post_join_to(p2, normal_bc, unit_bc)


def conic_to(mut s: PathStroker, p1: Point, p2: Point, weight: Float32, use_iter: Bool, mut iter: SegmentsIter):
    var conic = List[Point]()
    conic.append(s.prev_pt)
    conic.append(p1)
    conic.append(p2)
    var reduced = check_conic_linear(conic, weight)
    var reduction = reduced[0]
    var reduction_type = reduced[1]
    if reduction_type == RED_POINT or reduction_type == RED_LINE:
        s.line_to(p2, use_iter, iter)
        return
    if reduction_type == RED_DEGENERATE:
        s.line_to_none(reduction)
        var save_join = s.join
        s.join = JOIN_ROUND
        s.line_to_none(p2)
        s.join = save_join
        return

    var pre = s.pre_join_to(p1, False)
    if not pre[0]:
        s.line_to(p2, use_iter, iter)
        return
    var unit_ab = pre[2]
    var normal_ab = pre[1]

    var qp = QuadConstruct()
    _init_quad(s, STROKE_OUTER, NormalizedF32.zero(), NormalizedF32.one(), qp)
    _ = _conic_stroke(s, conic, weight, qp)
    _init_quad(s, STROKE_INNER, NormalizedF32.zero(), NormalizedF32.one(), qp)
    _ = _conic_stroke(s, conic, weight, qp)

    var bc = set_normal_unit_normal(conic[1], conic[2], s.res_scale, s.radius)
    var normal_bc = bc[1]
    var unit_bc = bc[2]
    if not bc[0]:
        normal_bc = normal_ab
        unit_bc = unit_ab
    s.post_join_to(p2, normal_bc, unit_bc)


def cubic_to(mut s: PathStroker, pt1: Point, pt2: Point, pt3: Point, use_iter: Bool, mut iter: SegmentsIter):
    var cubic = List[Point]()
    cubic.append(s.prev_pt)
    cubic.append(pt1)
    cubic.append(pt2)
    cubic.append(pt3)
    var reduction = List[Point]()
    reduction.append(Point.zero())
    reduction.append(Point.zero())
    reduction.append(Point.zero())
    var reduced = check_cubic_linear(cubic, reduction)
    var reduction_type = reduced[0]
    var tangent_pt = reduced[1]
    if reduction_type == RED_POINT or reduction_type == RED_LINE:
        s.line_to(pt3, use_iter, iter)
        return
    if reduction_type >= RED_DEGENERATE and reduction_type <= RED_DEGENERATE3:
        s.line_to_none(reduction[0])
        var save_join = s.join
        s.join = JOIN_ROUND
        if reduction_type >= RED_DEGENERATE2:
            s.line_to_none(reduction[1])
        if reduction_type == RED_DEGENERATE3:
            s.line_to_none(reduction[2])
        s.line_to_none(pt3)
        s.join = save_join
        return

    var pre = s.pre_join_to(tangent_pt, False)
    if not pre[0]:
        s.line_to(pt3, use_iter, iter)
        return
    var normal_ab = pre[1]
    var unit_ab = pre[2]

    var t_values = find_cubic_inflections(cubic)
    var last_t = NormalizedF32.zero()
    for index in range(len(t_values) + 1):
        var next_t = NormalizedF32.one()
        if index < len(t_values):
            next_t = t_values[index].to_normalized()
        var qp = QuadConstruct()
        _init_quad(s, STROKE_OUTER, last_t, next_t, qp)
        _ = _cubic_stroke(s, cubic, qp)
        _init_quad(s, STROKE_INNER, last_t, next_t, qp)
        _ = _cubic_stroke(s, cubic, qp)
        last_t = next_t

    var cusp = find_cubic_cusp(cubic)
    if cusp:
        var cusp_loc = eval_cubic_pos_at(cubic, cusp.value().to_normalized())
        s.cusper.push_circle(cusp_loc.x, cusp_loc.y, s.radius)

    var end = _set_cubic_end_normal(s, cubic, normal_ab, unit_ab)
    s.post_join_to(pt3, end[0], end[1])
