# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape/compose.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure family resolution, override mapping, and sweep-line span composition."""

from std.collections import List
from std.math import isfinite
from std.sys import size_of
from rune_text.engine.family_stack import FamilyStack as EngineFamilyStack
from rune_text.engine.spans import SpanInput, SpanRange
from rune_text_fonts.collection import FontCollection, FamilyId
from rune_text_fonts.fonts_features import merge_family_features
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_types.engine_types import (
    ByteTag,
    BaselineShift,
    Feature,
    InlineBox,
    InlineBoxKind,
    LineHeight,
    Variation,
    VerticalAlign,
)
from rune_text_types.tt_locale import FontStyle, FontWeight, FontWidth, Language
from rune_text_types.tt_span import HIDDEN_SIZE, PILL_BARE, PILL_BOX, LineHeightMode, Span as TextSpan
from rune_text_types.tt_boxes import SPAN_BOX
from rune_text.layout.shape_styles.mod import ShapeScratch
from rune_text.layout.shape_styles.variations import resolve_variations
from rune_text_types.tt_css import FontFamilyName
from rune_core.tok import OpticalSize, TextStyle
from rune_core.sort import sort_by_u64_key_stable
from rune_text.layout.shape.compose.heap import PropHeaps
from rune_text.layout.span import LIGATURES_OFF, LIGATURES_ON


def _clear_vec_bounded[T: Deinitable](mut values: List[T], limit: Int):
    values.clear()
    if values.capacity() > limit:
        var replacement = List[T](capacity=limit)
        values = replacement^


struct ComposeScratch(Movable):
    """Reusable event/cut buffers for a sweep-line span composition pass."""

    var cuts: List[Int]
    var events: List[Tuple[Int, Int, Int]]
    var active: List[Tuple[Int, Int]]

    def __init__(out self):
        self.cuts = List[Int]()
        self.events = List[Tuple[Int, Int, Int]]()
        self.active = List[Tuple[Int, Int]]()

    def clear_bounded(mut self, cap_limit: Int):
        _clear_vec_bounded(self.cuts, cap_limit)
        _clear_vec_bounded(self.events, cap_limit)
        _clear_vec_bounded(self.active, cap_limit)

    def heap_bytes(self) -> Int:
        return (
            self.cuts.capacity() * size_of[Int]()
            + self.events.capacity() * size_of[Tuple[Int, Int, Int]]()
            + self.active.capacity() * size_of[Tuple[Int, Int]]()
        )

    def total_capacity(self) -> Int:
        return self.cuts.capacity() + self.events.capacity() + self.active.capacity()


comptime INLINE_FEATURES_CAP: Int = 6
comptime EMPTY_FEATURE: Feature = Feature.new(ByteTag(0, 0, 0, 0), UInt16(0))


