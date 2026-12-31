# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/cluster_map.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Grapheme cluster collection, font coverage ranking, and selected-face records."""

from std.collections import List
from rune_text.analyze_core import CharInfo
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaped.mod import (
    Glyph,
    ShapedCluster,
    ShapedParagraphBuilder,
    ShapedRun,
    RUN_FLAG_HAS_MULTI_SPAN,
    RUN_FLAG_IS_EMOJI,
    L1_ENTRY_INDEX_MASK,
    L1_ENTRY_X9_BIT,
)
from rune_text.engine.spans import SpanInput
from rune_text.bidi_unicode import (
    EmojiSegmentationCategory as AnalyzerEmojiCategory,
)
from rune_text.engine.unicode import (
    EmojiDFA,
    EmojiPresentationStyle,
    EmojiSegmentationCategory as DfaEmojiCategory,
    contributes_to_shaping,
    Whitespace as EngineWhitespace,
    is_zero_width_format_control,
)
from rune_text.bidi_unicode import Whitespace as CharWhitespace
from rune_text_fonts.collection import (
    FaceInfo,
    FamilyId,
    FontCollection,
    compute_synthesis,
)
from rune_text_types.engine_types import BidiLevel, Variation
from rune_text_types.tt_locale import Attributes, Language, Script, Synthesis
from rune_unicode.lookup import lookup
from rune_unicode.normalize import (
    Decomposed,
    compose_canonical,
    decompose_canonical_one,
)
from rune_unicode.utf8 import cp_at, utf8_len
from rune_font.ot_normalize import is_default_ignorable
from rune_font.shape_buffer import GlyphInfo, GlyphPosition
from rune_text.engine.ascii_table.mod import AsciiShapeTable, ASCII_START, ASCII_COUNT


def _cluster_codepoint(bytes: Span[UInt8, _], start: Int) -> UInt32:
    return cp_at(bytes, start)


def _next_grapheme(
    infos: List[CharInfo], char_start: Int, start: Int, end: Int
) -> Int:
    var next = start + 1
    while next < end and not infos[char_start + next].is_grapheme_start():
        next += 1
    return next


def _is_ignorable_span(
    bytes: Span[UInt8, _], offsets: List[UInt32], start: Int, end: Int
) -> Bool:
    if start >= end:
        return False
    var byte_at = Int(offsets[start])
    var byte_end = Int(offsets[end])
    while byte_at < byte_end:
        var cp = _cluster_codepoint(bytes, byte_at)
        if not is_default_ignorable(cp) and not is_zero_width_format_control(
            cp
        ):
            return False
        byte_at += utf8_len(bytes[byte_at])
    return True


def record_cluster_l1(
    mut builder: ShapedParagraphBuilder,
    cluster_idx: UInt32,
    info: CharInfo,
    first_ch: UInt32,
):
    if (
        info.whitespace == CharWhitespace.OtherSpaceSeparator
        or info.whitespace == CharWhitespace.None_
    ):
        if info.is_l1_resettable():
            builder.l1_resettable_clusters.append(
                cluster_idx & L1_ENTRY_INDEX_MASK
            )
        elif info.is_l1_x9_transparent():
            builder.l1_resettable_clusters.append(
                (cluster_idx & L1_ENTRY_INDEX_MASK) | L1_ENTRY_X9_BIT
            )
    if first_ch == 0x2066 or first_ch == 0x2067 or first_ch == 0x2068:
        builder.isolate_events.append((cluster_idx, Int8(1)))
    elif first_ch == 0x2069:
        builder.isolate_events.append((cluster_idx, Int8(-1)))


