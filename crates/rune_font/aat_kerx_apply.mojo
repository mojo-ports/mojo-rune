# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Apply supported horizontal kerx scalar and format-1 subtables to glyphs."""

from rune_font.aat_kerx_header import parse_aat_kerx_header
from rune_font.aat_kerx_subtable_header import aat_kerx_subtable_header
from rune_font.aat_kerx_coverage import aat_kerx_coverage
from rune_font.aat_kerx_format0 import aat_kerx_format0_pair
from rune_font.aat_kerx_format2 import aat_kerx_format2_pair
from rune_font.aat_kerx_format6 import aat_kerx_format6_pair
from rune_font.aat_kerx_f1_apply import AatKerxF1Glyph, aat_kerx_f1_apply
from rune_font.aat_kerx_f4_apply import aat_kerx_f4_apply
from rune_font.sfnt import FontRef


def _kerx_apply_flip(mut glyphs: List[AatKerxF1Glyph]):
    var lo = 0
    var hi = len(glyphs)
    while lo < hi:
        hi -= 1
        if lo >= hi:
            break
        var temp = glyphs[lo]
        glyphs[lo] = glyphs[hi]
        glyphs[hi] = temp
        lo += 1
    for i in range(len(glyphs)):
        glyphs[i].attach_chain = -glyphs[i].attach_chain


def _kerx_apply_enabled(clusters: Span[UInt32, _], cluster: UInt32) -> Bool:
    for value in clusters:
        if value == cluster:
            return True
    return False


def _kerx_apply_simple(
    sub: Span[UInt8, _], format: UInt8, tuple_count: UInt32,
    cross_stream: Bool, enabled_clusters: Span[UInt32, _], mut glyphs: List[AatKerxF1Glyph],
):
    for i in range(len(glyphs) - 1):
        if not _kerx_apply_enabled(enabled_clusters, glyphs[i].cluster) or not _kerx_apply_enabled(enabled_clusters, glyphs[i + 1].cluster):
            continue
        var value = Optional[Int32]()
        if format == 0:
            value = aat_kerx_format0_pair(sub[12:], glyphs[i].gid, glyphs[i + 1].gid)
        elif format == 2:
            value = aat_kerx_format2_pair(sub, glyphs[i].gid, glyphs[i + 1].gid)
        elif format == 6:
            value = aat_kerx_format6_pair(sub, tuple_count, glyphs[i].gid, glyphs[i + 1].gid)
        if not value or value.value() == 0:
            continue
        if cross_stream:
            glyphs[i + 1].y_offset = Float32(value.value())
        else:
            glyphs[i].x_advance += Float32(value.value())


def aat_kerx_apply(
    data: Span[UInt8, _], ankr_data: Span[UInt8, _], is_rtl: Bool, enabled_clusters: Span[UInt32, _],
    mut glyphs: List[AatKerxF1Glyph], mut budget: UInt32,
    font: Optional[FontRef] = None, coords: List[Int16] = List[Int16](),
):
    if len(glyphs) < 2 or budget == 0:
        return
    var header = parse_aat_kerx_header(data)
    if not header:
        return
    var seen_cross_stream = False
    var off = 8
    var count = Int(header.value().subtable_count)
    if count > 256:
        count = 256
    for _ in range(count):
        if budget == 0:
            break
        var parsed = aat_kerx_subtable_header(data, off)
        if not parsed:
            break
        var h = parsed.value()
        var coverage = aat_kerx_coverage(h[1], is_rtl)
        off = h[3]
        if coverage.vertical:
            continue
        if not seen_cross_stream and coverage.cross_stream:
            seen_cross_stream = True
            var chain = Int32(1) if is_rtl else Int32(-1)
            for i in range(len(glyphs)):
                glyphs[i].attach_type = 1
                glyphs[i].attach_chain = chain
        var reverse = coverage.reverse_glyphs
        if reverse:
            _kerx_apply_flip(glyphs)
        var sub = data[off-Int(h[0]):off]
        if coverage.format == 0 and h[2] == 0:
            _kerx_apply_simple(sub, coverage.format, h[2], coverage.cross_stream, enabled_clusters, glyphs)
        elif coverage.format == 1:
            aat_kerx_f1_apply(sub[12:], h[2], coverage.cross_stream, enabled_clusters, glyphs, budget)
        elif coverage.format == 2 and h[2] == 0:
            _kerx_apply_simple(sub, coverage.format, h[2], coverage.cross_stream, enabled_clusters, glyphs)
        elif coverage.format == 4:
            aat_kerx_f4_apply(sub[12:], ankr_data, glyphs, budget, font, coords)
        elif coverage.format == 6:
            _kerx_apply_simple(sub, coverage.format, h[2], coverage.cross_stream, enabled_clusters, glyphs)
        if reverse:
            _kerx_apply_flip(glyphs)