struct InlineFeatures(Movable):
    """Six inline OpenType features, with a heap list only after that tier spills."""

    var inline: Array[Feature, INLINE_FEATURES_CAP]
    var inline_len: Int
    var spilled: Bool
    var heap_values: List[Feature]

    def __init__(out self):
        self.inline = [EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE]
        self.inline_len = 0
        self.spilled = False
        self.heap_values = List[Feature]()

    @staticmethod
    def from_slice(values: Span[Feature, _]) -> InlineFeatures:
        var out = InlineFeatures()
        out.extend_from_slice(values)
        return out^

    @staticmethod
    def from_slice_with_ligatures(values: Span[Feature, _], reenable: Bool) -> InlineFeatures:
        var out = InlineFeatures()
        if reenable:
            if not _has_feature_tag(values, LIGATURES_ON[0].tag):
                out.push(LIGATURES_ON[0])
            if not _has_feature_tag(values, LIGATURES_ON[1].tag):
                out.push(LIGATURES_ON[1])
        out.extend_from_slice(values)
        return out^

    def _set_inline(mut self, index: Int, value: Feature):
        var current = self.inline.copy()
        match index:
            case 0:
                self.inline = [value, current[1], current[2], current[3], current[4], current[5]]
            case 1:
                self.inline = [current[0], value, current[2], current[3], current[4], current[5]]
            case 2:
                self.inline = [current[0], current[1], value, current[3], current[4], current[5]]
            case 3:
                self.inline = [current[0], current[1], current[2], value, current[4], current[5]]
            case 4:
                self.inline = [current[0], current[1], current[2], current[3], value, current[5]]
            case _:
                self.inline = [current[0], current[1], current[2], current[3], current[4], value]

    def push(mut self, value: Feature):
        if self.spilled:
            self.heap_values.append(value)
        elif self.inline_len < INLINE_FEATURES_CAP:
            self._set_inline(self.inline_len, value)
            self.inline_len += 1
        else:
            var values = List[Feature](capacity=INLINE_FEATURES_CAP + 1)
            for i in range(self.inline_len):
                values.append(self.inline[i])
            values.append(value)
            self.heap_values = values^
            self.spilled = True

    def extend_from_slice(mut self, values: Span[Feature, _]):
        for value in values:
            self.push(value)

    def len(self) -> Int:
        return len(self.heap_values) if self.spilled else self.inline_len

    def is_empty(self) -> Bool:
        return self.len() == 0

    def is_heap(self) -> Bool:
        return self.spilled

    def as_slice(ref self) -> Span[Feature, origin_of(self)]:
        var data = Pointer[Feature, origin_of(self)](
            unsafe_from_address=Int(
                self.heap_values.unsafe_ptr() if self.spilled else self.inline.unsafe_ptr()
            )
        )
        return Span(unsafe_ptr=data, length=self.len())

    def as_list(self) -> List[Feature]:
        var out = List[Feature](capacity=self.len())
        for value in self.as_slice():
            out.append(value)
        return out^

    def heap_bytes(self) -> Int:
        return self.heap_values.capacity() * size_of[Feature]() if self.spilled else 0


def _has_feature_tag(values: Span[Feature, _], tag: ByteTag) -> Bool:
    for value in values:
        if value.tag == tag:
            return True
    return False


struct ResolvedDefaultFeatures(Movable):
    """Borrowed, inline, or heap default feature list."""

    var kind: Int
    var borrowed_address: Int
    var borrowed_len: Int
    var inline: Array[Feature, INLINE_FEATURES_CAP]
    var inline_len: Int
    var heap_values: List[Feature]

    def __init__(out self):
        self.kind = 0
        self.borrowed_address = 0
        self.borrowed_len = 0
        self.inline = [EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE, EMPTY_FEATURE]
        self.inline_len = 0
        self.heap_values = List[Feature]()

    @staticmethod
    def borrowed(values: List[Feature]) -> ResolvedDefaultFeatures:
        var out = ResolvedDefaultFeatures()
        if len(values) > 0:
            out.kind = 1
            out.borrowed_address = Int(values.unsafe_ptr())
            out.borrowed_len = len(values)
        return out^

    @staticmethod
    def from_inline(values: InlineFeatures) -> ResolvedDefaultFeatures:
        var out = ResolvedDefaultFeatures()
        if values.is_heap():
            out.kind = 3
            out.heap_values = values.as_list()
        elif not values.is_empty():
            out.kind = 2
            out.inline_len = values.len()
            for i in range(out.inline_len):
                out.inline[i] = values.as_slice()[i]
        return out^

    @staticmethod
    def from_heap(values: List[Feature]) -> ResolvedDefaultFeatures:
        var out = ResolvedDefaultFeatures()
        if len(values) > 0:
            out.kind = 3
            out.heap_values = values.copy()
        return out^

    def as_slice(ref self) -> Span[Feature, origin_of(self)]:
        if self.kind == 1:
            var data = Pointer[Feature, origin_of(self)](
                unsafe_from_address=self.borrowed_address
            )
            return Span(unsafe_ptr=data, length=self.borrowed_len)
        if self.kind == 2:
            var data = Pointer[Feature, origin_of(self)](
                unsafe_from_address=Int(self.inline.unsafe_ptr())
            )
            return Span(unsafe_ptr=data, length=self.inline_len)
        if self.kind == 3:
            var data = Pointer[Feature, origin_of(self)](
                unsafe_from_address=Int(self.heap_values.unsafe_ptr())
            )
            return Span(unsafe_ptr=data, length=len(self.heap_values))
        var data = Pointer[Feature, origin_of(self)](
            unsafe_from_address=Int(self.inline.unsafe_ptr())
        )
        return Span(unsafe_ptr=data, length=0)

    def into_list(self) -> List[Feature]:
        var out = List[Feature](capacity=len(self.as_slice()))
        for value in self.as_slice():
            out.append(value)
        return out^


