# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/{ascii_table/mod,shaper/fast_ltr}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Printable ASCII layout for the explicit-face, left-to-right layouter."""

from std.math import floor, isfinite
from rune_text.break_override import ascii_alnum, chromium_break_override
from rune_font.context import OuterContext
from rune_text.ltr_layout import Cluster, LtrTextLayouter, TextLayout, _break_lines, _round_nonnegative
from rune_font.otl import FeatureSetting, GlyphInfo
from rune_font.sfnt import FontRef
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.shape_ranged import Feature
from rune_font.shaper import ShapedGlyph
from rune_core.tok import TextStyle


@always_inline
def _normalized(byte: UInt8) -> UInt8:
    return 32 if byte == 9 else byte


@always_inline
def _hard_break(byte: UInt8) -> Bool:
    return byte == 10 or byte == 13


def supports_ascii_layout(text: String) -> Bool:
    for byte in text.as_bytes():
        if not (32 <= byte <= 126 or byte == 9 or _hard_break(byte)):
            return False
    return True


struct AsciiTextLayouter(Movable):
    var _full: LtrTextLayouter
    var _slots: List[GlyphInfo]
    var _advances: List[Float32]
    var _break_after: List[UInt128]
    var _direct: Bool

    def __init__(
        out self, var font: FontRef, features: List[FeatureSetting] = List[FeatureSetting](),
    ) raises:
        self._full = LtrTextLayouter(font^, features)
        self._slots = List[GlyphInfo](capacity=95)
        self._advances = List[Float32](capacity=95)
        self._break_after = List[UInt128](capacity=95)
        self._direct = (
            len(self._full.plan.gsub_lookups) == 0
            and len(self._full.plan.gpos_lookups) == 0
            and not self._full.plan.use_legacy_kern
        )
        for byte in range(32, 127):
            var gid = self._full.plan.cmap.map_codepoint(UInt32(byte)).or_else(0)
            var slot = GlyphInfo(gid, 0)
            slot.codepoint = UInt32(byte)
            self._slots.append(slot)
            self._advances.append(Float32(self._full.plan.hmtx.advance(gid).or_else(0)))

            var row: UInt128 = 0
            # LB7 forbids a break before spaces. All other printable pairs have
            # a Chromium override, with a separate rule for hyphen plus digit.
            for after in range(33, 127):
                if chromium_break_override(0, UInt32(byte), UInt32(after)).or_else(False):
                    row |= UInt128(1) << UInt128(after - 32)
            self._break_after.append(row)

    @always_inline
    def _break_before(self, previous_previous: UInt8, previous: UInt8, current: UInt8) -> Bool:
        if previous == 45 and 48 <= current <= 57:
            return ascii_alnum(UInt32(previous_previous))
        return (self._break_after[Int(previous) - 32] & (UInt128(1) << UInt128(Int(current) - 32))) != 0

    def layout(
        self, text: String, style: TextStyle, scale: Float32 = 1,
        max_width: Optional[Float32] = None,
    ) raises -> TextLayout:
        if not supports_ascii_layout(text):
            return self._full.layout(text, style, scale, max_width)
        var pixels = style.size * scale
        if not (style.size > 0 and scale > 0 and isfinite(pixels)):
            raise Error("Text size and scale must produce a positive finite pixel size")
        var metrics = self._full.font.scaled_metrics(Optional(pixels))
        var ascent = Float32(_round_nonnegative(Float64(max(metrics.ascent, Float32(0)))))
        var descent = Float32(_round_nonnegative(Float64(max(-metrics.descent, Float32(0)))))
        var line_height = style.line_px() * scale
        var over = ascent + floor((line_height - (ascent + descent)) / 2.0)
        var glyph_scale = pixels / Float32(max(metrics.units_per_em, UInt16(1)))
        var letter_space = style.tracking * scale
        var bytes = text.as_bytes()
        var glyphs = List[ShapedGlyph](capacity=len(bytes))
        var clusters = List[Cluster](capacity=len(bytes))

        var start = 0
        while start < len(bytes):
            var end = start
            while end < len(bytes) and not _hard_break(bytes[end]):
                end += 1
            if self._direct:
                for at in range(start, end):
                    var current = _normalized(bytes[at])
                    var index = Int(current) - 32
                    var advance = self._advances[index] * glyph_scale
                    var glyph_start = len(glyphs)
                    glyphs.append(ShapedGlyph(self._slots[index].gid, UInt32(at - start), advance + letter_space, 0, 0, 0))
                    # Match the general path's initial addition to zero.
                    var cluster_advance = (Float32(0) + advance) + letter_space
                    var soft = at > start and self._break_before(
                        _normalized(bytes[at - 2]) if at > start + 1 else 0,
                        _normalized(bytes[at - 1]), current,
                    )
                    clusters.append(Cluster(at, at + 1, glyph_start, glyph_start + 1, cluster_advance, current == 32, False, soft))
            elif end > start:
                var slots = List[GlyphInfo](capacity=end - start)
                for at in range(start, end):
                    var slot = self._slots[Int(_normalized(bytes[at])) - 32]
                    slot.cluster = UInt32(at - start)
                    slots.append(slot)
                var run = self._full.plan.shape_slots(
                    self._full.font, slots^, BufferClusterLevel.MonotoneCharacters,
                    OuterContext(), List[Feature](), glyph_scale,
                )
                var g = 0
                while g < len(run):
                    var relative = run[g].cluster
                    var at = start + Int(relative)
                    var current = _normalized(bytes[at])
                    var glyph_start = len(glyphs)
                    var advance: Float32 = 0
                    while g < len(run) and run[g].cluster == relative:
                        advance += run[g].x_advance
                        glyphs.append(run[g])
                        g += 1
                    advance += letter_space
                    glyphs[len(glyphs) - 1].x_advance += letter_space
                    var next = end if g == len(run) else start + Int(run[g].cluster)
                    var soft = at > start and self._break_before(
                        _normalized(bytes[at - 2]) if at > start + 1 else 0,
                        _normalized(bytes[at - 1]), current,
                    )
                    clusters.append(Cluster(at, next, glyph_start, len(glyphs), advance, current == 32, False, soft))

            if end < len(bytes):
                var next = end + 1
                if bytes[end] == 13 and next < len(bytes) and bytes[next] == 10:
                    next += 1
                clusters.append(Cluster(end, next, len(glyphs), len(glyphs), 0, False, True, False))
                end = next
            start = end
        return _break_lines(clusters, glyphs, over, line_height - over, max_width)
