# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/shapes.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG path `d` parser, basic shapes (rect, circle, ellipse, line, polyline, polygon) and the
SVG `transform` parser. Trig uses rune_libm so results match Rust's libm calls.
"""

from std.math import ceil, sqrt

from rune_libm.libm_invtrig import acos
from rune_libm.libm_roots import hypot, inf64
from rune_libm.libm_trig import sin, cos, tan, sincos, sinf, cosf, tanf, sincosf

from rune_svg.compile_num import NumCursor
from rune_svg.geom import Point, Transform
from rune_svg.path_data import PathBuf, PathBuilder, Rect, rect_from_xywh
from rune_svg.svg_bytes import find_str, is_ascii_ws, sub, to_ascii_lower, trim
from rune_svg.xml_mod import Length, XmlDoc
from rune_svg.xml_types import NodeId

comptime F32_TO_RAD: Float32 = Float32(3.141592653589793) / 180.0
comptime F64_TO_RAD: Float64 = 3.141592653589793 / 180.0
comptime F64_TAU: Float64 = 6.283185307179586
comptime F64_FRAC_PI_2: Float64 = 1.5707963267948966
comptime F32_MAX: Float32 = 3.4028234663852886e38


def _f32_finite(v: Float32) -> Bool:
    return v == v and abs(v) < F32_MAX


def _f64_finite(v: Float64) -> Bool:
    return v == v and abs(v) < 1.7976931348623157e308


def _is_ascii_alpha(b: UInt8) -> Bool:
    return (65 <= b and b <= 90) or (97 <= b and b <= 122)


def concat_tf(parent: Transform, child: Transform) -> Transform:
    """Composes parent after child (SVG matrix order parent * child)."""
    return Transform(
        child.xx * parent.xx + child.xy * parent.yx,
        child.xx * parent.xy + child.xy * parent.yy,
        child.yx * parent.xx + child.yy * parent.yx,
        child.yx * parent.xy + child.yy * parent.yy,
        child.x * parent.xx + child.y * parent.yx + parent.x,
        child.x * parent.xy + child.y * parent.yy + parent.y,
    )


def map_pt(t: Transform, x: Float32, y: Float32) -> Tuple[Float32, Float32]:
    return (x * t.xx + y * t.yx + t.x, x * t.xy + y * t.yy + t.y)


def invert_tf(t: Transform) -> Optional[Transform]:
    var det = Float64(t.xx) * Float64(t.yy) - Float64(t.xy) * Float64(t.yx)
    if not _f64_finite(det) or abs(det) < 1e-12:
        return None
    var inv_det = 1.0 / det
    var xx = Float32((Float64(t.yy)) * inv_det)
    var xy = Float32((-Float64(t.xy)) * inv_det)
    var yx = Float32((-Float64(t.yx)) * inv_det)
    var yy = Float32((Float64(t.xx)) * inv_det)
    var x = Float32((Float64(t.yx) * Float64(t.y) - Float64(t.yy) * Float64(t.x)) * inv_det)
    var y = Float32((Float64(t.xy) * Float64(t.x) - Float64(t.xx) * Float64(t.y)) * inv_det)
    if not (_f32_finite(xx) and _f32_finite(xy) and _f32_finite(yx) and _f32_finite(yy) and _f32_finite(x) and _f32_finite(y)):
        return None
    return Optional(Transform(xx, xy, yx, yy, x, y))


def transform_rect_aabb(t: Transform, r: SIMD[DType.float32, 4]) -> SIMD[DType.float32, 4]:
    var c0 = map_pt(t, r[0], r[1])
    var c1 = map_pt(t, r[2], r[1])
    var c2 = map_pt(t, r[0], r[3])
    var c3 = map_pt(t, r[2], r[3])
    var pos_inf = Float32(inf64())
    var min_x = pos_inf
    var min_y = pos_inf
    var max_x = -pos_inf
    var max_y = -pos_inf
    var corners = List[Tuple[Float32, Float32]]()
    corners.append(c0)
    corners.append(c1)
    corners.append(c2)
    corners.append(c3)
    for c in corners:
        min_x = min(min_x, c[0])
        min_y = min(min_y, c[1])
        max_x = max(max_x, c[0])
        max_y = max(max_y, c[1])
    return SIMD[DType.float32, 4](min_x, min_y, max_x, max_y)


def tf_scale(t: Transform) -> Tuple[Float32, Float32]:
    var sx = sqrt(t.xx * t.xx + t.xy * t.xy)
    var sy = sqrt(t.yx * t.yx + t.yy * t.yy)
    return (sx, sy)


def viewport_diag(vp: SIMD[DType.float32, 2]) -> Float32:
    """Normalized viewport diagonal sqrt(w^2 + h^2) / sqrt(2), in f64 then clamped to f32."""
    var d = hypot(Float64(vp[0]), Float64(vp[1])) / 1.4142135623730951
    if _f64_finite(d):
        var m = min(d, Float64(F32_MAX))
        return Float32(m)
    return Float32(d)


def _tf_is_finite(t: Transform) -> Bool:
    return _f32_finite(t.xx) and _f32_finite(t.xy) and _f32_finite(t.yx) and _f32_finite(t.yy) and _f32_finite(t.x) and _f32_finite(t.y)


def _is_ws_or_comma(b: UInt8) -> Bool:
    return is_ascii_ws(b) or b == 44


def parse_transform(raw: String) -> Transform:
    """Parses a transform attribute list into one Transform (identity on any syntax error)."""
    var acc = Transform.identity()
    var bytes = raw.as_bytes()
    var n = len(bytes)
    var i = 0
    while i < n:
        while i < n and _is_ws_or_comma(bytes[i]):
            i += 1
        if i >= n:
            break
        var name_start = i
        while i < n and _is_ascii_alpha(bytes[i]):
            i += 1
        var name = sub(raw, name_start, i)
        while i < n and is_ascii_ws(bytes[i]):
            i += 1
        if i >= n or bytes[i] != 40:
            break
        i += 1
        var args_start = i
        while i < n and bytes[i] != 41:
            i += 1
        if i >= n:
            break
        var args_str = sub(raw, args_start, i)
        i += 1
        var cur = NumCursor(args_str)
        var nums = List[Float32]()
        while True:
            var v = cur.next_f32()
            if not v:
                break
            nums.append(v.value())
        cur.skip_sep()
        if cur.peek():
            return Transform.identity()
        var len_ = len(nums)
        if len_ > 6:
            continue
        var t = Transform.identity()
        var matched = False
        if name == "matrix" and len_ == 6:
            t = Transform(nums[0], nums[1], nums[2], nums[3], nums[4], nums[5])
            matched = True
        elif name == "translate" and len_ == 1:
            t = Transform(1.0, 0.0, 0.0, 1.0, nums[0], 0.0)
            matched = True
        elif name == "translate" and len_ == 2:
            t = Transform(1.0, 0.0, 0.0, 1.0, nums[0], nums[1])
            matched = True
        elif name == "scale" and len_ == 1:
            t = Transform(nums[0], 0.0, 0.0, nums[0], 0.0, 0.0)
            matched = True
        elif name == "scale" and len_ == 2:
            t = Transform(nums[0], 0.0, 0.0, nums[1], 0.0, 0.0)
            matched = True
        elif name == "rotate" and len_ == 1:
            var rad = nums[0] * F32_TO_RAD
            var sc = sincosf(rad)
            var s = sc[0]
            var c = sc[1]
            t = Transform(c, s, -s, c, 0.0, 0.0)
            matched = True
        elif name == "rotate" and len_ == 3:
            var rad = nums[0] * F32_TO_RAD
            var sc = sincosf(rad)
            var s = sc[0]
            var c = sc[1]
            var cx = nums[1]
            var cy = nums[2]
            t = Transform(c, s, -s, c, cx - c * cx + s * cy, cy - s * cx - c * cy)
            matched = True
        elif name == "skewX" and len_ == 1:
            t = Transform(1.0, 0.0, tanf(nums[0] * F32_TO_RAD), 1.0, 0.0, 0.0)
            matched = True
        elif name == "skewY" and len_ == 1:
            t = Transform(1.0, tanf(nums[0] * F32_TO_RAD), 0.0, 1.0, 0.0, 0.0)
            matched = True
        if not matched:
            continue
        var nxt = concat_tf(acc, t)
        if not _tf_is_finite(t) or not _tf_is_finite(nxt):
            return Transform.identity()
        acc = nxt
    return acc


def parse_number_list(raw: String) -> List[Float32]:
    var out = List[Float32]()
    var cur = NumCursor(raw)
    while True:
        var v = cur.next_f32()
        if not v:
            break
        out.append(v.value())
    return out^


def _vec_angle(ux: Float64, uy: Float64, vx: Float64, vy: Float64) -> Float64:
    var dot = ux * vx + uy * vy
    var l2 = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
    var len_ = max(l2, 1e-18)
    var q = dot / len_
    if q < -1.0:
        q = -1.0
    if q > 1.0:
        q = 1.0
    var ang = acos(q)
    if ux * vy - uy * vx < 0.0:
        ang = -ang
    return ang


def _to_world(
    px: Float64, py: Float64, rx: Float64, ry: Float64,
    cos_phi: Float64, sin_phi: Float64, cx: Float64, cy: Float64,
) -> Tuple[Float32, Float32]:
    var ex = px * rx
    var ey = py * ry
    return (
        Float32(cos_phi * ex - sin_phi * ey + cx),
        Float32(sin_phi * ex + cos_phi * ey + cy),
    )


def emit_svg_arc(
    mut pb: PathBuilder,
    x1_in: Float32,
    y1_in: Float32,
    rx_in: Float32,
    ry_in: Float32,
    phi_deg: Float32,
    large_arc: Bool,
    sweep: Bool,
    x2_in: Float32,
    y2_in: Float32,
):
    """Converts an SVG elliptical arc (W3C F.6.5/F.6.6) into cubic Beziers."""
    var x1 = Float64(x1_in)
    var y1 = Float64(y1_in)
    var x2 = Float64(x2_in)
    var y2 = Float64(y2_in)
    if abs(x1 - x2) < 1e-9 and abs(y1 - y2) < 1e-9:
        return
    var rx = abs(Float64(rx_in))
    var ry = abs(Float64(ry_in))
    if rx < 1e-9 or ry < 1e-9:
        pb.line_to(Float32(x2), Float32(y2))
        return
    var phi = Float64(phi_deg) * F64_TO_RAD
    var sp = sincos(phi)
    var sin_phi = sp[0]
    var cos_phi = sp[1]

    var dx2 = (x1 - x2) * 0.5
    var dy2 = (y1 - y2) * 0.5
    var x1p = cos_phi * dx2 + sin_phi * dy2
    var y1p = -sin_phi * dx2 + cos_phi * dy2

    var rx_sq = rx * rx
    var ry_sq = ry * ry
    var x1p_sq = x1p * x1p
    var y1p_sq = y1p * y1p

    var lambda_ = x1p_sq / rx_sq + y1p_sq / ry_sq
    if lambda_ > 1.0:
        var s = sqrt(lambda_)
        rx *= s
        ry *= s
    rx_sq = rx * rx
    ry_sq = ry * ry

    var num = max(rx_sq * ry_sq - rx_sq * y1p_sq - ry_sq * x1p_sq, 0.0)
    var den = rx_sq * y1p_sq + ry_sq * x1p_sq
    var factor: Float64 = 0.0
    if den > 1e-18:
        var sign = -1.0 if large_arc == sweep else 1.0
        factor = sqrt(num / den) * sign
    var cxp = factor * (rx * y1p / ry)
    var cyp = factor * (-ry * x1p / rx)

    var cx = cos_phi * cxp - sin_phi * cyp + (x1 + x2) * 0.5
    var cy = sin_phi * cxp + cos_phi * cyp + (y1 + y2) * 0.5

    var ux = (x1p - cxp) / rx
    var uy = (y1p - cyp) / ry
    var vx = (-x1p - cxp) / rx
    var vy = (-y1p - cyp) / ry
    var theta1 = _vec_angle(1.0, 0.0, ux, uy)
    var dtheta = _vec_angle(ux, uy, vx, vy)
    if not sweep and dtheta > 0.0:
        dtheta -= F64_TAU
    elif sweep and dtheta < 0.0:
        dtheta += F64_TAU

    var segs_f = ceil(abs(dtheta) / F64_FRAC_PI_2)
    if segs_f < 1.0:
        segs_f = 1.0
    var segs = Int(segs_f)
    var delta = dtheta / Float64(segs)
    var alpha = (4.0 / 3.0) * tan(delta * 0.25)

    var t = theta1
    for _ in range(segs):
        var t_next = t + delta
        var s1 = sincos(t)
        var st1 = s1[0]
        var ct1 = s1[1]
        var s2 = sincos(t_next)
        var st2 = s2[0]
        var ct2 = s2[1]

        var p1x = ct1 - alpha * st1
        var p1y = st1 + alpha * ct1
        var p2x = ct2 + alpha * st2
        var p2y = st2 - alpha * ct2

        var c1 = _to_world(p1x, p1y, rx, ry, cos_phi, sin_phi, cx, cy)
        var c2 = _to_world(p2x, p2y, rx, ry, cos_phi, sin_phi, cx, cy)
        var e = _to_world(ct2, st2, rx, ry, cos_phi, sin_phi, cx, cy)
        pb.cubic_to(c1[0], c1[1], c2[0], c2[1], e[0], e[1])
        t = t_next


def parse_path_d(d: String) -> Optional[PathBuf]:
    """Parses an SVG path `d` string (all 20 commands) into a PathBuf."""
    var pb = PathBuilder()
    var cur = NumCursor(d)
    var cmd = 0
    var cx: Float32 = 0.0
    var cy: Float32 = 0.0
    var sx: Float32 = 0.0
    var sy: Float32 = 0.0
    var has_cubic = False
    var cubic_x: Float32 = 0.0
    var cubic_y: Float32 = 0.0
    var has_quad = False
    var quad_x: Float32 = 0.0
    var quad_y: Float32 = 0.0

    while True:
        cur.skip_sep()
        var ch = cur.peek()
        if not ch:
            break
        if _is_ascii_alpha(ch.value()):
            var b = cur.bump()
            if not b:
                return None
            cmd = Int(b.value())
        elif cmd == 0:
            break
        if cmd == 77 or cmd == 109:  # M m
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (x and y):
                break
            if cmd == 109:
                cx += x.value()
                cy += y.value()
            else:
                cx = x.value()
                cy = y.value()
            sx = cx
            sy = cy
            pb.move_to(cx, cy)
            has_cubic = False
            has_quad = False
            cmd = 108 if cmd == 109 else 76
        elif cmd == 76 or cmd == 108:  # L l
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (x and y):
                break
            if cmd == 108:
                cx += x.value()
                cy += y.value()
            else:
                cx = x.value()
                cy = y.value()
            pb.line_to(cx, cy)
            has_cubic = False
            has_quad = False
        elif cmd == 72 or cmd == 104:  # H h
            var x = cur.next_f32()
            if not x:
                break
            cx = cx + x.value() if cmd == 104 else x.value()
            pb.line_to(cx, cy)
            has_cubic = False
            has_quad = False
        elif cmd == 86 or cmd == 118:  # V v
            var y = cur.next_f32()
            if not y:
                break
            cy = cy + y.value() if cmd == 118 else y.value()
            pb.line_to(cx, cy)
            has_cubic = False
            has_quad = False
        elif cmd == 67 or cmd == 99:  # C c
            var x1 = cur.next_f32()
            var y1 = cur.next_f32()
            var x2 = cur.next_f32()
            var y2 = cur.next_f32()
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (x1 and y1 and x2 and y2 and x and y):
                break
            var ax1: Float32
            var ay1: Float32
            var ax2: Float32
            var ay2: Float32
            var ax: Float32
            var ay: Float32
            if cmd == 99:
                ax1 = cx + x1.value()
                ay1 = cy + y1.value()
                ax2 = cx + x2.value()
                ay2 = cy + y2.value()
                ax = cx + x.value()
                ay = cy + y.value()
            else:
                ax1 = x1.value()
                ay1 = y1.value()
                ax2 = x2.value()
                ay2 = y2.value()
                ax = x.value()
                ay = y.value()
            pb.cubic_to(ax1, ay1, ax2, ay2, ax, ay)
            has_cubic = True
            cubic_x = ax2
            cubic_y = ay2
            has_quad = False
            cx = ax
            cy = ay
        elif cmd == 83 or cmd == 115:  # S s
            var x2 = cur.next_f32()
            var y2 = cur.next_f32()
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (x2 and y2 and x and y):
                break
            var ax1: Float32
            var ay1: Float32
            if has_cubic:
                ax1 = 2.0 * cx - cubic_x
                ay1 = 2.0 * cy - cubic_y
            else:
                ax1 = cx
                ay1 = cy
            var ax2: Float32
            var ay2: Float32
            var ax: Float32
            var ay: Float32
            if cmd == 115:
                ax2 = cx + x2.value()
                ay2 = cy + y2.value()
                ax = cx + x.value()
                ay = cy + y.value()
            else:
                ax2 = x2.value()
                ay2 = y2.value()
                ax = x.value()
                ay = y.value()
            pb.cubic_to(ax1, ay1, ax2, ay2, ax, ay)
            has_cubic = True
            cubic_x = ax2
            cubic_y = ay2
            has_quad = False
            cx = ax
            cy = ay
        elif cmd == 81 or cmd == 113:  # Q q
            var x1 = cur.next_f32()
            var y1 = cur.next_f32()
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (x1 and y1 and x and y):
                break
            var ax1: Float32
            var ay1: Float32
            var ax: Float32
            var ay: Float32
            if cmd == 113:
                ax1 = cx + x1.value()
                ay1 = cy + y1.value()
                ax = cx + x.value()
                ay = cy + y.value()
            else:
                ax1 = x1.value()
                ay1 = y1.value()
                ax = x.value()
                ay = y.value()
            pb.quad_to(ax1, ay1, ax, ay)
            has_quad = True
            quad_x = ax1
            quad_y = ay1
            has_cubic = False
            cx = ax
            cy = ay
        elif cmd == 84 or cmd == 116:  # T t
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (x and y):
                break
            var ax1: Float32
            var ay1: Float32
            if has_quad:
                ax1 = 2.0 * cx - quad_x
                ay1 = 2.0 * cy - quad_y
            else:
                ax1 = cx
                ay1 = cy
            var ax: Float32
            var ay: Float32
            if cmd == 116:
                ax = cx + x.value()
                ay = cy + y.value()
            else:
                ax = x.value()
                ay = y.value()
            pb.quad_to(ax1, ay1, ax, ay)
            has_quad = True
            quad_x = ax1
            quad_y = ay1
            has_cubic = False
            cx = ax
            cy = ay
        elif cmd == 65 or cmd == 97:  # A a
            var rx = cur.next_f32()
            var ry = cur.next_f32()
            var x_rot = cur.next_f32()
            var large = cur.next_flag()
            var sweep = cur.next_flag()
            var x = cur.next_f32()
            var y = cur.next_f32()
            if not (rx and ry and x_rot and large and sweep and x and y):
                break
            var ax: Float32
            var ay: Float32
            if cmd == 97:
                ax = cx + x.value()
                ay = cy + y.value()
            else:
                ax = x.value()
                ay = y.value()
            emit_svg_arc(pb, cx, cy, rx.value(), ry.value(), x_rot.value(), large.value(), sweep.value(), ax, ay)
            cx = ax
            cy = ay
            has_cubic = False
            has_quad = False
        elif cmd == 90 or cmd == 122:  # Z z
            pb.close()
            cx = sx
            cy = sy
            has_cubic = False
            has_quad = False
            cmd = 0
        else:
            break
    return pb^.finish()


def _len_resolve(raw: Optional[String], ref_len: Float32, font_size: Float32, dflt: Float32) -> Float32:
    if raw:
        var l = Length.parse(raw.value())
        if l:
            return l.value().resolve(ref_len, font_size)
    return dflt


def _len_resolve_opt(raw: Optional[String], ref_len: Float32, font_size: Float32) -> Optional[Float32]:
    if raw:
        var l = Length.parse(raw.value())
        if l:
            return Optional(l.value().resolve(ref_len, font_size))
    return None


def _finite_span(lo: Float32, size: Float32) -> Bool:
    return _f32_finite(lo) and _f32_finite(size) and size > 0.0 and _f32_finite(lo + size)


def _finite_radius(c: Float32, r: Float32) -> Bool:
    return (
        _f32_finite(c)
        and _f32_finite(r)
        and r > 0.0
        and _f32_finite(c - r)
        and _f32_finite(c + r)
        and _f32_finite(r + r)
    )


def build_rect(
    x: Optional[String],
    y: Optional[String],
    w: Optional[String],
    h: Optional[String],
    rx: Optional[String],
    ry: Optional[String],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
) -> Optional[PathBuf]:
    var x_ = _len_resolve(x, vp[0], font_size, 0.0)
    var y_ = _len_resolve(y, vp[1], font_size, 0.0)
    var w_ = _len_resolve(w, vp[0], font_size, 0.0)
    var h_ = _len_resolve(h, vp[1], font_size, 0.0)
    if not _finite_span(x_, w_) or not _finite_span(y_, h_):
        return None
    var rx_raw = _len_resolve_opt(rx, vp[0], font_size)
    var ry_raw = _len_resolve_opt(ry, vp[1], font_size)
    var rx_v: Float32
    var ry_v: Float32
    if rx_raw and ry_raw:
        rx_v = rx_raw.value()
        ry_v = ry_raw.value()
    elif rx_raw:
        rx_v = rx_raw.value()
        ry_v = rx_raw.value()
    elif ry_raw:
        rx_v = ry_raw.value()
        ry_v = ry_raw.value()
    else:
        rx_v = 0.0
        ry_v = 0.0
    if not (_f32_finite(rx_v) and _f32_finite(ry_v)):
        return None
    if rx_v < 0.0 or ry_v < 0.0:
        rx_v = 0.0
        ry_v = 0.0
    rx_v = min(rx_v, w_ * 0.5)
    ry_v = min(ry_v, h_ * 0.5)
    var pb = PathBuilder()
    if rx_v <= 0.0 or ry_v <= 0.0:
        pb.move_to(x_, y_)
        pb.line_to(x_ + w_, y_)
        pb.line_to(x_ + w_, y_ + h_)
        pb.line_to(x_, y_ + h_)
        pb.close()
    elif abs(rx_v - ry_v) < 1e-5:
        pb.push_round_rect(Point(x_, y_), Point(x_ + w_, y_ + h_), rx_v)
    else:
        comptime K: Float32 = 0.5522848
        var kx = rx_v * K
        var ky = ry_v * K
        var x1 = x_ + w_
        var y1 = y_ + h_
        pb.move_to(x_ + rx_v, y_)
        pb.line_to(x1 - rx_v, y_)
        pb.cubic_to(x1 - rx_v + kx, y_, x1, y_ + ry_v - ky, x1, y_ + ry_v)
        pb.line_to(x1, y1 - ry_v)
        pb.cubic_to(x1, y1 - ry_v + ky, x1 - rx_v + kx, y1, x1 - rx_v, y1)
        pb.line_to(x_ + rx_v, y1)
        pb.cubic_to(x_ + rx_v - kx, y1, x_, y1 - ry_v + ky, x_, y1 - ry_v)
        pb.line_to(x_, y_ + ry_v)
        pb.cubic_to(x_, y_ + ry_v - ky, x_ + rx_v - kx, y_, x_ + rx_v, y_)
        pb.close()
    return pb^.finish()


def build_circle(
    cx: Optional[String],
    cy: Optional[String],
    r: Optional[String],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
) -> Optional[PathBuf]:
    var diag = viewport_diag(vp)
    var cx_ = _len_resolve(cx, vp[0], font_size, 0.0)
    var cy_ = _len_resolve(cy, vp[1], font_size, 0.0)
    var r_ = _len_resolve(r, diag, font_size, 0.0)
    if not _finite_radius(cx_, r_) or not _finite_radius(cy_, r_):
        return None
    var pb = PathBuilder()
    pb.push_circle(cx_, cy_, r_)
    return pb^.finish()


def build_ellipse(
    cx: Optional[String],
    cy: Optional[String],
    rx: Optional[String],
    ry: Optional[String],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
) -> Optional[PathBuf]:
    var cx_ = _len_resolve(cx, vp[0], font_size, 0.0)
    var cy_ = _len_resolve(cy, vp[1], font_size, 0.0)
    var rx_ = _len_resolve(rx, vp[0], font_size, 0.0)
    var ry_ = _len_resolve(ry, vp[1], font_size, 0.0)
    if not _finite_radius(cx_, rx_) or not _finite_radius(cy_, ry_):
        return None
    var rect = rect_from_xywh(cx_ - rx_, cy_ - ry_, rx_ * 2.0, ry_ * 2.0)
    if not rect:
        return None
    var pb = PathBuilder()
    pb.push_oval(rect.value())
    return pb^.finish()


def build_line(
    x1: Optional[String],
    y1: Optional[String],
    x2: Optional[String],
    y2: Optional[String],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
) -> Optional[PathBuf]:
    var x1_ = _len_resolve(x1, vp[0], font_size, 0.0)
    var y1_ = _len_resolve(y1, vp[1], font_size, 0.0)
    var x2_ = _len_resolve(x2, vp[0], font_size, 0.0)
    var y2_ = _len_resolve(y2, vp[1], font_size, 0.0)
    if not (
        _f32_finite(x1_) and _f32_finite(y1_) and _f32_finite(x2_) and _f32_finite(y2_)
        and _f32_finite(x2_ - x1_) and _f32_finite(y2_ - y1_)
    ):
        return None
    var pb = PathBuilder()
    pb.move_to(x1_, y1_)
    pb.line_to(x2_, y2_)
    return pb^.finish()


def build_poly(points: String, close: Bool) -> Optional[PathBuf]:
    var cur = NumCursor(points)
    var x0 = cur.next_f32()
    var y0 = cur.next_f32()
    var x1 = cur.next_f32()
    var y1 = cur.next_f32()
    if not (x0 and y0 and x1 and y1):
        return None
    var pb = PathBuilder()
    pb.move_to(x0.value(), y0.value())
    pb.line_to(x1.value(), y1.value())
    while True:
        var x = cur.next_f32()
        if not x:
            break
        var y = cur.next_f32()
        if not y:
            break
        pb.line_to(x.value(), y.value())
    if close:
        pb.close()
    return pb^.finish()


def _has_non_finite_attr(doc: XmlDoc, node: NodeId, attrs: List[String]) -> Bool:
    for name in attrs:
        var raw = doc.attr(node, name)
        if raw:
            var t = trim(raw.value())
            var k = 0
            while k < t.byte_length() and (t.as_bytes()[k] == 43 or t.as_bytes()[k] == 45):
                k += 1
            var rest = sub(t, k, t.byte_length())
            var lower = to_ascii_lower(rest)
            if lower == "nan" or lower == "inf" or lower == "infinity":
                return True
    return False


def _names(*items: String) -> List[String]:
    var out = List[String]()
    for it in items:
        out.append(it)
    return out^


def _opt(doc: XmlDoc, node: NodeId, name: String) -> Optional[String]:
    return doc.attr(node, name)


def build_shape(
    doc: XmlDoc,
    node: NodeId,
    tag: String,
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
) -> Optional[PathBuf]:
    if tag == "path":
        var d = doc.attr(node, "d")
        if d:
            return parse_path_d(d.value())
        return None
    if tag == "rect" and _has_non_finite_attr(doc, node, _names("x", "y", "width", "height", "rx", "ry")):
        return None
    if tag == "circle" and _has_non_finite_attr(doc, node, _names("cx", "cy", "r")):
        return None
    if tag == "ellipse" and _has_non_finite_attr(doc, node, _names("cx", "cy", "rx", "ry")):
        return None
    if tag == "line" and _has_non_finite_attr(doc, node, _names("x1", "y1", "x2", "y2")):
        return None
    if tag == "rect":
        return build_rect(
            _opt(doc, node, "x"), _opt(doc, node, "y"), _opt(doc, node, "width"),
            _opt(doc, node, "height"), _opt(doc, node, "rx"), _opt(doc, node, "ry"),
            vp, font_size,
        )
    if tag == "circle":
        return build_circle(_opt(doc, node, "cx"), _opt(doc, node, "cy"), _opt(doc, node, "r"), vp, font_size)
    if tag == "ellipse":
        return build_ellipse(
            _opt(doc, node, "cx"), _opt(doc, node, "cy"), _opt(doc, node, "rx"), _opt(doc, node, "ry"),
            vp, font_size,
        )
    if tag == "line":
        return build_line(
            _opt(doc, node, "x1"), _opt(doc, node, "y1"), _opt(doc, node, "x2"), _opt(doc, node, "y2"),
            vp, font_size,
        )
    if tag == "polyline":
        var p = doc.attr(node, "points")
        if p:
            return build_poly(p.value(), False)
        return None
    if tag == "polygon":
        var p = doc.attr(node, "points")
        if p:
            return build_poly(p.value(), True)
        return None
    return None