def resolve_default_features(
    mono_style: Bool,
    reenable_ligatures: Bool,
    has_explicit_or_stripped: Bool,
    features: List[Feature],
    explicit_trak: Optional[Bool],
    ligated_features: Optional[List[Feature]],
    unligated: List[Feature],
    predicted_family_defaults: Optional[List[Tuple[ByteTag, UInt16]]],
) -> ResolvedDefaultFeatures:
    """Resolve paragraph defaults, borrowing unchanged inputs and inlining short additions."""
    var has_defaults = Bool(predicted_family_defaults)
    if has_defaults and len(predicted_family_defaults.value()) == 0:
        has_defaults = False
    if not has_defaults:
        if mono_style:
            return ResolvedDefaultFeatures.borrowed(unligated)
        if reenable_ligatures:
            if ligated_features:
                return ResolvedDefaultFeatures.borrowed(ligated_features.value())
            var out = InlineFeatures.from_slice_with_ligatures(features, True)
            return ResolvedDefaultFeatures.from_inline(out)
        if has_explicit_or_stripped:
            return ResolvedDefaultFeatures.borrowed(features)
        return ResolvedDefaultFeatures()

    var family = List[Feature](capacity=len(predicted_family_defaults.value()))
    for entry in predicted_family_defaults.value():
        family.append(Feature.new(entry[0], entry[1]))
    var mono_off = List[Feature]()
    if mono_style:
        mono_off.append(LIGATURES_OFF[0])
        mono_off.append(LIGATURES_OFF[1])
        mono_off.append(LIGATURES_OFF[2])
        mono_off.append(LIGATURES_OFF[3])
    var maybe_mono_off = Optional[List[Feature]]()
    if mono_style:
        maybe_mono_off = Optional[List[Feature]](mono_off^)
    var merged = merge_family_features(family, features, explicit_trak, maybe_mono_off, List[Feature]())
    if not mono_style and reenable_ligatures:
        var merged_span = Span[Feature](unsafe_ptr=Pointer[Feature, MutUntrackedOrigin](unsafe_from_address=Int(merged.unsafe_ptr())), length=len(merged))
        var has_all = _has_feature_tag(merged_span, LIGATURES_ON[0].tag) and _has_feature_tag(merged_span, LIGATURES_ON[1].tag)
        if not has_all:
            var out = InlineFeatures.from_slice_with_ligatures(merged, True)
            return ResolvedDefaultFeatures.from_inline(out)
    return ResolvedDefaultFeatures.from_heap(merged)


struct ResolvedVariations(Movable):
    """Single-axis inline storage with a list only for multiple variation axes."""

    var kind: Int
    var single: Array[Variation, 1]
    var many: List[Variation]

    def __init__(out self):
        self.kind = 0
        self.single = [Variation.new(ByteTag(0, 0, 0, 0), 0.0)]
        self.many = List[Variation]()

    @staticmethod
    def from_slice(values: Span[Variation, _]) -> ResolvedVariations:
        var out = ResolvedVariations()
        if len(values) == 1:
            out.kind = 1
            out.single[0] = values[0]
        elif len(values) > 1:
            out.kind = 2
            out.many = List[Variation](capacity=len(values))
            for value in values:
                out.many.append(value)
        return out^

    @staticmethod
    def from_list(values: List[Variation]) -> ResolvedVariations:
        var out = ResolvedVariations()
        if len(values) == 1:
            out.kind = 1
            out.single[0] = values[0]
        elif len(values) > 1:
            out.kind = 2
            out.many = values.copy()
        return out^

    def len(self) -> Int:
        if self.kind == 0:
            return 0
        if self.kind == 1:
            return 1
        return len(self.many)

    def as_slice(ref self) -> Span[Variation, origin_of(self)]:
        if self.kind == 2:
            var data = Pointer[Variation, origin_of(self)](
                unsafe_from_address=Int(self.many.unsafe_ptr())
            )
            return Span(unsafe_ptr=data, length=len(self.many))
        var data = Pointer[Variation, origin_of(self)](
            unsafe_from_address=Int(self.single.unsafe_ptr())
        )
        return Span(unsafe_ptr=data, length=self.len())

    def heap_bytes(self) -> Int:
        return self.many.capacity() * size_of[Variation]() if self.kind == 2 else 0