def _emit_cluster_group(
    mut builder: ShapedParagraphBuilder,
    bytes: Span[UInt8, _],
    offsets: List[UInt32],
    infos: List[CharInfo],
    char_styles: List[UInt32],
    char_start: Int,
    group_start: Int,
    group_end: Int,
    glyph_start: Int,
    glyph_end: Int,
    glyph_infos: List[GlyphInfo],
    glyph_positions: List[GlyphPosition],
    style: SpanInput,
    run_style_idx: UInt32,
    scale: Float32,
    is_rtl: Bool,
    mut run_advance: Float32,
    mut run_multi_span: Bool,
):
    if group_start >= group_end:
        return
    var first_byte = offsets[group_start]
    var first_info = infos[char_start + group_start]
    var first_ch = _cluster_codepoint(bytes, Int(first_byte))
    var is_newline = first_info.whitespace == CharWhitespace.Newline
    var raw_advance = Float32(0.0)
    var vis_start = glyph_start
    var vis_end = glyph_end
    if is_rtl:
        var count = len(glyph_infos)
        vis_start = count - glyph_end
        vis_end = count - glyph_start
    if vis_start < 0 or vis_end > len(glyph_infos) or vis_start > vis_end:
        vis_start = 0
        vis_end = 0
    for gi in range(vis_start, vis_end):
        raw_advance += Float32(glyph_positions[gi].x_advance) * scale
    var spacing = Float32(0.0)
    if not is_newline:
        if style.letter_spacing != 0.0 and not is_zero_width_format_control(
            first_ch
        ):
            if vis_start == vis_end or not is_default_ignorable(first_ch):
                spacing += style.letter_spacing
        if (
            style.word_spacing != 0.0
            and first_info.whitespace.is_space_or_nbsp()
        ):
            spacing += style.word_spacing
    var atom_advance = Float32(0.0) if is_newline else raw_advance + spacing
    run_advance += atom_advance

    var out_glyph_start = len(builder.glyphs)
    var out_glyph_len = 0
    var inline_glyph = Optional[UInt32]()
    if not is_newline and vis_end - vis_start == 1:
        var gp = glyph_positions[vis_start]
        var gx = Float32(gp.x_offset) * scale
        var gy = -Float32(gp.y_offset) * scale
        if gx == 0.0 and gy == 0.0:
            inline_glyph = Optional[UInt32](glyph_infos[vis_start].glyph_id)
            builder.has_notdef = (
                builder.has_notdef or glyph_infos[vis_start].glyph_id == 0
            )
    if not is_newline and vis_end > vis_start and not inline_glyph:
        for gi in range(vis_start, vis_end):
            var info = glyph_infos[gi]
            var pos = glyph_positions[gi]
            builder.has_notdef = builder.has_notdef or info.glyph_id == 0
            builder.glyphs.append(
                Glyph(
                    info.glyph_id,
                    Float32(pos.x_offset) * scale,
                    -Float32(pos.y_offset) * scale,
                    Float32(pos.x_advance) * scale,
                )
            )
        out_glyph_len = vis_end - vis_start
        if spacing != 0.0 and out_glyph_len > 0:
            var last = len(builder.glyphs) - 1
            var glyph = builder.glyphs[last]
            glyph.advance += spacing
            builder.glyphs[last] = glyph

    var grapheme_count = 0
    var scan = group_start
    while scan < group_end:
        grapheme_count += 1
        scan = _next_grapheme(infos, char_start, scan, group_end)
    var visible_count = 0
    scan = group_start
    while scan < group_end:
        var next = _next_grapheme(infos, char_start, scan, group_end)
        if not _is_ignorable_span(bytes, offsets, scan, next):
            visible_count += 1
        scan = next
    var split_advance = atom_advance
    if grapheme_count > 1:
        var has_interior_ignorable = (
            visible_count > 0 and visible_count < grapheme_count
        )
        var denominator = (
            visible_count if has_interior_ignorable else grapheme_count
        )
        split_advance = atom_advance / Float32(
            denominator
        ) if denominator > 0 else Float32(0.0)
        builder.ligature_advances.append(
            (UInt32(len(builder.clusters)), atom_advance)
        )

    var cluster_start = group_start
    var grapheme_idx = 0
    while cluster_start < group_end:
        var cluster_end = _next_grapheme(
            infos, char_start, cluster_start, group_end
        )
        var cluster_idx = UInt32(len(builder.clusters))
        var byte_start = offsets[cluster_start]
        var full_byte_len = offsets[cluster_end] - byte_start
        var byte_len = UInt16(0xFFFF)
        if full_byte_len < 0xFFFF:
            byte_len = UInt16(full_byte_len)
        else:
            builder.large_cluster_byte_lens.append((cluster_idx, full_byte_len))
        var info = infos[char_start + cluster_start]
        var style_idx = UInt32(0)
        if len(char_styles) > 0:
            style_idx = char_styles[char_start + cluster_start]
        if (
            len(char_styles) > 0
            and style_idx != run_style_idx
            and not builder.has_multi_span_cluster
            and builder.cluster_style_indices.capacity() == 0
        ):
            var cluster_capacity = 0
            for info_idx in range(len(infos)):
                if infos[info_idx].is_grapheme_start():
                    cluster_capacity += 1
            builder.cluster_style_indices.reserve(cluster_capacity)
        builder.push_cluster_style(
            len(char_styles) > 0,
            Int(cluster_idx),
            run_style_idx,
            style_idx,
            run_multi_span,
        )
        var codepoint = _cluster_codepoint(bytes, Int(byte_start))
        record_cluster_l1(builder, cluster_idx, info, codepoint)
        var glyph_data = UInt32(out_glyph_start)
        var glyph_len = UInt8(0)
        var is_inline = False
        if grapheme_idx == 0 and not is_newline:
            if inline_glyph:
                glyph_data = inline_glyph.value()
                glyph_len = 1
                is_inline = True
            elif out_glyph_len < 0xFF:
                glyph_len = UInt8(out_glyph_len)
            else:
                builder.large_cluster_glyph_lens.append(
                    (cluster_idx, UInt32(out_glyph_len))
                )
                glyph_len = 0xFF
        var cluster_advance = split_advance
        if visible_count > 0 and _is_ignorable_span(
            bytes, offsets, cluster_start, cluster_end
        ):
            cluster_advance = 0.0
        builder.clusters.append(
            ShapedCluster.new(
                byte_start,
                byte_len,
                cluster_advance,
                glyph_data,
                glyph_len,
                is_inline,
                EngineWhitespace.from_bits(info.whitespace.to_bits()),
                info.is_soft_wrap_before(),
                info.is_word_boundary(),
                grapheme_idx > 0,
                True,
            )
        )
        grapheme_idx += 1
        cluster_start = cluster_end


