# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/incremental/splice.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.memory import bitcast
from rune_text.engine.incremental.splice import splice_shaped_paragraph
from rune_text.engine.shaped.mod import Glyph, ShapedCluster, ShapedFace, ShapedParagraph, ShapedParagraphBuilder, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_types.engine_types import BidiLevel, FontMetrics
from rune_text_types.tt_locale import Synthesis


def _face(mut ids: BlobIds) -> ShapedFace:
    return ShapedFace(FontBlob.from_raw_parts(List[UInt8](), 17, ids), 0, Synthesis(), None)


def main():
    var level = BidiLevel(0)
    var ids = BlobIds()
    var metrics = FontMetrics.fallback(12.0)
    var old = ShapedParagraph(UInt32(4), level, False)
    old.faces.append(_face(ids))
    old.font_metrics.append(metrics)
    old.runs.append(
        ShapedRun(0, 4, 0, 4, 0, 4, 0, 0, 12.0, 5.0, 0.0, 0, 0, 0, level, False, 0)
    )
    old.run_style_indices.append(0)
    var advances: List[Float32] = [0.5, 1.0, 1.5, 2.0]
    for i in range(4):
        old.clusters.append(
            ShapedCluster.new(UInt32(i), 1, advances[i], UInt32(i), 1, False,
                              Whitespace.None_, False, False, False, True)
        )
    old.glyphs.append(Glyph(10, 0.0, 0.0, 0.5))
    old.glyphs.append(Glyph(11, 0.5, 0.0, 1.0))
    old.glyphs.append(Glyph(12, 1.5, 0.0, 1.5))
    old.glyphs.append(Glyph(13, 3.0, 0.0, 2.0))

    var win = ShapedParagraphBuilder.new(1, level, False)
    win.faces.append(_face(ids))
    win.font_metrics.append(metrics)
    win.clusters.append(
        ShapedCluster.new(1, 1, 0.75, 0, 1, False, Whitespace.None_, False, False, False, True)
    )
    win.glyphs.append(Glyph(99, 0.0, 0.0, 0.75))
    win.runs.append(
        ShapedRun(1, 2, 0, 1, 0, 1, 0, 0, 12.0, 0.75, 0.0, 0, 0, 0, level, False, 0)
    )

    var result = splice_shaped_paragraph(old, win, 1, 3, 0, 1, 3, -1, 0)
    if not result:
        print("splice|overflow")
        return
    var run_delta = result.value()[1]
    var cluster_delta = result.value()[2]
    var notdef = "true" if result.value()[3] else "false"
    print("summary|", run_delta, "|", cluster_delta, "|", notdef, sep="")
    for i in range(len(result.value()[0].runs)):
        var run = result.value()[0].runs[i]
        print(
            "run|", i, "|", run.byte_start, "|", run.byte_end, "|", run.cluster_start,
            "|", run.cluster_end, "|", run.glyph_start, "|", run.glyph_end, "|",
            bitcast[DType.uint32](run.advance), sep="",
        )
    for i in range(len(result.value()[0].clusters)):
        var cluster = result.value()[0].clusters[i]
        var byte_range = result.value()[0].cluster_byte_range(i)
        print(
            "cluster|", i, "|", byte_range[0], "|", byte_range[1], "|", cluster.glyph_data,
            "|", result.value()[0].glyphs[Int(cluster.glyph_data)].id, "|", bitcast[DType.uint32](cluster.advance),
            sep="",
        )