def resolve_engine_variations(
    style: TextStyle, size: Float32, axes: Span[Variation, _]
) -> ResolvedVariations:
    """Resolve text-style and hidden axes into compact engine variation storage."""
    var resolved = resolve_variations(style, size, axes)
    if resolved[0]:
        var out = ResolvedVariations()
        out.kind = 1
        out.single[0] = resolved[0].value()
        return out^
    return ResolvedVariations.from_list(resolved[1])


comptime MAX_LAYOUT_SPAN_ID: UInt32 = 0x001F_FFFF


def _variations_equal(values: List[Variation], base: Span[Variation, _]) -> Bool:
    if len(values) != len(base):
        return False
    for i in range(len(values)):
        if values[i].tag != base[i].tag or values[i].value.to_bits() != base[i].value.to_bits():
            return False
    return True


def _copy_variations(values: Span[Variation, _]) -> List[Variation]:
    var out = List[Variation](capacity=len(values))
    for value in values:
        out.append(value)
    return out^


def push_span_props(
    mut arena: SpanArena,
    fonts: FontCollection,
    aliases: FamilyAliases,
    text: String,
    spans: Span[TextSpan, _],
    style: TextStyle,
    scale: Float32,
    line_height_mode: LineHeightMode,
    rel_ratio: Float32,
    mono_stack_idx: Optional[Int],
    mono_feats_idx: Optional[Int],
    base_axes: Span[Variation, _],
    base_spacing: Float32,
    mono_style: Bool,
    corrected: Bool,
    scratch: ShapeScratch,
):
    """Map element, span, and resolved style values into ordered property overlays."""
    var text_len = text.byte_length()
    var layout_span: UInt32 = 0
    var auto_optical_size = False
    match style.optical_size:
        case OpticalSize.Auto():
            auto_optical_size = True
        case _:
            pass
    for index in range(len(spans)):
        var span = spans[index].copy()
        if not (span.start < span.end and span.affects_shaping()):
            continue
        if layout_span < MAX_LAYOUT_SPAN_ID:
            layout_span += 1
        var start = min(Int(span.start), text_len)
        var end = min(Int(span.end), text_len)
        if start >= end:
            continue
        var bounds = (start, end)
        arena.push(bounds, Prop.SpanId(layout_span))
        if span.mono:
            if mono_stack_idx:
                arena.push(bounds, Prop.Families(mono_stack_idx.value()))
            if mono_feats_idx:
                arena.push(bounds, Prop.Features(mono_feats_idx.value()))
        if span.weight:
            arena.push(bounds, Prop.Weight(FontWeight.new(span.weight.value())))
        if span.italic:
            arena.push(bounds, Prop.FontStyle(FontStyle.Italic()))
        if span.size:
            var span_size = span.size.value()
            arena.push(bounds, Prop.FontSize(span_size * scale))
            if line_height_mode == LineHeightMode.Relative:
                arena.push(bounds, Prop.LineHeight(LineHeight.FontSizeRelative(rel_ratio)))
        var resized = Bool(span.size) and auto_optical_size
        var axes = _copy_variations(base_axes)
        if index < len(scratch.span_axes) and scratch.span_axes[index]:
            axes = scratch.span_axes[index].value().copy()
        if resized or not _variations_equal(axes, base_axes):
            var span_size = style.size
            if span.size:
                span_size = span.size.value()
            var vars = resolve_engine_variations(style, span_size, axes)
            var variation_index = arena.intern_variations(vars^)
            arena.push(bounds, Prop.Variations(variation_index))
        if index < len(scratch.span_spacing) and scratch.span_spacing[index]:
            var spacing = scratch.span_spacing[index].value()[0]
            if spacing != base_spacing:
                arena.push(bounds, Prop.LetterSpacing(spacing * scale))

    for index in range(len(scratch.resolved_styles.families)):
        var bounds = scratch.resolved_styles.families[index][0]
        var style_stack = scratch.resolved_styles.families[index][1].copy()
        var primary_len = style_stack.explicit_len()
        if index < len(scratch.resolved_styles.family_primary_lens):
            primary_len = scratch.resolved_styles.family_primary_lens[index]
        var resolved = resolve_family_stack_split(fonts, aliases, style_stack.as_slice(), primary_len)
        var family_index = arena.intern_families(resolved^)
        arena.push(bounds, Prop.Families(family_index))
    var reenable = not mono_style and style.tracking == 0.0 and corrected
    for index in range(len(scratch.resolved_styles.features)):
        var bounds = scratch.resolved_styles.features[index][0]
        var values = scratch.resolved_styles.features[index][1].copy()
        var features = InlineFeatures.from_slice_with_ligatures(values, reenable)
        var feature_index = arena.intern_features(features^)
        arena.push(bounds, Prop.Features(feature_index))
    for index in range(len(scratch.resolved_styles.locales)):
        var entry = scratch.resolved_styles.locales[index]
        arena.push(entry[0], Prop.Locale(Optional[Language](entry[1])))


