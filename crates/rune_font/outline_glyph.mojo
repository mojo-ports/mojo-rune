# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/outline.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`outline_glyph` / `outline_glyph_scaled`: dispatch to glyf or CFF/CFF2 outline loaders."""
from std.math import isfinite
from rune_font.be import *
from rune_font.outline import *
from rune_font.sfnt import FontRef, SFNT_OPENTYPE
from rune_font.glyf import GlyphScratch, outline_glyf_glyph
from rune_font.cff import Cff, Cff2, CffScratch


def has_non_zero_coords(coords: List[Int16]) -> Bool:
    for i in range(len(coords)):
        if coords[i] != 0:
            return True
    return False


def resolve_h_metrics(font: FontRef, gid: UInt16, coords: List[Int16]) raises -> Tuple[Float32, Float32]:
    var hmtx = font.hmtx()
    var a = hmtx.advance(gid)
    var l = hmtx.lsb(gid)
    if not a or not l:
        raise Error(ERR_GLYPH_ID)
    var base_adv = Float32(a.value())
    var base_lsb = Float32(l.value())
    var advance = base_adv
    var lsb = base_lsb
    if has_non_zero_coords(coords):
        var hv = font.hvar()
        if hv:
            advance = base_adv + hv.value().advance_delta(gid, coords)
            var d = hv.value().lsb_delta(gid, coords)
            if d:
                lsb = base_lsb + d.value()
    return (advance, lsb)


def outline_cff_from_font[S: OutlineSink](
    font: FontRef, gid: UInt16, coords: List[Int16], mut scratch: CffScratch, mut sink: S
) raises -> GlyphMetrics:
    var cff = Cff(font.expect_table(CFF))
    var hm = resolve_h_metrics(font, gid, coords)
    var tmp = PathSink()
    cff.outline_with_scratch(gid, scratch, tmp)
    replay_offset(tmp, 0.0, 0.0, sink)
    return GlyphMetrics(hm[0], hm[1], path_bbox(tmp))


def outline_cff2_from_font[S: OutlineSink](
    font: FontRef, gid: UInt16, coords: List[Int16], mut scratch: CffScratch, mut sink: S
) raises -> GlyphMetrics:
    var cff2 = Cff2(font.expect_table(CFF2))
    var hm = resolve_h_metrics(font, gid, coords)
    var tmp = PathSink()
    cff2.outline_glyph(gid, coords, scratch, tmp)
    replay_offset(tmp, 0.0, 0.0, sink)
    return GlyphMetrics(hm[0], hm[1], path_bbox(tmp))


def outline_glyph[S: OutlineSink](
    font: FontRef,
    gid: UInt16,
    coords: List[Int16],
    mut scratch: GlyphScratch,
    mut cff_scratch: CffScratch,
    mut sink: S,
) raises -> GlyphMetrics:
    if font.has_table(CFF2):
        return outline_cff2_from_font(font, gid, coords, cff_scratch, sink)
    if font.has_table(CFF):
        return outline_cff_from_font(font, gid, coords, cff_scratch, sink)
    if font.sfnt_version == SFNT_OPENTYPE:
        raise missing_table(CFF)
    return outline_glyf_glyph(font, gid, coords, scratch, sink)


def outline_glyph_scaled[S: OutlineSink](
    font: FontRef,
    gid: UInt16,
    coords: List[Int16],
    scale: Float32,
    mut scratch: GlyphScratch,
    mut cff_scratch: CffScratch,
    mut sink: S,
) raises -> GlyphMetrics:
    if not isfinite(scale):
        raise Error(ERR_OVERFLOW)
    var tmp = PathSink()
    var metrics = outline_glyph(font, gid, coords, scratch, cff_scratch, tmp)
    if replay_scaled(tmp, scale, sink):
        raise Error(ERR_OVERFLOW)
    var adv = metrics.advance_width * scale
    var lsb = metrics.lsb * scale
    if not isfinite(adv) or not isfinite(lsb):
        raise Error(ERR_OVERFLOW)
    var bbox = Optional[Rect]()
    if metrics.bbox:
        var r = metrics.bbox.value()
        var x0 = r.x_min * scale
        var x1 = r.x_max * scale
        var y0 = r.y_min * scale
        var y1 = r.y_max * scale
        if isfinite(x0) and isfinite(x1) and isfinite(y0) and isfinite(y1):
            bbox = Optional[Rect](Rect(min(x0, x1), min(y0, y1), max(x0, x1), max(y0, y1)))
    return GlyphMetrics(adv, lsb, bbox)
