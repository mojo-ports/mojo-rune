# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/{shaper/cluster_map,breaker/mod,breaker/step}.rs and layout/line_metrics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain text in device pixels using one explicit font face. Each bidi level and script segment
(upstream `itemize_segments_scalar`) is shaped on its own; text with right-to-left levels has its
lines reordered and aligned like upstream (`commit` L1/L2 and `align_lines`)."""
from std.math import ceil, floor, isfinite
from rune_font.be import Tag
from rune_text.break_override import chromium_break_override
from rune_unicode.linebreak import line_break_boundaries, LineBreakOptions
from rune_font.otl import FeatureSetting
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan, ShapedGlyph
from rune_text.bidi import reorder_visual
from rune_text.rtl_bidi import (
    BidiBytes, L1_RESETTABLE, L1_TRANSPARENT, bidi_bytes, grapheme_starts, logical_clusters, script_segment,
)
from rune_text_types.engine_types import BidiLevel
from rune_core.tok import TextStyle
from rune_unicode.utf8 import cp_at, utf8_len


@fieldwise_init
struct PositionedGlyph(Copyable, ImplicitlyCopyable):
    var id: UInt16
    var byte_start: Int
    var x: Float32
    var y: Float32
    var advance: Float32


@fieldwise_init
struct TextLine(Copyable, ImplicitlyCopyable):
    var byte_start: Int
    var byte_end: Int
    var glyph_start: Int
    var glyph_end: Int
    var top: Float32
    var baseline: Float32
    var bottom: Float32
    var line_height: Float32
    var advance: Float32
    var hanging_advance: Float32


struct TextLayout(Movable):
    var lines: List[TextLine]
    var glyphs: List[PositionedGlyph]
    var width: Float32
    var full_width: Float32
    var height: Float32

    def __init__(out self):
        self.lines = List[TextLine]()
        self.glyphs = List[PositionedGlyph]()
        self.width = 0
        self.full_width = 0
        self.height = 0

    def measured_width(self) -> Float32:
        return max(ceil((self.width - 1e-3) * 64.0), Float32(0)) / 64.0

    def measured_height(self) -> Float32:
        return ceil(self.height)


@fieldwise_init
struct Cluster(Copyable, ImplicitlyCopyable):
    var byte_start: Int
    var byte_end: Int
    var glyph_start: Int
    var glyph_end: Int
    var advance: Float32
    var space: Bool
    var newline: Bool
    var break_before: Bool


def _round_nonnegative(x: Float64) -> Float64:
    var whole = floor(x)
    return whole + (Float64(1) if x - whole >= 0.5 else Float64(0))


def _is_newline(cp: UInt32) -> Bool:
    return cp == 0x0A or cp == 0x0D or cp == 0x2028 or cp == 0x2029


def _hangs(cp: UInt32) -> Bool:
    return cp == 0x20 or cp == 0x09 or cp == 0x1680 or 0x2000 <= cp <= 0x200A or cp == 0x202F or cp == 0x205F or cp == 0x3000


struct LtrTextLayouter(Movable):
    var font: FontRef
    var plan: ShapePlan
    var features: List[FeatureSetting]

    def __init__(out self, var font: FontRef, features: List[FeatureSetting] = List[FeatureSetting]()) raises:
        self.plan = ShapePlan(font, Tag.new("latn"), features=features)
        self.features = features.copy()
        self.font = font^

    def layout(
        self, text: String, style: TextStyle, scale: Float32 = 1,
        max_width: Optional[Float32] = None,
    ) raises -> TextLayout:
        var pixels = style.size * scale
        if not (style.size > 0 and scale > 0 and isfinite(pixels)):
            raise Error("Text size and scale must produce a positive finite pixel size")
        var metrics = self.font.scaled_metrics(Optional(pixels))
        var ascent = Float32(_round_nonnegative(Float64(max(metrics.ascent, Float32(0)))))
        var descent = Float32(_round_nonnegative(Float64(max(-metrics.descent, Float32(0)))))
        var line_height = style.line_px() * scale
        var over = ascent + floor((line_height - (ascent + descent)) / 2.0)
        var under = line_height - over
        var glyphs = List[ShapedGlyph]()
        var clusters = List[Cluster]()
        var normalized = text.replace("\t", " ")
        var bytes = normalized.as_bytes()
        var boundaries = line_break_boundaries(normalized, LineBreakOptions.default())
        var bidi = bidi_bytes(normalized)  # upstream shape/cold.rs: tabs become spaces before analysis
        var has_bidi = len(bidi.levels) != 0
        # Script segments over the whole text: like upstream, a segment runs on across hard breaks
        # while the bidi level stays the same, so its script can come from an earlier paragraph.
        var gstart = grapheme_starts(normalized)
        var seg_ends = List[Int]()
        var seg_tags = List[Tag]()
        var at = 0
        while at < len(bytes):
            var le = len(bytes)
            if has_bidi:
                le = at
                while le < len(bytes) and bidi.levels[le] == bidi.levels[at]:
                    le += utf8_len(bytes[le])
            var segment = script_segment(bytes, gstart, at, le)
            seg_ends.append(segment[0])
            seg_tags.append(segment[1])
            at = segment[0]
        var seg = 0
        var cluster_levels = List[UInt8]()
        var cluster_runs = List[Int]()
        var run_id = 0
        var font_scale = pixels / Float32(max(metrics.units_per_em, UInt16(1)))
        var boundary = 0
        var start = 0
        var previous: UInt32 = 0
        var previous_previous: UInt32 = 0
        var source = 0
        while start < len(bytes):
            var end = start
            while end < len(bytes):
                if _is_newline(cp_at(bytes, end)):
                    break
                end += utf8_len(bytes[end])
            var rs = start
            while rs < end:
                var level: UInt8 = bidi.levels[rs] if has_bidi else UInt8(0)
                while seg_ends[seg] <= rs:
                    seg += 1
                var re = min(seg_ends[seg], end)
                var tag = seg_tags[seg]
                var sample = String(unsafe_from_utf8=bytes[rs:re])
                var run: List[ShapedGlyph]
                if (level & 1) == 1:
                    var rtl_plan = ShapePlan(self.font, tag, Direction.Rtl, features=self.features)
                    run = logical_clusters(rtl_plan.shape(self.font, sample, font_scale))
                elif tag == Tag.new("latn"):
                    run = self.plan.shape(self.font, sample, font_scale)
                else:
                    var plan = ShapePlan(self.font, tag, features=self.features)
                    run = plan.shape(self.font, sample, font_scale)
                var g = 0
                while g < len(run):
                    var relative = run[g].cluster
                    var at = rs + Int(relative)
                    var cp = cp_at(bytes, at)
                    var glyph_start = len(glyphs)
                    var advance: Float32 = 0
                    while g < len(run) and run[g].cluster == relative:
                        advance += run[g].x_advance
                        glyphs.append(run[g])
                        g += 1
                    var next = re if g == len(run) else rs + Int(run[g].cluster)
                    if not gstart[at] and len(clusters) > 0 and cluster_runs[len(cluster_runs) - 1] == run_id:
                        # Upstream clusters are graphemes: a shaper cluster that starts inside one (a mark
                        # after a space) joins the previous cluster. RTL glyphs stay in visual order.
                        ref last = clusters[len(clusters) - 1]
                        if (level & 1) == 1:
                            var moved = List[ShapedGlyph]()
                            for k in range(glyph_start, len(glyphs)):
                                moved.append(glyphs[k])
                            for k in range(last.glyph_start, glyph_start):
                                moved.append(glyphs[k])
                            for k in range(len(moved)):
                                glyphs[last.glyph_start + k] = moved[k]
                        else:
                            # Tracking stays on the last glyph of the grapheme.
                            var letter_space = style.tracking * scale
                            glyphs[glyph_start - 1].x_advance -= letter_space
                            glyphs[len(glyphs) - 1].x_advance += letter_space
                        last.byte_end = next
                        last.glyph_end = len(glyphs)
                        last.advance += advance
                        continue
                    var letter_space = style.tracking * scale
                    advance += letter_space
                    glyphs[len(glyphs) - 1].x_advance += letter_space
                    while boundary < len(boundaries) and boundaries[boundary] < at:
                        boundary += 1
                    while source < at:
                        previous_previous = previous
                        previous = cp_at(bytes, source)
                        source += utf8_len(bytes[source])
                    var unicode_break = boundary < len(boundaries) and boundaries[boundary] == at
                    # Clusters are graphemes upstream: no soft wrap inside one (e.g. before a mark after a space).
                    var soft = at > start and gstart[at] and chromium_break_override(previous_previous, previous, cp).or_else(unicode_break)
                    clusters.append(Cluster(at, next, glyph_start, len(glyphs), advance, _hangs(cp), False, soft))
                    cluster_levels.append(level)
                    cluster_runs.append(run_id)
                run_id += 1
                rs = re
            if end < len(bytes):
                var next = end + utf8_len(bytes[end])
                if bytes[end] == 13 and next < len(bytes) and bytes[next] == 10:
                    next += 1
                clusters.append(Cluster(end, next, len(glyphs), len(glyphs), 0, False, True, False))
                cluster_levels.append(bidi.para[end] if has_bidi else UInt8(0))
                cluster_runs.append(run_id)
                run_id += 1
                end = next
            start = end
        var result = _break_lines(clusters, glyphs, over, under, max_width)
        if has_bidi:
            _place_bidi_lines(result, clusters, glyphs, cluster_levels, cluster_runs, bidi, max_width)
        return result^

def _break_lines(
    clusters: List[Cluster], glyphs: List[ShapedGlyph], over: Float32, under: Float32,
    max_width: Optional[Float32],
) -> TextLayout:
    var result = TextLayout()
    var avail = max_width.or_else(Float32.max_finite)
    var start = 0
    var end = 0
    var soft = -1
    var soft_advance: Float32 = 0
    var advance: Float32 = 0
    var line_y: Float64 = 0
    while end < len(clusters):
        var c = clusters[end]
        if c.newline:
            end += 1
            _commit_line(result, clusters, glyphs, start, end, advance, advance - avail, line_y, over, under)
        else:
            if c.break_before and advance != 0:
                soft = end
                soft_advance = advance
            var next = advance + c.advance
            if next <= avail or c.space or soft == -1:
                advance = next
                end += 1
                continue
            end = soft
            _commit_line(result, clusters, glyphs, start, end, soft_advance, Float32.max_finite, line_y, over, under)
        start = end
        soft = -1
        advance = 0
    if start < end or len(clusters) == 0 or clusters[len(clusters) - 1].newline:
        _commit_line(result, clusters, glyphs, start, end, advance, advance - avail, line_y, over, under)
    result.height = Float32(line_y)
    return result^

def _commit_line(
    mut result: TextLayout, clusters: List[Cluster], glyphs: List[ShapedGlyph],
    start: Int, end: Int, advance: Float32, overflow: Float32, mut line_y: Float64,
    over: Float32, under: Float32,
):
    var hanging: Float32 = 0
    var last = end
    if last > start and clusters[last - 1].newline:
        last -= 1
    while last > start and clusters[last - 1].space:
        last -= 1
        hanging += clusters[last].advance
    # Upstream removes the preserved portion in this order to keep width rounding stable.
    hanging -= hanging - max(min(hanging, overflow), Float32(0))
    var byte_start = 0
    if start < len(clusters):
        byte_start = clusters[start].byte_start
    elif start > 0:
        byte_start = clusters[start - 1].byte_end
    var byte_end = clusters[end - 1].byte_end if end > start else byte_start
    var top = Float32(_round_nonnegative(line_y))
    var baseline = top + over
    var bottom = Float32(_round_nonnegative(Float64(baseline + under)))
    var first_glyph = len(result.glyphs)
    var x: Float32 = 0
    for i in range(start, end):
        var c = clusters[i]
        var sub_x = x
        for g in range(c.glyph_start, c.glyph_end):
            var glyph = glyphs[g]
            result.glyphs.append(PositionedGlyph(
                glyph.gid, c.byte_start, sub_x + glyph.x_offset, baseline - glyph.y_offset, glyph.x_advance,
            ))
            sub_x += glyph.x_advance
        x += c.advance
    var line_height = over + under
    result.lines.append(TextLine(
        byte_start, byte_end, first_glyph, len(result.glyphs), top, baseline, bottom,
        line_height, advance, hanging,
    ))
    result.full_width = max(result.full_width, advance)
    result.width = max(result.width, advance - hanging)
    line_y += Float64(line_height)


def _place_bidi_lines(
    mut result: TextLayout, clusters: List[Cluster], glyphs: List[ShapedGlyph],
    cluster_levels: List[UInt8], cluster_runs: List[Int], bidi: BidiBytes,
    max_width: Optional[Float32],
):
    """Upstream `commit` line-local L1 and L2 reorder, then `align_lines` (Start) and
    `positioned_glyphs`: rewrites each line's glyphs in visual order and absolute x."""
    var line_width = max_width.or_else(result.width)
    var ci = 0
    for li in range(len(result.lines)):
        var line = result.lines[li]
        var cs = ci
        while ci < len(clusters) and clusters[ci].byte_start < line.byte_end:
            ci += 1
        if ci == cs:
            continue
        var para = bidi.para[clusters[cs].byte_start]
        var levels = List[UInt8]()
        for k in range(cs, ci):
            levels.append(cluster_levels[k])
        # L1 on the line end: trailing resettable clusters (and X9-transparent ones after them).
        var cut = -1
        var k = ci
        while k > cs:
            var l1 = bidi.l1[clusters[k - 1].byte_start]
            if l1 == L1_RESETTABLE:
                cut = k - 1
            elif l1 != L1_TRANSPARENT:
                break
            k -= 1
        if cut >= 0:
            for j in range(cut, ci):
                levels[j - cs] = para
        # Visual items: slices of one shaped run at one level.
        var item_start = List[Int]()
        var item_levels = List[BidiLevel]()
        for j in range(cs, ci):
            if j == cs or cluster_runs[j] != cluster_runs[j - 1] or levels[j - cs] != levels[j - 1 - cs]:
                item_start.append(j)
                item_levels.append(BidiLevel(levels[j - cs]))
        item_start.append(ci)
        var order = reorder_visual(item_levels)
        var offset: Float32 = 0
        if (para & 1) == 1:
            var hanging = line.hanging_advance
            offset = -hanging
            offset += line_width - 0.0 - line.advance + hanging
        var x_origin = Float32(0) + offset
        var out = line.glyph_start
        var vis_x: Float32 = 0
        for v in range(len(order)):
            var item = order[v]
            var a = item_start[item]
            var b = item_start[item + 1]
            var item_advance: Float32 = 0
            for j in range(a, b):
                item_advance += clusters[j].advance
            var pen = x_origin + vis_x + 0.0
            var rtl = (item_levels[item].to_u8() & 1) == 1
            for n in range(b - a):
                var c = clusters[b - 1 - n] if rtl else clusters[a + n]
                var sub_x = pen
                for g in range(c.glyph_start, c.glyph_end):
                    var glyph = glyphs[g]
                    result.glyphs[out] = PositionedGlyph(
                        glyph.gid, c.byte_start, sub_x + glyph.x_offset, line.baseline - glyph.y_offset, glyph.x_advance,
                    )
                    out += 1
                    sub_x += glyph.x_advance
                pen += c.advance
            vis_x += item_advance
