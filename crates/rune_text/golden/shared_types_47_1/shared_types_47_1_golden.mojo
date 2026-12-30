# Golden driver for pure helpers from paragraphs/types/piece.rs. See main.rs.
from std.collections import List
from rune_core.text import Affinity
from rune_text import shared_types_47_1 as shared
from rune_text.engine.breaker.mod import BrokenParagraph, LineRecord
from rune_text_types.tt_boxes import SpanBox, SpanBoxRun
from rune_text_types.tt_span import Span
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_edit_hint_records import (
    DisplaySplice,
    EditHintRecord,
    EditSplice,
)
from rune_text_types.engine_types import BreakReason


def keep_name(value: shared.Keep) -> String:
    if value == shared.Keep.Cached:
        return "Cached"
    if value == shared.Keep.Owned:
        return "Owned"
    return "Secret"


def line_end(value: Int) -> shared.LineEnd:
    if value == 0:
        return shared.LineEnd.SoftWrap
    if value == 1:
        return shared.LineEnd.HardBreak
    return shared.LineEnd.EndOfText


def line_end_name(value: shared.LineEnd) -> String:
    match value:
        case shared.LineEnd.SoftWrap:
            return "SoftWrap"
        case shared.LineEnd.HardBreak:
            return "HardBreak"
        case shared.LineEnd.EndOfText:
            return "EndOfText"


def caret_side(value: Int) -> shared.CaretSide:
    return (
        shared.CaretSide.Upstream if value == 0 else shared.CaretSide.Downstream
    )


def caret_side_name(value: shared.CaretSide) -> String:
    return "Upstream" if value == shared.CaretSide.Upstream else "Downstream"


def draw(mut state: UInt64) -> UInt64:
    state = state ^ (state << 13)
    state = state ^ (state >> 7)
    state = state ^ (state << 17)
    return state


def fmt_pairs(values: List[Tuple[UInt32, UInt32]]) -> String:
    var out = String("")
    for i in range(len(values)):
        if i > 0:
            out += ";"
        out += String(Int(values[i][0])) + "," + String(Int(values[i][1]))
    return out


def fmt_spans(values: List[Span]) -> String:
    var out = String("")
    for i in range(len(values)):
        if i > 0:
            out += ";"
        out += (
            String(Int(values[i].start))
            + ","
            + String(Int(values[i].end))
            + ","
            + String(Int(values[i].italic))
        )
    return out


def fmt_pills(values: List[PillChip[Int]]) -> String:
    var out = String("")
    for i in range(len(values)):
        if i > 0:
            out += ";"
        out += String(Int(values[i].start)) + "," + String(Int(values[i].end))
    return out


def fmt_boxes(values: List[SpanBoxRun]) -> String:
    var out = String("")
    for i in range(len(values)):
        if i > 0:
            out += ";"
        out += (
            String(Int(values[i].start))
            + ","
            + String(Int(values[i].end))
            + ","
            + String(Int(values[i].style.pad_left()))
            + ","
            + String(Int(values[i].style.pad_right()))
            + ","
            + String(Int(values[i].style.is_open_start()))
            + ","
            + String(Int(values[i].style.is_open_end()))
        )
    return out


def fmt_bounds(value: Optional[Tuple[Int, Int]]) -> String:
    if value:
        return (
            "some|" + String(value.value()[0]) + "|" + String(value.value()[1])
        )
    return "none"


