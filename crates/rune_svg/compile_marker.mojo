# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/marker.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG `<marker>` vertex extraction, tangent orientation (`auto`, `auto-start-reverse`, `<angle>`),
`markerUnits`, and `viewBox` placement.
"""

from rune_libm.libm_invtrig import atan2
from rune_libm.libm_roots import hypot
from rune_libm.libm_trig import cosf, sinf

from rune_svg.compile_defs import rust_parse_f32
from rune_svg.compile_shapes import F32_TO_RAD, concat_tf, map_pt
from rune_svg.geom import Point, Transform
from rune_svg.path_data import (
    PathBuf,
    SEG_CLOSE,
    SEG_CONIC,
    SEG_CUBIC,
    SEG_LINE,
    SEG_MOVE,
    SEG_QUAD,
)
from rune_svg.svg_bytes import trim
from rune_svg.xml_mod import (
    Length,
    PreserveAspectRatio,
    ViewBox,
    XmlDoc,
    parse_view_box,
    view_box_transform,
)
from rune_svg.xml_types import NodeId

comptime MARKER_START: Int = 0
comptime MARKER_MID: Int = 1
comptime MARKER_END: Int = 2

comptime ORIENT_AUTO: Int = 0
comptime ORIENT_AUTO_START_REVERSE: Int = 1
comptime ORIENT_ANGLE: Int = 2

# Rust f32::to_degrees constant (57.2957795130823208767981548141051703_f32).
comptime F32_TO_DEG: Float32 = Float32(57.29577951308232)
comptime F32_PI: Float32 = 3.1415927


@fieldwise_init
struct MarkerPlacement(Copyable, ImplicitlyCopyable, Movable):
    var pos: Int
    var point: Point
    var angle_rad: Float32


@fieldwise_init
struct MarkerTf(Copyable, ImplicitlyCopyable, Movable):
    """Result of marker_transform: child transform, optional viewport clip, marker viewport."""

    var tf: Transform
    var has_clip: Bool
    var clip_rect: SIMD[DType.float32, 4]
    var clip_tf: Transform
    var marker_vp: SIMD[DType.float32, 2]


@fieldwise_init
struct _Vtx(Copyable, ImplicitlyCopyable, Movable):
    var pt: Point
    var din: Point
    var dout: Point


def _dist_sq(a: Point, b: Point) -> Float64:
    var d = hypot(Float64(a.x) - Float64(b.x), Float64(a.y) - Float64(b.y))
    return d * d


def _dir_len(d: Point) -> Float64:
    return hypot(Float64(d.x), Float64(d.y))


def _dir_len_sq(d: Point) -> Float64:
    var l = _dir_len(d)
    return l * l


def _non_zero_dir(a: Point, b: Point, fallback: Point) -> Point:
    if _dist_sq(a, b) > 1e-10:
        return Point(a.x - b.x, a.y - b.y)
    return Point(fallback.x - b.x, fallback.y - b.y)


def _dir_angle(d: Point) -> Float32:
    var len = _dir_len(d)
    if not (len == len and abs(len) < 1.7976931348623157e308) or len <= 1e-6:
        return 0.0
    return Float32(atan2(Float64(d.y), Float64(d.x)))


def _bisect_angle(din: Point, dout: Point) -> Float32:
    var li = _dir_len(din)
    var lo = _dir_len(dout)
    if not (li == li and abs(li) < 1.7976931348623157e308) or li <= 1e-6:
        return _dir_angle(dout)
    if not (lo == lo and abs(lo) < 1.7976931348623157e308) or lo <= 1e-6:
        return _dir_angle(din)
    var nx = Float64(din.x) / li + Float64(dout.x) / lo
    var ny = Float64(din.y) / li + Float64(dout.y) / lo
    var nl = hypot(nx, ny)
    if not (nl == nl and abs(nl) < 1.7976931348623157e308) or nl <= 1e-5:
        return _dir_angle(dout)
    return Float32(atan2(ny, nx))


def path_marker_placements(path: PathBuf) -> List[MarkerPlacement]:
    """Start, mid and end placements along path (Rust path_marker_placements)."""
    var subpaths = List[List[_Vtx]]()
    var sub_closed = List[Bool]()
    var cur_pts = List[_Vtx]()
    var start_pt = Point(0.0, 0.0)
    var last_pt = Point(0.0, 0.0)
    var closed = False
    var zero = Point(0.0, 0.0)

    var it = path.segments()
    while True:
        var so = it.next()
        if not so:
            break
        var seg = so.value()
        if seg.kind == SEG_MOVE:
            if len(cur_pts) > 0:
                subpaths.append(cur_pts.copy())
                sub_closed.append(closed)
                cur_pts = List[_Vtx]()
            start_pt = seg.p0
            last_pt = seg.p0
            closed = False
            cur_pts.append(_Vtx(seg.p0, zero, zero))
        elif seg.kind == SEG_LINE:
            var p = seg.p0
            var d = Point(p.x - last_pt.x, p.y - last_pt.y)
            if len(cur_pts) > 0:
                cur_pts[len(cur_pts) - 1].dout = d
            cur_pts.append(_Vtx(p, d, zero))
            last_pt = p
        elif seg.kind == SEG_QUAD or seg.kind == SEG_CONIC:
            var c = seg.p0
            var p = seg.p1
            var d_out = _non_zero_dir(c, last_pt, p)
            var d_in = _non_zero_dir(p, c, last_pt)
            if len(cur_pts) > 0:
                cur_pts[len(cur_pts) - 1].dout = d_out
            cur_pts.append(_Vtx(p, d_in, zero))
            last_pt = p
        elif seg.kind == SEG_CUBIC:
            var c1 = seg.p0
            var c2 = seg.p1
            var p = seg.p2
            var d_out: Point
            if _dist_sq(c1, last_pt) > 1e-10:
                d_out = Point(c1.x - last_pt.x, c1.y - last_pt.y)
            elif _dist_sq(c2, last_pt) > 1e-10:
                d_out = Point(c2.x - last_pt.x, c2.y - last_pt.y)
            else:
                d_out = Point(p.x - last_pt.x, p.y - last_pt.y)
            var d_in: Point
            if _dist_sq(p, c2) > 1e-10:
                d_in = Point(p.x - c2.x, p.y - c2.y)
            elif _dist_sq(p, c1) > 1e-10:
                d_in = Point(p.x - c1.x, p.y - c1.y)
            else:
                d_in = Point(p.x - last_pt.x, p.y - last_pt.y)
            if len(cur_pts) > 0:
                cur_pts[len(cur_pts) - 1].dout = d_out
            cur_pts.append(_Vtx(p, d_in, zero))
            last_pt = p
        elif seg.kind == SEG_CLOSE:
            if _dist_sq(start_pt, last_pt) > 1e-10:
                var d = Point(start_pt.x - last_pt.x, start_pt.y - last_pt.y)
                if len(cur_pts) > 0:
                    cur_pts[len(cur_pts) - 1].dout = d
                cur_pts.append(_Vtx(start_pt, d, zero))
            closed = True
            last_pt = start_pt

    if len(cur_pts) > 0:
        subpaths.append(cur_pts.copy())
        sub_closed.append(closed)

    var out = List[MarkerPlacement]()
    var total_subs = len(subpaths)
    for s_idx in range(total_subs):
        var pts = subpaths[s_idx].copy()
        var is_closed = sub_closed[s_idx]
        var n = len(pts)
        if n == 0:
            continue
        var first_out = pts[0].dout
        for i in range(n):
            var v = pts[i]
            var is_first = s_idx == 0 and i == 0
            var is_last = s_idx + 1 == total_subs and i + 1 == n
            var pos: Int
            if is_first:
                pos = MARKER_START
            elif is_last:
                pos = MARKER_END
            else:
                pos = MARKER_MID
            var angle: Float32
            if i == 0:
                angle = _dir_angle(v.dout)
            elif i + 1 == n:
                if is_closed and _dir_len_sq(first_out) > 1e-10:
                    angle = _bisect_angle(v.din, first_out)
                else:
                    angle = _dir_angle(v.din)
            else:
                angle = _bisect_angle(v.din, v.dout)
            out.append(MarkerPlacement(pos, v.pt, angle))
    return out^


@fieldwise_init
struct _Orient(Copyable, ImplicitlyCopyable, Movable):
    var kind: Int
    var deg: Float32


def _parse_orient(raw: Optional[String]) raises -> _Orient:
    if not raw:
        return _Orient(ORIENT_ANGLE, 0.0)
    var s = trim(raw.value())
    if s == "auto":
        return _Orient(ORIENT_AUTO, 0.0)
    if s == "auto-start-reverse":
        return _Orient(ORIENT_AUTO_START_REVERSE, 0.0)
    var deg: Optional[Float32] = None
    var b = s.as_bytes()
    if s.endswith("grad"):
        var v = rust_parse_f32(trim(String(unsafe_from_utf8=b[: len(b) - 4])))
        if v:
            deg = Optional(v.value() * 0.9)
    elif s.endswith("rad"):
        var v = rust_parse_f32(trim(String(unsafe_from_utf8=b[: len(b) - 3])))
        if v:
            deg = Optional(v.value() * F32_TO_DEG)
    elif s.endswith("turn"):
        var v = rust_parse_f32(trim(String(unsafe_from_utf8=b[: len(b) - 4])))
        if v:
            deg = Optional(v.value() * 360.0)
    else:
        var body = s
        if s.endswith("deg"):
            body = String(unsafe_from_utf8=b[: len(b) - 3])
        deg = rust_parse_f32(trim(body))
    var result: Float32 = 0.0
    if deg:
        var d = deg.value()
        if d == d and abs(d) <= Float32(3.4028234663852886e38):
            result = d
    return _Orient(ORIENT_ANGLE, result)


def marker_transform(
    doc: XmlDoc,
    marker_node: NodeId,
    placement: MarkerPlacement,
    stroke_width: Float32,
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
) raises -> Optional[MarkerTf]:
    """Child transform for one marker instance; None when the marker is not rendered."""
    var mw_opt = doc.attr(marker_node, "markerWidth")
    var mw = Float32(3.0)
    if mw_opt:
        var l = Length.parse(mw_opt.value())
        if l:
            mw = l.value().resolve(vp[0], font_size)
    var mh_opt = doc.attr(marker_node, "markerHeight")
    var mh = Float32(3.0)
    if mh_opt:
        var l = Length.parse(mh_opt.value())
        if l:
            mh = l.value().resolve(vp[1], font_size)
    if not (_fin(mw) and _fin(mh)) or mw <= 0.0 or mh <= 0.0:
        return None
    var mu = doc.attr(marker_node, "markerUnits")
    var units_user = mu.__bool__() and trim(mu.value()) == "userSpaceOnUse"
    var scale = Float32(1.0) if units_user else stroke_width
    if scale <= 0.0 or not _fin(scale):
        return None

    var orient = _parse_orient(doc.attr(marker_node, "orient"))
    var angle: Float32
    if orient.kind == ORIENT_AUTO:
        angle = placement.angle_rad
    elif orient.kind == ORIENT_AUTO_START_REVERSE:
        if placement.pos == MARKER_START:
            angle = placement.angle_rad + F32_PI
        else:
            angle = placement.angle_rad
    else:
        angle = orient.deg * F32_TO_RAD
    if not _fin(angle):
        angle = 0.0
    var s = sinf(angle)
    var c = cosf(angle)

    var vb_raw = doc.attr(marker_node, "viewBox")
    var vb: Optional[ViewBox] = None
    if vb_raw:
        vb = parse_view_box(vb_raw.value())
    var par = PreserveAspectRatio.default()
    var par_raw = doc.attr(marker_node, "preserveAspectRatio")
    if par_raw:
        par = PreserveAspectRatio.parse(par_raw.value())
    var ref_x = Float32(0.0)
    var rx_raw = doc.attr(marker_node, "refX")
    if rx_raw:
        var l = Length.parse(rx_raw.value())
        if l:
            var ref_len = mw
            if vb:
                ref_len = vb.value().w
            ref_x = l.value().resolve(ref_len, font_size)
    var ref_y = Float32(0.0)
    var ry_raw = doc.attr(marker_node, "refY")
    if ry_raw:
        var l = Length.parse(ry_raw.value())
        if l:
            var ref_len = mh
            if vb:
                ref_len = vb.value().h
            ref_y = l.value().resolve(ref_len, font_size)

    var vb_tf = Transform.identity()
    if vb:
        vb_tf = view_box_transform(vb.value(), 0.0, 0.0, mw, mh, par)
    var rp = map_pt(vb_tf, ref_x, ref_y)
    var rx = rp[0]
    var ry = rp[1]

    # vp_tf = translate(pt) * rotate(angle) * scale(scale) * translate(-rx, -ry); child = vp_tf * vb_tf.
    var place = Transform(1.0, 0.0, 0.0, 1.0, placement.point.x, placement.point.y)
    var rot = Transform(c, s, -s, c, 0.0, 0.0)
    var sc = Transform(scale, 0.0, 0.0, scale, 0.0, 0.0)
    var ref_shift = Transform(1.0, 0.0, 0.0, 1.0, -rx, -ry)
    var vp_tf = concat_tf(concat_tf(concat_tf(place, rot), sc), ref_shift)
    var tf = concat_tf(vp_tf, vb_tf)

    var overflow_visible = False
    var ov = doc.attr(marker_node, "overflow")
    if ov:
        overflow_visible = trim(ov.value()) == "visible"
    var has_clip = not overflow_visible
    var marker_vp: SIMD[DType.float32, 2]
    if vb:
        marker_vp = SIMD[DType.float32, 2](vb.value().w, vb.value().h)
    else:
        marker_vp = SIMD[DType.float32, 2](mw, mh)
    return Optional(MarkerTf(
        tf,
        has_clip,
        SIMD[DType.float32, 4](0.0, 0.0, mw, mh),
        vp_tf,
        marker_vp,
    ))


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) <= Float32(3.4028234663852886e38)
