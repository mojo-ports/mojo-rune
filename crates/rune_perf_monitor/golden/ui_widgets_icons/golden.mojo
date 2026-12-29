# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/ui/widgets/icons.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_rust.rs, through the rune.lib facade."""
from std.math import floor

from rune.lib import Color, LineCap, Shape
from rune_perf_monitor.ui.widgets.icons import (
    ChevronDir,
    bolt_shape,
    chevron_rtl_pair_shape,
    chevron_shape,
    close_shape,
    copy_shape,
    dock_bottom_shape,
    dock_right_shape,
    download_shape,
    pause_shape,
    play_shape,
    reset_shape,
)
from rune_shape.shape import OP_FILL, OP_STROKE


def q(x: Float32) -> Int:
    return Int(floor(Float64(x) * 1000000.0 + 0.5))


def fmt_bool(b: Bool) -> String:
    return "true" if b else "false"


def cap_name(c: LineCap) -> String:
    if c == LineCap.Butt:
        return "Butt"
    if c == LineCap.Round:
        return "Round"
    return "Square"


def pts_str(points: List[SIMD[DType.float32, 2]]) -> String:
    var out = String("")
    for i in range(len(points)):
        if i > 0:
            out += " "
        out += String(q(points[i][0])) + "," + String(q(points[i][1]))
    return out


def dump(name: String, s: Shape):
    print(name + " n=" + String(len(s.ops)))
    for i in range(len(s.ops)):
        ref op = s.ops[i]
        if op.kind == OP_STROKE:
            print(
                "  S closed=" + fmt_bool(op.closed) + " w=" + String(q(op.width)) + " cap=" + cap_name(op.cap)
                + " c=" + op.color.hex() + " pts=" + pts_str(op.points)
            )
        elif op.kind == OP_FILL:
            print("  F aa=" + fmt_bool(op.anti_alias) + " c=" + op.color.hex() + " pts=" + pts_str(op.points))
        else:
            print("  other")


def main():
    var c = Color.WHITE()
    for size in [Float32(16.0), Float32(24.0)]:
        var sz = String(Int(size))
        dump("chevron_up " + sz, chevron_shape(size, c, ChevronDir.Up))
        dump("chevron_down " + sz, chevron_shape(size, c, ChevronDir.Down))
        dump("chevron_left " + sz, chevron_shape(size, c, ChevronDir.Left))
        dump("chevron_right " + sz, chevron_shape(size, c, ChevronDir.Right))
        dump("chevron_pair " + sz, chevron_rtl_pair_shape(size, c, ChevronDir.Left, ChevronDir.Right))
        dump("close " + sz, close_shape(size, c))
        dump("download " + sz, download_shape(size, c))
        dump("pause " + sz, pause_shape(size, c))
        dump("play " + sz, play_shape(size, c))
        dump("bolt " + sz, bolt_shape(size, c))
        dump("reset " + sz, reset_shape(size, c))
        dump("copy " + sz, copy_shape(size, c))
        dump("dock_right " + sz, dock_right_shape(size, c))
        dump("dock_bottom " + sz, dock_bottom_shape(size, c))
