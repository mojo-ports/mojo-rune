# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/run.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cold single-font run shaping through rune-font and shaped paragraph emission."""

from rune_text.analyze_core import Analysis, CharInfo
from std.memory import bitcast
from rune_text.engine.ascii_table.mod import AsciiShapeTable
from rune_text.engine.shaped.mod import ShapedFace, ShapedParagraphBuilder
from rune_text.engine.shaper.cluster_map import (
    GraphemeCluster,
    SelectedFace,
    emit_ascii_run_with_hint,
    emit_shaped_run,
)
from rune_text.engine.shaper.face_select.mod import FaceBucketCache
from rune_text.engine.spans import FlattenedSpans, SpanInput
from rune_text.engine.unicode import (
    is_neutral_script,
    script_to_iso15924,
    script_to_opentype,
)
from rune_text_fonts.collection import FamilyId, FontCollection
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
from rune_text.engine.shaper.cache import (
    AsciiHotCache,
    AsciiHotKeyRef,
    AsciiTableState,
    ASCII_CACHE_CAP,
    ASCII_WARMUP_BYTES,
    ASCII_WARMUP_RUNS,
    DATA_CACHE_CAP,
    DataKey,
    INSTANCE_CACHE_CAP,
    InstanceKey,
    InstanceKeyRef,
    METRICS_CACHE_CAP,
    MetricsKey,
    MetricsValue,
    NormalizedCoords,
    PLAN_CACHE_CAP,
    PlanKey,
    PlanKeyRef,
    SmallLru,
    lookup_plan_slot,
    get_instance,
    get_shaper_data,
    resolve_metrics_in,
)
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_unicode.utf8 import cp_at, utf8_len


def _char_offsets(text: String) -> List[Int]:
    var out = List[Int]()
    var bytes = text.as_bytes()
    var at = 0
    out.append(0)
    while at < len(bytes):
        at += utf8_len(bytes[at])
        out.append(at)
    return out^


def _same_shaping_style(left: SpanInput, right: SpanInput) -> Bool:
    if (
        left.font_size.to_bits() != right.font_size.to_bits()
        or left.locale != right.locale
        or left.letter_spacing.to_bits() != right.letter_spacing.to_bits()
        or left.word_spacing.to_bits() != right.word_spacing.to_bits()
        or left.mono_shift_px.to_bits() != right.mono_shift_px.to_bits()
        or left.synth_bold != right.synth_bold
        or len(left.features) != len(right.features)
        or len(left.variations) != len(right.variations)
    ):
        return False
    for i in range(len(left.features)):
        if (
            left.features[i].tag != right.features[i].tag
            or left.features[i].value != right.features[i].value
        ):
            return False
    for i in range(len(left.variations)):
        if (
            left.variations[i].tag != right.variations[i].tag
            or left.variations[i].value.to_bits()
            != right.variations[i].value.to_bits()
        ):
            return False
    return True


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


def _plain_ascii_range(text: String, byte_start: Int, byte_end: Int) -> Bool:
    if byte_start < 0 or byte_end > text.byte_length() or byte_start > byte_end:
        return False
    var bytes = text.as_bytes()
    for i in range(byte_start, byte_end):
        if bytes[i] < 0x20 or bytes[i] > 0x7E:
            return False
    return True


def _emit_ascii_table_run(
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
    bidi_level: BidiLevel,
    ref table: AsciiShapeTable,
    var normalized_coords: List[Int16],
    metrics: FontMetrics,
    units_per_em: Float32,
    mut char_byte_offsets: List[UInt32],
) -> Bool:
    if (
        not table.can_shape_plain_ascii(text.as_bytes(), byte_start, byte_end)
        or byte_end - byte_start != char_end - char_start
    ):
        return False
    var blob_slot = collection.blob_by_id(selected.face.blob_id)
    if not blob_slot:
        return False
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
    var metrics_id = builder.intern_metrics(metrics)
    return emit_ascii_run_with_hint(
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
        table,
        normalized_coords,
        char_byte_offsets,
    )


