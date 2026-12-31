# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/run.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Reachable per-position glyph state and matchers for tabular run verification."""
from std.collections import List, Optional

from rune_core.tok import Family, TextStyle
from rune_font.be import Tag
from rune_font.audit.layout import ClassDef, Coverage
from rune_font.audit.layout import FeatureList
from rune_font.audit.variations import FeatureVariations
from rune_font.cmap import Cmap
from rune_font.sfnt import FontRef
from rune_text_types.tt_css import parse_css_feature_list

comptime INLINE_POS_GLYPHS_CAP: Int = 12


struct PosGlyphs(Movable):
    """Unique reachable glyph IDs with the upstream 12-entry inline/spill threshold.

    Mojo 1.3 has no importable `InlineArray` here; this representation keeps the same lookup,
    insertion, and spill behavior while retaining the set in a `List`.
    """

    var glyphs: List[UInt16]
    var spilled: Bool

    def __init__(out self):
        self.glyphs = List[UInt16]()
        self.spilled = False

    @staticmethod
    def single(glyph: UInt16) -> PosGlyphs:
        var out = PosGlyphs()
        out.glyphs.append(glyph)
        return out^

    def len(self) -> Int:
        return len(self.glyphs)

    def contains(self, glyph: UInt16) -> Bool:
        for i in range(len(self.glyphs)):
            if self.glyphs[i] == glyph:
                return True
        return False

    def push_unique(mut self, glyph: UInt16):
        if self.contains(glyph):
            return
        if len(self.glyphs) >= INLINE_POS_GLYPHS_CAP:
            self.spilled = True
        self.glyphs.append(glyph)

    def get(self, index: Int) -> UInt16:
        return self.glyphs[index]

    def items(self) -> List[UInt16]:
        var out = List[UInt16]()
        for i in range(len(self.glyphs)):
            out.append(self.glyphs[i])
        return out^


union GlyphMatcher(Copyable, Movable):
    case Glyph(UInt16)
    case Coverage(Coverage)
    case Class(ClassDef, UInt16)
    case CoveredClass(Coverage, ClassDef, UInt16)


def matcher_matches(matcher: GlyphMatcher, glyph: UInt16) -> Bool:
    match matcher:
        case GlyphMatcher.Glyph(expected):
            return expected == glyph
        case GlyphMatcher.Coverage(coverage):
            return coverage.contains(glyph)
        case GlyphMatcher.Class(class_def, class_id):
            return class_def.get(glyph) == class_id
        case GlyphMatcher.CoveredClass(coverage, class_def, class_id):
            return coverage.contains(glyph) and class_def.get(glyph) == class_id


struct RunState(Movable):
    """Per-position reachable glyph sets used by the fail-closed table walk."""

    var digit_slot: List[Optional[Int]]
    var pos_glyphs: List[PosGlyphs]
    var cur_digit: List[List[UInt16]]
    var observed_digits: List[List[UInt16]]
    var observed_fixed: List[Tuple[Int, UInt16]]

    def __init__(out self):
        self.digit_slot = List[Optional[Int]]()
        self.pos_glyphs = List[PosGlyphs]()
        self.cur_digit = List[List[UInt16]]()
        self.observed_digits = List[List[UInt16]]()
        self.observed_fixed = List[Tuple[Int, UInt16]]()

    @staticmethod
    def new(
        font: FontRef,
        run_mask: List[UInt8],
        observed_digits: List[List[UInt32]],
        observed_fixed: List[Tuple[Int, UInt32]],
    ) -> Optional[RunState]:
        var cmap: Cmap
        try:
            cmap = font.cmap()
        except:
            return None
        var out = RunState()
        var digit_index = 0
        for byte_index in range(len(run_mask)):
            var byte = run_mask[byte_index]
            if byte >= UInt8(48) and byte <= UInt8(57):
                if digit_index >= len(observed_digits):
                    return None
                if len(observed_digits[digit_index]) != 10:
                    return None
                var base = List[UInt16]()
                var observed = List[UInt16]()
                var reachable = PosGlyphs()
                for digit in range(10):
                    var codepoint = UInt32(48 + digit)
                    var mapped = cmap.map(codepoint)
                    if not mapped or mapped.value() == 0:
                        return None
                    var expected = _u32_to_gid16(observed_digits[digit_index][digit])
                    if not expected:
                        return None
                    base.append(mapped.value())
                    observed.append(expected.value())
                    reachable.push_unique(mapped.value())
                out.digit_slot.append(Optional[Int](digit_index))
                out.cur_digit.append(base^)
                out.observed_digits.append(observed^)
                out.pos_glyphs.append(reachable^)
                digit_index += 1
            else:
                var mapped = cmap.map(UInt32(byte))
                if not mapped or mapped.value() == 0:
                    return None
                out.digit_slot.append(None)
                out.pos_glyphs.append(PosGlyphs.single(mapped.value()))
        if digit_index != len(observed_digits):
            return None
        for i in range(len(observed_fixed)):
            var pos = observed_fixed[i][0]
            if pos < 0 or pos >= len(run_mask):
                return None
            var gid = _u32_to_gid16(observed_fixed[i][1])
            if not gid:
                return None
            out.observed_fixed.append((pos, gid.value()))
        return Optional[RunState](out^)

    def len(self) -> Int:
        return len(self.pos_glyphs)

    def has_digit_in(self, start: Int, end: Int) -> Bool:
        var lo = max(0, start)
        var hi = min(end, len(self.digit_slot))
        for pos in range(lo, hi):
            if self.digit_slot[pos]:
                return True
        return False

    def add_glyph_at(mut self, pos: Int, glyph: UInt16):
        self.pos_glyphs[pos].push_unique(glyph)

    def pos_matches(self, pos: Int, matcher: GlyphMatcher) -> Bool:
        if pos < 0 or pos >= len(self.pos_glyphs):
            return False
        for i in range(self.pos_glyphs[pos].len()):
            if matcher_matches(matcher.copy(), self.pos_glyphs[pos].get(i)):
                return True
        return False

    def digit_symmetric_match(self, pos: Int, matcher: GlyphMatcher) -> Bool:
        if pos < 0 or pos >= len(self.digit_slot):
            return False
        if not self.digit_slot[pos]:
            return True
        var slot = self.digit_slot[pos].value()
        for digit in range(10):
            if not matcher_matches(matcher, self.cur_digit[slot][digit]):
                return False
        return True

    def observed_accounted_for(self) -> Bool:
        for pos in range(len(self.digit_slot)):
            if self.digit_slot[pos]:
                var slot = self.digit_slot[pos].value()
                for digit in range(10):
                    if not self.pos_glyphs[pos].contains(self.observed_digits[slot][digit]):
                        return False
        for i in range(len(self.observed_fixed)):
            var item = self.observed_fixed[i]
            if not self.pos_glyphs[item[0]].contains(item[1]):
                return False
        return True


