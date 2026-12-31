# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/scratch.rs
# (per-compile text scratch container and the glyph outline sink with checkpoint rollback).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-compile text scratch and direct glyph outlining into a PathBuilder with rollback.

Deviations (see the report of step 69.16):
- The ShapePlan LRU cache and the shaping buffers of upstream `TextCompileScratch` are not ported:
  the Mojo rune_font shaping API (ShapePlan / ShapeBuffer) is not wired here yet. `TextCompileScratch`
  holds only the layout scratch.
- Rust `FnOnce(&mut SvgOutlineSink) -> Result<T, E>` becomes a non-raising `def(...) -> Bool`
  where `False` is the Rust `Err`.
"""

from rune_svg.path_data import PathBuilder
from rune_svg.text.layout_types import TextLayoutScratch


struct TextCompileScratch(Copyable, Movable):
    """Per-compile text layout scratch; `new()` allocates nothing."""

    var layout: TextLayoutScratch

    def __init__(out self):
        self.layout = TextLayoutScratch()

    @staticmethod
    def new() -> TextCompileScratch:
        return TextCompileScratch()


struct SvgOutlineSink(Copyable, Movable):
    """Glyph-local state for writing font y-up outline commands into a PathBuilder at (ox, oy).

    The builder is passed as `mut pb` to each call, so the sink never owns it. The flip maps font
    y-up to SVG y-down. `started` isolates a glyph whose first command is not a move: `_ensure_started`
    injects a `move_to(0, 0)` as upstream does. `has_segment` records any drawable segment or close.
    """

    var ox: Float32
    var oy: Float32
    var started: Bool
    var has_segment: Bool

    def __init__(out self, ox: Float32, oy: Float32):
        self.ox = ox
        self.oy = oy
        self.started = False
        self.has_segment = False

    def _ensure_started(mut self, mut pb: PathBuilder):
        if not self.started:
            pb.move_to(0.0, 0.0)
            self.started = True

    def move_to(mut self, mut pb: PathBuilder, x: Float32, y: Float32):
        pb.move_to(self.ox + x, self.oy - y)
        self.started = True

    def line_to(mut self, mut pb: PathBuilder, x: Float32, y: Float32):
        self._ensure_started(pb)
        pb.line_to(self.ox + x, self.oy - y)
        self.has_segment = True

    def quad_to(mut self, mut pb: PathBuilder, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self._ensure_started(pb)
        pb.quad_to(self.ox + cx, self.oy - cy, self.ox + x, self.oy - y)
        self.has_segment = True

    def curve_to(
        mut self,
        mut pb: PathBuilder,
        c1x: Float32,
        c1y: Float32,
        c2x: Float32,
        c2y: Float32,
        x: Float32,
        y: Float32,
    ):
        self._ensure_started(pb)
        pb.cubic_to(
            self.ox + c1x,
            self.oy - c1y,
            self.ox + c2x,
            self.oy - c2y,
            self.ox + x,
            self.oy - y,
        )
        self.has_segment = True

    def close(mut self, mut pb: PathBuilder):
        if self.started:
            pb.close()
            self.has_segment = True


def outline_glyph_into[emit: def(mut SvgOutlineSink, mut PathBuilder) thin -> Bool](
    mut pb: PathBuilder,
    ox: Float32,
    oy: Float32,
) -> Bool:
    """Outlines one glyph into `pb` at (ox, oy).

    `pb` is rolled back to its pre-glyph checkpoint when `emit` reports failure or the glyph emits
    no drawable segment (empty and move-only glyphs included). Returns whether the glyph was kept.
    """
    var cp = pb.checkpoint()
    var sink = SvgOutlineSink(ox, oy)
    var emitted = emit(sink, pb)
    var ok = emitted and sink.has_segment
    if not ok:
        pb.restore(cp)
    return ok
