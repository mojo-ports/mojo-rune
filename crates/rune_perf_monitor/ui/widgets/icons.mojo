# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/ui/widgets/icons.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure-vector Shape icon glyphs for panel controls (no SVG/resvg feature needed)."""
from std.math import cos, sin

from rune.lib import Color, LineCap, Shape
from rune_core.color import to_radians

comptime F2 = SIMD[DType.float32, 2]


def pt(x: Float32, y: Float32) -> F2:
    return F2(x, y)


enum ChevronDir(Copyable, ImplicitlyCopyable, Equatable):
    case Up
    case Down
    case Left
    case Right


def chevron_pts(size: Float32, dir: ChevronDir, dx: Float32) -> List[F2]:
    var s = size / 16.0
    var pts = List[F2]()
    if dir == ChevronDir.Up:
        pts.append(pt(dx + 4.5 * s, 9.5 * s))
        pts.append(pt(dx + 8.0 * s, 6.5 * s))
        pts.append(pt(dx + 11.5 * s, 9.5 * s))
    elif dir == ChevronDir.Down:
        pts.append(pt(dx + 4.5 * s, 6.5 * s))
        pts.append(pt(dx + 8.0 * s, 9.5 * s))
        pts.append(pt(dx + 11.5 * s, 6.5 * s))
    elif dir == ChevronDir.Left:
        pts.append(pt(dx + 9.5 * s, 4.5 * s))
        pts.append(pt(dx + 6.5 * s, 8.0 * s))
        pts.append(pt(dx + 9.5 * s, 11.5 * s))
    else:
        pts.append(pt(dx + 6.5 * s, 4.5 * s))
        pts.append(pt(dx + 9.5 * s, 8.0 * s))
        pts.append(pt(dx + 6.5 * s, 11.5 * s))
    return pts^


def chevron_shape(size: Float32, color: Color, dir: ChevronDir) -> Shape:
    return Shape.new().stroke_with(chevron_pts(size, dir, 0.0), False, 1.15, LineCap.Round, color)


def chevron_rtl_pair_shape(
    size: Float32,
    color: Color,
    ltr_dir: ChevronDir,
    rtl_dir: ChevronDir,
) -> Shape:
    return (
        Shape.new()
        .stroke_with(chevron_pts(size, ltr_dir, 0.0), False, 1.15, LineCap.Round, color)
        .stroke_with(chevron_pts(size, rtl_dir, size), False, 1.15, LineCap.Round, color)
    )


def close_shape(size: Float32, color: Color) -> Shape:
    var m = size * 0.27
    var hi = size - m
    return (
        Shape.new()
        .line(pt(m, m), pt(hi, hi), 1.15, LineCap.Round, color)
        .line(pt(hi, m), pt(m, hi), 1.15, LineCap.Round, color)
    )


def download_shape(size: Float32, color: Color) -> Shape:
    var c = size * 0.5
    var top = size * 0.18
    var tip = size * 0.64
    var arm = size * 0.22
    var base = size * 0.82
    var edge = size * 0.2
    var far = size - edge
    var head = List[F2]()
    head.append(pt(c - arm, tip - arm))
    head.append(pt(c, tip))
    head.append(pt(c + arm, tip - arm))
    return (
        Shape.new()
        .line(pt(c, top), pt(c, tip), 1.2, LineCap.Round, color)
        .stroke_with(head^, False, 1.2, LineCap.Round, color)
        .line(pt(edge, base), pt(far, base), 1.2, LineCap.Round, color)
    )


def pause_shape(size: Float32, color: Color) -> Shape:
    var top = size * 0.22
    var bot = size * 0.78
    var lx = size * 0.35
    var rx = size * 0.65
    return (
        Shape.new()
        .line(pt(lx, top), pt(lx, bot), 1.5, LineCap.Round, color)
        .line(pt(rx, top), pt(rx, bot), 1.5, LineCap.Round, color)
    )


