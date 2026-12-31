"""Mojo output paired with the Rust shaper driver at the pinned upstream revision."""

from std.collections import List
from std.testing import assert_true
from rune_text.analyze_core import Analysis, CharInfo
from rune_text.bidi_unicode import EmojiSegmentationCategory, Whitespace
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaped.mod import ShapedParagraphBuilder
from rune_text.engine.shaper.run import shape_paragraph_runs_cached
from rune_text.engine.shaper.face_select.mod import FaceBucketCache
from rune_text.engine.spans import SpanInput, SpanScratch, flatten_spans
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BidiLevel
from rune_text_types.tt_locale import Script
from rune_unicode.script import Script as UnicodeScript

comptime INTER_PATH = "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"


def main() raises:
    var collection = FontCollection()
    var bytes = open(INTER_PATH, "r").read_bytes()
    _ = collection.register_fonts(bytes^, None)
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var style = SpanInput.plain(families^, 12.0)
    var text = "Hello"
    var analysis = Analysis()
    for i in range(text.byte_length()):
        var flags = UInt16(1 | (1 << 4))
        if i == 0:
            flags |= UInt16(1 << 1)
        analysis.info.append(
            CharInfo(
                UnicodeScript.Latin,
                Whitespace.None_,
                EmojiSegmentationCategory.Other,
                flags,
            )
        )
    var no_overrides = List[SpanInput]()
    var span_scratch = SpanScratch()
    var flattened = flatten_spans(
        text, style.copy(), no_overrides, span_scratch
    )
    var builder = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel.default(), True
    )
    var byte_offsets = List[UInt32]()
    var cache = FaceBucketCache()
    var ok = shape_paragraph_runs_cached(
        builder,
        collection,
        analysis,
        flattened,
        text,
        byte_offsets,
        cache,
    )
    assert_true(ok)
    print("runs", len(builder.runs))
    for i in range(len(builder.runs)):
        var run = builder.runs[i]
        print(
            "run",
            run.byte_start,
            run.byte_end,
            run.cluster_start,
            run.cluster_end,
            run.glyph_start,
            run.glyph_end,
            run.advance.to_bits(),
            run.metrics_index,
            run.flags,
        )
    print("clusters", len(builder.clusters))
    for i in range(len(builder.clusters)):
        var cluster = builder.clusters[i]
        print(
            "cluster",
            cluster.byte_start,
            cluster.byte_len,
            cluster.advance.to_bits(),
            cluster.glyph_data,
            cluster.flags,
        )
    print("glyphs", len(builder.glyphs))
    for i in range(len(builder.glyphs)):
        var glyph = builder.glyphs[i]
        print(
            "glyph",
            glyph.id,
            glyph.x.to_bits(),
            glyph.y.to_bits(),
            glyph.advance.to_bits(),
        )