def emit_shaped_run(
    mut builder: ShapedParagraphBuilder,
    text: String,
    byte_start: Int,
    byte_end: Int,
    char_start: Int,
    char_end: Int,
    infos: List[CharInfo],
    char_style_indices: List[UInt32],
    style: SpanInput,
    run_style_idx: UInt32,
    face_id: UInt32,
    metrics_index: UInt32,
    units_per_em: Float32,
    bidi_level: BidiLevel,
    is_emoji: Bool,
    glyph_infos: List[GlyphInfo],
    glyph_positions: List[GlyphPosition],
    normalized_coords: List[Int16],
    mut char_byte_offsets: List[UInt32],
):
    var bytes = text.as_bytes()
    char_byte_offsets.clear()
    var byte_at = byte_start
    while byte_at < byte_end:
        char_byte_offsets.append(UInt32(byte_at))
        byte_at += utf8_len(bytes[byte_at])
    char_byte_offsets.append(UInt32(byte_end))
    var char_len = char_end - char_start
    if char_len <= 0:
        return
    if len(char_byte_offsets) != char_len + 1:
        return

    var run_idx = UInt32(len(builder.runs))
    var coords = builder.push_coords(run_idx, normalized_coords)
    var scale = (
        style.font_size / units_per_em if units_per_em != 0.0 else Float32(0.0)
    )
    var cluster_start = UInt32(len(builder.clusters))
    var glyph_start = UInt32(len(builder.glyphs))
    var run_advance = Float32(0.0)
    var run_multi_span = False
    var glyph_count = len(glyph_infos)
    if glyph_count == 0:
        _emit_cluster_group(
            builder,
            bytes,
            char_byte_offsets,
            infos,
            char_style_indices,
            char_start,
            0,
            char_len,
            0,
            0,
            glyph_infos,
            glyph_positions,
            style,
            run_style_idx,
            scale,
            bidi_level.is_rtl(),
            run_advance,
            run_multi_span,
        )
    else:
        var logical = List[Int]()
        for i in range(glyph_count):
            logical.append(glyph_count - 1 - i if bidi_level.is_rtl() else i)
        var char_cursor = 0
        var glyph_cursor = 0
        while glyph_cursor < glyph_count:
            var raw_glyph_idx = logical[glyph_cursor]
            var cluster = min(Int(glyph_infos[raw_glyph_idx].cluster), char_len)
            if cluster > char_cursor:
                _emit_cluster_group(
                    builder,
                    bytes,
                    char_byte_offsets,
                    infos,
                    char_style_indices,
                    char_start,
                    char_cursor,
                    cluster,
                    glyph_cursor,
                    glyph_cursor,
                    glyph_infos,
                    glyph_positions,
                    style,
                    run_style_idx,
                    scale,
                    bidi_level.is_rtl(),
                    run_advance,
                    run_multi_span,
                )
                char_cursor = cluster
            var next_glyph = glyph_cursor + 1
            while (
                next_glyph < glyph_count
                and glyph_infos[logical[next_glyph]].cluster
                == glyph_infos[raw_glyph_idx].cluster
            ):
                next_glyph += 1
            var next_char = char_len
            if next_glyph < glyph_count:
                next_char = min(
                    Int(glyph_infos[logical[next_glyph]].cluster), char_len
                )
            if next_char < cluster:
                next_char = cluster
            if next_char > cluster:
                _emit_cluster_group(
                    builder,
                    bytes,
                    char_byte_offsets,
                    infos,
                    char_style_indices,
                    char_start,
                    cluster,
                    next_char,
                    glyph_cursor,
                    next_glyph,
                    glyph_infos,
                    glyph_positions,
                    style,
                    run_style_idx,
                    scale,
                    bidi_level.is_rtl(),
                    run_advance,
                    run_multi_span,
                )
                char_cursor = next_char
            glyph_cursor = next_glyph
        if char_cursor < char_len:
            _emit_cluster_group(
                builder,
                bytes,
                char_byte_offsets,
                infos,
                char_style_indices,
                char_start,
                char_cursor,
                char_len,
                glyph_count,
                glyph_count,
                glyph_infos,
                glyph_positions,
                style,
                run_style_idx,
                scale,
                bidi_level.is_rtl(),
                run_advance,
                run_multi_span,
            )
    var flags = UInt16(0)
    if run_multi_span:
        flags |= RUN_FLAG_HAS_MULTI_SPAN
    if is_emoji:
        flags |= RUN_FLAG_IS_EMOJI
    builder.run_style_indices.append(run_style_idx)
    builder.runs.append(
        ShapedRun(
            UInt32(byte_start),
            UInt32(byte_end),
            cluster_start,
            UInt32(len(builder.clusters)),
            glyph_start,
            UInt32(len(builder.glyphs)),
            face_id,
            style.span_id,
            style.font_size,
            run_advance,
            style.mono_shift_px,
            metrics_index,
            coords[0],
            coords[1],
            bidi_level,
            style.synth_bold,
            flags,
        )
    )


