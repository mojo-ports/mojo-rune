from std.collections import List
from rune_text.layout.shape.compose import ComposeScratch, Prop, SpanArena, push_inline_boxes, push_span_props, resolve_family_stack_split
from rune_text.engine.spans import SpanInput
from rune_text.engine.family_stack import FamilyStack
from rune_text_fonts.collection import FontCollection, FamilyId
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_image.pixels.mod import Pixels
from rune_text_types.engine_types import ByteTag, Feature, InlineBox, LineHeight, Variation
from rune_text_types.tt_boxes import SpanBox, SpanBoxRun
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import FontWeight, GenericFamily, Language
from rune_text_types.tt_pill import BareIcon, Replace
from rune_text_types.tt_span import LineHeightMode, PILL_BOX, Span as TextSpan
from rune_text.layout.shape_styles.mod import FamilyStack as CssFamilyStack, PillChip, ShapeScratch
from rune_core.tok import TextStyle


def main() raises:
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
    var line = String("stack explicit ") + String(stack.explicit_len()) + " ids"
    for id in stack.as_slice():
        line += " " + String(id.raw)
    print(line)

    var scratch = ComposeScratch()
    for i in range(24):
        scratch.cuts.append(i)
        scratch.events.append((i, i + 2, i))
        scratch.active.append((i, i + 1))
    scratch.clear_bounded(2)
    print(
        "scratch " + String(len(scratch.cuts)) + " "
        + String(len(scratch.events)) + " " + String(len(scratch.active))
    )

    var family = FamilyStack.new()
    family.push(FamilyId(7))
    var defaults = SpanInput.plain(family^, 14.0)
    var arena = SpanArena()
    arena.push((1, 5), Prop.FontSize(16.0))
    arena.push((3, 7), Prop.FontSize(18.0))
    var spans = arena.compose(String("abcdefgh"), defaults)
    var composed = String("composed")
    for i in range(len(spans)):
        var span = spans[i].copy()
        composed += (
            " " + String(span.range.start) + ":" + String(span.range.end)
            + ":" + String(span.font_size)
        )
    print(composed)

    var chips = List[PillChip]()
    var replacement = PillChip(0, 1)
    replacement.bare = Optional[BareIcon[Pixels]](BareIcon[Pixels](
        10.0, 0.0, 2.0, None,
        Optional[Replace](Replace(4.0, 3.0, 1.0, 0.0, 0.0)), None, None,
    ))
    chips.append(replacement^)
    var boxes = List[SpanBoxRun]()
    boxes.append(SpanBoxRun(0, 1, SpanBox.new().pad_x(1.0, 2.0)))
    var no_wrap = List[Tuple[UInt32, UInt32]]()
    var shape = ShapeScratch()
    shape.populate_inline_extras(String("x"), chips, boxes, no_wrap, 14.0, 2.0)
    shape.push_placed_box(InlineBox.new(99, 0, 2.0, 3.0))
    var inline_boxes = List[InlineBox]()
    var inline_arena = SpanArena()
    push_inline_boxes(inline_arena, shape, inline_boxes)
    var inline = String("inline ") + String(len(inline_boxes))
    for box in inline_boxes:
        inline += " " + String(box.index) + ":" + String(box.id)
    print(inline)
    var hidden = inline_arena.compose(String("x"), defaults)
    var hidden_line = String("hidden")
    for i in range(len(hidden)):
        var span = hidden[i].copy()
        var line_height = Float32(-1.0)
        match span.line_height:
            case LineHeight.Absolute(value):
                line_height = value
            case _:
                pass
        hidden_line += (
            " " + String(span.range.start) + ":" + String(span.range.end)
            + ":" + String(span.font_size) + ":" + String(line_height)
            + ":" + String(span.letter_spacing) + ":" + String(span.word_spacing)
        )
    print(hidden_line)

    var heap_arena = SpanArena()
    for i in range(40):
        heap_arena.push((0, 100 - i), Prop.FontSize(Float32(i + 1)))
    var heap_defaults = FamilyStack.new()
    heap_defaults.push(FamilyId(7))
    var heap_spans = heap_arena.compose(String("x" * 100), SpanInput.plain(heap_defaults^, 14.0))
    print(
        "heap " + String(len(heap_spans)) + " "
        + String(heap_spans[0].range.start) + ":" + String(heap_spans[0].range.end)
        + ":" + String(heap_spans[0].font_size) + " "
        + String(heap_spans[39].range.start) + ":" + String(heap_spans[39].range.end)
        + ":" + String(heap_spans[39].font_size)
    )

    var style_span = TextSpan(0, 4)
    style_span.size = Optional[Float32](18.0)
    style_span.weight = Optional[Float32](600.0)
    style_span.italic = True
    var style_spans = List[TextSpan]()
    style_spans.append(style_span^)
    var style_scratch = ShapeScratch()
    var span_axes = List[Variation]()
    span_axes.append(Variation.new(ByteTag(119, 103, 104, 116), 700.0))
    style_scratch.push_span_axes(Optional[List[Variation]](span_axes^))
    style_scratch.push_span_spacing(Optional[Tuple[Float32, Float32]]((Float32(2.0), Float32(0.0))))
    var css_families = List[FontFamilyName]()
    css_families.append(FontFamilyName.Generic(GenericFamily.SansSerif))
    var css_stack = CssFamilyStack.from_slice(css_families)
    style_scratch.mark_resolved_styles_dirty()
    style_scratch.resolved_styles.families.append(((0, 4), css_stack^))
    style_scratch.resolved_styles.family_primary_lens.append(1)
    var features = List[Feature]()
    features.append(Feature.new(ByteTag(116, 110, 117, 109), UInt16(1)))
    style_scratch.resolved_styles.features.append(((0, 4), features^))
    var lang = Language.parse(String("fr"))
    style_scratch.resolved_styles.locales.append(((0, 4), lang.value))
    var style_arena = SpanArena()
    var base_axes = List[Variation]()
    var style = TextStyle(14.0, 400.0)
    push_span_props(
        style_arena, fonts, aliases, String("text"), style_spans, style, 2.0,
        LineHeightMode.Relative, 1.5, None, None, base_axes, 0.0, False, True,
        style_scratch,
    )
    var style_defaults = FamilyStack.new()
    style_defaults.push(FamilyId(7))
    var styled = style_arena.compose(String("text"), SpanInput.plain(style_defaults^, 14.0))
    var lh = Float32(-1.0)
    match styled[0].line_height:
        case LineHeight.FontSizeRelative(value):
            lh = value
        case _:
            pass
    print(
        "spanprops " + String(styled[0].range.start) + ":" + String(styled[0].range.end)
        + ":" + String(styled[0].span_id) + ":" + String(styled[0].font_size)
        + ":" + String(styled[0].weight.value()) + ":" + String(Int(styled[0].font_style.is_italic()))
        + ":" + String(lh) + ":" + String(styled[0].letter_spacing)
        + ":" + String(styled[0].families.len()) + ":" + String(len(styled[0].features))
        + ":" + String(len(styled[0].variations)) + ":" + styled[0].locale.value().as_str()
    )
