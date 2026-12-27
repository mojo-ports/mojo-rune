# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/fallback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_font.cff import CffScratch
from rune_unicode.enums import GeneralCategory
from rune_font.glyf import GlyphScratch
from rune_unicode.lookup import lookup
from rune_unicode.normalize import canonical_combining_class
from rune_font.ot_normalize import is_default_ignorable
from rune_font.otl import ATTACH_MARK, ATTACH_NONE, GlyphInfo
from rune_font.outline import OutlineSink, Rect
from rune_font.outline_glyph import outline_glyph
from rune_font.sfnt import FontRef


@fieldwise_init
struct NullOutlineSink(OutlineSink):
    def move_to(mut self, x: Float32, y: Float32):
        pass

    def line_to(mut self, x: Float32, y: Float32):
        pass

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        pass

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        pass

    def close(mut self):
        pass


def glyph_bbox(
    font: FontRef, gid: UInt16, coords: List[Int16],
    mut scratch: GlyphScratch, mut cff_scratch: CffScratch,
) -> Optional[Rect]:
    var sink = NullOutlineSink()
    try:
        return outline_glyph(font, gid, coords, scratch, cff_scratch, sink).bbox
    except:
        return None


def recategorize_combining_class(cp: UInt32) -> Int:
    var ccc = Int(canonical_combining_class(cp))
    if cp >> 8 == 0x0E:
        if ccc == 0:
            if cp == 0xE31 or 0xE34 <= cp <= 0xE37 or cp == 0xE47 or 0xE4C <= cp <= 0xE4E:
                return 232
            if cp == 0xEB1 or 0xEB4 <= cp <= 0xEB7 or cp == 0xEBB or 0xECC <= cp <= 0xECD:
                return 230
            if cp == 0xEBC:
                return 220
        elif cp == 0xE3A:
            return 222
    if 10 <= ccc <= 18 or ccc in (20, 22, 29, 32, 118, 129, 132):
        return 220
    if ccc in (19, 25):
        return 228
    if ccc == 23:
        return 214
    if ccc in (24, 107):
        return 232
    if ccc in (26, 27, 28, 30, 31, 122, 130) or 33 <= ccc <= 36:
        return 230
    if ccc == 103:
        return 222
    return ccc


def compute_mark_offset(
    cp: UInt32, base: Rect, mut cluster: Rect, mark: Rect, gap: Float32,
) -> Tuple[Float32, Float32]:
    var ccc = recategorize_combining_class(cp)
    var dx: Float32
    if ccc in (200, 218, 228):
        dx = base.x_min - mark.x_min
    elif ccc in (216, 222, 232):
        dx = base.x_max - mark.x_max
    elif ccc == 224:
        dx = base.x_min - mark.x_max - gap
    elif ccc == 226:
        dx = base.x_max - mark.x_min + gap
    else:
        dx = 0.5 * (base.x_min + base.x_max) - 0.5 * (mark.x_min + mark.x_max)

    var dy: Float32 = 0
    if ccc == 1:
        dy = 0.5 * (base.y_min + base.y_max) - 0.5 * (mark.y_min + mark.y_max)
    elif ccc in (200, 202, 218, 220, 222, 233, 240):
        dy = min(Float32(0), cluster.y_min - gap - mark.y_max)
        cluster.y_min = min(cluster.y_min, mark.y_min + dy)
    elif ccc in (0, 214, 216, 228, 230, 232, 234):
        dy = max(Float32(0), cluster.y_max + gap - mark.y_min)
        cluster.y_max = max(cluster.y_max, mark.y_max + dy)
    return (dx, dy)


def position_marks_fallback(font: FontRef, coords: List[Int16], rtl: Bool, mut glyphs: List[GlyphInfo]):
    var upem: Float32 = 1000
    try:
        upem = Float32(font.head().units_per_em)
    except:
        pass
    var gap = max(upem * Float32(0.0625), Float32(1))
    var scratch = GlyphScratch()
    var cff_scratch = CffScratch()
    var base_idx = -1
    var base_bbox = Optional[Rect]()
    var base_loaded = False
    var cluster_box = Rect(0, 0, 0, 0)
    for i in range(len(glyphs)):
        var cp = glyphs[i].codepoint
        var category = lookup(cp).general_category()
        if category != GeneralCategory.NonspacingMark and category != GeneralCategory.EnclosingMark:
            if not is_default_ignorable(cp):
                base_idx = i
                base_loaded = False
                base_bbox = None
            continue
        var adv_x = glyphs[i].x_advance
        var adv_y = glyphs[i].y_advance
        glyphs[i].x_advance = 0
        glyphs[i].y_advance = 0
        if base_idx >= 0:
            if glyphs[i].attach_type != ATTACH_NONE:
                continue
            if not base_loaded:
                base_bbox = glyph_bbox(font, glyphs[base_idx].gid, coords, scratch, cff_scratch)
                if base_bbox:
                    cluster_box = base_bbox.value()
                base_loaded = True
            if base_bbox:
                var mark = glyph_bbox(font, glyphs[i].gid, coords, scratch, cff_scratch)
                if mark:
                    var delta = compute_mark_offset(cp, base_bbox.value(), cluster_box, mark.value(), gap)
                    glyphs[i].x_offset = delta[0]
                    glyphs[i].y_offset = delta[1]
                    glyphs[i].attach_type = ATTACH_MARK
                    glyphs[i].attach_chain = Int32(base_idx - i)
                    continue
        if not rtl:
            glyphs[i].x_offset -= adv_x
            glyphs[i].y_offset -= adv_y