def emit_ascii_run_with_hint(
    mut builder: ShapedParagraphBuilder,
    text: String,
    byte_start: Int,
    byte_end: Int,
    char_start: Int,
    char_end: Int,
    infos: List[CharInfo],
    char_style_indices: List[UInt32],
    style: SpanInput,
    run_style_idx: UInt32,
    face_id: UInt32,
    metrics_index: UInt32,
    units_per_em: Float32,
    bidi_level: BidiLevel,
    ref table: AsciiShapeTable,
    normalized_coords: List[Int16],
    mut char_byte_offsets: List[UInt32],
) -> Bool:
    """Emits a plain printable-ASCII run from pre-shaped per-byte hints.

    This minimal table stores only cmap glyph IDs and base advances. The caller must first prove
    that this run has no contextual substitution, pair kerning, or virtual punctuation to apply.
    Runs containing anything outside printable ASCII are ignored without changing the builder.
    """
    var char_len = char_end - char_start
    var byte_len = byte_end - byte_start
    if (
        byte_start < 0
        or byte_end > text.byte_length()
        or char_start < 0
        or char_end > len(infos)
        or char_len <= 0
        or byte_len != char_len
    ):
        return False

    var bytes = text.as_bytes()
    for i in range(byte_start, byte_end):
        var b = bytes[i]
        if b < ASCII_START or b >= ASCII_START + UInt8(ASCII_COUNT):
            return False

    var glyph_infos = List[GlyphInfo]()
    var glyph_positions = List[GlyphPosition]()
    for i in range(byte_len):
        var b = bytes[byte_start + i]
        glyph_infos.append(
            GlyphInfo(UInt32(table.glyph_id(b)), UInt32(i))
        )
        glyph_positions.append(
            GlyphPosition(table.base_x_advance(b), 0, 0, 0)
        )

    emit_shaped_run(
        builder,
        text,
        byte_start,
        byte_end,
        char_start,
        char_end,
        infos,
        char_style_indices,
        style,
        run_style_idx,
        face_id,
        metrics_index,
        units_per_em,
        bidi_level,
        False,
        glyph_infos,
        glyph_positions,
        normalized_coords,
        char_byte_offsets,
    )
    return True


