# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/align.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Horizontal alignment for a fresh plain LTR layout."""
from rune_text_types.engine_types import Alignment
from rune_text.ltr_layout import LtrTextLayouter, TextLayout
from rune_core.tok import TextStyle


def layout_aligned(
    layouter: LtrTextLayouter, text: String, style: TextStyle,
    alignment: Alignment, scale: Float32 = 1,
    max_width: Optional[Float32] = None, align_when_overflowing: Bool = False,
) raises -> TextLayout:
    """Lay out and position the glyphs within a device-pixel width."""
    if alignment == Alignment.Justify:
        raise Error("Plain LTR alignment does not support justification")
    var layout = layouter.layout(text, style, scale, max_width)
    if alignment == Alignment.Left or alignment == Alignment.Start:
        return layout^

    var line_width = max_width.or_else(layout.width)
    for line in layout.lines:
        var free_space = line_width - line.advance + line.hanging_advance
        if not align_when_overflowing and free_space <= 0:
            continue
        var offset = free_space * 0.5 if alignment == Alignment.Center else free_space
        for i in range(line.glyph_start, line.glyph_end):
            layout.glyphs[i].x += offset
    return layout^
