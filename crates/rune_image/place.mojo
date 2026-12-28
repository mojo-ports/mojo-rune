# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/place.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Surface placement math: where an image lands inside a box, and the source crop it shows.

Deviation (step 71 scope): `place/surface.rs` (`SurfaceDraw`, `ImportResidency`, `SurfaceStamp`)
is a runtime draw-list type and is not ported. Rects are `SIMD[float32, 4]` as `[x, y, w, h]`
(or `[x0, y0, x1, y1]` for crops). Every f32 operation is kept in Float32, `round` is Rust's
half-away-from-zero, and f64 steps stay in Float64, matching the Rust rounding sequence.
"""

from std.math import isfinite
from rune_motion.math import round_away
from rune_image.lib import ImageError

comptime F4 = SIMD[DType.float32, 4]


enum Align(Copyable, ImplicitlyCopyable, Equatable):
    case Start
    case Center
    case End


enum SurfaceFit(Copyable, ImplicitlyCopyable, Equatable):
    case Fit
    case Fill
    case Stretch


enum ImageFilter(Copyable, ImplicitlyCopyable, Equatable):
    case Linear
    case Nearest


enum PixelsWrap(Copyable, ImplicitlyCopyable, Equatable):
    case Repeat
    case Mirror
    case Extend


@fieldwise_init
struct SurfacePlace(Copyable, ImplicitlyCopyable):
    var anchor_x: Align
    var anchor_y: Align
    var unscaled: Bool


def centred() -> SurfacePlace:
    return SurfacePlace(Align.Center, Align.Center, False)


def anchored(horizontal: Align, vertical: Align) -> SurfacePlace:
    return SurfacePlace(horizontal, vertical, False)


def with_unscaled(p: SurfacePlace, unscaled: Bool) -> SurfacePlace:
    return SurfacePlace(p.anchor_x, p.anchor_y, unscaled)


def align_share(a: Align) -> Float32:
    if a == Align.Start:
        return Float32(0.0)
    if a == Align.Center:
        return Float32(0.5)
    return Float32(1.0)


def share(p: SurfacePlace) -> Tuple[Float32, Float32]:
    """Rust `SurfacePlace::share`: the anchor as a fraction `[0, 0.5, 1]` per axis."""
    return (align_share(p.anchor_x), align_share(p.anchor_y))


def clampf(v: Float32, lo: Float32, hi: Float32) -> Float32:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def rect(x: Float32, y: Float32, w: Float32, h: Float32) -> F4:
    return F4(x, y, w, h)


def window(span: Float32, share_v: Float32) -> Tuple[Float32, Float32]:
    if share_v == Float32(0.5):
        return ((Float32(1.0) - span) * Float32(0.5), (Float32(1.0) + span) * Float32(0.5))
    var a = (Float32(1.0) - span) * share_v
    return (a, a + span)


def quantize_px(v: Float32) -> Float32:
    if abs(v) < Float32(131072.0):
        return round_away(v * Float32(64.0)) / Float32(64.0) + Float32(0.0)
    return v


def grid_px(v_pt: Float32, scale: Float32) -> Float32:
    var px = v_pt * scale
    if abs(px) < Float32(131072.0):
        var q = Float32(64.0) * scale
        if isfinite(q) and q > Float32(0.0):
            var v_q = round_away(v_pt * q) / q
            if isfinite(v_q):
                return v_q * scale
    return px


def snap_box_axis(v_pt: Float32, scale: Float32, snap_weight: Float32) -> Tuple[Float32, Float32]:
    var raw = v_pt * scale
    var u = Float32(0.0)
    if not (snap_weight != snap_weight):
        u = clampf(snap_weight, Float32(0.0), Float32(1.0))
    if u <= Float32(0.0):
        return (raw, raw)
    var exact = grid_px(v_pt, scale)
    var rest = quantize_px(exact)
    if rest < Float32(0.5):
        return (exact, exact)
    var snapped = round_away_floor(rest + Float32(0.5))
    if snapped < Float32(1.0):
        snapped = Float32(1.0)
    var box_len = snapped if u >= Float32(1.0) else rest + (snapped - rest) * u
    return (box_len, exact)


def round_away_floor(v: Float32) -> Float32:
    """Rust `f32::floor`."""
    from std.math import floor

    return floor(v)


def blend(exact: F4, snapped: F4, u: Float32) -> F4:
    if u <= Float32(0.0):
        return exact
    if u >= Float32(1.0):
        return snapped
    var out = F4(0.0)
    for i in range(4):
        out[i] = exact[i] + (snapped[i] - exact[i]) * u
    return out


def fit_in_exact(
    fit: Optional[SurfaceFit],
    place: SurfacePlace,
    r: F4,
    exact_size: Tuple[Float32, Float32],
    size: Tuple[Int, Int],
    snap_weight: Float32,
) -> Tuple[F4, F4]:
    """Rust `fit_in_exact`: returns `(rect, crop)` with crop as `[x0, y0, x1, y1]` in 0..1."""
    var whole = F4(0.0, 0.0, 1.0, 1.0)
    var x = r[0]
    var y = r[1]
    var w = r[2]
    var h = r[3]
    var iw = Float32(size[0])
    var ih = Float32(size[1])
    if (not fit) or iw <= Float32(0.0) or ih <= Float32(0.0) or not isfinite(w) or not isfinite(h) or w <= Float32(0.0) or h <= Float32(0.0):
        return (r, whole)
    var sh = share(place)
    var kx = sh[0]
    var ky = sh[1]
    var near_int = abs(w - round_away(w)) < Float32(1.0) / Float32(512.0) and abs(h - round_away(h)) < Float32(1.0) / Float32(512.0)
    var u = Float32(0.0)
    if near_int and not (snap_weight != snap_weight):
        u = clampf(snap_weight, Float32(0.0), Float32(1.0))
    if place.unscaled:
        var dw = iw if iw < w else w
        var dh = ih if ih < h else h
        var sx = dw / iw
        var sy = dh / ih
        var wx = window(sx, kx)
        var wy = window(sy, ky)
        var exact = F4(x + (w - dw) * kx, y + (h - dh) * ky, dw, dh)
        var snapped = F4(x + round_away((w - dw) * kx), y + round_away((h - dh) * ky), dw, dh)
        return (blend(exact, snapped, u), F4(wx[0], wy[0], wx[1], wy[1]))
    if fit.value() == SurfaceFit.Stretch:
        return (r, whole)
    if fit.value() == SurfaceFit.Fit:
        var we: Float32
        var he: Float32
        if isfinite(exact_size[0]) and isfinite(exact_size[1]) and exact_size[0] > Float32(0.0) and exact_size[1] > Float32(0.0):
            we = exact_size[0]
            he = exact_size[1]
        else:
            we = w
            he = h
        var we64 = Float64(we)
        var he64 = Float64(he)
        var iw64 = Float64(size[0])
        var ih64 = Float64(size[1])
        var ew64: Float64
        var eh64: Float64
        if we64 * ih64 <= he64 * iw64:
            ew64 = we64
            eh64 = we64 * ih64 / iw64
        else:
            ew64 = he64 * iw64 / ih64
            eh64 = he64
        var ew = Float32(ew64)
        var eh = Float32(eh64)
        var min_w = w if w < Float32(1.0) else Float32(1.0)
        var min_h = h if h < Float32(1.0) else Float32(1.0)
        var dw0: Float32
        if we == w:
            dw0 = ew
        else:
            dw0 = Float32(Float64(w) * (ew64 / we64))
        var dh0: Float32
        if he == h:
            dh0 = eh
        else:
            dh0 = Float32(Float64(h) * (eh64 / he64))
        var dw = clampf(dw0, min_w, w)
        var dh = clampf(dh0, min_h, h)
        var exact = F4(x + (w - dw) * kx, y + (h - dh) * ky, dw, dh)
        if u <= Float32(0.0):
            return (exact, whole)
        var sw: Float32
        if we64 - ew64 < 1.0:
            sw = w
        else:
            sw = clampf(round_away(ew), min_w, w)
        var sh2: Float32
        if he64 - eh64 < 1.0:
            sh2 = h
        else:
            sh2 = clampf(round_away(eh), min_h, h)
        var snapped = F4(x + round_away((w - sw) * kx), y + round_away((h - sh2) * ky), sw, sh2)
        return (blend(exact, snapped, u), whole)
    var k = (w / iw) if (w / iw) > (h / ih) else (h / ih)
    if not (k > Float32(0.0) and isfinite(k)):
        return (r, whole)
    var sx2 = clampf(w / (iw * k), Float32(0.0), Float32(1.0))
    var sy2 = clampf(h / (ih * k), Float32(0.0), Float32(1.0))
    var wx2 = window(sx2, kx)
    var wy2 = window(sy2, ky)
    return (r, F4(wx2[0], wy2[0], wx2[1], wy2[1]))


def fit_in(fit: Optional[SurfaceFit], place: SurfacePlace, r: F4, size: Tuple[Int, Int], snap_weight: Float32) -> Tuple[F4, F4]:
    return fit_in_exact(fit, place, r, (r[2], r[3]), size, snap_weight)


def fit_plain(fit: Optional[SurfaceFit], place: SurfacePlace, r: F4, size: Tuple[Int, Int]) -> Tuple[F4, F4]:
    return fit_in(fit, place, r, size, Float32(1.0))


def placement_px(
    fit: Optional[SurfaceFit],
    place: SurfacePlace,
    element_w: Float32,
    element_h: Float32,
    image_size: Tuple[Int, Int],
    scale: Float32,
    snap_weight: Float32,
) -> Optional[Tuple[F4, F4]]:
    if image_size[0] == 0 or image_size[1] == 0 or not isfinite(scale) or scale <= Float32(0.0):
        return Optional[Tuple[F4, F4]]()
    if not isfinite(element_w) or not isfinite(element_h) or element_w <= Float32(0.0) or element_h <= Float32(0.0):
        return Optional[Tuple[F4, F4]]()
    var w = element_w * scale
    var h = element_h * scale
    if not isfinite(w) or not isfinite(h) or w <= Float32(0.0) or h <= Float32(0.0):
        return Optional[Tuple[F4, F4]]()
    var bw = snap_box_axis(element_w, scale, snap_weight)
    var bh = snap_box_axis(element_h, scale, snap_weight)
    var fitted = fit_in_exact(fit, place, F4(0.0, 0.0, bw[0], bh[0]), (bw[1], bh[1]), image_size, snap_weight)
    var r = fitted[0]
    var c = fitted[1]
    if not (isfinite(r[0]) and isfinite(r[1]) and isfinite(r[2]) and isfinite(r[3])) or not (r[2] > Float32(0.0) and r[3] > Float32(0.0)):
        return Optional[Tuple[F4, F4]]()
    if not (isfinite(c[0]) and isfinite(c[1]) and isfinite(c[2]) and isfinite(c[3])) or not (c[2] > c[0] and c[3] > c[1]):
        return Optional[Tuple[F4, F4]]()
    return Optional[Tuple[F4, F4]]((r, c))


def image_rect(node: F4, source_w: Int, source_h: Int, fit: SurfaceFit, place: SurfacePlace) -> F4:
    var sw = Float32(source_w)
    var sh_ = Float32(source_h)
    var scale: Float32
    if place.unscaled:
        scale = Float32(1.0)
    else:
        var a = node[2] / sw
        var b = node[3] / sh_
        if fit == SurfaceFit.Fit:
            scale = a if a < b else b
        elif fit == SurfaceFit.Fill:
            scale = a if a > b else b
        else:
            return node
    var sh = share(place)
    var w = sw * scale
    var h = sh_ * scale
    var x = node[0] + (node[2] - w) * sh[0]
    var y = node[1] + (node[3] - h) * sh[1]
    if abs(scale - Float32(1.0)) < Float32(0.000001):
        return F4(round_away(x), round_away(y), w, h)
    return F4(x, y, w, h)


def source_point_for_fit(
    fit: Optional[SurfaceFit],
    place: SurfacePlace,
    element_w: Float32,
    element_h: Float32,
    image_size: Tuple[Int, Int],
    point: Tuple[Float32, Float32],
    scale: Float32,
    snap_weight: Float32,
    clamp_pt: Bool,
) -> Optional[Tuple[Float32, Float32]]:
    if not isfinite(point[0]) or not isfinite(point[1]):
        return Optional[Tuple[Float32, Float32]]()
    var pl = placement_px(fit, place, element_w, element_h, image_size, scale, snap_weight)
    if not pl:
        return Optional[Tuple[Float32, Float32]]()
    var rc = pl.value()
    var r = rc[0]
    var c = rc[1]
    var px = point[0] * scale
    var py = point[1] * scale
    if px != px or py != py:
        return Optional[Tuple[Float32, Float32]]()
    var dx = r[0]
    var dy = r[1]
    var dw = r[2]
    var dh = r[3]
    var rx = dx + dw
    var ry = dy + dh
    if not isfinite(rx) or not isfinite(ry):
        return Optional[Tuple[Float32, Float32]]()
    if not clamp_pt and (not in_axis(point[0], px, dx, dw, rx, scale) or not in_axis(point[1], py, dy, dh, ry, scale)):
        return Optional[Tuple[Float32, Float32]]()
    var tx = axis_fraction(px, dx, dw, rx)
    var ty = axis_fraction(py, dy, dh, ry)
    var iw = Float32(image_size[0])
    var ih = Float32(image_size[1])
    var lo_x = c[0] * iw
    var hi_x = c[2] * iw
    var lo_y = c[1] * ih
    var hi_y = c[3] * ih
    var sx = clampf(lo_x + (hi_x - lo_x) * tx, lo_x, hi_x)
    var sy = clampf(lo_y + (hi_y - lo_y) * ty, lo_y, hi_y)
    if isfinite(sx) and isfinite(sy):
        return Optional[Tuple[Float32, Float32]]((sx, sy))
    return Optional[Tuple[Float32, Float32]]()


def in_axis(pt: Float32, px: Float32, start_px: Float32, len_px: Float32, end_px: Float32, scale: Float32) -> Bool:
    var lo = start_px / scale
    var hi = lo + len_px / scale
    if isfinite(lo) and isfinite(hi):
        return pt >= lo and pt <= hi
    return px >= start_px and px <= end_px


def axis_fraction(p: Float32, start: Float32, length: Float32, end: Float32) -> Float32:
    if p <= start:
        return Float32(0.0)
    if p >= end:
        return Float32(1.0)
    return clampf((p - start) / length, Float32(0.0), Float32(1.0))


def placement_scaled(
    fit: SurfaceFit,
    place: SurfacePlace,
    element_w: Float32,
    element_h: Float32,
    image_size: Tuple[Int, Int],
    scale: Float32,
) -> Optional[Tuple[F4, F4]]:
    """Rust `SurfaceFit::placement_scaled`: placement in logical points (rect divided by scale)."""
    var pl = placement_px(Optional[SurfaceFit](fit), place, element_w, element_h, image_size, scale, Float32(1.0))
    if not pl:
        return Optional[Tuple[F4, F4]]()
    var rc = pl.value()
    var r = rc[0]
    var logical = F4(r[0] / scale, r[1] / scale, r[2] / scale, r[3] / scale)
    var ok = True
    for i in range(4):
        if not isfinite(logical[i]):
            ok = False
    if not (logical[2] > Float32(0.0) and logical[3] > Float32(0.0)):
        ok = False
    if not ok:
        return Optional[Tuple[F4, F4]]()
    return Optional[Tuple[F4, F4]]((logical, rc[1]))