def _dfa_category(cat: AnalyzerEmojiCategory) -> DfaEmojiCategory:
    match cat:
        case AnalyzerEmojiCategory.Emoji:
            return DfaEmojiCategory.Emoji
        case AnalyzerEmojiCategory.EmojiPresentation:
            return DfaEmojiCategory.EmojiPresentation
        case AnalyzerEmojiCategory.EmojiModifier:
            return DfaEmojiCategory.EmojiModifier
        case AnalyzerEmojiCategory.EmojiModifierBase:
            return DfaEmojiCategory.EmojiModifierBase
        case AnalyzerEmojiCategory.KeycapBase:
            return DfaEmojiCategory.KeycapBase
        case AnalyzerEmojiCategory.KeycapEnd:
            return DfaEmojiCategory.KeycapEnd
        case AnalyzerEmojiCategory.TagBase:
            return DfaEmojiCategory.TagBase
        case AnalyzerEmojiCategory.TagSpec:
            return DfaEmojiCategory.TagSpec
        case AnalyzerEmojiCategory.TagEnd:
            return DfaEmojiCategory.TagEnd
        case AnalyzerEmojiCategory.RegionalIndicator:
            return DfaEmojiCategory.RegionalIndicator
        case AnalyzerEmojiCategory.Vs15:
            return DfaEmojiCategory.Vs15
        case AnalyzerEmojiCategory.Vs16:
            return DfaEmojiCategory.Vs16
        case AnalyzerEmojiCategory.Zwj:
            return DfaEmojiCategory.Zwj
        case _:
            return DfaEmojiCategory.Other


