# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/brush.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolved COLR fill brushes: gradient stop sorting, normalization, endpoint adjustment, and the
pure-math sin/cos/tan of half turns used by rotate and skew paints.

Deviations from upstream:
- Rust `Brush<'a>` borrows `color_stops`; here each brush owns a copy of its stop list.
- Rust `MaybeBrush` is an enum; here `resolve_brush` returns `BrushOutcome` (a tag enum) plus the
  optional brush.
- `try_reserve` is not modelled: allocation failure aborts in Mojo.
- `rune_alloc::sort::sort_by_u64_key_stable` and `f32_sort_key` come from `rune_alloc.alloc_sort`.
"""
from std.math import isfinite
from rune_alloc.alloc_sort import f32_sort_key, sort_by_u64_key_stable
from rune_font.be import hypot_f32, invalid_table
from rune_font.color.paint import (
    COLR_TAG,
    ColorLine,
    ColorStop,
    Extend,
    Paint,
)


@fieldwise_init
struct Point2D(Copyable, ImplicitlyCopyable, Equatable):
    """Two-dimensional point in y-up font units."""
    var x: Float32
    var y: Float32

    def __eq__(self, o: Point2D) -> Bool:
        return self.x == o.x and self.y == o.y


@fieldwise_init
struct SolidBrush(Copyable, ImplicitlyCopyable):
    var palette_index: UInt16
    var alpha: Float32


@fieldwise_init
struct LinearBrush(Copyable):
    var p0: Point2D
    var p1: Point2D
    var color_stops: List[ColorStop]
    var extend: Extend


@fieldwise_init
struct RadialBrush(Copyable):
    var c0: Point2D
    var r0: Float32
    var c1: Point2D
    var r1: Float32
    var color_stops: List[ColorStop]
    var extend: Extend


@fieldwise_init
struct SweepBrush(Copyable):
    var c0: Point2D
    var start_angle: Float32
    var end_angle: Float32
    var color_stops: List[ColorStop]
    var extend: Extend


union Brush(Copyable):
    """Resolved COLR fill brush (Rust `Brush`). Gradient stops are sorted by offset and normalized
    to `0.0..=1.0`, with endpoints, radii and angles adjusted to match `skrifa::color::Brush`."""
    case Solid(SolidBrush)
    case LinearGradient(LinearBrush)
    case RadialGradient(RadialBrush)
    case SweepGradient(SweepBrush)


enum BrushOutcome(Copyable, Equatable, ImplicitlyCopyable):
    """Rust `MaybeBrush`: `Some` carries a brush, `NonRendering` draws nothing, `Absent` means the
    node is not a brush (the caller descends into it)."""
    case Some
    case NonRendering
    case Absent


@fieldwise_init
struct ResolvedBrush(Copyable):
    var outcome: BrushOutcome
    var brush: Optional[Brush]


def sort_stops(mut stops: List[ColorStop]) raises:
    var keys = List[UInt64]()
    for i in range(len(stops)):
        var offset = stops[i].stop_offset
        if offset == 0.0:
            offset = 0.0
        keys.append(UInt64(f32_sort_key(offset)))
    sort_by_u64_key_stable(stops, keys)


def _collect_sorted_stops(
    color_line: ColorLine, coords: List[Int16], mut out: List[ColorStop]
) raises:
    out.clear()
    var count = color_line.len()
    for i in range(count):
        var stop = color_line.get(i, coords)
        if not stop:
            raise invalid_table(COLR_TAG)
        out.append(stop.value())
    sort_stops(out)


def _prepare_stops(
    mut stops: List[ColorStop], extend: Extend
) -> Tuple[Bool, Float32, Float32, Float32]:
    """Returns `(ok, first_offset, last_offset, range)`; appends a trailing stop on zero-range Pad
    gradients (upstream `prepare_stops`)."""
    if len(stops) == 0:
        return (False, 0.0, 0.0, 0.0)
    var first = stops[0]
    var last = stops[len(stops) - 1]
    var last_offset = last.stop_offset
    var range_v = last_offset - first.stop_offset
    if not isfinite(first.stop_offset) or not isfinite(last_offset) or not isfinite(range_v):
        return (False, 0.0, 0.0, 0.0)
    if range_v == 0.0:
        if extend != Extend.Pad:
            return (False, 0.0, 0.0, 0.0)
        var extra = last
        extra.stop_offset += 1.0
        last_offset = extra.stop_offset
        range_v = last_offset - first.stop_offset
        if not isfinite(last_offset) or not isfinite(range_v) or range_v == 0.0:
            return (False, 0.0, 0.0, 0.0)
        stops.append(extra)
    return (True, first.stop_offset, last_offset, range_v)


def _rescale_stops(mut stops: List[ColorStop], start_offset: Float32, range_v: Float32):
    var inv = 1.0 / range_v
    for i in range(len(stops)):
        stops[i].stop_offset = (stops[i].stop_offset - start_offset) * inv


def _non_rendering() -> ResolvedBrush:
    return ResolvedBrush(BrushOutcome.NonRendering, None)


def _brush_some(var b: Brush) -> ResolvedBrush:
    return ResolvedBrush(BrushOutcome.Some, Optional[Brush](b^))


def _absent() -> ResolvedBrush:
    return ResolvedBrush(BrushOutcome.Absent, None)


def resolve_brush(
    paint: Paint, coords: List[Int16], mut stops_buf: List[ColorStop]
) raises -> ResolvedBrush:
    """Resolves a `Solid` or gradient paint into a brush; other paints give `Absent`."""
    match paint:
        case Paint.Solid(s):
            return _brush_some(Brush.Solid(SolidBrush(s.palette_index, s.alpha)))
        case Paint.LinearGradient(g):
            _collect_sorted_stops(g.color_line, coords, stops_buf)
            var x0 = g.x0
            var y0 = g.y0
            var dx1 = g.x1 - x0
            var dy1 = g.y1 - y0
            var dx2 = g.x2 - x0
            var dy2 = g.y2 - y0
            var cross = dx1 * dy2 - dy1 * dx2
            if (dx1 == 0.0 and dy1 == 0.0) or (dx2 == 0.0 and dy2 == 0.0) or cross == 0.0 or not isfinite(cross):
                if len(stops_buf) > 0:
                    var stop = stops_buf[0]
                    return _brush_some(Brush.Solid(SolidBrush(stop.palette_index, stop.alpha)))
                return _non_rendering()
            # Project (P1 - P0) orthogonally onto the normal of (P2 - P0) through P0.
            var px = dy2
            var py = -dx2
            var length = hypot_f32(px, py)
            if length == 0.0 or not isfinite(length):
                return _non_rendering()
            var ux = px / length
            var uy = py / length
            var proj = dx1 * ux + dy1 * uy
            var p0 = Point2D(x0, y0)
            var p3 = Point2D(x0 + ux * proj, y0 + uy * proj)
            var prep = _prepare_stops(stops_buf, g.color_line.extend)
            if not prep[0]:
                return _non_rendering()
            var first_off = prep[1]
            var last_off = prep[2]
            var range_v = prep[3]
            if range_v != 1.0 or first_off != 0.0:
                var vx = p3.x - p0.x
                var vy = p3.y - p0.y
                p3 = Point2D(p0.x + vx * last_off, p0.y + vy * last_off)
                p0 = Point2D(p0.x + vx * first_off, p0.y + vy * first_off)
                _rescale_stops(stops_buf, first_off, range_v)
            return _brush_some(
                Brush.LinearGradient(LinearBrush(p0, p3, stops_buf.copy(), g.color_line.extend))
            )
        case Paint.RadialGradient(g):
            _collect_sorted_stops(g.color_line, coords, stops_buf)
            var prep = _prepare_stops(stops_buf, g.color_line.extend)
            if not prep[0]:
                return _non_rendering()
            var first_off = prep[1]
            var last_off = prep[2]
            var range_v = prep[3]
            var c0 = Point2D(g.x0, g.y0)
            var c1 = Point2D(g.x1, g.y1)
            var nr0 = g.r0
            var nr1 = g.r1
            if range_v != 1.0 or first_off != 0.0:
                var dcx = g.x1 - g.x0
                var dcy = g.y1 - g.y0
                var dr = g.r1 - g.r0
                c1 = Point2D(g.x0 + dcx * last_off, g.y0 + dcy * last_off)
                c0 = Point2D(g.x0 + dcx * first_off, g.y0 + dcy * first_off)
                nr1 = g.r0 + dr * last_off
                nr0 = g.r0 + dr * first_off
                _rescale_stops(stops_buf, first_off, range_v)
            return _brush_some(
                Brush.RadialGradient(RadialBrush(c0, nr0, c1, nr1, stops_buf.copy(), g.color_line.extend))
            )
        case Paint.SweepGradient(g):
            # OpenType 1.9.1 shifts F2DOT14 sweep angles by +180 degrees.
            var start_deg = g.start_angle * 180.0 + 180.0
            var end_deg = g.end_angle * 180.0 + 180.0
            var sector = end_deg - start_deg
            _collect_sorted_stops(g.color_line, coords, stops_buf)
            var prep = _prepare_stops(stops_buf, g.color_line.extend)
            if not prep[0]:
                return _non_rendering()
            var first_off = prep[1]
            var last_off = prep[2]
            var range_v = prep[3]
            var sa = start_deg + sector * first_off
            var ea = start_deg + sector * last_off
            if not isfinite(sa) or not isfinite(ea):
                return _non_rendering()
            _rescale_stops(stops_buf, first_off, range_v)
            # Convert COLR v1 counter-clockwise angles (y-up) to clockwise degrees.
            sa = 360.0 - sa
            ea = 360.0 - ea
            if sa >= ea:
                var tmp = sa
                sa = ea
                ea = tmp
                stops_buf.reverse()
                for i in range(len(stops_buf)):
                    stops_buf[i].stop_offset = 1.0 - stops_buf[i].stop_offset
            if sa == ea and g.color_line.extend != Extend.Pad:
                return _non_rendering()
            return _brush_some(
                Brush.SweepGradient(
                    SweepBrush(Point2D(g.cx, g.cy), sa, ea, stops_buf.copy(), g.color_line.extend)
                )
            )
        case _:
            return _absent()


def sin_cos_pi(half_turns: Float32) -> Tuple[Float32, Float32]:
    """Computes `(sin(pi * half_turns), cos(pi * half_turns))` in pure IEEE-754 math (f64 Taylor
    polynomials after exact range reduction to a quarter turn)."""
    # Every finite `f32` with `|x| >= 2^25` is an even integer, so `pi * x` is a multiple of 2*pi.
    if not isfinite(half_turns) or abs(half_turns) >= 33_554_432.0:
        return (0.0, 1.0)
    var q_f = Float64(half_turns) * 2.0
    var turns_trunc = Float64(Int(q_f * 0.25))
    var q_mod = q_f - turns_trunc * 4.0
    var q_i: Int
    if q_mod >= 0.0:
        q_i = Int(q_mod + 0.5)
    else:
        q_i = Int(q_mod - 0.5)
    var r = (q_mod - Float64(q_i)) * 1.5707963267948966
    var z = r * r
    # Degree-11 sin and degree-12 cos Taylor polynomials on |r| <= pi/4 (max error < 1e-11).
    var s = r * (
        1.0
        - z
        * (1.0 / 6.0 - z * (1.0 / 120.0 - z * (1.0 / 5040.0 - z * (1.0 / 362880.0 - z / 39916800.0))))
    )
    var c = 1.0 - z * (
        0.5
        - z
        * (1.0 / 24.0 - z * (1.0 / 720.0 - z * (1.0 / 40320.0 - z * (1.0 / 3628800.0 - z / 479001600.0))))
    )
    var m = ((q_i % 4) + 4) % 4
    if m == 0:
        return (Float32(s), Float32(c))
    if m == 1:
        return (Float32(c), Float32(-s))
    if m == 2:
        return (Float32(-s), Float32(-c))
    return (Float32(-c), Float32(s))


def tan_pi(half_turns: Float32) -> Float32:
    var sc = sin_cos_pi(half_turns)
    var s = sc[0]
    var c = sc[1]
    if c == 0.0:
        return 0.0
    var t = s / c
    if isfinite(t):
        return t
    return 0.0
