# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/cluster_map.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Grapheme cluster collection, font coverage ranking, and selected-face records."""

from std.collections import List
from rune_text.analyze_core import CharInfo
from rune_text.engine.family_stack import FamilyStack
from rune_text.bidi_unicode import EmojiSegmentationCategory as AnalyzerEmojiCategory
from rune_text.engine.unicode import (
    EmojiDFA,
    EmojiPresentationStyle,
    EmojiSegmentationCategory as DfaEmojiCategory,
    contributes_to_shaping,
)
from rune_text_fonts.collection import (
    FaceInfo,
    FamilyId,
    FontCollection,
    compute_synthesis,
)
from rune_text_types.engine_types import Variation
from rune_text_types.tt_locale import Attributes, Language, Script, Synthesis
from rune_unicode.lookup import lookup
from rune_unicode.normalize import Decomposed, compose_canonical, decompose_canonical_one
from rune_unicode.utf8 import cp_at, utf8_len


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
        return UInt16(self.covered) * UInt16(other.total) > UInt16(other.covered) * UInt16(self.total)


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
            self.force_normalize = self.force_normalize or info.force_normalize()
            self.chars.append((cp, info.is_control(), info.contributes_to_shaping()))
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
                    UInt8(1) if _has_glyph(collection, face, comp.value()) else UInt8(0), 1, True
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
                        props_a.general_category(), props_a.script(), props_a.grapheme_cluster_break()
                    ):
                        decomposed_total += 1
                        if _has_glyph(collection, face, a):
                            decomposed_covered += 1
                    var props_b = lookup(b)
                    if contributes_to_shaping(
                        props_b.general_category(), props_b.script(), props_b.grapheme_cluster_break()
                    ):
                        decomposed_total += 1
                        if _has_glyph(collection, face, b):
                            decomposed_covered += 1
                    var candidate = Coverage(decomposed_covered, decomposed_total, False)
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
    var candidates = collection.fill_cluster_families(
        requested, families.explicit_len(), cluster.is_emoji(), script, language
    )
    family_buf.clear()
    for i in range(len(candidates)):
        family_buf.append(candidates[i])

    var found = False
    var best_face = Optional[FaceInfo]()
    var best_family = FamilyId(0)
    var best_synthesis = Synthesis()
    var best_coverage = Coverage.none()
    for family_idx in range(len(candidates)):
        var family = candidates[family_idx]
        var faces = collection.matching_faces(family, attrs)
        for face_idx in range(len(faces)):
            var face = faces[face_idx].copy()
            var cov = cluster.coverage(collection, face)
            if not found or cov.better_than(best_coverage):
                found = True
                best_face = Optional[FaceInfo](face.copy())
                best_family = family
                best_synthesis = compute_synthesis(face, attrs)
                best_coverage = cov
                if cov.is_complete():
                    return Optional[SelectedFace](
                        SelectedFace(
                            Optional[FamilyId](best_family), best_face.value().copy(), best_synthesis, cluster.is_emoji()
                        )
                    )
    if found:
        return Optional[SelectedFace](
            SelectedFace(
                Optional[FamilyId](best_family), best_face.value().copy(), best_synthesis, cluster.is_emoji()
            )
        )
    return None
