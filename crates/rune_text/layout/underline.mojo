# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/underline.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Underline edges on whole device pixels."""
from std.math import ceil, floor, inf, isfinite

from rune_text.engine.views.mod import LineView, PositionedItem


def line_end(line: LineView) -> Float32:
    """Rightmost glyph-run edge on `line` in layout device px."""
    var end = Float32(-inf[DType.float64]())
    var items = line.items()
    while True:
        var next_item = items.next()
        if not next_item:
            break
        match next_item.value():
            case PositionedItem.GlyphRun(var glyph_run):
                end = max(end, glyph_run.offset() + glyph_run.advance())
            case PositionedItem.InlineBox(_):
                pass
    return end if isfinite(end) else 0.0


def _round_away(value: Float32) -> Float32:
    """Rust `f32::round`: ties round away from zero."""
    if value < 0.0:
        return ceil(value - 0.5)
    return floor(value + 0.5)


def underline_edges_with_end(
    end: Float32, origin_x: Float32, a: Float32, b: Float32
) -> Tuple[Float32, Float32]:
    """`underline_edges` given a precomputed `line_end` for the line."""
    var right = b if b >= end - 0.01 else _round_away(b)
    return (
        _round_away(origin_x + _round_away(a)),
        _round_away(origin_x + right),
    )


def underline_edges(
    line: LineView, origin_x: Float32, a: Float32, b: Float32
) -> Tuple[Float32, Float32]:
    """Return whole-pixel underline edges for layout coordinates `a..b`."""
    return underline_edges_with_end(line_end(line), origin_x, a, b)
