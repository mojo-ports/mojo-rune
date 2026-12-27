# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-cryptographic shape cache modifiers for layout side tables."""
from std.memory import bitcast
from rune_text_types.engine_types import Feature
from rune_text_types.tt_boxes import InlineAlign, InlineBoxRun, LineWidgetRun, SpanBoxRun
from rune_text_types.tt_locale import Language
from rune_text_types.tt_run_hash import KeyHasher
from rune_text_types.tt_span import FinitePt, LineHeightMode, SpanFamily, SpanStyle
from rune_text_types.tt_text_input import ByteRange, MonoTabColumns


def _context(key: UInt64, salt: UInt64) -> KeyHasher:
    var hasher = KeyHasher()
    hasher.write_u64(key)
    hasher.write_u64(salt)
    return hasher


def _bits(value: Float32) -> UInt64:
    return UInt64(bitcast[DType.uint32](value))


def _height_tag(mode: LineHeightMode) -> UInt64:
    match mode:
        case LineHeightMode.Relative:
            return 0
        case LineHeightMode.Absolute:
            return 1
        case LineHeightMode.FontMetrics:
            return 2
        case LineHeightMode.TopAligned:
            return 3


def _align_tag(alignment: InlineAlign) -> UInt64:
    match alignment:
        case InlineAlign.Baseline:
            return 0
        case InlineAlign.TextCenter:
            return 1
        case InlineAlign.Middle:
            return 2
        case InlineAlign.TextTop:
            return 3
        case InlineAlign.TextBottom:
            return 4


def _write_features(mut hasher: KeyHasher, features: Span[Feature, _]):
    hasher.write_u64(UInt64(len(features)))
    for feature in features:
        var tag = feature.tag
        var bytes = [tag[0], tag[1], tag[2], tag[3]]
        hasher.write_u64(4)
        hasher.write(Span(bytes))
        hasher.write_u64(UInt64(feature.value))


def _write_language(mut hasher: KeyHasher, language: Language):
    var buf = language.buf
    var bytes = [buf[0], buf[1], buf[2], buf[3], buf[4], buf[5], buf[6], buf[7],
                 buf[8], buf[9], buf[10], buf[11]]
    hasher.write_u64(12)
    hasher.write(Span(bytes))


def _write_family(mut hasher: KeyHasher, family: SpanFamily):
    match family:
        case SpanFamily.Sans():
            hasher.write_u64(0)
        case SpanFamily.Mono():
            hasher.write_u64(1)
        case SpanFamily.SystemMono():
            hasher.write_u64(2)
        case SpanFamily.Named(name):
            hasher.write_u64(3)
            hasher.write(name.as_bytes())
            hasher.write_u64(0xFF)


def _write_point(mut hasher: KeyHasher, point: Optional[FinitePt]):
    hasher.write_u64(UInt64(Bool(point)))
    if point:
        hasher.write_u64(UInt64(point.value().bits))


def _write_style(mut hasher: KeyHasher, style: SpanStyle):
    hasher.write_u64(UInt64(style._start))
    hasher.write_u64(UInt64(style._end))
    hasher.write_u64(UInt64(Bool(style._family)))
    if style._family:
        _write_family(hasher, style._family.value())
    _write_features(hasher, Span(style._features))
    _write_point(hasher, style._baseline_offset)
    hasher.write_u64(UInt64(Bool(style._expand_line_height)))
    if style._expand_line_height:
        hasher.write_u64(UInt64(style._expand_line_height.value()))
    hasher.write_u64(UInt64(Bool(style._line_height_mode)))
    if style._line_height_mode:
        hasher.write_u64(_height_tag(style._line_height_mode.value()))
    _write_point(hasher, style._letter_spacing)
    hasher.write_u64(UInt64(Bool(style._lang)))
    if style._lang:
        _write_language(hasher, style._lang.value())


def mix_span_boxes(key: UInt64, boxes: Span[SpanBoxRun, _]) -> UInt64:
    var hasher = KeyHasher()
    var any = False
    for box in boxes:
        if box.style.has_padding():
            if not any:
                hasher = _context(key, 0x7370_616E_626F_7801)
                any = True
            hasher.write_u64(UInt64(box.start))
            hasher.write_u64(UInt64(box.end))
            hasher.write_u64(_bits(box.style.pad_left()))
            hasher.write_u64(_bits(box.style.pad_right()))
    return hasher.finish() if any else key


def mix_span_styles(key: UInt64, styles: Span[SpanStyle, _]) -> UInt64:
    var hasher = KeyHasher()
    var any = False
    for style in styles:
        if style.has_effect():
            if not any:
                hasher = _context(key, 0x7370_616E_7374_7901)
                any = True
            _write_style(hasher, style)
    return hasher.finish() if any else key


def mix_element_features(key: UInt64, features: Span[Feature, _]) -> UInt64:
    if len(features) == 0:
        return key
    var hasher = _context(key, 0x656C_656D_6665_6174)
    _write_features(hasher, features)
    return hasher.finish()


def mix_family_features_hash(key: UInt64, map_hash: UInt64) -> UInt64:
    return key if map_hash == 0 else _context(key, map_hash).finish()


def mix_mono_tab_columns(key: UInt64, columns: MonoTabColumns) -> UInt64:
    if columns == MonoTabColumns():
        return key
    var hasher = _context(key, 0x7461_6263_6F6C_7301)
    hasher.write_u64(UInt64(columns.get()))
    return hasher.finish()


def mix_line_height_mode(key: UInt64, mode: LineHeightMode) -> UInt64:
    if mode == LineHeightMode.Relative:
        return key
    var hasher = _context(key, 0x6C69_6E65_686D_6F64)
    hasher.write_u64(_height_tag(mode))
    return hasher.finish()


def mix_language(key: UInt64, language: Optional[Language]) -> UInt64:
    if not language:
        return key
    var hasher = _context(key, 0x6C61_6E67_7561_6765)
    _write_language(hasher, language.value())
    return hasher.finish()


def mix_no_wrap_ranges(key: UInt64, ranges: Span[ByteRange, _]) -> UInt64:
    if len(ranges) == 0:
        return key
    var hasher = _context(key, 0x6E6F_7772_6170_0001)
    for interval in ranges:
        if interval[0] < interval[1]:
            hasher.write_u64(UInt64(interval[0]))
            hasher.write_u64(UInt64(interval[1]))
    return hasher.finish()


def mix_inline_boxes(key: UInt64, boxes: Span[InlineBoxRun, _]) -> UInt64:
    if len(boxes) == 0:
        return key
    var hasher = _context(key, 0x696E_6C69_6E65_6278)
    for box in boxes:
        var slot = box.slot
        var baseline = slot.baseline_offset()
        hasher.write_u64(UInt64(box.at))
        hasher.write_u64(_bits(slot.width()))
        hasher.write_u64(_bits(slot.height()))
        hasher.write_u64(_align_tag(slot.alignment()))
        hasher.write_u64(UInt64(Bool(baseline)))
        if baseline:
            hasher.write_u64(_bits(baseline.value()))
        hasher.write_u64(UInt64(slot.keeps_with_prev()))
        hasher.write_u64(UInt64(slot.keeps_with_next()))
    return hasher.finish()


def mix_line_widgets(key: UInt64, widgets: Span[LineWidgetRun, _]) -> UInt64:
    if len(widgets) == 0:
        return key
    var hasher = _context(key, 0x6C69_6E65_7769_6467)
    for widget in widgets:
        hasher.write_u64(UInt64(widget.at))
        hasher.write_u64(_bits(widget.height))
    return hasher.finish()
