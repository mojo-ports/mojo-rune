# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aaa raster golden driver (step 69.10): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.aaa.raster import (
    MaskOpts,
    MaskSource,
    MaskStyle,
    Scratch,
    embolden_style,
    fill_style,
    mask_opts,
    render_vec,
    source_commands,
)
from rune_svg.geom import (
    CAP_BUTT,
    CAP_ROUND,
    CAP_SQUARE,
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    Command,
    FILL_EVEN_ODD,
    FILL_NON_ZERO,
    FORMAT_ALPHA,
    FORMAT_SUBPIXEL,
    JOIN_BEVEL,
    JOIN_MITER,
    JOIN_ROUND,
    ORIGIN_BOTTOM_LEFT,
    ORIGIN_TOP_LEFT,
    Point,
    Transform,
)
from rune_svg.path_stroke.stroker.mod import Stroke
from rune_svg.aaa.raster import STYLE_STROKE

comptime N: Int = 1000


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _coord(mut s: UInt64) -> Float32:
    return Float32(Int(_next(s) % 2001) - 1000) / 8.0


def main() raises:
    var s: UInt64 = 88172645463325252
    for i in range(N):
        var r_style = Int(_next(s) % 4)
        var r_w = Int(_next(s) % 24)
        var r_cap = Int(_next(s) % 3)
        var r_join = Int(_next(s) % 3)
        var r_dash = Int(_next(s) % 3)
        var r_da = Int(_next(s) % 8)
        var r_db = Int(_next(s) % 8)
        var r_doff = Int(_next(s) % 5)
        var r_fmt = Int(_next(s) % 2)
        var r_origin = Int(_next(s) % 2)
        var r_size = Int(_next(s) % 3)
        var r_tf = Int(_next(s) % 3)
        var r_ox = Int(_next(s) % 9)
        var r_oy = Int(_next(s) % 9)
        var nops = 2 + Int(_next(s) % 7)
        var cmds = List[Command]()
        for _ in range(nops):
            var op = Int(_next(s) % 6)
            if op == 0:
                var x = _coord(s)
                var y = _coord(s)
                cmds.append(Command(CMD_MOVE_TO, Point(x, y), Point.zero(), Point.zero()))
            elif op == 1 or op == 2:
                var x = _coord(s)
                var y = _coord(s)
                cmds.append(Command(CMD_LINE_TO, Point(x, y), Point.zero(), Point.zero()))
            elif op == 3:
                var cx = _coord(s)
                var cy = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                cmds.append(Command(CMD_QUAD_TO, Point(cx, cy), Point(x, y), Point.zero()))
            elif op == 4:
                var c1x = _coord(s)
                var c1y = _coord(s)
                var c2x = _coord(s)
                var c2y = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                cmds.append(Command(CMD_CURVE_TO, Point(c1x, c1y), Point(c2x, c2y), Point(x, y)))
            else:
                cmds.append(Command(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))

        var stroke_w = Float32(r_w + 1) / 4.0
        var stroke = Stroke(stroke_w)
        if r_cap == 0:
            stroke.cap = CAP_BUTT
        elif r_cap == 1:
            stroke.cap = CAP_SQUARE
        else:
            stroke.cap = CAP_ROUND
        if r_join == 0:
            stroke.join = JOIN_BEVEL
        elif r_join == 1:
            stroke.join = JOIN_MITER
        else:
            stroke.join = JOIN_ROUND
        var da = Float32(r_da + 1) / 2.0
        var db = Float32(r_db + 1) / 4.0
        var dashes = List[Float32]()
        if r_dash == 0:
            dashes.append(da)
            dashes.append(db)
        elif r_dash == 1:
            dashes.append(da)
            dashes.append(db)
            dashes.append(da)
        var dash_off = Float32(r_doff) / 2.0
        var style: MaskStyle
        if r_style == 0:
            style = fill_style(FILL_NON_ZERO)
        elif r_style == 1:
            style = fill_style(FILL_EVEN_ODD)
        elif r_style == 2:
            style = MaskStyle(STYLE_STROKE, FILL_NON_ZERO, stroke, dashes^, dash_off)
        else:
            style = embolden_style(stroke_w)

        var opts = mask_opts(style)
        opts.format = FORMAT_SUBPIXEL if r_fmt == 1 else FORMAT_ALPHA
        opts.origin = ORIGIN_BOTTOM_LEFT if r_origin == 1 else ORIGIN_TOP_LEFT
        if r_size == 1:
            opts.has_size = True
            opts.width = 40
            opts.height = 30
        elif r_size == 2:
            opts.has_size = True
            opts.width = 17
            opts.height = 9
        opts.offset = Point((Float32(r_ox) - 4.0) / 4.0, (Float32(r_oy) - 4.0) / 4.0)
        if r_tf == 1:
            opts.has_tf = True
            opts.tf = Transform(1.5, 0.0, 0.0, 0.75, 0.0, 0.0)
        elif r_tf == 2:
            opts.has_tf = True
            opts.tf = Transform(0.5, 0.0, 0.0, 0.5, 3.0, -2.0)

        var sc = Scratch()
        var out = List[UInt8]()
        var src = source_commands(cmds)
        var p = render_vec(src, opts, sc, out)
        var h: UInt64 = 0xcbf29ce484222325
        for k in range(len(out)):
            h ^= UInt64(out[k])
            h = h * 0x100000001b3
        print(
            "case",
            i,
            p.left,
            p.top,
            p.width,
            p.height,
            len(out),
            h,
        )
