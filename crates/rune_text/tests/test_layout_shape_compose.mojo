# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape/compose_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.layout.shape.compose import (
    ComposeScratch,
    InlineFeatures,
    Prop,
    ResolvedVariations,
    SpanArena,
    push_inline_boxes,
    resolve_engine_variations,
    push_span_props,
    resolve_family_stack_split,
    resolve_default_features,
)
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection, FamilyId
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_core.tok import OpticalSize, TextStyle
from rune_image.pixels.mod import Pixels
from rune_text_types.engine_types import InlineBox, LineHeight
from rune_text_types.tt_boxes import SpanBox, SpanBoxRun
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.engine_types import ByteTag, Feature, Variation
from rune_text_types.tt_pill import BareIcon, Replace
from rune_text_types.tt_span import LineHeightMode, PILL_BOX, Span as TextSpan
from rune_text_types.tt_locale import FontWeight, GenericFamily, Language
from rune_text.layout.shape_styles.mod import FamilyStack as CssFamilyStack, PillChip, ShapeScratch


def test_compose_scratch_clears_and_caps_all_sweep_vectors() raises:
    var scratch = ComposeScratch()
    for i in range(24):
        scratch.cuts.append(i)
        scratch.events.append((i, i + 2, i))
        scratch.active.append((i, i + 1))
    assert_true(scratch.total_capacity() >= 72)
    scratch.clear_bounded(2)
    assert_equal(len(scratch.cuts), 0)
    assert_equal(len(scratch.events), 0)
    assert_equal(len(scratch.active), 0)
    assert_true(scratch.total_capacity() <= 6)

    var features = List[Feature]()
    for i in range(6):
        features.append(Feature.new(ByteTag(116, 110, 117, UInt8(i)), UInt16(i + 1)))
    var inline = InlineFeatures.from_slice(features)
    assert_equal(inline.len(), 6)
    assert_true(not inline.is_heap())
    assert_equal(inline.heap_bytes(), 0)
    assert_equal(inline.as_slice()[5].value, UInt16(6))

    features.append(Feature.new(ByteTag(115, 115, 48, 49), UInt16(7)))
    var spilled = InlineFeatures.from_slice(features)
    assert_equal(spilled.len(), 7)
    assert_true(spilled.is_heap())
    assert_true(spilled.heap_bytes() > 0)

    var one_axes = List[Variation]()
    one_axes.append(Variation.new(ByteTag(111, 112, 115, 122), 14.0))
    var one = ResolvedVariations.from_slice(one_axes)
    assert_equal(one.len(), 1)
    assert_equal(one.as_slice()[0].value, Float32(14.0))
    assert_equal(one.heap_bytes(), 0)

    var unligated = List[Feature]()
    unligated.append(Feature.new(ByteTag(108, 105, 103, 97), UInt16(0)))
    var mono = resolve_default_features(
        True, False, False, features, None, None, unligated, None
    )
    assert_equal(mono.kind, 1)
    assert_equal(Int(mono.as_slice().unsafe_ptr()), Int(unligated.unsafe_ptr()))
    assert_equal(mono.into_list()[0].value, UInt16(0))

    var style_features = List[Feature]()
    style_features.append(Feature.new(ByteTag(116, 110, 117, 109), UInt16(1)))
    var inline_defaults = resolve_default_features(
        False, True, True, style_features, None, None, unligated, None
    )
    assert_equal(inline_defaults.kind, 2)
    assert_equal(len(inline_defaults.as_slice()), 3)
    assert_equal(inline_defaults.as_slice()[0].tag, ByteTag(108, 105, 103, 97))
    assert_equal(inline_defaults.as_slice()[2].tag, ByteTag(116, 110, 117, 109))

    var many_features = List[Feature]()
    for i in range(5):
        many_features.append(Feature.new(ByteTag(115, 115, 48, UInt8(49 + i)), UInt16(1)))
    var spilled_defaults = resolve_default_features(
        False, True, True, many_features, None, None, unligated, None
    )
    assert_equal(spilled_defaults.kind, 3)
    assert_equal(len(spilled_defaults.as_slice()), 7)

    var style = TextStyle(14.0, 400.0)
    var no_axes = List[Variation]()
    var auto_opsz = resolve_engine_variations(style, 14.0, no_axes)
    assert_equal(auto_opsz.kind, 1)
    assert_equal(auto_opsz.as_slice()[0].tag, ByteTag(111, 112, 115, 122))
    assert_equal(auto_opsz.as_slice()[0].value, Float32(14.0))

    style.variations = String("'wght' 550, 'opsz' 12")
    var hidden_axes = List[Variation]()
    hidden_axes.append(Variation.new(ByteTag(119, 100, 116, 104), 105.0))
    var resolved_axes = resolve_engine_variations(style, 14.0, hidden_axes)
    assert_equal(resolved_axes.kind, 2)
    assert_equal(resolved_axes.len(), 3)
    assert_equal(resolved_axes.as_slice()[0].tag, ByteTag(119, 103, 104, 116))
    assert_equal(resolved_axes.as_slice()[0].value, Float32(550.0))
    assert_equal(resolved_axes.as_slice()[1].tag, ByteTag(111, 112, 115, 122))
    assert_equal(resolved_axes.as_slice()[1].value, Float32(12.0))
    assert_equal(resolved_axes.as_slice()[2].tag, ByteTag(119, 100, 116, 104))
    assert_equal(resolved_axes.as_slice()[2].value, Float32(105.0))

    style.optical_size = OpticalSize.Fixed(9.0)
    style.variations = String("")
    var fixed_opsz = resolve_engine_variations(style, 14.0, no_axes)
    assert_equal(fixed_opsz.kind, 1)
    assert_equal(fixed_opsz.as_slice()[0].value, Float32(9.0))


