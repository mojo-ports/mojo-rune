# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/smoothing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable mask and placement output for the macOS smoothing pipeline."""

from rune_text_raster.raster.macos.mod import Cmd
from rune_text_raster.raster.macos.smoothing import mask, prepare_outline
from rune_text_raster.raster.macos.mask import SmoothingInk, smoothed_glyph
from rune_text_types.tt_raster import ApplePipeline
from rune_core.color import Color
from rune_font.sfnt import FontRef
from std.os import getenv


def rect_ccw(x0: Float64, y0: Float64, x1: Float64, y1: Float64) -> List[Cmd]:
    var path = List[Cmd]()
    path.append(Cmd.Move((x0, y0)))
    path.append(Cmd.Line((x1, y0)))
    path.append(Cmd.Line((x1, y1)))
    path.append(Cmd.Line((x0, y1)))
    path.append(Cmd.Close())
    return path^


def rect_cw(x0: Float64, y0: Float64, x1: Float64, y1: Float64) -> List[Cmd]:
    var path = List[Cmd]()
    path.append(Cmd.Move((x0, y0)))
    path.append(Cmd.Line((x0, y1)))
    path.append(Cmd.Line((x1, y1)))
    path.append(Cmd.Line((x1, y0)))
    path.append(Cmd.Close())
    return path^


def emit(
    label: String,
    path: List[Cmd],
    pipeline: ApplePipeline,
    radius: Float64,
    phase: Tuple[Float64, Float64],
):
    var prepared = prepare_outline(path, pipeline, 24.0, radius, phase, None)
    var rendered = mask(prepared)
    var hash: UInt64 = 0
    for byte in rendered[0]:
        hash = (hash * 131 + UInt64(byte)) % UInt64(4294967291)
    var at = rendered[1]
    print(label, at.left, at.top, at.width, at.height, hash)


def main() raises:
    var rect = rect_ccw(-0.25, -0.5, 10.25, 8.5)
    emit("R", rect, ApplePipeline.SMOOTHED, 0.15, (0.25, 0.0))

    var curve = List[Cmd]()
    curve.append(Cmd.Move((0.0, 0.0)))
    curve.append(Cmd.Cubic((0.0, 8.0), (8.0, 8.0), (8.0, 0.0)))
    curve.append(Cmd.Line((0.0, 0.0)))
    curve.append(Cmd.Close())
    emit("C", curve, ApplePipeline.SMOOTHED, 0.15, (0.0, 0.0))

    var mixed = rect_ccw(0.0, 0.0, 10.0, 8.0)
    var opposite = rect_cw(5.0, 0.0, 15.0, 8.0)
    for cmd in opposite:
        mixed.append(cmd)
    emit("X", mixed, ApplePipeline.UNSMOOTHED, 0.0, (0.0, 0.0))

    var same = rect_ccw(0.0, 0.0, 10.0, 8.0)
    var same_overlap = rect_ccw(5.0, 0.0, 15.0, 8.0)
    for cmd in same_overlap:
        same.append(cmd)
    emit("M", same, ApplePipeline.SMOOTHED, 0.15, (0.0, 0.0))

    var touching = rect_ccw(0.0, 0.0, 10.0, 8.0)
    var touching_rect = rect_ccw(10.0, 0.0, 20.0, 8.0)
    for cmd in touching_rect:
        touching.append(cmd)
    emit("T", touching, ApplePipeline.SMOOTHED, 0.15, (0.0, 0.0))

    var bow_tie = List[Cmd]()
    bow_tie.append(Cmd.Move((0.0, 0.0)))
    bow_tie.append(Cmd.Line((10.0, 8.0)))
    bow_tie.append(Cmd.Line((0.0, 8.0)))
    bow_tie.append(Cmd.Line((10.0, 0.0)))
    bow_tie.append(Cmd.Close())
    emit("B", bow_tie, ApplePipeline.UNSMOOTHED, 0.0, (0.0, 0.0))

    var collapsed = rect_ccw(0.0, 0.0, 12.0, 8.0)
    var flat = rect_cw(2.0, 2.0, 2.0, 6.0)
    for cmd in flat:
        collapsed.append(cmd)
    emit("D", collapsed, ApplePipeline.SMOOTHED, 0.15, (0.0, 0.0))

    var font_path = getenv("RUNE_GOLDEN_FONT")
    var font_data = open(font_path, "r").read_bytes()
    var font = FontRef(font_data.copy(), UInt32(0))
    var names: List[String] = ["H", "o"]
    var phases: List[Int] = [0, 1, 2, 3]
    var buckets: List[Int] = [0, 4]
    for name in names:
        var glyph = font.glyph_id_by_name(name).value()
        for ppem in range(9, 49):
            for phase_index in phases:
                var phase = Float32(phase_index) * 0.25
                for bucket in buckets:
                    var color = Color.BLACK() if bucket == 0 else Color.WHITE()
                    var ink = SmoothingInk.of(color)
                    var maybe_rendered = smoothed_glyph(
                        font_data.copy(),
                        UInt32(0),
                        List[Int16](),
                        glyph,
                        Float32(ppem),
                        phase,
                        ink,
                    )
                    var rendered = maybe_rendered.take()
                    var hash: UInt64 = 0
                    for byte in rendered[0]:
                        hash = (hash * 131 + UInt64(byte)) % UInt64(4294967291)
                    var at = rendered[1]
                    print(
                        "I",
                        name,
                        ppem,
                        phase_index,
                        bucket,
                        at.left,
                        at.top,
                        at.width,
                        at.height,
                        hash,
                    )
