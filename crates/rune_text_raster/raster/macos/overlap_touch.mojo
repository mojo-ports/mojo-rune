# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/overlap_touch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Detects distinct flattened contours that share an edge before dilation."""

from rune_text_raster.raster.macos.mod import Cmd
from std.math import sqrt

comptime SHARED_EPS: Float64 = 0.01
comptime SHARED_MIN: Float64 = 0.25
comptime MAX_LEVEL_SEGMENTS: Int = 4096
comptime MAX_PAIR_CHECKS: Int = 1_000_000


def row_shared_len(
    row: List[Tuple[Float64, Float64, Float64, Int32, Int32]], dy: Float64
) -> Float64:
    var best = 0.0
    for i in range(len(row) - 1):
        var a = row[i]
        var b = row[i + 1]
        if (
            a[4] != b[4]
            and abs(a[1] - b[1]) <= SHARED_EPS
            and abs(a[2] - b[2]) <= SHARED_EPS
        ):
            var dx = 0.5 * ((a[2] - a[1]) + (b[2] - b[1]))
            best = max(best, sqrt(dx * dx + dy * dy))
    return best


def shares_level_edge(flat: List[Cmd]) -> Bool:
    var level = List[Tuple[Float64, Float64, Float64, Int32]]()
    var first = (0.0, 0.0)
    var current = first
    var open = False
    var contour = Int32(0)

    def push_level(
        mut level: List[Tuple[Float64, Float64, Float64, Int32]],
        a: Tuple[Float64, Float64],
        b: Tuple[Float64, Float64],
        contour: Int32,
    ):
        if abs(b[1] - a[1]) <= SHARED_EPS and abs(b[0] - a[0]) >= SHARED_MIN:
            level.append(
                (
                    0.5 * (a[1] + b[1]),
                    min(a[0], b[0]),
                    max(a[0], b[0]),
                    contour,
                )
            )

    for cmd in flat:
        match cmd:
            case Cmd.Move(point):
                if open:
                    push_level(level, current, first, contour)
                contour += 1
                first = point
                current = point
                open = True
            case Cmd.Line(point):
                if open:
                    push_level(level, current, point, contour)
                current = point
            case Cmd.Close():
                if open:
                    push_level(level, current, first, contour)
                    open = False
                current = first
            case Cmd.Quad(_, point):
                current = point
            case Cmd.Cubic(_, _, point):
                current = point
    if open:
        push_level(level, current, first, contour)
    if len(level) < 2:
        return False
    if len(level) > MAX_LEVEL_SEGMENTS:
        return True

    for i in range(1, len(level)):
        var item = level[i]
        var j = i
        while j > 0 and level[j - 1][0] > item[0]:
            level[j] = level[j - 1]
            j -= 1
        level[j] = item

    var checks = 0
    for i in range(len(level)):
        var a = level[i]
        for j in range(i + 1, len(level)):
            var b = level[j]
            if b[0] - a[0] > SHARED_EPS:
                break
            checks += 1
            if checks > MAX_PAIR_CHECKS:
                return True
            if a[3] != b[3] and min(a[2], b[2]) - max(a[1], b[1]) >= SHARED_MIN:
                return True
    return False