@fieldwise_init
struct SelectedFace(Copyable):
    var family: Optional[FamilyId]
    var face: FaceInfo
    var synthesis: Synthesis
    var is_emoji: Bool

    def same_instance(self, other: SelectedFace) -> Bool:
        return (
            self.face.blob_id == other.face.blob_id
            and self.face.index == other.face.index
            and self.synthesis.len == other.synthesis.len
            and self.synthesis._embolden == other.synthesis._embolden
            and self.synthesis._skew == other.synthesis._skew
            and _same_variation(self.synthesis.var0, other.synthesis.var0)
            and _same_variation(self.synthesis.var1, other.synthesis.var1)
            and _same_variation(self.synthesis.var2, other.synthesis.var2)
        )


def _same_variation(a: Variation, b: Variation) -> Bool:
    return a.tag == b.tag and a.value.to_bits() == b.value.to_bits()


@fieldwise_init
struct Coverage(Copyable, ImplicitlyCopyable):
    var covered: UInt8
    var total: UInt8
    var direct: Bool

    @staticmethod
    def none() -> Coverage:
        return Coverage(0, 0xFF, False)

    @staticmethod
    def complete() -> Coverage:
        return Coverage(0xFF, 0xFF, True)

    def is_complete(self) -> Bool:
        return self.direct and self.covered >= self.total

    def covers_all(self) -> Bool:
        return self.covered >= self.total

    def better_than(self, other: Coverage) -> Bool:
        var complete = self.is_complete()
        var other_complete = other.is_complete()
        if complete != other_complete:
            return complete
        var all = self.covers_all()
        var other_all = other.covers_all()
        if all != other_all:
            return all
        return UInt16(self.covered) * UInt16(other.total) > UInt16(
            other.covered
        ) * UInt16(self.total)


struct GraphemeCluster(Movable):
    var chars: List[Tuple[UInt32, Bool, Bool]]
    var force_normalize: Bool
    var presentation: EmojiPresentationStyle

    def __init__(out self):
        self.chars = List[Tuple[UInt32, Bool, Bool]]()
        self.force_normalize = False
        self.presentation = EmojiPresentationStyle.default()

    def populate(
        mut self,
        text: String,
        infos: List[CharInfo],
        char_start: Int,
        char_end: Int,
        byte_start: Int,
        byte_end: Int,
    ):
        self.chars.clear()
        self.force_normalize = False
        var dfa = EmojiDFA()
        var leading_emoji_pres = False
        var bytes = text.as_bytes()
        var byte_at = byte_start
        var char_at = char_start
        while byte_at < byte_end and char_at < char_end:
            var cp = cp_at(bytes, byte_at)
            var info = infos[char_at]
            if char_at == char_start:
                leading_emoji_pres = info.is_emoji_presentation()
            dfa.step(_dfa_category(info.emoji_cat))
            self.force_normalize = (
                self.force_normalize or info.force_normalize()
            )
            self.chars.append(
                (cp, info.is_control(), info.contributes_to_shaping())
            )
            byte_at += utf8_len(bytes[byte_at])
            char_at += 1
        self.presentation = dfa.presentation_style(leading_emoji_pres)

    def is_emoji(self) -> Bool:
        return self.presentation.is_emoji()

    def coverage(self, collection: FontCollection, face: FaceInfo) -> Coverage:
        if self.force_normalize and len(self.chars) == 2:
            var comp = compose_canonical(self.chars[0][0], self.chars[1][0])
            if comp and _has_glyph(collection, face, comp.value()):
                return Coverage.complete()

        var original_covered = UInt8(0)
        var original_total = UInt8(0)
        for i in range(len(self.chars)):
            var item = self.chars[i]
            var cp = item[0]
            if not item[2] or item[1] or cp == 0xFE0E or cp == 0xFE0F:
                continue
            if original_total < 0xFF:
                original_total += 1
            if _has_glyph(collection, face, cp) and original_covered < 0xFF:
                original_covered += 1
        var best = Coverage(original_covered, original_total, True)
        if best.is_complete():
            return best

        if not self.force_normalize and len(self.chars) == 2:
            var comp = compose_canonical(self.chars[0][0], self.chars[1][0])
            if comp:
                var candidate = Coverage(
                    UInt8(1) if _has_glyph(
                        collection, face, comp.value()
                    ) else UInt8(0),
                    1,
                    True,
                )
                if candidate.better_than(best):
                    best = candidate
                if best.is_complete():
                    return best

        if len(self.chars) == 1:
            match decompose_canonical_one(self.chars[0][0]):
                case Decomposed.Expansion(a, b):
                    var decomposed_covered = UInt8(0)
                    var decomposed_total = UInt8(0)
                    var props_a = lookup(a)
                    if contributes_to_shaping(
                        props_a.general_category(),
                        props_a.script(),
                        props_a.grapheme_cluster_break(),
                    ):
                        decomposed_total += 1
                        if _has_glyph(collection, face, a):
                            decomposed_covered += 1
                    var props_b = lookup(b)
                    if contributes_to_shaping(
                        props_b.general_category(),
                        props_b.script(),
                        props_b.grapheme_cluster_break(),
                    ):
                        decomposed_total += 1
                        if _has_glyph(collection, face, b):
                            decomposed_covered += 1
                    var candidate = Coverage(
                        decomposed_covered, decomposed_total, False
                    )
                    if candidate.better_than(best):
                        best = candidate
                case _:
                    pass
        return best