union Prop(Copyable):
    case SpanId(UInt32)
    case Families(Int)
    case FontSize(Float32)
    case Weight(FontWeight)
    case Width(FontWidth)
    case FontStyle(FontStyle)
    case LineHeight(LineHeight)
    case VerticalAlign(VerticalAlign)
    case LetterSpacing(Float32)
    case WordSpacing(Float32)
    case MonoShiftPx(Float32)
    case SynthBold(Bool)
    case Locale(Optional[Language])
    case Features(Int)
    case Variations(Int)
    case TextWrap(Bool)


def _prop_kind(prop: Prop) -> Int:
    match prop:
        case Prop.SpanId(_):
            return 0
        case Prop.Families(_):
            return 1
        case Prop.FontSize(_):
            return 2
        case Prop.Weight(_):
            return 3
        case Prop.FontStyle(_):
            return 4
        case Prop.LineHeight(_):
            return 5
        case Prop.VerticalAlign(_):
            return 6
        case Prop.LetterSpacing(_):
            return 7
        case Prop.WordSpacing(_):
            return 8
        case Prop.MonoShiftPx(_):
            return 9
        case Prop.SynthBold(_):
            return 10
        case Prop.Locale(_):
            return 11
        case Prop.Features(_):
            return 12
        case Prop.Variations(_):
            return 13
        case Prop.TextWrap(_):
            return 14
        case Prop.Width(_):
            return 15