def play_shape(size: Float32, color: Color) -> Shape:
    var lx = size * 0.30
    var rx = size * 0.78
    var top = size * 0.22
    var bot = size * 0.78
    var mid = size * 0.5
    var tri = List[F2]()
    tri.append(pt(lx, top))
    tri.append(pt(rx, mid))
    tri.append(pt(lx, bot))
    return Shape.new().fill(tri^, color)


def bolt_shape(size: Float32, color: Color) -> Shape:
    var s = size / 16.0
    var pts = List[F2]()
    pts.append(pt(9.0 * s, 1.8 * s))
    pts.append(pt(3.6 * s, 9.0 * s))
    pts.append(pt(7.8 * s, 9.0 * s))
    pts.append(pt(7.0 * s, 14.2 * s))
    pts.append(pt(12.4 * s, 7.0 * s))
    pts.append(pt(8.2 * s, 7.0 * s))
    return Shape.new().stroke_with(pts^, True, 1.15, LineCap.Round, color)


def reset_shape(size: Float32, color: Color) -> Shape:
    var s = size / 16.0
    var cx = 8.0 * s
    var cy = 8.0 * s
    var r = 4.8 * s
    comptime steps = 16
    var a0 = to_radians(180.0)
    var a1 = to_radians(-138.0)
    var arc = List[F2]()
    for i in range(steps + 1):
        var a = a0 + (a1 - a0) * (Float32(i) / Float32(steps))
        var sn = sin(a)
        var cs = cos(a)
        arc.append(pt(cx + r * cs, cy + r * sn))
    var arrow = List[F2]()
    arrow.append(pt(3.0 * s, 2.6 * s))
    arrow.append(pt(3.0 * s, 5.2 * s))
    arrow.append(pt(5.6 * s, 5.2 * s))
    return (
        Shape.new()
        .stroke_with(arc^, False, 1.15, LineCap.Round, color)
        .stroke_with(arrow^, False, 1.15, LineCap.Round, color)
    )


def copy_shape(size: Float32, color: Color) -> Shape:
    var s = size / 16.0
    var front = List[F2]()
    front.append(pt(5.4 * s, 5.4 * s))
    front.append(pt(13.0 * s, 5.4 * s))
    front.append(pt(13.0 * s, 13.4 * s))
    front.append(pt(5.4 * s, 13.4 * s))
    var back = List[F2]()
    back.append(pt(10.6 * s, 5.4 * s))
    back.append(pt(10.6 * s, 2.6 * s))
    back.append(pt(2.8 * s, 2.6 * s))
    back.append(pt(2.8 * s, 10.6 * s))
    back.append(pt(5.4 * s, 10.6 * s))
    return (
        Shape.new()
        .stroke_with(front^, True, 1.1, LineCap.Round, color)
        .stroke_with(back^, False, 1.1, LineCap.Round, color)
    )


def dock_frame(s: Float32) -> List[F2]:
    var frame = List[F2]()
    frame.append(pt(2.2 * s, 2.8 * s))
    frame.append(pt(13.8 * s, 2.8 * s))
    frame.append(pt(13.8 * s, 13.2 * s))
    frame.append(pt(2.2 * s, 13.2 * s))
    return frame^


def dock_right_shape(size: Float32, color: Color) -> Shape:
    var s = size / 16.0
    return (
        Shape.new()
        .stroke_with(dock_frame(s), True, 1.1, LineCap.Round, color)
        .line(pt(10.0 * s, 2.8 * s), pt(10.0 * s, 13.2 * s), 1.1, LineCap.Round, color)
    )


def dock_bottom_shape(size: Float32, color: Color) -> Shape:
    var s = size / 16.0
    return (
        Shape.new()
        .stroke_with(dock_frame(s), True, 1.1, LineCap.Round, color)
        .line(pt(2.2 * s, 10.0 * s), pt(13.8 * s, 10.0 * s), 1.1, LineCap.Round, color)
    )
