# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bridge production layout glyph records to the bounded kerx table executor."""

from rune_font.otl import GlyphInfo
from rune_font.aat_kerx_f1_apply import AatKerxF1Glyph
from rune_font.aat_kerx_apply import aat_kerx_apply
from rune_font.sfnt import FontRef


def aat_kerx_apply_glyphinfo(
    data: Span[UInt8, _], ankr_data: Span[UInt8, _], font: FontRef, coords: List[Int16],
    is_rtl: Bool, enabled_clusters: Span[UInt32, _],
    mut glyphs: List[GlyphInfo], mut budget: UInt32,
):
    var records = List[AatKerxF1Glyph]()
    for glyph in glyphs:
        records.append(AatKerxF1Glyph(
            glyph.gid, glyph.cluster, glyph.x_advance, glyph.x_offset, glyph.y_offset,
            glyph.attach_type, glyph.attach_chain,
        ))
    aat_kerx_apply(data, ankr_data, is_rtl, enabled_clusters, records, budget, Optional[FontRef](font.copy()), coords)
    for i in range(min(len(glyphs), len(records))):
        glyphs[i].x_advance = records[i].x_advance
        glyphs[i].x_offset = records[i].x_offset
        glyphs[i].y_offset = records[i].y_offset
        glyphs[i].attach_type = records[i].attach_type
        glyphs[i].attach_chain = records[i].attach_chain
