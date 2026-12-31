# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/spans.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve per-style font, line-height and baseline metrics for a shaped paragraph."""

from std.collections import List
from std.math import floor
from rune_font.be import Tag
from rune_font.metrics import ScaledMetrics
from rune_font.shape_buffer import ShaperInstance, Variation as FontVariation
from rune_font.sfnt import FontRef
from rune_text.engine.shaped.mod import ShapedFace, ShapedParagraphBuilder
from rune_text.engine.shaper.face_select.mod import (
    FirstFaceCache,
    collection_identity,
)
from rune_text.engine.spans import (
    SPAN_FLAG_OVERFLOW_WRAP,
    SPAN_FLAG_PRESERVE_WS,
    SPAN_FLAG_TEXT_WRAP,
    SPAN_FLAG_VA_BOTTOM,
    SPAN_FLAG_VA_TOP,
    FlattenedSpans,
    SpanInput,
    SpanStyleMetrics,
)
from rune_text_fonts.collection import FontCollection, FamilyId, MatchedFace
from rune_text_types.engine_types import (
    AlignmentBaseline,
    BaselineShift,
    FontMetrics,
    Variation,
)


def _same_variation(a: Variation, b: Variation) -> Bool:
    return a.tag == b.tag and a.value.to_bits() == b.value.to_bits()


def _same_synthesis(a: ShapedFace, b: MatchedFace) -> Bool:
    return (
        a.synthesis.len == b.synthesis.len
        and a.synthesis._embolden == b.synthesis._embolden
        and a.synthesis._skew == b.synthesis._skew
        and _same_variation(a.synthesis.var0, b.synthesis.var0)
        and _same_variation(a.synthesis.var1, b.synthesis.var1)
        and _same_variation(a.synthesis.var2, b.synthesis.var2)
    )


def _tag(tag: SIMD[DType.uint8, 4]) -> Tag:
    return Tag.from_u32(
        (UInt32(tag[0]) << 24)
        | (UInt32(tag[1]) << 16)
        | (UInt32(tag[2]) << 8)
        | UInt32(tag[3])
    )


def _round_away(x: Float32) -> Float32:
    var truncated = Float32(Int(x))
    var delta = x - truncated
    if delta >= 0.5:
        return truncated + 1.0
    if delta <= -0.5:
        return truncated - 1.0
    return truncated


def _scaled_metrics(metrics: ScaledMetrics, font_size: Float32) -> FontMetrics:
    var fallback_size = font_size / 18.0
    var underline_offset = -fallback_size
    var underline_size = fallback_size
    if metrics.underline:
        underline_offset = metrics.underline.value().offset
        underline_size = metrics.underline.value().thickness
    var strike_offset = metrics.ascent / 2.0
    var strike_size = fallback_size
    if metrics.strikeout:
        strike_offset = metrics.strikeout.value().offset
        strike_size = metrics.strikeout.value().thickness
    return FontMetrics(
        metrics.ascent,
        -metrics.descent,
        metrics.leading,
        underline_offset,
        underline_size,
        strike_offset,
        strike_size,
        metrics.cap_height,
        metrics.x_height,
    )


def _family_list(style: SpanInput) -> List[FamilyId]:
    var out = List[FamilyId]()
    for id in style.families.as_slice():
        out.append(id)
    return out^


def _metrics_for_style(
    style: SpanInput,
    collection: FontCollection,
    builder: ShapedParagraphBuilder,
    style_idx: Int,
    mut first_face: FirstFaceCache,
) raises -> Tuple[FontMetrics, UInt32]:
    var families = _family_list(style)
    var matched = first_face.get_or_insert(
        collection, families, style.attributes()
    )
    if not matched:
        return (FontMetrics.fallback(style.font_size), UInt32(0xFFFFFFFF))
    var selected = matched.take()
    for i in range(len(builder.runs)):
        var run = builder.runs[i]
        if Int(run.face_id) >= len(builder.faces) or Int(
            run.metrics_index
        ) >= len(builder.font_metrics):
            continue
        ref face = builder.faces[Int(run.face_id)]
        if (
            face.blob.id() == selected.face.blob_id
            and face.index == selected.face.index
            and _same_synthesis(face, selected)
            and run.font_size.to_bits() == style.font_size.to_bits()
        ):
            var run_style = UInt32(0)
            if i < len(builder.run_style_indices):
                run_style = builder.run_style_indices[i]
            if run_style == UInt32(style_idx):
                return (
                    builder.font_metrics[Int(run.metrics_index)],
                    run.metrics_index,
                )

    var blob_slot = collection.blob_by_id(selected.face.blob_id)
    if not blob_slot:
        return (FontMetrics.fallback(style.font_size), UInt32(0xFFFFFFFF))
    var font_bytes = collection.blob_data[blob_slot.value()].copy()
    var font = FontRef(font_bytes^, selected.face.index)
    var variations = List[FontVariation]()
    var synth = selected.synthesis.variation_settings()
    for i in range(len(synth)):
        variations.append(FontVariation(_tag(synth[i].tag), synth[i].value))
    for i in range(len(style.variations)):
        var variation = style.variations[i]
        variations.append(FontVariation(_tag(variation.tag), variation.value))
    var instance = ShaperInstance.from_variations(font.copy(), variations)
    var metrics = font.scaled_metrics(
        Optional[Float32](style.font_size), instance.coords.copy()
    )
    return (_scaled_metrics(metrics, style.font_size), UInt32(0xFFFFFFFF))


