"""EngineScratch public-path output paired with the pinned Rust driver."""

from std.collections import List
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.breaker.mod import BreakParams
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.mod import EngineScratch
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BaseDirection, InlineBox, BreakReason

comptime INTER_PATH = "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"


def reason_name(reason: BreakReason) -> String:
    match reason:
        case BreakReason.Regular:
            return String("Regular")
        case BreakReason.Explicit:
            return String("Explicit")
        case BreakReason.Emergency:
            return String("Emergency")
        case _:
            return String("None")


def main() raises:
    var collection = FontCollection()
    var font_bytes = open(INTER_PATH, "r").read_bytes()
    _ = collection.register_fonts(font_bytes^, None)
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var span = SpanInput.plain(families^, 12.0)
    var overrides = List[SpanInput]()
    var boxes = List[InlineBox]()
    var no_wrap = List[NoWrapRange]()
    var scratch = EngineScratch.new()
    var shaped = scratch.shape_paragraph(
        "Hello",
        span,
        overrides,
        boxes,
        no_wrap,
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )
    print("shape_passes", scratch.shape_passes)
    print("runs", len(shaped.runs))
    for i in range(len(shaped.runs)):
        var run = shaped.runs[i]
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
    print("clusters", len(shaped.clusters))
    for i in range(len(shaped.clusters)):
        var cluster = shaped.clusters[i]
        print(
            "cluster",
            cluster.byte_start,
            cluster.byte_len,
            cluster.advance.to_bits(),
            cluster.glyph_data,
            cluster.flags,
        )
    print("glyphs", len(shaped.glyphs))
    for i in range(len(shaped.glyphs)):
        var glyph = shaped.glyphs[i]
        print(
            "glyph",
            glyph.id,
            glyph.x.to_bits(),
            glyph.y.to_bits(),
            glyph.advance.to_bits(),
        )
    var params = BreakParams.default()
    params.max_width = Optional[Float32](14.0)
    var broken = scratch.break_paragraph(shaped^, params)
    print("lines", len(broken.lines))
    for i in range(len(broken.lines)):
        var line = broken.lines[i]
        print(
            "line",
            i,
            reason_name(line.break_reason()),
            line.advance.to_bits(),
            line.byte_start,
            line.byte_end,
        )
