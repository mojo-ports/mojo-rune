# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""COLR/CPAL colour glyphs: entry module re-exporting the colour submodules.

Layout (mirrors upstream `color/`): cpal.mojo (CPAL palettes), colr.mojo (COLR table reader),
paint.mojo (v1 paint graph decoder), brush.mojo (gradient brushes), painter.mojo (painter sink,
replacing the ColorPainter trait), traverse.mojo (traversal and bounds).
Upstream `mod.rs` tests are not separate: they are in tests/test_color_*.mojo.
"""
from rune_font.color.cpal import Cpal, Rgba8
from rune_font.color.colr import (
    Colr,
    ColrLayer,
    FOREGROUND_PALETTE_INDEX,
    MAX_COLR_DEPTH,
    colr_from_font,
)
from rune_font.color.paint import (
    Affine2D,
    ClipBox,
    ColorLine,
    ColorStop,
    CompositeMode,
    Extend,
    Paint,
    PaintRef,
)
from rune_font.color.brush import Brush, Point2D
from rune_font.color.painter import ColorRecorder, PaintOp
from rune_font.color.traverse import (
    MAX_COLR_NODES,
    colr_glyph_bounds,
    colr_paint,
    colr_paint_glyph,
)
