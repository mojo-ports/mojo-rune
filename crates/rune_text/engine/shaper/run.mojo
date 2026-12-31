# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/run.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cold single-font run shaping through rune-font and shaped paragraph emission."""

from rune_text.analyze_core import CharInfo
from rune_text.engine.shaped.mod import ShapedFace, ShapedParagraphBuilder
from rune_text.engine.shaper.cluster_map import SelectedFace, emit_shaped_run
from rune_text.engine.spans import SpanInput
from rune_text.engine.unicode import script_to_opentype
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_types.engine_types import BidiLevel, FontMetrics
from rune_text_types.tt_locale import Script
from rune_font.be import Tag
from rune_font.lang import Language as FontLanguage
from rune_font.metrics import ScaledMetrics
from rune_font.shape_buffer import (
    Feature as FontFeature,
    GlyphInfo,
    GlyphPosition,
    ShapeOptions,
    Shaper as FontShaper,
    ShaperData,
    ShaperInstance,
    UnicodeBuffer,
    Variation as FontVariation,
)
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_unicode.utf8 import cp_at, utf8_len


def _tag(tag: SIMD[DType.uint8, 4]) -> Tag:
    return Tag.from_u32(
        (UInt32(tag[0]) << 24)
        | (UInt32(tag[1]) << 16)
        | (UInt32(tag[2]) << 8)
        | UInt32(tag[3])
    )


def _metrics_from_scaled(
    metrics: ScaledMetrics, font_size: Float32
) -> FontMetrics:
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


def shape_selected_run(
    mut builder: ShapedParagraphBuilder,
    collection: FontCollection,
    selected: SelectedFace,
    text: String,
    byte_start: Int,
    byte_end: Int,
    char_start: Int,
    char_end: Int,
    infos: List[CharInfo],
    char_style_indices: List[UInt32],
    style: SpanInput,
    run_style_idx: UInt32,
    script: Script,
    bidi_level: BidiLevel,
    mut char_byte_offsets: List[UInt32],
) raises -> Bool:
    """Shapes one already itemized run and appends its face, metrics, glyphs and clusters.

    This direct path is the correctness fallback used before cache and ASCII fast-path probes.
    Face selection and cross-run itemization stay with the caller.
    """
    var blob_slot = collection.blob_by_id(selected.face.blob_id)
    if not blob_slot:
        return False
    var font_bytes = collection.blob_data[blob_slot.value()].copy()
    var font = FontRef(font_bytes^, selected.face.index)
    var font_data = ShaperData(font.copy())

    var variations = List[FontVariation]()
    var synthesized = selected.synthesis.variation_settings()
    for i in range(len(synthesized)):
        variations.append(
            FontVariation(_tag(synthesized[i].tag), synthesized[i].value)
        )
    for i in range(len(style.variations)):
        var v = style.variations[i]
        variations.append(FontVariation(_tag(v.tag), v.value))
    var instance = ShaperInstance.from_variations(font.copy(), variations)
    var font_shaper = FontShaper(
        font.copy(), font_data^, Optional[ShaperInstance](instance.copy())
    )

    var buffer = UnicodeBuffer()
    buffer.set_direction(
        Direction.Rtl if bidi_level.is_rtl() else Direction.Ltr
    )
    buffer.set_script(script_to_opentype(script))
    if style.locale:
        var parsed_lang = FontLanguage.parse(style.locale.value().as_str())
        if parsed_lang:
            var language = parsed_lang.take()
            buffer.set_language(language^)

    var bytes = text.as_bytes()
    var byte_at = byte_start
    var cluster = UInt32(0)
    while byte_at < byte_end:
        buffer.add(cp_at(bytes, byte_at), cluster)
        byte_at += utf8_len(bytes[byte_at])
        cluster += 1

    var features = List[FontFeature]()
    for i in range(len(style.features)):
        var f = style.features[i]
        features.append(
            FontFeature(_tag(f.tag), UInt32(f.value), 0, 0x7FFFFFFFFFFFFFFF)
        )
    var options = ShapeOptions(features^)
    var shaped = font_shaper.shape(buffer^, options)

    var metrics = font.scaled_metrics(
        Optional[Float32](style.font_size), instance.coords.copy()
    )
    var metrics_id = builder.intern_metrics(
        _metrics_from_scaled(metrics, style.font_size)
    )
    var blob_ids = BlobIds()
    var retained_bytes = collection.blob_data[blob_slot.value()].copy()
    var font_blob = FontBlob.from_raw_parts(
        retained_bytes^, selected.face.blob_id, blob_ids
    )
    var face_id = builder.intern_face(
        ShapedFace(
            font_blob^,
            selected.face.index,
            selected.synthesis,
            selected.family,
        )
    )
    var units_per_em = Float32(metrics.units_per_em)
    var coords = instance.coords.copy()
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
        metrics_id,
        units_per_em,
        bidi_level,
        selected.is_emoji,
        shaped.inner.infos,
        shaped.inner.positions,
        coords,
        char_byte_offsets,
    )
    return True
