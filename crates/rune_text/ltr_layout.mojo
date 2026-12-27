# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/{shaper/cluster_map,breaker/mod,breaker/step}.rs and layout/line_metrics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain, left-to-right Latin text in device pixels using one explicit font face."""
from std.math import ceil, floor, isfinite
from rune_font.be import Tag
from rune_text.break_override import chromium_break_override
from rune_unicode.linebreak import line_break_boundaries, LineBreakOptions
from rune_font.otl import FeatureSetting
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan, ShapedGlyph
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

    def __init__(out self, var font: FontRef, features: List[FeatureSetting] = List[FeatureSetting]()) raises:
        self.plan = ShapePlan(font, Tag.new("latn"), features=features)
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
            if end > start:
                var sample = String(unsafe_from_utf8=bytes[start:end])
                var run = self.plan.shape(self.font, sample, pixels / Float32(max(metrics.units_per_em, UInt16(1))))
                var g = 0
                while g < len(run):
                    var relative = run[g].cluster
                    var at = start + Int(relative)
                    var cp = cp_at(bytes, at)
                    var glyph_start = len(glyphs)
                    var advance: Float32 = 0
                    while g < len(run) and run[g].cluster == relative:
                        advance += run[g].x_advance
                        glyphs.append(run[g])
                        g += 1
                    var letter_space = style.tracking * scale
                    advance += letter_space
                    glyphs[len(glyphs) - 1].x_advance += letter_space
                    var next = end if g == len(run) else start + Int(run[g].cluster)
                    while boundary < len(boundaries) and boundaries[boundary] < at:
                        boundary += 1
                    while source < at:
                        previous_previous = previous
                        previous = cp_at(bytes, source)
                        source += utf8_len(bytes[source])
                    var unicode_break = boundary < len(boundaries) and boundaries[boundary] == at
                    var soft = at > start and chromium_break_override(previous_previous, previous, cp).or_else(unicode_break)
                    clusters.append(Cluster(at, next, glyph_start, len(glyphs), advance, _hangs(cp), False, soft))
            if end < len(bytes):
                var next = end + utf8_len(bytes[end])
                if bytes[end] == 13 and next < len(bytes) and bytes[next] == 10:
                    next += 1
                clusters.append(Cluster(end, next, len(glyphs), len(glyphs), 0, False, True, False))
                end = next
            start = end
        return _break_lines(clusters, glyphs, over, under, max_width)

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
