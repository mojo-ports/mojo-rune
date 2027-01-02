# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/flatten.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreGraphics curve flattening tolerances for the macOS smoothing path."""

from std.math import isfinite
from rune_text_raster.raster.macos.mod import Cmd, f32p, lerp, split

comptime QUAD_FLATNESS: Float64 = 0.6400000000000001
comptime CUBIC_FLATNESS: Float64 = 0.07111111111111111
comptime MAX_DEPTH: Int = 22
comptime MAX_FLATTENED_SEGMENTS: Int = 262144


def _point_is_finite(p: Tuple[Float64, Float64]) -> Bool:
    return isfinite(p[0]) and isfinite(p[1])


def _axis(p: Tuple[Float64, Float64], k: Int) -> Float64:
    return p[0] if k == 0 else p[1]


def _push_cmd(mut out: List[Cmd], cmd: Cmd) -> Bool:
    if len(out) >= MAX_FLATTENED_SEGMENTS:
        return False
    out.append(cmd)
    return True


def _cubic(
    p: Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
    depth: Int,
    mut out: List[Cmd],
) -> Bool:
    if not (
        _point_is_finite(p[0])
        and _point_is_finite(p[1])
        and _point_is_finite(p[2])
        and _point_is_finite(p[3])
    ):
        return False
    var flat = True
    for k in range(2):
        var a = (_axis(p[0], k) + _axis(p[2], k)) - 2.0 * _axis(p[1], k)
        var b = (_axis(p[1], k) + _axis(p[3], k)) - 2.0 * _axis(p[2], k)
        var a2 = a * a
        var b2 = b * b
        if not isfinite(a2) or not isfinite(b2):
            return False
        if a2 > CUBIC_FLATNESS or b2 > CUBIC_FLATNESS:
            flat = False
    if flat or depth > MAX_DEPTH:
        return _push_cmd(out, Cmd.Line(p[3]))
    var halves = split(p, 0.5)
    return _cubic(halves[0], depth + 1, out) and _cubic(
        halves[1], depth + 1, out
    )


def _quad(
    p: Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
    depth: Int,
    mut out: List[Cmd],
) -> Bool:
    if not (
        _point_is_finite(p[0])
        and _point_is_finite(p[1])
        and _point_is_finite(p[2])
    ):
        return False
    var flat = True
    for k in range(2):
        var a = _axis(p[0], k) + _axis(p[2], k) - 2.0 * _axis(p[1], k)
        var a2 = a * a
        if not isfinite(a2):
            return False
        if a2 > QUAD_FLATNESS:
            flat = False
    if flat or depth > MAX_DEPTH:
        return _push_cmd(out, Cmd.Line(p[2]))
    var a = lerp(p[0], p[1], 0.5)
    var b = lerp(p[1], p[2], 0.5)
    var m = lerp(a, b, 0.5)
    return _quad((p[0], a, m), depth + 1, out) and _quad(
        (m, b, p[2]), depth + 1, out
    )


def flatten_into(path: List[Cmd], mut out: List[Cmd]):
    """Replace curves by lines; clear the output if a coordinate is invalid or over the cap.
    """
    out.clear()
    var cur = (0.0, 0.0)
    var first = cur
    for cmd in path:
        var ok: Bool
        match cmd:
            case Cmd.Move(point):
                cur = f32p(point)
                first = cur
                ok = _point_is_finite(cur) and _push_cmd(out, Cmd.Move(cur))
            case Cmd.Line(point):
                cur = f32p(point)
                ok = _point_is_finite(cur) and _push_cmd(out, Cmd.Line(cur))
            case Cmd.Cubic(a, b, point):
                var end = f32p(point)
                ok = _cubic((cur, f32p(a), f32p(b), end), 0, out)
                cur = end
            case Cmd.Quad(a, point):
                var end = f32p(point)
                ok = _quad((cur, f32p(a), end), 0, out)
                cur = end
            case Cmd.Close():
                cur = first
                ok = _push_cmd(out, Cmd.Close())
        if not ok:
            out.clear()
            return


def flatten(path: List[Cmd]) -> List[Cmd]:
    var out = List[Cmd]()
    flatten_into(path, out)
    return out^