struct SpanArena(Movable):
    """Interned family, feature, variation values and ordered property overlays."""

    var families: List[EngineFamilyStack]
    var features: List[InlineFeatures]
    var variations: List[ResolvedVariations]
    var props: List[Tuple[Tuple[Int, Int], Prop]]

    def __init__(out self):
        self.families = List[EngineFamilyStack]()
        self.features = List[InlineFeatures]()
        self.variations = List[ResolvedVariations]()
        self.props = List[Tuple[Tuple[Int, Int], Prop]]()

    def clear(mut self):
        self.families.clear()
        self.features.clear()
        self.variations.clear()
        self.props.clear()

    def clear_bounded(mut self, cap_limit: Int):
        _clear_vec_bounded(self.families, cap_limit)
        _clear_vec_bounded(self.features, cap_limit)
        _clear_vec_bounded(self.variations, cap_limit)
        _clear_vec_bounded(self.props, cap_limit)

    def heap_bytes(self) -> Int:
        var total = self.families.capacity() * size_of[EngineFamilyStack]()
        total += self.features.capacity() * size_of[InlineFeatures]()
        total += self.variations.capacity() * size_of[ResolvedVariations]()
        total += self.props.capacity() * size_of[Tuple[Tuple[Int, Int], Prop]]()
        for i in range(len(self.families)):
            total += self.families[i].items.capacity() * size_of[FamilyId]()
        for i in range(len(self.features)):
            total += self.features[i].heap_bytes()
        for i in range(len(self.variations)):
            total += self.variations[i].heap_bytes()
        return total

    def total_capacity(self) -> Int:
        return self.families.capacity() + self.features.capacity() + self.variations.capacity() + self.props.capacity()

    def intern_families(mut self, var stack: EngineFamilyStack) -> Int:
        var index = len(self.families)
        self.families.append(stack^)
        return index

    def intern_features(mut self, var features: InlineFeatures) -> Int:
        var index = len(self.features)
        self.features.append(features^)
        return index

    def intern_variations(mut self, var variations: ResolvedVariations) -> Int:
        var index = len(self.variations)
        self.variations.append(variations^)
        return index

    def push(mut self, range: Tuple[Int, Int], prop: Prop):
        if range[0] < range[1]:
            self.props.append((range, prop.copy()))

    def compose(self, text: String, default_span: SpanInput) -> List[SpanInput]:
        var scratch = ComposeScratch()
        return self.compose_with_scratch(text, default_span, scratch)

    def compose_with_scratch(
        self, text: String, default_span: SpanInput, mut scratch: ComposeScratch
    ) -> List[SpanInput]:
        scratch.cuts.clear()
        scratch.events.clear()
        scratch.active.clear()
        var text_len = text.byte_length()
        if len(self.props) == 0 or text_len == 0:
            return List[SpanInput]()
        var bytes = text.as_bytes()
        for index in range(len(self.props)):
            var range = self.props[index][0]
            var start = _snap_boundary(bytes, min(range[0], text_len))
            var end = _snap_boundary(bytes, min(range[1], text_len))
            if start < end:
                scratch.events.append((start, end, index))
        if len(scratch.events) == 0:
            return List[SpanInput]()
        _sort_events(scratch.events)
        scratch.cuts.append(0)
        for event in scratch.events:
            scratch.cuts.append(event[0])
            scratch.cuts.append(event[1])
        scratch.cuts.append(text_len)
        _sort_ints(scratch.cuts)
        var unique = List[Int]()
        for cut in scratch.cuts:
            if len(unique) == 0 or unique[len(unique) - 1] != cut:
                unique.append(cut)
        scratch.cuts = unique^

        if len(scratch.events) > 32:
            return self._compose_heap(scratch.events, scratch.cuts, default_span)

        var out = List[SpanInput]()
        for i in range(max(len(scratch.cuts) - 1, 0)):
            var start = scratch.cuts[i]
            var end = scratch.cuts[i + 1]
            if start >= end:
                continue
            var cur = default_span.copy()
            cur.range = SpanRange(start, end)
            var family = -1
            var covered = False
            for event in scratch.events:
                if event[0] <= start and event[1] >= end:
                    _apply_prop(self, event[2], cur, family)
                    covered = True
            if covered:
                _push_or_merge(self, out, cur, family, default_span)
        return out^

    def _compose_heap(
        self,
        events: List[Tuple[Int, Int, Int]],
        cuts: List[Int],
        default_span: SpanInput,
    ) -> List[SpanInput]:
        var heaps = PropHeaps()
        var event_cursor = 0
        var out = List[SpanInput]()
        for cut_index in range(max(len(cuts) - 1, 0)):
            var start = cuts[cut_index]
            var end = cuts[cut_index + 1]
            if start >= end:
                continue
            while event_cursor < len(events) and events[event_cursor][0] <= start:
                var event = events[event_cursor]
                event_cursor += 1
                if event[1] > start:
                    heaps.push(_prop_kind(self.props[event[2]][1]), (event[2], event[1]))
            var current = default_span.copy()
            current.range = SpanRange(start, end)
            var family = -1
            var covered = False
            for kind in range(16):
                var latest = heaps.latest_active(kind, start)
                if latest:
                    _apply_prop(self, latest.value(), current, family)
                    covered = True
            if covered:
                _push_or_merge(self, out, current, family, default_span)
        return out^


def _sort_ints(mut values: List[Int]):
    for i in range(1, len(values)):
        var value = values[i]
        var at = i
        while at > 0 and values[at - 1] > value:
            values[at] = values[at - 1]
            at -= 1
        values[at] = value


def _sort_events(mut values: List[Tuple[Int, Int, Int]]):
    for i in range(1, len(values)):
        var value = values[i]
        var at = i
        while at > 0 and (values[at - 1][0] > value[0] or (values[at - 1][0] == value[0] and values[at - 1][2] > value[2])):
            values[at] = values[at - 1]
            at -= 1
        values[at] = value


def _snap_boundary(bytes: Span[UInt8, _], at: Int) -> Int:
    var position = max(min(at, len(bytes)), 0)
    while position > 0 and position < len(bytes) and (bytes[position] & 0xC0) == 0x80:
        position -= 1
    return position