def _has_glyph(collection: FontCollection, face: FaceInfo, cp: UInt32) -> Bool:
    var glyph = collection.glyph_for(face, cp)
    return glyph and glyph.value() != 0


def select_face_for_cluster(
    collection: FontCollection,
    families: FamilyStack,
    attrs: Attributes,
    script: Script,
    language: Optional[Language],
    cluster: GraphemeCluster,
    mut family_buf: List[FamilyId],
) -> Optional[SelectedFace]:
    var requested = List[FamilyId]()
    for family in families.as_slice():
        requested.append(family)
    var candidates = collection.cluster_candidates(
        requested,
        families.explicit_len(),
        attrs,
        cluster.is_emoji(),
        script,
        language,
    )
    var primary_candidates = collection.fill_cluster_families(
        requested, families.explicit_len(), cluster.is_emoji(), script, language
    )
    family_buf.clear()
    for i in range(len(primary_candidates)):
        family_buf.append(primary_candidates[i])

    var found = False
    var best_face = Optional[FaceInfo]()
    var best_family = FamilyId(0)
    var best_synthesis = Synthesis()
    var best_coverage = Coverage.none()
    var current_group = -1
    for family_idx in range(len(candidates)):
        var candidate = candidates[family_idx]
        if current_group >= 0 and candidate.group != current_group:
            if found and (
                best_coverage.covered > 0 or best_coverage.total == 0
            ):
                return Optional[SelectedFace](
                    SelectedFace(
                        Optional[FamilyId](best_family),
                        best_face.value().copy(),
                        best_synthesis,
                        cluster.is_emoji(),
                    )
                )
        current_group = candidate.group
        if (
            Int(candidate.family.raw) >= len(collection.families)
            or candidate.face_index < 0
            or candidate.face_index
            >= len(collection.families[Int(candidate.family.raw)].faces)
        ):
            continue
        var face = (
            collection.families[Int(candidate.family.raw)]
            .faces[candidate.face_index]
            .copy()
        )
        var cov = cluster.coverage(collection, face)
        if not found or cov.better_than(best_coverage):
            found = True
            best_face = Optional[FaceInfo](face.copy())
            best_family = candidate.family
            best_synthesis = compute_synthesis(face, attrs)
            best_coverage = cov
            if cov.is_complete():
                return Optional[SelectedFace](
                    SelectedFace(
                        Optional[FamilyId](best_family),
                        best_face.value().copy(),
                        best_synthesis,
                        cluster.is_emoji(),
                    )
                )
    if found:
        return Optional[SelectedFace](
            SelectedFace(
                Optional[FamilyId](best_family),
                best_face.value().copy(),
                best_synthesis,
                cluster.is_emoji(),
            )
        )
    return None
