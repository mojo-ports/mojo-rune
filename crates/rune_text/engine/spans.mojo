# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/spans.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-span vertical metrics and line-breaking flags stored on shaped paragraphs."""

from std.collections import List
from rune_text.engine.family_stack import FamilyStack
from rune_text_types.engine_types import Feature, LineHeight, Variation, VerticalAlign
from rune_text_types.tt_locale import Attributes, FontStyle, FontWeight, FontWidth, Language


@fieldwise_init
struct SpanStyleMetrics(Copyable, ImplicitlyCopyable):
    var ascent: Float32
    var descent: Float32
    var over: Float32
    var under: Float32
    var baseline_offset: Float32
    var letter_spacing: Float32
    var word_spacing: Float32

    @staticmethod
    def default() -> SpanStyleMetrics:
        return SpanStyleMetrics(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)


comptime SPAN_FLAG_TEXT_WRAP: UInt8 = 1
comptime SPAN_FLAG_OVERFLOW_WRAP: UInt8 = 2
comptime SPAN_FLAG_PRESERVE_WS: UInt8 = 4
comptime SPAN_FLAG_VA_TOP: UInt8 = 8
comptime SPAN_FLAG_VA_BOTTOM: UInt8 = 16


@fieldwise_init
struct SpanRange(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int


@fieldwise_init
struct SpanInput(Movable):
    """Owned styled span input; feature and variation lists are copied with the style."""

    var range: SpanRange
    var span_id: UInt32
    var families: FamilyStack
    var font_size: Float32
    var weight: FontWeight
    var width: FontWidth
    var font_style: FontStyle
    var line_height: LineHeight
    var vertical_align: VerticalAlign
    var letter_spacing: Float32
    var word_spacing: Float32
    var mono_shift_px: Float32
    var synth_bold: Bool
    var locale: Optional[Language]
    var features: List[Feature]
    var variations: List[Variation]
    var text_wrap: Bool
    var overflow_wrap: Bool
    var preserve_whitespace: Bool

    @staticmethod
    def plain(var families: FamilyStack, font_size: Float32) -> SpanInput:
        var features = List[Feature]()
        var variations = List[Variation]()
        return SpanInput(
            SpanRange(0, 0x7FFFFFFFFFFFFFFF),
            0,
            families^,
            font_size,
            FontWeight.NORMAL(),
            FontWidth.NORMAL(),
            FontStyle.Normal(),
            LineHeight.default(),
            VerticalAlign.default(),
            0.0,
            0.0,
            0.0,
            False,
            None,
            features^,
            variations^,
            True,
            False,
            True,
        )

    def copy(self) -> SpanInput:
        return SpanInput(
            self.range,
            self.span_id,
            self.families.copy(),
            self.font_size,
            self.weight,
            self.width,
            self.font_style,
            self.line_height.copy(),
            self.vertical_align,
            self.letter_spacing,
            self.word_spacing,
            self.mono_shift_px,
            self.synth_bold,
            self.locale,
            self.features.copy(),
            self.variations.copy(),
            self.text_wrap,
            self.overflow_wrap,
            self.preserve_whitespace,
        )

    def attributes(self) -> Attributes:
        return Attributes.new(self.width, self.font_style, self.weight)

    def same_shaping_as(self, other: SpanInput) -> Bool:
        if (
            self.font_size.to_bits() != other.font_size.to_bits()
            or self.locale != other.locale
            or self.letter_spacing.to_bits() != other.letter_spacing.to_bits()
            or self.word_spacing.to_bits() != other.word_spacing.to_bits()
            or self.mono_shift_px.to_bits() != other.mono_shift_px.to_bits()
            or self.synth_bold != other.synth_bold
            or len(self.features) != len(other.features)
            or len(self.variations) != len(other.variations)
        ):
            return False
        for i in range(len(self.features)):
            if self.features[i] != other.features[i]:
                return False
        for i in range(len(self.variations)):
            if self.variations[i] != other.variations[i]:
                return False
        return True

    def same_font_query_as(self, other: SpanInput) -> Bool:
        return (
            self.width == other.width
            and self.font_style == other.font_style
            and self.weight == other.weight
            and self.families.equals(other.families)
        )


@fieldwise_init
struct StyleRun(Copyable, ImplicitlyCopyable):
    var byte_start: Int
    var byte_end: Int
    var char_start: Int
    var char_end: Int
    var style_index: UInt32
    var span_id: UInt32


struct SpanScratch(Movable):
    var boundaries: List[Int]
    var events: List[Tuple[Int, Int, UInt32]]
    var active: List[Tuple[UInt32, Int]]
    var char_style_indices: List[UInt32]
    var style_runs: List[StyleRun]
    var char_offsets: List[Int]

    def __init__(out self):
        self.boundaries = List[Int]()
        self.events = List[Tuple[Int, Int, UInt32]]()
        self.active = List[Tuple[UInt32, Int]]()
        self.char_style_indices = List[UInt32]()
        self.style_runs = List[StyleRun]()
        self.char_offsets = List[Int]()

    def clear_and_shrink(mut self):
        self.boundaries = List[Int]()
        self.events = List[Tuple[Int, Int, UInt32]]()
        self.active = List[Tuple[UInt32, Int]]()
        self.char_style_indices = List[UInt32]()
        self.style_runs = List[StyleRun]()
        self.char_offsets = List[Int]()

    def total_capacity(self) -> Int:
        return (
            self.boundaries.capacity()
            + self.events.capacity()
            + self.active.capacity()
            + self.char_style_indices.capacity()
            + self.style_runs.capacity()
            + self.char_offsets.capacity()
        )


@fieldwise_init
struct FlattenedSpans(Movable):
    var styles: List[SpanInput]
    var runs: List[StyleRun]
    var char_style_indices: List[UInt32]
    var has_multiple_styles: Bool

    def char_style_index(self, char_idx: Int) -> UInt32:
        if len(self.char_style_indices) == 0:
            return 0
        return self.char_style_indices[char_idx]


def _utf8_offsets(text: String, mut offsets: List[Int]):
    offsets.clear()
    offsets.append(0)
    var bytes = text.as_bytes()
    var at = 0
    while at < len(bytes):
        var lead = bytes[at]
        if lead < 0x80:
            at += 1
        elif lead < 0xE0:
            at += 2
        elif lead < 0xF0:
            at += 3
        else:
            at += 4
        offsets.append(at)


def _snap_byte(offsets: List[Int], byte_index: Int) -> Int:
    var snapped = 0
    for boundary in offsets:
        if boundary > byte_index:
            break
        snapped = boundary
    return snapped


def _char_index(offsets: List[Int], byte_index: Int) -> Int:
    for i in range(len(offsets)):
        if offsets[i] == byte_index:
            return i
    return max(0, len(offsets) - 1)


def _sort_boundaries(mut values: List[Int]):
    for i in range(1, len(values)):
        var value = values[i]
        var at = i
        while at > 0 and values[at - 1] > value:
            values[at] = values[at - 1]
            at -= 1
        values[at] = value


def flatten_spans(
    text: String,
    default_span: SpanInput,
    override_spans: List[SpanInput],
    mut scratch: SpanScratch,
) -> FlattenedSpans:
    """Flattens span overrides with last-writer-wins semantics on overlaps."""
    var text_len = text.byte_length()
    _utf8_offsets(text, scratch.char_offsets)
    var char_count = len(scratch.char_offsets) - 1
    scratch.boundaries.clear()
    scratch.events.clear()
    scratch.active.clear()
    scratch.char_style_indices.clear()
    scratch.style_runs.clear()
    scratch.boundaries.append(0)
    scratch.boundaries.append(text_len)
    for i in range(len(override_spans)):
        var start = max(0, min(override_spans[i].range.start, text_len))
        var end = max(0, min(override_spans[i].range.end, text_len))
        start = _snap_byte(scratch.char_offsets, start)
        end = _snap_byte(scratch.char_offsets, end)
        if start < end:
            scratch.boundaries.append(start)
            scratch.boundaries.append(end)
            scratch.events.append((start, end, UInt32(i + 1)))
    if len(scratch.events) == 0:
        var styles = List[SpanInput]()
        styles.append(default_span.copy())
        var runs = List[StyleRun]()
        if text_len > 0:
            runs.append(StyleRun(0, text_len, 0, char_count, 0, default_span.span_id))
        return FlattenedSpans(styles^, runs^, List[UInt32](), False)
    _sort_boundaries(scratch.boundaries)
    var unique_count = 0
    for i in range(len(scratch.boundaries)):
        var value = scratch.boundaries[i]
        if unique_count == 0 or scratch.boundaries[unique_count - 1] != value:
            scratch.boundaries[unique_count] = value
            unique_count += 1

    for i in range(max(unique_count - 1, 0)):
        var start = scratch.boundaries[i]
        var end = scratch.boundaries[i + 1]
        if start >= end:
            continue
        var selected = UInt32(0)
        for event in scratch.events:
            if event[0] <= start and event[1] >= end and event[2] > selected:
                selected = event[2]
        var char_start = _char_index(scratch.char_offsets, start)
        var char_end = _char_index(scratch.char_offsets, end)
        for _ in range(char_start, char_end):
            scratch.char_style_indices.append(selected)
        var span_id = default_span.span_id
        if selected > 0:
            span_id = override_spans[Int(selected) - 1].span_id
        if (
            len(scratch.style_runs) > 0
            and scratch.style_runs[len(scratch.style_runs) - 1].style_index == selected
        ):
            var prev = scratch.style_runs[len(scratch.style_runs) - 1]
            scratch.style_runs[len(scratch.style_runs) - 1] = StyleRun(
                prev.byte_start, end, prev.char_start, char_end, selected, span_id
            )
        else:
            scratch.style_runs.append(StyleRun(start, end, char_start, char_end, selected, span_id))

    var styles = List[SpanInput]()
    styles.append(default_span.copy())
    for i in range(len(override_spans)):
        styles.append(override_spans[i].copy())
    return FlattenedSpans(
        styles^,
        scratch.style_runs.copy(),
        scratch.char_style_indices.copy(),
        len(scratch.style_runs) > 1,
    )