def _apply_prop(self: SpanArena, index: Int, mut current: SpanInput, mut family: Int):
    match self.props[index][1]:
        case Prop.SpanId(value):
            current.span_id = value
        case Prop.Families(value):
            family = value
        case Prop.FontSize(value):
            current.font_size = value
        case Prop.Weight(value):
            current.weight = value
        case Prop.Width(value):
            current.width = value
        case Prop.FontStyle(value):
            current.font_style = value
        case Prop.LineHeight(value):
            current.line_height = value.copy()
        case Prop.VerticalAlign(value):
            current.vertical_align = value
        case Prop.LetterSpacing(value):
            current.letter_spacing = value
        case Prop.WordSpacing(value):
            current.word_spacing = value
        case Prop.MonoShiftPx(value):
            current.mono_shift_px = value
        case Prop.SynthBold(value):
            current.synth_bold = value
        case Prop.Locale(value):
            current.locale = value
        case Prop.Features(value):
            current.features = self.features[value].as_list()
        case Prop.Variations(value):
            current.variations = _variations_as_list(self.variations[value])
        case Prop.TextWrap(value):
            current.text_wrap = value


def _variations_as_list(values: ResolvedVariations) -> List[Variation]:
    var out = List[Variation](capacity=values.len())
    for value in values.as_slice():
        out.append(value)
    return out^


def _same_line_height(a: LineHeight, b: LineHeight) -> Bool:
    match a:
        case LineHeight.FontSizeRelative(value):
            match b:
                case LineHeight.FontSizeRelative(other):
                    return value.to_bits() == other.to_bits()
                case _:
                    return False
        case LineHeight.Absolute(value):
            match b:
                case LineHeight.Absolute(other):
                    return value.to_bits() == other.to_bits()
                case _:
                    return False
        case LineHeight.MetricsRelative(value):
            match b:
                case LineHeight.MetricsRelative(other):
                    return value.to_bits() == other.to_bits()
                case _:
                    return False


def _same_vertical_align(a: VerticalAlign, b: VerticalAlign) -> Bool:
    if a.alignment != b.alignment:
        return False
    match a.shift:
        case BaselineShift.Zero():
            match b.shift:
                case BaselineShift.Zero():
                    return True
                case _:
                    return False
        case BaselineShift.Length(value):
            match b.shift:
                case BaselineShift.Length(other):
                    return value.to_bits() == other.to_bits()
                case _:
                    return False
        case BaselineShift.Sub():
            match b.shift:
                case BaselineShift.Sub():
                    return True
                case _:
                    return False
        case BaselineShift.Super():
            match b.shift:
                case BaselineShift.Super():
                    return True
                case _:
                    return False
        case BaselineShift.Top():
            match b.shift:
                case BaselineShift.Top():
                    return True
                case _:
                    return False
        case BaselineShift.Bottom():
            match b.shift:
                case BaselineShift.Bottom():
                    return True
                case _:
                    return False


def _same_shaping(a: SpanInput, b: SpanInput) -> Bool:
    if (
        a.font_size.to_bits() != b.font_size.to_bits()
        or a.locale != b.locale
        or a.letter_spacing.to_bits() != b.letter_spacing.to_bits()
        or a.word_spacing.to_bits() != b.word_spacing.to_bits()
        or a.mono_shift_px.to_bits() != b.mono_shift_px.to_bits()
        or a.synth_bold != b.synth_bold
        or len(a.features) != len(b.features)
        or len(a.variations) != len(b.variations)
    ):
        return False
    for i in range(len(a.features)):
        if a.features[i].tag != b.features[i].tag or a.features[i].value != b.features[i].value:
            return False
    for i in range(len(a.variations)):
        if a.variations[i].tag != b.variations[i].tag or a.variations[i].value.to_bits() != b.variations[i].value.to_bits():
            return False
    return True


def _same_span_fields(a: SpanInput, b: SpanInput, family: EngineFamilyStack) -> Bool:
    return (
        a.span_id == b.span_id
        and a.width == b.width
        and a.font_style == b.font_style
        and a.weight == b.weight
        and a.families.equals(family)
        and _same_shaping(a, b)
        and _same_line_height(a.line_height, b.line_height)
        and _same_vertical_align(a.vertical_align, b.vertical_align)
        and a.text_wrap == b.text_wrap
        and a.overflow_wrap == b.overflow_wrap
        and a.preserve_whitespace == b.preserve_whitespace
    )