def _span_flags(style: SpanInput) -> UInt8:
    var flags = UInt8(0)
    if style.text_wrap:
        flags |= SPAN_FLAG_TEXT_WRAP
    if style.overflow_wrap:
        flags |= SPAN_FLAG_OVERFLOW_WRAP
    if style.preserve_whitespace:
        flags |= SPAN_FLAG_PRESERVE_WS
    match style.vertical_align.shift:
        case BaselineShift.Top():
            flags |= SPAN_FLAG_VA_TOP
        case BaselineShift.Bottom():
            flags |= SPAN_FLAG_VA_BOTTOM
        case _:
            pass
    return flags


def _vertical_values(
    style: SpanInput,
    metrics: FontMetrics,
    quantize: Bool,
    root_ascent: Float32,
    root_descent: Float32,
    root_x_height: Float32,
    root_font_size: Float32,
    is_root: Bool,
) -> Tuple[Float32, Float32, Float32, Float32, Float32]:
    var ascent = metrics.ascent
    var descent = metrics.descent
    if quantize:
        ascent = _round_away(ascent)
        descent = _round_away(descent)
    var line_height = style.line_height.resolve(
        style.font_size, metrics, quantize
    )
    var half_leading = (line_height - (ascent + descent)) / 2.0
    var over = ascent + (floor(half_leading) if quantize else half_leading)
    var under = line_height - over
    if is_root:
        return (ascent, descent, over, under, 0.0)
    if style.vertical_align.is_line_relative():
        return (ascent, descent, over, under, 0.0)
    var align_shift = Float32(0.0)
    match style.vertical_align.alignment:
        case AlignmentBaseline.TextTop:
            align_shift = root_ascent - over
        case AlignmentBaseline.TextBottom:
            align_shift = under - root_descent
        case AlignmentBaseline.Middle:
            align_shift = root_x_height / 2.0 - (over - under) / 2.0
        case _:
            pass
    var base_shift = Float32(0.0)
    match style.vertical_align.shift:
        case BaselineShift.Length(length):
            base_shift = length
        case BaselineShift.Sub():
            base_shift = -(root_font_size / 5.0)
        case BaselineShift.Super():
            base_shift = root_font_size / 3.0
        case _:
            pass
    var baseline_offset = align_shift + base_shift
    if quantize:
        baseline_offset = _round_away(baseline_offset)
    return (ascent, descent, over, under, baseline_offset)


def finalize_span_metrics(
    flattened: FlattenedSpans,
    collection: FontCollection,
    mut builder: ShapedParagraphBuilder,
    quantize: Bool,
) raises:
    var first_face = FirstFaceCache()
    finalize_span_metrics_cached(
        flattened, collection, builder, quantize, first_face
    )


def finalize_span_metrics_cached(
    flattened: FlattenedSpans,
    collection: FontCollection,
    mut builder: ShapedParagraphBuilder,
    quantize: Bool,
    mut first_face: FirstFaceCache,
) raises:
    """Fills style metrics, line-break flags and caller span IDs in flattened style order.
    """
    builder.span_metrics.clear()
    builder.span_flags.clear()
    builder.style_span_ids.clear()
    var style_count = len(flattened.styles)
    if style_count == 0:
        return
    var identity = collection_identity(collection)
    var first_blob_id = UInt64(0)
    if len(builder.faces) > 0:
        first_blob_id = builder.faces[0].blob.id()
    var cached_metrics = first_face.style_metrics.take(
        identity,
        style_count,
        len(builder.font_metrics),
        len(builder.runs),
        len(builder.faces),
        builder.text_len,
        first_blob_id,
    )
    var next_metrics_hint = List[UInt32](
        length=style_count, fill=UInt32(0xFFFFFFFF)
    )
    var elide_ids = True
    for i in range(style_count):
        if flattened.styles[i].span_id != UInt32(i):
            elide_ids = False
            break
    var root_ascent = Float32(0.0)
    var root_descent = Float32(0.0)
    var root_x_height = Float32(0.0)
    var root_font_size = Float32(0.0)
    for i in range(style_count):
        ref style = flattened.styles[i]
        var font_metrics = FontMetrics.fallback(style.font_size)
        if cached_metrics and cached_metrics.value()[i] != UInt32(0xFFFFFFFF):
            var cached_index = cached_metrics.value()[i]
            if Int(cached_index) < len(builder.font_metrics):
                font_metrics = builder.font_metrics[Int(cached_index)]
                next_metrics_hint[i] = cached_index
        if next_metrics_hint[i] == UInt32(0xFFFFFFFF):
            var resolved = _metrics_for_style(
                style, collection, builder, i, first_face
            )
            font_metrics = resolved[0]
            next_metrics_hint[i] = resolved[1]
        var values = _vertical_values(
            style,
            font_metrics,
            quantize,
            root_ascent,
            root_descent,
            root_x_height,
            root_font_size,
            i == 0,
        )
        if i == 0:
            root_ascent = values[0]
            root_descent = values[1]
            root_font_size = style.font_size
            var x_height = font_metrics.x_height.or_else(values[0] * 0.56)
            root_x_height = _round_away(x_height) if quantize else x_height
        builder.span_metrics.append(
            SpanStyleMetrics(
                values[0],
                values[1],
                values[2],
                values[3],
                values[4],
                style.letter_spacing,
                style.word_spacing,
            )
        )
        builder.span_flags.append(_span_flags(style))
        if not elide_ids:
            builder.style_span_ids.append(style.span_id)
    first_face.style_metrics.commit(
        identity,
        next_metrics_hint^,
        len(builder.font_metrics),
        len(builder.runs),
        len(builder.faces),
        builder.text_len,
        first_blob_id,
    )
