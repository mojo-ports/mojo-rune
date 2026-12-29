# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text (step 69.16 S1).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""API check for the rune_font names the rune_svg text port uses.

Each name is called once on a repo font (Inter-Medium.ttf, read from upstream/). The check is
that the names exist with these signatures and that the calls work. Run from the repo root.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_font.be import Tag
from rune_font.cff import CffScratch
from rune_font.glyf import GlyphScratch
from rune_font.gpos import Direction
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.sfnt import FontRef
from rune_font.shape_buffer import ShaperData, Shaper, ShapeOptions, UnicodeBuffer
from rune_font.shaper import ShapePlan

comptime FONT_PATH: String = "upstream/src/crates/rune-text-fonts/assets/Inter-Medium.ttf"


struct CountSink(OutlineSink, Movable):
    var moves: Int
    var lines: Int
    var quads: Int
    var curves: Int
    var closes: Int

    def __init__(out self):
        self.moves = 0
        self.lines = 0
        self.quads = 0
        self.curves = 0
        self.closes = 0

    def move_to(mut self, x: Float32, y: Float32):
        self.moves += 1

    def line_to(mut self, x: Float32, y: Float32):
        self.lines += 1

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.quads += 1

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        self.curves += 1

    def close(mut self):
        self.closes += 1


def test_shape_and_outline_api() raises:
    var bytes = open(FONT_PATH, "r").read_bytes()
    var font = FontRef(bytes^)

    # ShapePlan.__init__(font, script, direction, features, languages, coords, raw_features).
    var plan = ShapePlan(font.copy(), Tag.new("latn"), Direction.Ltr)

    # UnicodeBuffer, then Shaper.shape_with_plan(buffer, plan, options) -> GlyphBuffer.
    var data = ShaperData(font)
    var shaper = Shaper(font.copy(), data^)
    var buf = UnicodeBuffer()
    buf.push_str("A")
    var glyphs = shaper.shape_with_plan(buf^, plan, ShapeOptions())
    assert_equal(glyphs.len(), 1)
    var infos = glyphs.glyph_infos()
    assert_true(infos[0].glyph_id != 0)

    # outline_glyph[S: OutlineSink](font, gid, coords, scratch, cff_scratch, sink) raises -> GlyphMetrics.
    var sink = CountSink()
    var scratch = GlyphScratch()
    var cff_scratch = CffScratch()
    var coords = List[Int16]()
    var metrics = outline_glyph(
        font, UInt16(infos[0].glyph_id), coords, scratch, cff_scratch, sink
    )
    assert_true(metrics.advance_width > 0.0)
    assert_true(sink.moves >= 1)
    assert_true(sink.closes >= 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