def _try_emit_hot_ascii_run[
    synth_origin: ImmOrigin,
    variation_origin: ImmOrigin,
    feature_origin: ImmOrigin,
](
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
    bidi_level: BidiLevel,
    hot_key: AsciiHotKeyRef[synth_origin, variation_origin, feature_origin],
    ref normalized_coords: List[Int16],
    mut metrics_cache: SmallLru[MetricsKey, MetricsValue],
    mut ascii_cache: SmallLru[PlanKey, AsciiTableState],
    mut ascii_hot: AsciiHotCache,
    mut ascii_hits: UInt64,
    mut char_byte_offsets: List[UInt32],
) -> Bool:
    var cached_slots = ascii_hot.get(hot_key)
    if not cached_slots:
        return False
    var ascii_slot = cached_slots.value()[0]
    var metrics_slot = cached_slots.value()[1]
    if (
        ascii_slot < 0
        or ascii_slot >= len(ascii_cache.entries)
        or metrics_slot < 0
        or metrics_slot >= len(metrics_cache.entries)
    ):
        return False
    ref state = ascii_cache.entries[ascii_slot].value
    if not state.is_ready() or not state.table:
        return False
    var metrics_value = metrics_cache.entries[metrics_slot].value
    if _emit_ascii_table_run(
        builder,
        collection,
        selected,
        text,
        byte_start,
        byte_end,
        char_start,
        char_end,
        infos,
        char_style_indices,
        style,
        run_style_idx,
        bidi_level,
        state.table.value(),
        normalized_coords.copy(),
        metrics_value.metrics,
        metrics_value.units_per_em,
        char_byte_offsets,
    ):
        ascii_hits += 1
        return True
    return False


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
    var data_cache = SmallLru[DataKey, ShaperData](DATA_CACHE_CAP)
    var instance_cache = SmallLru[InstanceKey, ShaperInstance](INSTANCE_CACHE_CAP)
    var plan_cache = SmallLru[PlanKey, ShapePlan](PLAN_CACHE_CAP)
    var metrics_cache = SmallLru[MetricsKey, MetricsValue](METRICS_CACHE_CAP)
    var ascii_cache = SmallLru[PlanKey, AsciiTableState](ASCII_CACHE_CAP)
    var ascii_hot = AsciiHotCache()
    var ascii_hits = UInt64(0)
    return shape_selected_run_cached(
        builder,
        collection,
        selected,
        text,
        byte_start,
        byte_end,
        char_start,
        char_end,
        infos,
        char_style_indices,
        style,
        run_style_idx,
        script,
        bidi_level,
        char_byte_offsets,
        data_cache,
        instance_cache,
        plan_cache,
        metrics_cache,
        ascii_cache,
        ascii_hot,
        ascii_hits,
        True,
    )


