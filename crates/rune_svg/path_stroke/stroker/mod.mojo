# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/stroker.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Skia-matched path stroker: the Stroke style and the segment driver (step 69.7).

PathStroker and its lines, caps and joins are in core.mojo; the quad, conic and cubic curve code
is in curves.mojo (step 69.15's file). This module holds the driver that walks a PathBuf and
dispatches each segment kind, which is why it imports both.
"""

from rune_svg.geom import CAP_BUTT, JOIN_MITER, JOIN_BEVEL, Point
from rune_svg.path_data import PathBuf, SEG_CLOSE, SEG_CONIC, SEG_CUBIC, SEG_LINE, SEG_MOVE, SEG_QUAD
from rune_svg.path_geom import pt_is_finite
from rune_svg.path_stroke.dash import MAX_RES_SCALE, MIN_RES_SCALE
from rune_svg.path_stroke.stroker.core import MAX_STROKE_WIDTH, STROKE_OUTER, PathStroker
from rune_svg.path_stroke.stroker.curves import conic_to, cubic_to, quad_to


struct Stroke(Copyable, ImplicitlyCopyable, Movable):
    """Stroke style: width, miter limit, cap (CAP_*) and join (JOIN_*)."""

    var width: Float32
    var miter_limit: Float32
    var cap: Int
    var join: Int

    def __init__(out self, width: Float32):
        self.width = width
        self.miter_limit = 4.0
        self.cap = CAP_BUTT
        self.join = JOIN_MITER


def stroke_into(mut st: PathStroker, path: PathBuf, stroke: Stroke, res_scale_in: Float32, mut out: PathBuf) -> Bool:
    """Strokes path into out, reusing st's builders. False if the width is out of range or the
    outline is empty or invalid; out is then cleared."""
    var width = stroke.width
    var radius = width * 0.5
    var ok = (
        width - width == 0.0
        and width > 0.0
        and width <= MAX_STROKE_WIDTH
        and radius - radius == 0.0
        and radius > 0.0
        and res_scale_in - res_scale_in == 0.0
        and res_scale_in > 0.0
    )
    if ok:
        for k in range(len(path.points)):
            if not pt_is_finite(path.points[k]):
                ok = False
                break
    if ok:
        for k in range(len(path.weights)):
            var w = path.weights[k]
            if w - w != 0.0:
                ok = False
                break
    if not ok:
        out = PathBuf()
        return False
    var res_scale = res_scale_in
    if res_scale < MIN_RES_SCALE:
        res_scale = MIN_RES_SCALE
    if res_scale > MAX_RES_SCALE:
        res_scale = MAX_RES_SCALE

    var line_join = stroke.join
    var inv_miter_limit: Float32 = 0.0
    if line_join == JOIN_MITER:
        if stroke.miter_limit - stroke.miter_limit != 0.0 or stroke.miter_limit <= 1.0:
            line_join = JOIN_BEVEL
        else:
            inv_miter_limit = 1.0 / stroke.miter_limit

    st.res_scale = res_scale
    st.inv_res_scale = 1.0 / (res_scale * 4.0)
    st.inv_res_scale_squared = st.inv_res_scale * st.inv_res_scale

    # Skia turns a conic into quads in device space, a quarter pixel from it at most; the outline
    # here is in the path's own units, `res_scale` device pixels each.
    var conic_tol = 0.25 / res_scale
    st.inner.set_conic_tolerance(conic_tol)
    st.outer.set_conic_tolerance(conic_tol)
    st.cusper.set_conic_tolerance(conic_tol)

    st.radius = radius
    st.inv_miter_limit = inv_miter_limit

    st.first_normal = Point.zero()
    st.prev_normal = Point.zero()
    st.first_unit_normal = Point.zero()
    st.prev_unit_normal = Point.zero()
    st.first_pt = Point.zero()
    st.prev_pt = Point.zero()
    st.first_outer_pt = Point.zero()
    st.first_outer_pt_index_in_contour = 0
    st.segment_count = -1
    st.first_is_line = False
    st.prev_is_line = False

    st.cap = stroke.cap
    st.join = line_join

    st.inner.clear()
    st.outer.clear()
    st.cusper.clear()

    st.stroke_type = STROKE_OUTER
    st.recursion_depth = 0
    st.found_tangents = False
    st.join_completed = False

    var iter = path.segments()
    iter.set_auto_close(True)
    while True:
        var seg_opt = iter.next()
        if not seg_opt:
            break
        var seg = seg_opt.value()
        if seg.kind == SEG_MOVE:
            st.move_to(seg.p0)
        elif seg.kind == SEG_LINE:
            st.line_to(seg.p0, True, iter)
        elif seg.kind == SEG_QUAD:
            quad_to(st, seg.p0, seg.p1, True, iter)
        elif seg.kind == SEG_CUBIC:
            cubic_to(st, seg.p0, seg.p1, seg.p2, True, iter)
        elif seg.kind == SEG_CONIC:
            conic_to(st, seg.p0, seg.p1, seg.weight, True, iter)
        elif seg.kind == SEG_CLOSE:
            if stroke.cap != CAP_BUTT:
                if st.has_only_move_to():
                    var first = st.first_pt
                    st.line_to_none(first)
                    continue
                if st.is_current_contour_empty():
                    continue
            st.finish_contour(True)

    st.finish_contour(False)
    var finished = st.outer.copy().finish()
    st.outer.clear()
    if finished:
        out = finished.value().copy()
        return True
    out = PathBuf()
    return False


def stroke(path: PathBuf, style: Stroke, res_scale: Float32) -> Optional[PathBuf]:
    """Strokes path into a new PathBuf, or None when stroke_into returns False."""
    var st = PathStroker()
    var out = PathBuf()
    if stroke_into(st, path, style, res_scale, out):
        return Optional(out^)
    return None