def _u32_to_gid16(glyph: UInt32) -> Optional[UInt16]:
    if glyph > UInt32(0xFFFF):
        return None
    return Optional[UInt16](UInt16(glyph))


def _has_tag(tags: List[Tag], tag: Tag) -> Bool:
    for i in range(len(tags)):
        if tags[i] == tag:
            return True
    return False


def _set_tag(mut tags: List[Tag], tag: Tag, enabled: Bool):
    var i = 0
    while i < len(tags):
        if tags[i] == tag:
            if enabled:
                return
            _ = tags.pop(i)
        else:
            i += 1
    if enabled:
        tags.append(tag)


def active_feature_tags(style: TextStyle, family_defaults: List[Tuple[Tag, UInt16]]) -> List[Tag]:
    var tags = List[Tag]()
    tags.append(Tag.new("abvm"))
    tags.append(Tag.new("blwm"))
    tags.append(Tag.new("calt"))
    tags.append(Tag.new("ccmp"))
    tags.append(Tag.new("clig"))
    tags.append(Tag.new("curs"))
    tags.append(Tag.new("dist"))
    tags.append(Tag.new("kern"))
    tags.append(Tag.new("liga"))
    tags.append(Tag.new("locl"))
    tags.append(Tag.new("ltra"))
    tags.append(Tag.new("ltrm"))
    tags.append(Tag.new("mark"))
    tags.append(Tag.new("mkmk"))
    tags.append(Tag.new("rand"))
    tags.append(Tag.new("rclt"))
    tags.append(Tag.new("rlig"))
    tags.append(Tag.new("rvrn"))
    for i in range(len(family_defaults)):
        _set_tag(tags, family_defaults[i][0], family_defaults[i][1] != 0)
    for maybe_feature in parse_css_feature_list(style.features):
        if maybe_feature:
            var feature = maybe_feature.value()
            var raw = feature.tag
            var tag = Tag.from_u32(
                (UInt32(raw[0]) << 24) | (UInt32(raw[1]) << 16) | (UInt32(raw[2]) << 8) | UInt32(raw[3])
            )
            _set_tag(tags, tag, feature.value != 0)
    if style.family.is_mono() or style.family.is_system_mono():
        _set_tag(tags, Tag.new("liga"), False)
        _set_tag(tags, Tag.new("clig"), False)
        _set_tag(tags, Tag.new("calt"), False)
        _set_tag(tags, Tag.new("dlig"), False)
    return tags^


def collect_active_lookups(
    feature_list: FeatureList,
    feature_variations: Optional[FeatureVariations],
    active_tags: List[Tag],
) raises -> Optional[List[UInt16]]:
    var active_indices = List[UInt16]()
    var lookups = List[UInt16]()
    for fi in range(feature_list.len()):
        var record = feature_list.get(fi)
        if not record:
            return None
        if not _has_tag(active_tags, record.value().tag):
            continue
        active_indices.append(UInt16(fi))
        var feature = record.value().feature()
        var indices = feature.lookup_list_indices()
        for i in range(indices.len()):
            var index = indices.get(i)
            if not index:
                return None
            lookups.append(index.value())
    if feature_variations:
        for ri in range(feature_variations.value().len()):
            var record = feature_variations.value().get(ri)
            if not record:
                return None
            var substitution = record.value().feature_table_substitution()
            if not substitution:
                continue
            for si in range(substitution.value().len()):
                var substitution_record = substitution.value().get(si)
                if not substitution_record:
                    return None
                var is_active = False
                for ai in range(len(active_indices)):
                    if active_indices[ai] == substitution_record.value().feature_index():
                        is_active = True
                if not is_active:
                    continue
                var alternate = substitution_record.value().alternate_feature()
                var indices = alternate.lookup_list_indices()
                for i in range(indices.len()):
                    var index = indices.get(i)
                    if not index:
                        return None
                    lookups.append(index.value())
    var unique = List[UInt16]()
    for i in range(len(lookups)):
        var present = False
        for j in range(len(unique)):
            if unique[j] == lookups[i]:
                present = True
        if not present:
            unique.append(lookups[i])
    for i in range(1, len(unique)):
        var value = unique[i]
        var j = i
        while j > 0 and unique[j - 1] > value:
            unique[j] = unique[j - 1]
            j -= 1
        unique[j] = value
    return Optional[List[UInt16]](unique^)