def main():
    var keeps = List[shared.Keep]()
    keeps.append(shared.Keep.Cached)
    keeps.append(shared.Keep.Owned)
    keeps.append(shared.Keep.Secret)
    for i in range(3):
        var ending = line_end(i)
        print(
            "variant|"
            + keep_name(keeps[i])
            + "|1|"
            + line_end_name(ending)
            + "|1"
        )
    var upstream = caret_side(0)
    var downstream = caret_side(1)
    print(
        "side|"
        + caret_side_name(upstream)
        + "|"
        + caret_side_name(downstream)
        + "|1|1"
    )

    var width_state: UInt64 = 0x9E37_79B9_7F4A_7C15
    var top2 = shared.Top2Width.default()
    for i in range(1000):
        width_state = draw(width_state)
        var width = Float32(width_state % 65)
        top2.push(width)
        print(
            "top|"
            + String(i)
            + "|"
            + String(Int(top2.max.to_bits()))
            + "|"
            + String(Int(top2.second.to_bits()))
            + "|"
            + String(Int(top2.max_count))
        )

    var clusters = List[shared.VisualCluster]()
    clusters.append(
        shared.VisualCluster(
            shared.ByteRange(3, 5), shared.FloatRange(-2.0, 6.5)
        )
    )
    var carets = List[shared.CaretStop]()
    carets.append(shared.CaretStop(3, shared.CaretSide.Downstream, -2.0))
    carets.append(shared.CaretStop(5, shared.CaretSide.Upstream, 6.5))
    var line = shared.MeasuredLine(
        shared.ByteRange(2, 7),
        shared.LineEnd.SoftWrap,
        Float32(1.0),
        Float32(4.0),
        Float32(3.0),
        Float32(5.0),
        Float32(7.0),
        clusters^,
        carets^,
    )
    var measured = shared.MeasuredText()
    measured.lines.append(line^)
    ref measured_line = measured.lines[0]
    print(
        "measured|"
        + String(Int(measured.width().to_bits()))
        + "|"
        + String(Int(measured.full_width().to_bits()))
        + "|"
        + String(Int(measured.height().to_bits()))
        + "|"
        + String(measured_line.bytes.start)
        + "|"
        + String(measured_line.bytes.end)
        + "|"
        + line_end_name(measured_line.end)
        + "|"
        + String(Int(measured_line.top.to_bits()))
        + "|"
        + String(Int(measured_line.height.to_bits()))
        + "|"
        + String(Int(measured_line.baseline.to_bits()))
        + "|"
        + String(Int(measured_line.advance.to_bits()))
        + "|"
        + String(Int(measured_line.full_advance.to_bits()))
        + "|"
        + String(measured_line.clusters[0].bytes.start)
        + "|"
        + String(measured_line.clusters[0].bytes.end)
        + "|"
        + String(Int(measured_line.clusters[0].x.start.to_bits()))
    )
    print(
        "measured-tail|"
        + String(Int(measured_line.clusters[0].x.end.to_bits()))
        + "|"
        + String(measured_line.carets[0].byte)
        + "|"
        + String(
            Int(measured_line.carets[0].side == shared.CaretSide.Downstream)
        )
        + "|"
        + String(Int(measured_line.carets[0].x.to_bits()))
        + "|"
        + String(measured_line.carets[1].byte)
        + "|"
        + String(Int(measured_line.carets[1].side == shared.CaretSide.Upstream))
    )

    var soft = BrokenParagraph.empty()
    soft.lines.append(
        LineRecord.new(
            0, 1, BreakReason.Regular, 0.0, 8.0, 14.0, 16.0
        ).with_byte_range(0, 3)
    )
    soft.lines.append(
        LineRecord.new(
            1, 2, BreakReason.NoBreak, 16.0, 24.0, 30.0, 16.0
        ).with_byte_range(3, 6)
    )
    for at in [0, 3, 6]:
        for side in range(2):
            var affinity = (
                Affinity.Downstream if side == 0 else Affinity.Upstream
            )
            var selected = shared.line_for_cursor(soft, at, affinity)
            print(
                "cursor|soft|"
                + String(at)
                + "|"
                + String(side)
                + "|"
                + String(selected.value()[0])
            )
    var explicit_layout = BrokenParagraph.empty()
    explicit_layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.Explicit, 0.0, 8.0, 14.0, 16.0
        ).with_byte_range(0, 3)
    )
    explicit_layout.lines.append(
        LineRecord.new(
            1, 2, BreakReason.NoBreak, 16.0, 24.0, 30.0, 16.0
        ).with_byte_range(3, 6)
    )
    var after_newline = shared.line_for_cursor(
        explicit_layout, 3, Affinity.Upstream
    )
    print("cursor|explicit|3|1|" + String(after_newline.value()[0]))

    var direct_edit = EditSplice(1, 2, 10, 20, 6, 0, 6)
    var direct = EditHintRecord(
        0,
        0,
        9,
        2,
        20,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](direct_edit),
    )
    print(
        "edit|direct|"
        + fmt_bounds(
            shared.verified_edit_bounds(
                1, 10, 11, direct, 17, "hello brave world"
            )
        )
    )
    var first = EditSplice(1, 2, 10, 20, 1, 1, 2)
    var second = EditSplice(2, 3, 20, 30, 8, 1, 1)
    var chained = EditHintRecord(
        0,
        0,
        9,
        3,
        30,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](first),
        Optional[EditSplice](second),
    )
    print(
        "edit|chained|"
        + fmt_bounds(
            shared.verified_edit_bounds(1, 10, 10, chained, 11, "abcdefghijk")
        )
    )
    var bad_hash = EditHintRecord(
        0,
        0,
        9,
        2,
        21,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](direct_edit),
    )
    print(
        "edit|bad-hash|"
        + fmt_bounds(
            shared.verified_edit_bounds(
                1, 10, 11, bad_hash, 17, "hello brave world"
            )
        )
    )
    var split_utf8 = EditSplice(1, 2, 10, 20, 1, 1, 1)
    var split_hint = EditHintRecord(
        0,
        0,
        9,
        2,
        20,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](split_utf8),
    )
    print(
        "edit|utf8-boundary|"
        + fmt_bounds(shared.verified_edit_bounds(1, 10, 2, split_hint, 2, "é"))
    )

    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    for i in range(1000):
        state = draw(state)
        var a = Int(state % 12)
        state = draw(state)
        var b = a + Int(state % 12 + 1)
        state = draw(state)
        var iso_start = UInt32(state % 6)
        state = draw(state)
        var iso_end = iso_start + UInt32(state % 5 + 1)
        var isolates = List[Tuple[UInt32, UInt32]]()
        isolates.append((iso_start, iso_end))

        var ranges = List[Tuple[UInt32, UInt32]]()
        for _ in range(6):
            state = draw(state)
            var start = UInt32(state % 24)
            state = draw(state)
            var end = UInt32(state % 24)
            ranges.append((start, end))

        var spans = List[Span]()
        for _ in range(5):
            state = draw(state)
            var start = Int(state % 24)
            state = draw(state)
            var end = Int(state % 24)
            state = draw(state)
            var span = Span(start, end)
            if (state & 1) != 0:
                span = span.copy().with_italic()
            spans.append(span^)

        var pills = List[PillChip[Int]]()
        pills.append(PillChip[Int](UInt32(a) + iso_start, UInt32(a) + iso_end))
        for _ in range(4):
            pills.append(PillChip[Int](UInt32(b + 1), UInt32(b + 2)))

        var boxes = List[SpanBoxRun]()
        for _ in range(5):
            state = draw(state)
            var start = UInt32(state % 24)
            state = draw(state)
            var end = UInt32(state % 24)
            state = draw(state)
            var pad_left = Float32(state % 8)
            state = draw(state)
            var pad_right = Float32(state % 8)
            boxes.append(
                SpanBoxRun(
                    start,
                    end,
                    SpanBox.new().pad_x(pad_left, pad_right),
                )
            )

        var no_wrap = shared.no_wrap_ranges_in(ranges, a, b, isolates)
        var clipped_spans = shared.spans_in(spans, a, b, isolates, False)
        var clipped_pills = shared.pills_in(pills, a, b, isolates)
        var clipped_boxes = shared.span_boxes_in(boxes, a, b, isolates)
        print(
            String(i)
            + "|"
            + fmt_pairs(no_wrap)
            + "|"
            + fmt_spans(clipped_spans)
            + "|"
            + fmt_pills(clipped_pills)
            + "|"
            + fmt_boxes(clipped_boxes)
        )
