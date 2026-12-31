from std.collections import List
from rune_text.layout.shape_styles.mod import FamilyStack, PillChip, ShapeScratch
from rune_text.layout.shape_styles.spans import ResolvedSpanStyles, push_script_stack, resized_span_ranges
from rune_text_types.tt_boxes import SpanBox, SpanBoxRun
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import LineHeightMode, Span, SpanStyle


def main():
    var text = String("aébc")
    var spans = List[Span]()
    spans.append(Span(0, 1).with_size(15.0))
    spans.append(Span(1, 3).with_size(16.0))
    spans.append(Span(2, 4).with_size(17.0))
    spans.append(Span(3, 99).with_size(18.0))
    spans.append(Span(99, 100).with_size(19.0))
    var styles = List[SpanStyle]()
    styles.append(SpanStyle(0, 4).line_height_mode(LineHeightMode.Relative))
    var ranges = resized_span_ranges(text, spans, styles)
    var line = String("ranges")
    for i in range(len(ranges)):
        line += " " + String(ranges[i][0]) + ":" + String(ranges[i][1])
    print(line)

    var families = List[FontFamilyName]()
    families.append(FontFamilyName.named("Inter"))
    var first = FamilyStack.from_slice(families)
    first.mark_shared(11)
    var second = first.copy()
    var third = first.copy()
    third.mark_shared(12)
    var fourth = first.copy()
    fourth.mark_shared(0)
    var resolved = ResolvedSpanStyles()
    push_script_stack(resolved, (0, 2), first)
    push_script_stack(resolved, (2, 4), second)
    push_script_stack(resolved, (4, 5), third)
    push_script_stack(resolved, (5, 6), fourth)
    var scripts = String("scripts")
    for i in range(len(resolved.scripts)):
        scripts += (
            " " + String(resolved.scripts[i][0][0]) + ":"
            + String(resolved.scripts[i][0][1]) + ":"
            + String(resolved.scripts[i][1].shared_id)
        )
    print(scripts)

    var inline_text = String("xé\ny")
    var chips = List[PillChip]()
    chips.append(PillChip(0, 1))
    chips.append(PillChip(1, 3))
    chips.append(PillChip(0, 4))
    var boxes = List[SpanBoxRun]()
    boxes.append(SpanBoxRun(0, 3, SpanBox.new().pad_x(1.0, 2.0)))
    var no_wrap = List[Tuple[UInt32, UInt32]]()
    no_wrap.append((UInt32(0), UInt32(3)))
    no_wrap.append((UInt32(1), UInt32(4)))
    no_wrap.append((UInt32(4), UInt32(5)))
    var scratch = ShapeScratch()
    scratch.populate_inline_extras(inline_text, chips, boxes, no_wrap, 14.0, 2.0)
    var pills_line = String("pills")
    for i in range(len(scratch.pills)):
        pills_line += (
            " " + String(scratch.pills[i].range[0]) + ":"
            + String(scratch.pills[i].range[1]) + ":"
            + String(Int(scratch.pills[i].lead)) + ":"
            + String(Int(scratch.pills[i].trail))
        )
    print(pills_line)
    var boxes_line = String("boxes")
    for i in range(len(scratch.padded_boxes)):
        boxes_line += (
            " " + String(scratch.padded_boxes[i][1][0]) + ":"
            + String(scratch.padded_boxes[i][1][1]) + ":"
            + String(scratch.padded_boxes[i][2]) + ":"
            + String(scratch.padded_boxes[i][3])
        )
    print(boxes_line)
    var no_wrap_line = String("nowrap")
    for i in range(len(scratch.no_wrap)):
        no_wrap_line += " " + String(scratch.no_wrap[i][0]) + ":" + String(scratch.no_wrap[i][1])
    print(no_wrap_line)
