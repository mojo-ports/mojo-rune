# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/traverse.rs (trait ColorPainter)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Painter sink for COLR traversal. Upstream drives a `&mut dyn ColorPainter` trait object.

Design (deviation, chosen because Mojo 1.3 has no trait objects or closures): the painter is the
concrete struct `ColorRecorder`, which records every painter call as one `PaintOp` in order. The
traversal appends to it, and a caller replays `ops` into whatever it needs (for example the
bounds computation in traverse.mojo). Each `push_*` is paired with its `pop_*` in the recorded list,
also on error, exactly as upstream. `fill_glyph` is recorded as one `FillGlyph` op, matching the
upstream test recorder, which overrides the default decomposition.
"""
from rune_font.color.brush import Brush
from rune_font.color.paint import Affine2D, ClipBox, CompositeMode


@fieldwise_init
struct FillGlyphOp(Copyable):
    """Combined clip-glyph and fill op (upstream `fill_glyph`)."""
    var glyph: UInt16
    var brush_transform: Optional[Affine2D]
    var brush: Brush


union PaintOp(Copyable):
    """One recorded painter call, in call order."""
    case PushTransform(Affine2D)
    case PopTransform()
    case PushClipGlyph(UInt16)
    case PushClipBox(ClipBox)
    case PopClip()
    case Fill(Brush)
    case FillGlyph(FillGlyphOp)
    case PushLayer(CompositeMode)
    case PopLayer()


struct ColorRecorder(Copyable):
    """Concrete painter: records the painter calls made during one traversal."""
    var ops: List[PaintOp]

    def __init__(out self):
        self.ops = List[PaintOp]()

    def push_transform(mut self, transform: Affine2D):
        """Concatenates `transform` onto the current transformation matrix stack."""
        self.ops.append(PaintOp.PushTransform(transform))

    def pop_transform(mut self):
        """Restores the transformation matrix from before the matching `push_transform`."""
        self.ops.append(PaintOp.PopTransform())

    def push_clip_glyph(mut self, glyph_id: UInt16):
        """Intersects the active clip region with the unscaled outline of `glyph_id`."""
        self.ops.append(PaintOp.PushClipGlyph(glyph_id))

    def push_clip_box(mut self, clip_box: ClipBox):
        """Intersects the active clip region with `clip_box` in y-up font units."""
        self.ops.append(PaintOp.PushClipBox(clip_box))

    def pop_clip(mut self):
        """Restores the clip region from before the matching clip push."""
        self.ops.append(PaintOp.PopClip())

    def fill(mut self, brush: Brush):
        """Fills the current clip region with `brush`."""
        self.ops.append(PaintOp.Fill(brush.copy()))

    def fill_glyph(mut self, glyph_id: UInt16, brush_transform: Optional[Affine2D], brush: Brush):
        """Combined clip-glyph and fill for `COLR` v0 layers and `PaintGlyph` nodes."""
        self.ops.append(PaintOp.FillGlyph(FillGlyphOp(glyph_id, brush_transform, brush.copy())))

    def push_layer(mut self, composite_mode: CompositeMode):
        """Opens an isolated compositing layer merged with `composite_mode` on `pop_layer`."""
        self.ops.append(PaintOp.PushLayer(composite_mode))

    def pop_layer(mut self):
        """Pops and merges the most recently pushed compositing layer."""
        self.ops.append(PaintOp.PopLayer())