def shape_selected_run_cached(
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
    mut data_cache: SmallLru[DataKey, ShaperData],
    mut instance_cache: SmallLru[InstanceKey, ShaperInstance],
    mut plan_cache: SmallLru[PlanKey, ShapePlan],
    mut metrics_cache: SmallLru[MetricsKey, MetricsValue],
    mut ascii_cache: SmallLru[PlanKey, AsciiTableState],
    mut ascii_hot: AsciiHotCache,
    mut ascii_hits: UInt64,
    ascii_fast_path: Bool,
) raises -> Bool:
    """Shapes one already itemized run and appends its face, metrics, glyphs and clusters.

    This direct path is the correctness fallback used before cache and ASCII fast-path probes.
    Face selection and cross-run itemization stay with the caller.
    """
    var blob_slot = collection.blob_by_id(selected.face.blob_id)
    if not blob_slot:
        return False
    var font_bytes = collection.blob_data[blob_slot.value()].copy()
    var font = FontRef(font_bytes.copy(), selected.face.index)
    var data_slot = get_shaper_data(
        data_cache, selected.face.blob_id, selected.face.index, font.copy()
    )[0]
    var font_data = data_cache.entries[data_slot].value.copy()

    var synthesized = selected.synthesis.variation_settings()
    var normalized = NormalizedCoords.resolve(
        font, Span(synthesized), Span(style.variations)
    )
    var instance_slot = get_instance(
        instance_cache, selected.face.blob_id, selected.face.index, normalized
    )[0]
    var instance = instance_cache.entries[instance_slot].value.copy()
    var metric_values = resolve_metrics_in(
        metrics_cache,
        ascii_hot,
        selected.face.blob_id,
        selected.face.index,
        style.font_size,
        normalized,
        font_bytes,
    )
    var metrics = metric_values[1]
    var units_per_em = metric_values[2]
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
    var plan_language = Optional[String]()
    if style.locale:
        plan_language = Optional[String](style.locale.value().as_str())
    var plan_ref = PlanKeyRef(
        InstanceKeyRef(
            selected.face.blob_id,
            selected.face.index,
            normalized.as_span(),
        ),
        UInt8(1 if bidi_level.is_rtl() else 0),
        script_to_opentype(script).to_u32(),
        plan_language,
        Span(features),
    )
    var is_plain_latin_ltr = (
        script_to_opentype(script) == Tag.new("latn") and not bidi_level.is_rtl()
    )
    var plain_ascii = ascii_fast_path and is_plain_latin_ltr and _plain_ascii_range(
        text, byte_start, byte_end
    )
    var disable_liga = (
        style.letter_spacing > 0.000001 or style.letter_spacing < -0.000001
    )
    var synthesized_span = Span(synthesized)
    var style_variations_span = Span(style.variations)
    var style_features_span = Span(style.features)
    var hot_key = AsciiHotKeyRef[
        origin_of(synthesized_span),
        origin_of(style_variations_span),
        origin_of(style_features_span),
    ].try_new(
        selected.face.blob_id,
        selected.face.index,
        bitcast[DType.uint32](style.font_size),
        disable_liga,
        synthesized_span,
        style_variations_span,
        style_features_span,
    )
    if hot_key and plain_ascii and not style.locale:
        var hot_coords = instance.coords.copy()
        if _try_emit_hot_ascii_run(
            builder,
            collection,
            selected,
            text,
            byte_start,
            byte_end,
            char_start,
            char_end,
            infos,
            char_style_indices,
            style,
            run_style_idx,
            bidi_level,
            hot_key.value(),
            hot_coords,
            metrics_cache,
            ascii_cache,
            ascii_hot,
            ascii_hits,
            char_byte_offsets,
        ):
            return True
    var plan_slot = lookup_plan_slot(plan_cache, plan_ref)
    if not plan_slot:
        var plan = font_shaper.make_plan(buffer, features.copy())
        var key = plan_ref.to_owned_key()
        var inserted = plan_cache.insert_owned(key^, plan^)
        plan_slot = Optional[Int](inserted[0])
    if plain_ascii:
        var ascii_slot = lookup_plan_slot(ascii_cache, plan_ref)
        var build_ascii = False
        if not ascii_slot:
            var initial_state = AsciiTableState.cold(1)
            if not AsciiShapeTable.plan_is_context_free_latin(
                plan_cache.entries[plan_slot.value()].value
            ):
                initial_state = AsciiTableState.ineligible()
            var ascii_key = plan_ref.to_owned_key()
            var ascii_inserted = ascii_cache.insert_owned(
                ascii_key^, initial_state^
            )
            ascii_slot = Optional[Int](ascii_inserted[0])
            if ascii_inserted[1]:
                ascii_hot.clear()
            build_ascii = (
                not ascii_cache.entries[ascii_slot.value()].value.is_ineligible()
                and byte_end - byte_start >= ASCII_WARMUP_BYTES
            )
        else:
            if ascii_cache.entries[ascii_slot.value()].value.is_cold():
                var runs = ascii_cache.entries[ascii_slot.value()].value.cold_runs
                if runs < 255:
                    runs += 1
                ascii_cache.entries[ascii_slot.value()].value.cold_runs = runs
                build_ascii = (
                    runs >= ASCII_WARMUP_RUNS
                    or byte_end - byte_start >= ASCII_WARMUP_BYTES
                )
        if build_ascii and ascii_slot:
            var built_table = AsciiShapeTable.try_build(
                font.copy(),
                plan_cache.entries[plan_slot.value()].value,
                UInt64(ascii_slot.value() + 1),
            )
            if built_table:
                ascii_cache.entries[ascii_slot.value()].value = AsciiTableState.ready(
                    built_table.take()
                )
            else:
                ascii_cache.entries[ascii_slot.value()].value = AsciiTableState.ineligible()
        if ascii_slot and ascii_cache.entries[ascii_slot.value()].value.is_ready():
            ref ready_state = ascii_cache.entries[ascii_slot.value()].value
            if ready_state.table and _emit_ascii_table_run(
                builder,
                collection,
                selected,
                text,
                byte_start,
                byte_end,
                char_start,
                char_end,
                infos,
                char_style_indices,
                style,
                run_style_idx,
                bidi_level,
                ready_state.table.value(),
                instance.coords.copy(),
                metrics,
                units_per_em,
                char_byte_offsets,
            ):
                if hot_key:
                    ascii_hot.insert(
                        hot_key.value(), ascii_slot.value(), metric_values[0]
                    )
                ascii_hits += 1
                return True
    var options = ShapeOptions(features.copy())
    var shaped = font_shaper.shape_with_cached_plan(
        buffer^, plan_cache.entries[plan_slot.value()].value, options
    )

    var metrics_id = builder.intern_metrics(
        metrics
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


def _flush_itemized_group(
    mut builder: ShapedParagraphBuilder,
    collection: FontCollection,
    selected: SelectedFace,
    text: String,
    char_start: Int,
    char_end: Int,
    byte_start: Int,
    byte_end: Int,
    infos: List[CharInfo],
    char_style_indices: List[UInt32],
    style: SpanInput,
    style_idx: UInt32,
    script: Script,
    bidi_level: BidiLevel,
    mut char_byte_offsets: List[UInt32],
    mut data_cache: SmallLru[DataKey, ShaperData],
    mut instance_cache: SmallLru[InstanceKey, ShaperInstance],
    mut plan_cache: SmallLru[PlanKey, ShapePlan],
    mut metrics_cache: SmallLru[MetricsKey, MetricsValue],
    mut ascii_cache: SmallLru[PlanKey, AsciiTableState],
    mut ascii_hot: AsciiHotCache,
    mut ascii_hits: UInt64,
    ascii_fast_path: Bool,
) raises -> Bool:
    return shape_selected_run_cached(
        builder,
        collection,
        selected.copy(),
        text,
        byte_start,
        byte_end,
        char_start,
        char_end,
        infos,
        char_style_indices,
        style,
        style_idx,
        script,
        bidi_level,
        char_byte_offsets,
        data_cache,
        instance_cache,
        plan_cache,
        metrics_cache,
        ascii_cache,
        ascii_hot,
        ascii_hits,
        ascii_fast_path,
    )


def shape_paragraph_runs(
    mut builder: ShapedParagraphBuilder,
    collection: FontCollection,
    analysis: Analysis,
    flattened: FlattenedSpans,
    text: String,
    mut char_byte_offsets: List[UInt32],
) raises -> Bool:
    var face_cache = FaceBucketCache()
    return shape_paragraph_runs_cached(
        builder,
        collection,
        analysis,
        flattened,
        text,
        char_byte_offsets,
        face_cache,
    )


def shape_paragraph_runs_cached(
    mut builder: ShapedParagraphBuilder,
    collection: FontCollection,
    analysis: Analysis,
    flattened: FlattenedSpans,
    text: String,
    mut char_byte_offsets: List[UInt32],
    mut face_cache: FaceBucketCache,
) raises -> Bool:
    var data_cache = SmallLru[DataKey, ShaperData](DATA_CACHE_CAP)
    var instance_cache = SmallLru[InstanceKey, ShaperInstance](INSTANCE_CACHE_CAP)
    var plan_cache = SmallLru[PlanKey, ShapePlan](PLAN_CACHE_CAP)
    var metrics_cache = SmallLru[MetricsKey, MetricsValue](METRICS_CACHE_CAP)
    var ascii_cache = SmallLru[PlanKey, AsciiTableState](ASCII_CACHE_CAP)
    var ascii_hot = AsciiHotCache()
    var ascii_hits = UInt64(0)
    return shape_paragraph_runs_with_caches(
        builder,
        collection,
        analysis,
        flattened,
        text,
        char_byte_offsets,
        face_cache,
        data_cache,
        instance_cache,
        plan_cache,
        metrics_cache,
        ascii_cache,
        ascii_hot,
        ascii_hits,
        True,
    )


def shape_paragraph_runs_with_caches(
    mut builder: ShapedParagraphBuilder,
    collection: FontCollection,
    analysis: Analysis,
    flattened: FlattenedSpans,
    text: String,
    mut char_byte_offsets: List[UInt32],
    mut face_cache: FaceBucketCache,
    mut data_cache: SmallLru[DataKey, ShaperData],
    mut instance_cache: SmallLru[InstanceKey, ShaperInstance],
    mut plan_cache: SmallLru[PlanKey, ShapePlan],
    mut metrics_cache: SmallLru[MetricsKey, MetricsValue],
    mut ascii_cache: SmallLru[PlanKey, AsciiTableState],
    mut ascii_hot: AsciiHotCache,
    mut ascii_hits: UInt64,
    ascii_fast_path: Bool,
) raises -> Bool:
    """Shapes contiguous `(style, grapheme face, script, bidi level)` groups into the builder.

    The fallback run-shaper is uncached; the supplied face cache persists coverage queries across
    paragraphs. Adjacent graphemes that resolve to the same shaping instance are merged.
    """
    face_cache.begin_shape()
    var offsets = _char_offsets(text)
    if len(offsets) != analysis.char_len() + 1:
        return False
    var family_buf = List[FamilyId]()
    var run_idx = 0
    while run_idx < len(flattened.runs):
        ref first_style_run = flattened.runs[run_idx]
        var style_idx = Int(first_style_run.style_index)
        if style_idx < 0 or style_idx >= len(flattened.styles):
            return False
        ref style = flattened.styles[style_idx]
        var span_char_start = first_style_run.char_start
        var span_char_end = first_style_run.char_end
        var span_byte_end = first_style_run.byte_end
        var next_run_idx = run_idx + 1
        while next_run_idx < len(flattened.runs):
            ref next_style_run = flattened.runs[next_run_idx]
            var next_style_idx = Int(next_style_run.style_index)
            if next_style_idx < 0 or next_style_idx >= len(flattened.styles):
                return False
            ref next_style = flattened.styles[next_style_idx]
            if (
                next_style_run.char_start != span_char_end
                or next_style_run.byte_start != span_byte_end
                or not _same_shaping_style(style, next_style)
                or not style.same_font_query_as(next_style)
            ):
                break
            span_char_end = next_style_run.char_end
            span_byte_end = next_style_run.byte_end
            next_run_idx += 1
        var current_face = Optional[SelectedFace]()
        var current_script = Script.default()
        var current_level = analysis.paragraph_level
        var current_emoji = False
        var group_char_start = 0
        var group_char_end = 0
        var group_byte_start = 0
        var group_byte_end = 0
        var char_at = span_char_start
        while char_at < span_char_end:
            var cluster_end = char_at + 1
            while (
                cluster_end < span_char_end
                and not analysis.info[cluster_end].is_grapheme_start()
            ):
                cluster_end += 1
            var byte_start = offsets[char_at]
            var byte_end = offsets[cluster_end]
            var cluster = GraphemeCluster()
            cluster.populate(
                text,
                analysis.info,
                char_at,
                cluster_end,
                byte_start,
                byte_end,
            )
            var raw_script = analysis.info[char_at].script
            var script = script_to_iso15924(raw_script)
            if is_neutral_script(raw_script):
                if current_face:
                    script = current_script
                else:
                    var lookahead = cluster_end
                    while (
                        lookahead < span_char_end
                        and is_neutral_script(analysis.info[lookahead].script)
                    ):
                        lookahead += 1
                    if lookahead < span_char_end:
                        script = script_to_iso15924(
                            analysis.info[lookahead].script
                        )
            var level = analysis.level_at(char_at)
            var selected_opt = face_cache.select_face_for_cluster_cached(
                collection,
                UInt32(style_idx),
                style.families.copy(),
                style.attributes(),
                script,
                style.locale,
                cluster,
                family_buf,
            )
            if not selected_opt:
                return False
            var selected = selected_opt.take()
            var same_group = False
            if current_face:
                same_group = (
                    current_face.value().same_instance(selected.copy())
                    and current_script == script
                    and current_level == level
                    and current_emoji == cluster.is_emoji()
                )
            if same_group:
                group_char_end = cluster_end
                group_byte_end = byte_end
            else:
                if current_face:
                    if not _flush_itemized_group(
                        builder,
                        collection,
                        current_face.value().copy(),
                        text,
                        group_char_start,
                        group_char_end,
                        group_byte_start,
                        group_byte_end,
                        analysis.info,
                        flattened.char_style_indices,
                        style,
                        UInt32(style_idx),
                        current_script,
                        current_level,
                        char_byte_offsets,
                        data_cache,
                        instance_cache,
                        plan_cache,
                        metrics_cache,
                        ascii_cache,
                        ascii_hot,
                        ascii_hits,
                        ascii_fast_path,
                    ):
                        return False
                current_face = Optional[SelectedFace](selected.copy())
                current_script = script
                current_level = level
                current_emoji = cluster.is_emoji()
                group_char_start = char_at
                group_char_end = cluster_end
                group_byte_start = byte_start
                group_byte_end = byte_end
            char_at = cluster_end
        if current_face:
            if not _flush_itemized_group(
                builder,
                collection,
                current_face.value().copy(),
                text,
                group_char_start,
                group_char_end,
                group_byte_start,
                group_byte_end,
                analysis.info,
                flattened.char_style_indices,
                style,
                UInt32(style_idx),
                current_script,
                current_level,
                char_byte_offsets,
                data_cache,
                instance_cache,
                plan_cache,
                metrics_cache,
                ascii_cache,
                ascii_hot,
                ascii_hits,
                ascii_fast_path,
            ):
                return False
        run_idx = next_run_idx
    return True