def push_inline_boxes(mut arena: SpanArena, scratch: ShapeScratch, mut out: List[InlineBox]) raises:
    """Build the sorted engine boxes and hidden pill overrides from reusable shape extras."""
    out.clear()
    for p in scratch.pills:
        if p.stands:
            arena.push(p.range, Prop.FontSize(HIDDEN_SIZE))
            arena.push(p.range, Prop.LineHeight(LineHeight.Absolute(0.0)))
            arena.push(p.range, Prop.LetterSpacing(0.0))
            arena.push(p.range, Prop.WordSpacing(0.0))
        var bare_bit = PILL_BARE if p.bare_icon else UInt64(0)
        var glue = not p.bare_icon and not Bool(p.stands)
        for side in range(2):
            var index = p.range[0] if side == 0 else p.range[1]
            var width = p.lead if side == 0 else p.trail
            var height = Float32(0.0)
            var baseline = Optional[Float32]()
            if side == 0 and p.stands:
                height = p.stands.value()[0]
                baseline = Optional[Float32](p.stands.value()[1])
            out.append(InlineBox(
                PILL_BOX | bare_bit | (UInt64(p.idx) << 1) | UInt64(side),
                index,
                width,
                height,
                baseline,
                InlineBoxKind.InFlow,
                VerticalAlign.default(),
                glue and side == 1,
                glue and side == 0,
                False,
            ))
    for entry in scratch.padded_boxes:
        var idx = entry[0]
        var bounds = entry[1]
        for side in range(2):
            var index = bounds[0] if side == 0 else bounds[1]
            var width = entry[2] if side == 0 else entry[3]
            if width == 0:
                continue
            out.append(InlineBox(
                SPAN_BOX | (UInt64(idx) << 1) | UInt64(side),
                index,
                Float32(width),
                0.0,
                None,
                InlineBoxKind.InFlow,
                VerticalAlign.default(),
                False,
                False,
                False,
            ))
    for box in scratch.placed_boxes:
        out.append(box)
    var keys = List[UInt64](capacity=len(out))
    for box in out:
        keys.append(UInt64(box.index))
    sort_by_u64_key_stable(out, keys)


def _push_or_merge(
    arena: SpanArena, mut out: List[SpanInput], mut current: SpanInput,
    family: Int, default_span: SpanInput,
):
    var selected = default_span.families.copy()
    if family >= 0:
        selected = arena.families[family].copy()
    if len(out) > 0:
        var previous = out[len(out) - 1].copy()
        if previous.range.end == current.range.start and _same_span_fields(previous, current, selected):
            previous.range.end = current.range.end
            out[len(out) - 1] = previous^
            current = default_span.copy()
            return
    current.families = selected^
    out.append(current.copy())


def _push_resolved_family(
    fonts: FontCollection,
    aliases: FamilyAliases,
    family: FontFamilyName,
    mut out: EngineFamilyStack,
):
    match family:
        case FontFamilyName.Named(name):
            var resolved = aliases.resolve_name(fonts, name)
            var id = fonts.family_id(resolved)
            if id:
                _push_unique(out, id.value())
        case FontFamilyName.Generic(generic):
            var ids = fonts.generics[generic.index()].copy()
            for id in ids:
                _push_unique(out, id)


def _push_unique(mut out: EngineFamilyStack, id: FamilyId):
    for present in out.as_slice():
        if present.raw == id.raw:
            return
    out.push(id)


def resolve_family_stack_split(
    fonts: FontCollection,
    aliases: FamilyAliases,
    stack: Span[FontFamilyName, _],
    primary_len: Int,
) -> EngineFamilyStack:
    """Resolve a raw CSS stack while marking only its leading primary families explicit."""
    var split = min(primary_len, len(stack))
    var out = EngineFamilyStack()
    for i in range(split):
        _push_resolved_family(fonts, aliases, stack[i], out)
    var explicit = out.len()
    for i in range(split, len(stack)):
        _push_resolved_family(fonts, aliases, stack[i], out)
    out.set_explicit_len(explicit)
    return out.into_shared()