def test_family_stack_split_tracks_resolved_primary_ids() raises:
    var fonts = FontCollection()
    var sans = List[FamilyId]()
    sans.append(FamilyId(7))
    sans.append(FamilyId(8))
    fonts.set_generic_families(GenericFamily.SansSerif, sans)
    var serif = List[FamilyId]()
    serif.append(FamilyId(8))
    serif.append(FamilyId(9))
    fonts.set_generic_families(GenericFamily.Serif, serif)

    var aliases = FamilyAliases()
    var css = List[FontFamilyName]()
    css.append(FontFamilyName.Generic(GenericFamily.SansSerif))
    css.append(FontFamilyName.Generic(GenericFamily.Serif))
    var stack = resolve_family_stack_split(fonts, aliases, css, 1)
    assert_equal(stack.len(), 3)
    assert_equal(stack.explicit_len(), 2)
    assert_equal(stack.as_slice()[0].raw, 7)
    assert_equal(stack.as_slice()[1].raw, 8)
    assert_equal(stack.as_slice()[2].raw, 9)

    var default_families = FamilyStack.new()
    default_families.push(FamilyId(7))
    var default_span = SpanInput.plain(default_families^, 14.0)
    var arena = SpanArena()
    arena.push((1, 5), Prop.FontSize(16.0))
    arena.push((3, 7), Prop.FontSize(18.0))
    var composed = arena.compose(String("abcdefgh"), default_span)
    assert_equal(len(composed), 2)
    assert_equal(composed[0].range.start, 1)
    assert_equal(composed[0].range.end, 3)
    assert_equal(composed[0].font_size, Float32(16.0))
    assert_equal(composed[1].range.start, 3)
    assert_equal(composed[1].range.end, 7)
    assert_equal(composed[1].font_size, Float32(18.0))

    var style_span = TextSpan(0, 4)
    style_span.size = Optional[Float32](18.0)
    style_span.weight = Optional[Float32](600.0)
    style_span.italic = True
    var style_spans = List[TextSpan]()
    style_spans.append(style_span^)
    var scratch = ShapeScratch()
    var span_hidden_axes = List[Variation]()
    span_hidden_axes.append(Variation.new(ByteTag(119, 103, 104, 116), 700.0))
    scratch.push_span_axes(Optional[List[Variation]](span_hidden_axes^))
    scratch.push_span_spacing(Optional[Tuple[Float32, Float32]]((Float32(2.0), Float32(0.0))))
    var css_families = List[FontFamilyName]()
    css_families.append(FontFamilyName.Generic(GenericFamily.SansSerif))
    var css_stack = CssFamilyStack.from_slice(css_families)
    scratch.mark_resolved_styles_dirty()
    scratch.resolved_styles.families.append(((0, 4), css_stack^))
    scratch.resolved_styles.family_primary_lens.append(1)
    var style_features = List[Feature]()
    style_features.append(Feature.new(ByteTag(116, 110, 117, 109), UInt16(1)))
    scratch.resolved_styles.features.append(((0, 4), style_features^))
    var language = Language.parse(String("fr"))
    scratch.resolved_styles.locales.append(((0, 4), language.value))
    var props_arena = SpanArena()
    var base_axes = List[Variation]()
    var plain_style = TextStyle(14.0, 400.0)
    push_span_props(
        props_arena,
        fonts,
        aliases,
        String("text"),
        style_spans,
        plain_style,
        2.0,
        LineHeightMode.Relative,
        1.5,
        None,
        None,
        base_axes,
        0.0,
        False,
        True,
        scratch,
    )
    var prop_default_families = FamilyStack.new()
    prop_default_families.push(FamilyId(7))
    var prop_default = SpanInput.plain(prop_default_families^, 14.0)
    var shaped = props_arena.compose(String("text"), prop_default)
    assert_equal(len(shaped), 1)
    assert_equal(shaped[0].span_id, UInt32(1))
    assert_equal(shaped[0].font_size, Float32(36.0))
    assert_true(shaped[0].weight == FontWeight.new(600.0))
    assert_true(shaped[0].font_style.is_italic())
    assert_equal(shaped[0].letter_spacing, Float32(4.0))
    assert_equal(shaped[0].families.len(), 2)
    assert_equal(shaped[0].families.explicit_len(), 2)
    assert_equal(len(shaped[0].features), 3)
    assert_equal(shaped[0].features[0].tag, ByteTag(108, 105, 103, 97))
    assert_equal(shaped[0].features[2].tag, ByteTag(116, 110, 117, 109))
    assert_equal(shaped[0].locale.value().as_str(), String("fr"))
    assert_equal(len(shaped[0].variations), 2)
    assert_equal(shaped[0].variations[0].tag, ByteTag(111, 112, 115, 122))
    assert_equal(shaped[0].variations[0].value, Float32(18.0))
    assert_equal(shaped[0].variations[1].tag, ByteTag(119, 103, 104, 116))
    assert_equal(shaped[0].variations[1].value, Float32(700.0))
    match shaped[0].line_height:
        case LineHeight.FontSizeRelative(value):
            assert_equal(value, Float32(1.5))
        case _:
            assert_true(False)
    scratch.clear_for_reuse()
    assert_equal(len(scratch.span_axes), 0)
    assert_equal(len(scratch.span_spacing), 0)
    assert_equal(len(scratch.resolved_styles.families), 0)
    assert_equal(len(scratch.resolved_styles.features), 0)
    assert_equal(len(scratch.resolved_styles.locales), 0)

    var replacement_chips = List[PillChip]()
    var replacement = PillChip(0, 1)
    replacement.bare = Optional[BareIcon[Pixels]](BareIcon[Pixels](
        10.0, 0.0, 2.0, None,
        Optional[Replace](Replace(4.0, 3.0, 1.0, 0.0, 0.0)), None, None,
    ))
    replacement_chips.append(replacement^)
    var boxes = List[SpanBoxRun]()
    boxes.append(SpanBoxRun(0, 1, SpanBox.new().pad_x(1.0, 2.0)))
    var empty_no_wrap = List[Tuple[UInt32, UInt32]]()
    var shape = ShapeScratch()
    shape.populate_inline_extras(String("x"), replacement_chips, boxes, empty_no_wrap, 14.0, 2.0)
    shape.push_placed_box(InlineBox.new(99, 0, 2.0, 3.0))
    var inline_boxes = List[InlineBox]()
    var pill_arena = SpanArena()
    push_inline_boxes(pill_arena, shape, inline_boxes)
    assert_equal(len(inline_boxes), 5)
    assert_equal(inline_boxes[0].index, 0)
    assert_equal(inline_boxes[0].id, PILL_BOX)
    assert_equal(inline_boxes[0].width, Float32(8.0))
    assert_equal(inline_boxes[0].height, Float32(8.0))
    assert_equal(inline_boxes[0].baseline.value(), Float32(6.0))
    assert_true(not inline_boxes[0].keep_with_next)
    assert_equal(inline_boxes[1].id, UInt64(1) << 61)
    assert_equal(inline_boxes[2].id, UInt64(99))
    assert_equal(inline_boxes[3].id, PILL_BOX | UInt64(1))
    assert_equal(inline_boxes[4].id, (UInt64(1) << 61) | UInt64(1))
    var pill_default_families = FamilyStack.new()
    pill_default_families.push(FamilyId(7))
    var pill_default = SpanInput.plain(pill_default_families^, 14.0)
    var pill_spans = pill_arena.compose(String("x"), pill_default)
    assert_equal(len(pill_spans), 1)
    assert_equal(pill_spans[0].range.start, 0)
    assert_equal(pill_spans[0].range.end, 1)
    assert_equal(pill_spans[0].font_size.to_bits(), Float32(1.0e-3).to_bits())
    assert_equal(pill_spans[0].letter_spacing, Float32(0.0))
    match pill_spans[0].line_height:
        case LineHeight.Absolute(height):
            assert_equal(height, Float32(0.0))
        case _:
            assert_true(False)

    var heap_arena = SpanArena()
    for i in range(40):
        heap_arena.push((0, 100 - i), Prop.FontSize(Float32(i + 1)))
    var heap_default_families = FamilyStack.new()
    heap_default_families.push(FamilyId(7))
    var heap_default = SpanInput.plain(heap_default_families^, 14.0)
    var heap_spans = heap_arena.compose(String("x" * 100), heap_default)
    assert_equal(len(heap_spans), 40)
    assert_equal(heap_spans[0].range.start, 0)
    assert_equal(heap_spans[0].range.end, 61)
    assert_equal(heap_spans[0].font_size, Float32(40.0))
    assert_equal(heap_spans[39].range.start, 99)
    assert_equal(heap_spans[39].range.end, 100)
    assert_equal(heap_spans[39].font_size, Float32(1.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
