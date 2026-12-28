# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/gradient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear and elliptical radial SVG gradients with 1024-entry premultiplied LUTs and
`Pad` / `Reflect` / `Repeat` spread modes."""

from std.math import fmod, hypot, sqrt

from rune_svg.blit.pixmap import (
    Rgba,
    isfinite_f32,
    mul255,
    premul_rgba,
    round_half_away,
    round_half_away64,
    scale_premul,
    src_over_pixel,
)
from rune_svg.compile_defs import (
    GradientDef,
    GradientStop,
    SPREAD_PAD,
    SPREAD_REFLECT,
    SPREAD_REPEAT,
    GRAD_LINEAR,
    UNITS_OBJECT_BBOX,
    bbox_to_user_tf,
)
from rune_svg.compile_shapes import concat_tf, invert_tf, map_pt, viewport_diag
from rune_svg.geom import Transform

comptime LUT_LEN: Int = 1024
comptime MAX_CACHED_STOPS: Int = 8


def _rem_euclid32(t: Float32, m: Float32) -> Float32:
    """Rust f32::rem_euclid for positive finite m."""
    var r = fmod(t, m)
    if r < 0.0:
        return r + abs(m)
    return r


def _rem_euclid64(a: Float64, b: Float64) -> Float64:
    """Rust f64::rem_euclid for positive finite b."""
    var r = fmod(a, b)
    if r < 0.0:
        return r + abs(b)
    return r


struct GradientLut(Copyable, Movable):
    """Reusable 1024-entry premultiplied RGBA8 gradient lookup table, cached by resolved stop content.

    The key is (stop count, offset bits and resolved colour of each stop); `has_key` is false when
    the stops were too many to cache, in which case every build refills the table."""

    var has_key: Bool
    var key_offsets: List[UInt32]
    var key_colors: List[Rgba]
    var last_premul: Rgba
    var all_opaque: Bool
    var table: List[Rgba]

    def __init__(out self):
        self.has_key = False
        self.key_offsets = List[UInt32]()
        self.key_colors = List[Rgba]()
        self.last_premul = Rgba(0, 0, 0, 0)
        self.all_opaque = False
        self.table = List[Rgba](length=LUT_LEN, fill=Rgba(0, 0, 0, 0))


union GradientKind(Copyable, ImplicitlyCopyable):
    case Linear(Float64, Float64, Float64, Float64, Float64)
    case RadialCentered(Float64, Float64, Float64)
    case Radial(Float64, Float64, Float64, Float64, Float64, Float64, Float64)
    case Degenerate()


struct GradientSampler(Copyable, Movable):
    """Pre-baked gradient sampler evaluated directly in device pixel coordinates."""

    var kind: GradientKind
    var spread: Int
    var all_opaque: Bool
    var inv_tf: Transform
    var lut: List[Rgba]
    var fallback_last: Rgba

    def __init__(
        out self,
        var kind: GradientKind,
        spread: Int,
        all_opaque: Bool,
        inv_tf: Transform,
        var lut: List[Rgba],
        fallback_last: Rgba,
    ):
        self.kind = kind
        self.spread = spread
        self.all_opaque = all_opaque
        self.inv_tf = inv_tf
        self.lut = lut^
        self.fallback_last = fallback_last

    @staticmethod
    def new(
        g: GradientDef,
        object_bbox: SIMD[DType.float32, 4],
        device_ctm: Transform,
        opacity: Float32,
        current_color: Rgba,
        vp: SIMD[DType.float32, 2],
        mut lut_slot: GradientLut,
    ) raises -> Optional[GradientSampler]:
        """Prepares a gradient sampler for a shape with `object_bbox` rendered under `device_ctm`,
        reusing the LUT cache held in `lut_slot` across shapes."""
        var opacity_u8 = Int(round_half_away(min(max(opacity, 0.0), 1.0) * 255.0))
        if opacity_u8 == 0:
            return None
        if g.kind == GRAD_LINEAR:
            return _linear_sampler(g, object_bbox, device_ctm, opacity_u8, current_color, vp, lut_slot)
        return _radial_sampler(g, object_bbox, device_ctm, opacity_u8, current_color, vp, lut_slot)

    def sample(self, px: UInt32, py: UInt32) -> Rgba:
        """Evaluates premultiplied RGBA8 at device pixel (px, py), sampled at the pixel centre."""
        var p = _map_center(self.inv_tf, px, py)
        var gx = p[0]
        var gy = p[1]
        match self.kind:
            case GradientKind.Degenerate():
                return self.fallback_last
            case GradientKind.Linear(x1, y1, dx, dy, inv_len_sq):
                var t = Float32(((Float64(gx) - x1) * dx + (Float64(gy) - y1) * dy) * inv_len_sq)
                return self._lookup_t(t)
            case GradientKind.RadialCentered(cx, cy, r_sq):
                var px0 = Float64(gx) - cx
                var py0 = Float64(gy) - cy
                var t = Float32(sqrt(r_sq * (px0 * px0 + py0 * py0)) / r_sq)
                return self._lookup_t(t)
            case GradientKind.Radial(fx, fy, fr, dx, dy, dr, a):
                var px0 = Float64(gx) - fx
                var py0 = Float64(gy) - fy
                var b = -(px0 * dx + py0 * dy + fr * dr)
                var c = px0 * px0 + py0 * py0 - fr * fr
                return self._eval_radial(a, b, c, fr, dr)
        return self.fallback_last

    def composite_row(
        self,
        y: UInt32,
        x0: UInt32,
        mask_row: List[UInt8],
        mut dst_row: List[UInt8],
        dst_off: Int,
    ):
        """Composites one scanline span starting at (x0, y) onto the premultiplied pixels of
        `dst_row` (from `dst_off`) weighted by `mask_row`, hoisting per-row affine terms while
        keeping `sample` rounding exact."""
        var n = min(len(mask_row), (len(dst_row) - dst_off) // 4)
        var tf = self.inv_tf
        var py = Float32(y) + 0.5
        var py_yx = py * tf.yx
        var py_yy = py * tf.yy
        var step_gx = tf.xx
        var step_gy = tf.xy
        var tx = tf.x
        var ty = tf.y
        match self.kind:
            case GradientKind.Degenerate():
                var col = self.fallback_last
                if col[3] == 0:
                    return
                var opaque = col[3] == 255
                for i in range(n):
                    var cov = Int(mask_row[i])
                    if cov == 0:
                        continue
                    var d = dst_off + i * 4
                    if opaque and cov == 255:
                        for c in range(4):
                            dst_row[d + c] = col[c]
                    else:
                        src_over_pixel(dst_row, d, scale_premul(col, cov))
            case GradientKind.Linear(x1, y1, dx, dy, inv_len_sq):
                if step_gy == 0.0 and tf.yx == 0.0:
                    var row_ty = (Float64(py_yy + ty) - y1) * dy
                    for i in range(n):
                        var cov = Int(mask_row[i])
                        if cov == 0:
                            continue
                        var gx = _pixel_center_x(x0, i) * step_gx + tx
                        var t = Float32(((Float64(gx) - x1) * dx + row_ty) * inv_len_sq)
                        self._composite_t(dst_row, dst_off + i * 4, t, cov)
                    return
                for i in range(n):
                    var cov = Int(mask_row[i])
                    if cov == 0:
                        continue
                    var px = _pixel_center_x(x0, i)
                    var gx = px * step_gx + py_yx + tx
                    var gy = px * step_gy + py_yy + ty
                    var t = Float32(
                        ((Float64(gx) - x1) * dx + (Float64(gy) - y1) * dy) * inv_len_sq
                    )
                    self._composite_t(dst_row, dst_off + i * 4, t, cov)
            case GradientKind.RadialCentered(cx, cy, r_sq):
                if step_gy == 0.0 and tf.yx == 0.0:
                    var py0 = Float64(py_yy + ty) - cy
                    var py0_sq = py0 * py0
                    for i in range(n):
                        var cov = Int(mask_row[i])
                        if cov == 0:
                            continue
                        var px0 = Float64(_pixel_center_x(x0, i) * step_gx + tx) - cx
                        var t = Float32(sqrt(r_sq * (px0 * px0 + py0_sq)) / r_sq)
                        self._composite_t(dst_row, dst_off + i * 4, t, cov)
                    return
                for i in range(n):
                    var cov = Int(mask_row[i])
                    if cov == 0:
                        continue
                    var px = _pixel_center_x(x0, i)
                    var gx = px * step_gx + py_yx + tx
                    var gy = px * step_gy + py_yy + ty
                    var px0 = Float64(gx) - cx
                    var py0 = Float64(gy) - cy
                    var t = Float32(sqrt(r_sq * (px0 * px0 + py0 * py0)) / r_sq)
                    self._composite_t(dst_row, dst_off + i * 4, t, cov)
            case GradientKind.Radial(fx, fy, fr, dx, dy, dr, a):
                var fr_dr = fr * dr
                var fr_sq = fr * fr
                var opaque_radial = self.all_opaque and self.fallback_last[3] == 255
                if step_gy == 0.0 and tf.yx == 0.0:
                    var py0 = Float64(py_yy + ty) - fy
                    var py0_dy = py0 * dy
                    var py0_sq = py0 * py0
                    for i in range(n):
                        var cov = Int(mask_row[i])
                        if cov == 0:
                            continue
                        var px0 = Float64(_pixel_center_x(x0, i) * step_gx + tx) - fx
                        var b = -(px0 * dx + py0_dy + fr_dr)
                        var c = px0 * px0 + py0_sq - fr_sq
                        var col = self._eval_radial(a, b, c, fr, dr)
                        _composite_radial_col(dst_row, dst_off + i * 4, col, cov, opaque_radial)
                    return
                for i in range(n):
                    var cov = Int(mask_row[i])
                    if cov == 0:
                        continue
                    var px = _pixel_center_x(x0, i)
                    var gx = px * step_gx + py_yx + tx
                    var gy = px * step_gy + py_yy + ty
                    var px0 = Float64(gx) - fx
                    var py0 = Float64(gy) - fy
                    var b = -(px0 * dx + py0 * dy + fr_dr)
                    var c = px0 * px0 + py0 * py0 - fr_sq
                    var col = self._eval_radial(a, b, c, fr, dr)
                    _composite_radial_col(dst_row, dst_off + i * 4, col, cov, opaque_radial)

    def _composite_t(self, mut dst: List[UInt8], off: Int, t: Float32, cov: Int):
        if self.all_opaque and cov == 255:
            if isfinite_f32(t):
                var c = self._lookup_finite_t(t)
                for k in range(4):
                    dst[off + k] = c[k]
            return
        src_over_pixel(dst, off, scale_premul(self._lookup_t(t), cov))

    def _eval_radial(self, a: Float64, b: Float64, c: Float64, fr: Float64, dr: Float64) -> Rgba:
        var t64: Float64
        if abs(a) < 1e-12:
            if abs(b) < 1e-12:
                return self.fallback_last
            t64 = -c / (2.0 * b)
        else:
            var disc = b * b - a * c
            if disc < 0.0:
                return Rgba(0, 0, 0, 0)
            var sq = sqrt(disc)
            # Division by a > 0 keeps order and by a < 0 reverses it, so evaluating the larger
            # root first matches `max(t1, t2)` bit-for-bit.
            var hi_num: Float64
            var lo_num: Float64
            if a > 0.0:
                hi_num = -b + sq
                lo_num = -b - sq
            else:
                hi_num = -b - sq
                lo_num = -b + sq
            var hi = hi_num / a
            if fr + hi * dr >= 0.0:
                t64 = hi
            else:
                var lo = lo_num / a
                if fr + lo * dr >= 0.0:
                    t64 = lo
                else:
                    return Rgba(0, 0, 0, 0)
        return self._lookup_t(Float32(t64))

    def _lookup_t(self, t: Float32) -> Rgba:
        if not isfinite_f32(t):
            return Rgba(0, 0, 0, 0)
        return self._lookup_finite_t(t)

    def _lookup_finite_t(self, t: Float32) -> Rgba:
        var u: Float32
        if self.spread == SPREAD_PAD:
            u = min(max(t, 0.0), 1.0)
        elif self.spread == SPREAD_REPEAT:
            u = _rem_euclid32(t, 1.0)
        else:
            var m = _rem_euclid32(t, 2.0)
            u = 2.0 - m if m > 1.0 else m
        var idx = min(Int(round_half_away(u * Float32(LUT_LEN - 1))), LUT_LEN - 1)
        return self.lut[idx]


def _map_center(tf: Transform, px: UInt32, py: UInt32) -> Tuple[Float32, Float32]:
    return map_pt(tf, Float32(px) + 0.5, Float32(py) + 0.5)


def _pixel_center_x(x0: UInt32, offset: Int) -> Float32:
    return Float32(Int(x0) + offset) + 0.5


def _composite_radial_col(
    mut dst: List[UInt8], off: Int, col: Rgba, cov: Int, opaque_radial: Bool
):
    if opaque_radial and cov == 255:
        # Out-of-cone and non-finite radial samples return zero; leave dst intact.
        if col[3] == 255:
            for k in range(4):
                dst[off + k] = col[k]
        return
    src_over_pixel(dst, off, scale_premul(col, cov))


def _resolve_stop_color(stop: GradientStop, opacity_u8: Int, current_color: Rgba) -> Rgba:
    var c: Rgba
    if stop.is_current_color:
        var cc = current_color
        cc[3] = UInt8(Int(round_half_away(min(max(Float32(cc[3]) * stop.stop_opacity, 0.0), 255.0))))
        c = cc
    else:
        c = stop.color
    if opacity_u8 < 255:
        c[3] = UInt8(mul255(Int(c[3]), opacity_u8))
    return c


def _segment_metrics(stops: List[GradientStop], seg: Int) -> Tuple[Float32, Float32, Float64]:
    var o0 = stops[seg].offset
    if seg + 1 >= len(stops):
        return (o0, 0.0, 0.0)
    var span = stops[seg + 1].offset - o0
    var inv_span: Float64
    if span <= 1e-6:
        inv_span = 0.0
    else:
        inv_span = 1.0 / Float64(span)
    return (o0, span, inv_span)


def _same_key(lut: GradientLut, offsets: List[UInt32], colors: List[Rgba]) -> Bool:
    if len(lut.key_offsets) != len(offsets) or len(lut.key_colors) != len(colors):
        return False
    for i in range(len(offsets)):
        if lut.key_offsets[i] != offsets[i]:
            return False
        for k in range(4):
            if lut.key_colors[i][k] != colors[i][k]:
                return False
    return True


def _build_lut(
    stops: List[GradientStop], opacity_u8: Int, current_color: Rgba, mut lut: GradientLut
) -> Bool:
    """Fills `lut` for `stops` unless the cached key already matches. False if there are no stops."""
    if len(stops) == 0:
        return False
    var keyable = len(stops) <= MAX_CACHED_STOPS
    var offsets = List[UInt32]()
    var colors = List[Rgba]()
    if keyable:
        for stop in stops:
            offsets.append(stop.offset.to_bits())
            colors.append(_resolve_stop_color(stop, opacity_u8, current_color))
    var is_hit = keyable and lut.has_key and _same_key(lut, offsets, colors)
    if not is_hit:
        _fill_lut(stops, opacity_u8, current_color, lut)
        if keyable:
            lut.has_key = True
            lut.key_offsets = offsets^
            lut.key_colors = colors^
        else:
            lut.has_key = False
            lut.key_offsets = List[UInt32]()
            lut.key_colors = List[Rgba]()
    return True


def _fill_lut(stops: List[GradientStop], opacity_u8: Int, current_color: Rgba, mut lut: GradientLut):
    var first_c = _resolve_stop_color(stops[0], opacity_u8, current_color)
    var last_c = _resolve_stop_color(stops[len(stops) - 1], opacity_u8, current_color)
    lut.last_premul = premul_rgba(Int(last_c[0]), Int(last_c[1]), Int(last_c[2]), Int(last_c[3]))
    var seg = 0
    var seg_c0 = first_c
    var seg_c1 = first_c
    if len(stops) > 1:
        seg_c1 = _resolve_stop_color(stops[1], opacity_u8, current_color)
    var metrics = _segment_metrics(stops, 0)
    var seg_o0 = metrics[0]
    var seg_span = metrics[1]
    var seg_inv_span = metrics[2]

    for i in range(LUT_LEN):
        var t = Float32(i) / Float32(LUT_LEN - 1)
        var prev_seg = seg
        while seg + 1 < len(stops) and t > stops[seg + 1].offset:
            seg += 1
        if seg != prev_seg:
            if seg == prev_seg + 1:
                seg_c0 = seg_c1
            else:
                seg_c0 = _resolve_stop_color(stops[seg], opacity_u8, current_color)
            if seg + 1 < len(stops):
                seg_c1 = _resolve_stop_color(stops[seg + 1], opacity_u8, current_color)
            var m = _segment_metrics(stops, seg)
            seg_o0 = m[0]
            seg_span = m[1]
            seg_inv_span = m[2]
        var c: Rgba
        if t <= stops[0].offset or len(stops) == 1:
            c = first_c
        elif seg + 1 >= len(stops):
            c = last_c
        elif seg_span <= 1e-6:
            c = seg_c1
        else:
            var f = min(max(Float32(Float64(t - seg_o0) * seg_inv_span), 0.0), 1.0)
            var out = Rgba(0, 0, 0, 0)
            for k in range(4):
                var a = Float32(seg_c0[k])
                var b = Float32(seg_c1[k])
                out[k] = UInt8(Int(round_half_away(min(max(a + (b - a) * f, 0.0), 255.0))))
            c = out
        lut.table[i] = premul_rgba(Int(c[0]), Int(c[1]), Int(c[2]), Int(c[3]))
    var all_opaque = True
    for i in range(LUT_LEN):
        if lut.table[i][3] != 255:
            all_opaque = False
            break
    lut.all_opaque = all_opaque


def _degenerate(
    spread: Int, all_opaque: Bool, inv_tf: Transform, lut: List[Rgba], last: Rgba
) -> GradientSampler:
    return GradientSampler(GradientKind.Degenerate(), spread, all_opaque, inv_tf, lut.copy(), last)


def _bbox_grad_to_user(
    units: Int, object_bbox: SIMD[DType.float32, 4], transform: Transform
) raises -> Optional[Transform]:
    """Gradient-to-user matrix; None when an objectBoundingBox has an empty or non-finite extent."""
    if units == UNITS_OBJECT_BBOX:
        var bw = object_bbox[2] - object_bbox[0]
        var bh = object_bbox[3] - object_bbox[1]
        if not isfinite_f32(bw) or not isfinite_f32(bh) or bw <= 0.0 or bh <= 0.0:
            return None
        return bbox_to_user_tf(object_bbox, transform)
    return transform


def _linear_sampler(
    g: GradientDef,
    object_bbox: SIMD[DType.float32, 4],
    device_ctm: Transform,
    opacity_u8: Int,
    current_color: Rgba,
    vp: SIMD[DType.float32, 2],
    mut lut_slot: GradientLut,
) raises -> Optional[GradientSampler]:
    var grad_to_user_opt = _bbox_grad_to_user(g.units, object_bbox, g.transform)
    if not grad_to_user_opt:
        return None
    var grad_to_user = grad_to_user_opt.value()
    if not _build_lut(g.stops, opacity_u8, current_color, lut_slot):
        return None
    var last = lut_slot.last_premul
    var all_opaque = lut_slot.all_opaque
    var rw: Float32 = 1.0
    var rh: Float32 = 1.0
    if g.units != UNITS_OBJECT_BBOX:
        rw = vp[0]
        rh = vp[1]
    var x1 = g.x1.resolve(rw, 12.0)
    var y1 = g.y1.resolve(rh, 12.0)
    var x2 = g.x2.resolve(rw, 12.0)
    var y2 = g.y2.resolve(rh, 12.0)
    var full_tf = concat_tf(device_ctm, grad_to_user)
    var inv_opt = invert_tf(full_tf)
    if not inv_opt:
        return _degenerate(g.spread, all_opaque, Transform.identity(), lut_slot.table, last)
    var inv_tf = inv_opt.value()
    var kind: GradientKind
    if not (isfinite_f32(x1) and isfinite_f32(y1) and isfinite_f32(x2) and isfinite_f32(y2)):
        kind = GradientKind.Degenerate()
    else:
        var dx = Float64(x2) - Float64(x1)
        var dy = Float64(y2) - Float64(y1)
        var len_sq = dx * dx + dy * dy
        var inv_len_sq = 1.0 / len_sq
        if len_sq <= 1e-12 or not _f64_finite(len_sq) or not _f64_finite(inv_len_sq):
            kind = GradientKind.Degenerate()
        else:
            kind = GradientKind.Linear(Float64(x1), Float64(y1), dx, dy, inv_len_sq)
    return GradientSampler(kind, g.spread, all_opaque, inv_tf, lut_slot.table.copy(), last)


def _f64_finite(v: Float64) -> Bool:
    return v == v and abs(v) < 1.7976931348623157e308


def _radial_sampler(
    g: GradientDef,
    object_bbox: SIMD[DType.float32, 4],
    device_ctm: Transform,
    opacity_u8: Int,
    current_color: Rgba,
    vp: SIMD[DType.float32, 2],
    mut lut_slot: GradientLut,
) raises -> Optional[GradientSampler]:
    var grad_to_user_opt = _bbox_grad_to_user(g.units, object_bbox, g.transform)
    if not grad_to_user_opt:
        return None
    var grad_to_user = grad_to_user_opt.value()
    if not _build_lut(g.stops, opacity_u8, current_color, lut_slot):
        return None
    var last = lut_slot.last_premul
    var all_opaque = lut_slot.all_opaque
    var rw: Float32 = 1.0
    var rh: Float32 = 1.0
    var rdiag: Float32 = 1.0
    if g.units != UNITS_OBJECT_BBOX:
        rw = vp[0]
        rh = vp[1]
        rdiag = viewport_diag(vp)
    var cx = g.cx.resolve(rw, 12.0)
    var cy = g.cy.resolve(rh, 12.0)
    var r = g.r.resolve(rdiag, 12.0)
    var fx = cx
    if g.has_fx:
        fx = g.fx.resolve(rw, 12.0)
    var fy = cy
    if g.has_fy:
        fy = g.fy.resolve(rh, 12.0)
    var fr_raw = g.fr.resolve(rdiag, 12.0)

    var full_tf = concat_tf(device_ctm, grad_to_user)
    var inv_opt = invert_tf(full_tf)
    if not inv_opt:
        return _degenerate(g.spread, all_opaque, Transform.identity(), lut_slot.table, last)
    var inv_tf = inv_opt.value()
    if (
        not (
            isfinite_f32(cx)
            and isfinite_f32(cy)
            and isfinite_f32(fx)
            and isfinite_f32(fy)
            and isfinite_f32(r)
            and isfinite_f32(fr_raw)
        )
        or r <= 0.0
    ):
        return _degenerate(g.spread, all_opaque, inv_tf, lut_slot.table, last)
    var cx64 = Float64(cx)
    var cy64 = Float64(cy)
    var r64 = Float64(r)
    var fx64 = Float64(fx)
    var fy64 = Float64(fy)
    var fr64 = Float64(max(fr_raw, 0.0))
    # SVG 1.1: when fr == 0 and the focal point lies outside the outer circle, clamp the focal
    # point just inside the outer circle boundary.
    if fr64 <= 0.0:
        var fdx = fx64 - cx64
        var fdy = fy64 - cy64
        var dist = hypot(fdx, fdy)
        if dist > r64:
            var scale = (r64 * 0.99999) / dist
            fx64 = cx64 + fdx * scale
            fy64 = cy64 + fdy * scale
    var dx = cx64 - fx64
    var dy = cy64 - fy64
    var dr = r64 - fr64
    var a = dx * dx + dy * dy - dr * dr
    if not _f64_finite(a):
        return _degenerate(g.spread, all_opaque, inv_tf, lut_slot.table, last)
    # Match the `|a| < 1e-12` degenerate threshold so sub-1e-6 radii fall back identically.
    var kind: GradientKind
    if dx == 0.0 and dy == 0.0 and fr64 == 0.0 and r64 > 0.0 and _f64_finite(r64) and abs(a) >= 1e-12:
        kind = GradientKind.RadialCentered(cx64, cy64, -a)
    else:
        kind = GradientKind.Radial(fx64, fy64, fr64, dx, dy, dr, a)
    return GradientSampler(kind, g.spread, all_opaque, inv_tf, lut_slot.table.copy(), last)
