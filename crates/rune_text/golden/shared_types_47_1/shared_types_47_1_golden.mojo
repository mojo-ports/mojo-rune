# Golden driver for pure helpers from paragraphs/types/piece.rs. See main.rs.
from std.collections import Dict, List
from std.math import inf, nan
from std.memory import ArcPointer, Pointer
from rune_core.text import Affinity
from rune_core.tok import Family, OpticalSize, TextStyle
from rune_text import shared_types_47_1 as shared
from rune_text.engine.breaker.mod import BrokenParagraph, GlyphSliceRecord, LineExtra, LineRecord, VisualItem
from rune_text.engine.shaped.mod import ShapedCluster, ShapedInlineBox, ShapedParagraph, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text.engine.views.mod import InlineBoxView
from rune_text_types.tt_boxes import INLINE_BOX, SpanBox, SpanBoxRun
from rune_text_types.tt_span import PILL_BARE, PILL_BOX, Span
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_edit_hint_records import (
    DisplaySplice,
    EditHintRecord,
    EditSplice,
)
from rune_text_types.engine_types import Alignment, BidiLevel, BoundingBox, BreakReason, FontMetrics, InlineBox
from rune_text_types.tt_block import CodeBlockLayout
from rune_text_types.tt_span_proof import SpanProof
from rune_text_types.tt_spec import HangingIndent, LineLayout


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


def fmt_delta(value: shared.ShiftDelta) -> String:
    return (
        String(value.d_byte) + "," + String(value.d_y) + "," + String(value.d_line)
    )


def sample_keyed() -> shared.Keyed:
    var features = List[Tuple[UInt8, UInt8, UInt8, UInt8, UInt16]]()
    features.append((UInt8(1), UInt8(2), UInt8(3), UInt8(4), UInt16(5)))
    var meta_style = (
        TextStyle(12.0, 400.0)
        .with_italic()
        .mono()
        .lh(15.0)
        .with_tracking(1.5)
        .with_variations("wght=650")
        .with_features("kern=0")
        .with_optical_size(13.5)
    )
    var meta = shared.LazyMeta(
        meta_style^, Optional[shared.Flow](shared.Flow.Rtl),
        features^, shared.NonZeroU8.new(4).value(), True, False, True, False, True,
    )
    var evict_state: Optional[
        Tuple[
            Tuple[UInt64, UInt32, UInt32, UInt64, UInt32], UInt, UInt32, UInt16
        ]
    ] = Optional[
        Tuple[
            Tuple[UInt64, UInt32, UInt32, UInt64, UInt32], UInt, UInt32, UInt16
        ]
    ](((UInt64(10), UInt32(11), UInt32(12), UInt64(13), UInt32(14)), UInt(15), UInt32(16), UInt16(17)))
    return shared.Keyed(
        Optional[String]("abc"), Optional[UInt64](7),
        shared.Cell[Optional[UInt64]](Optional[UInt64](8)), 9,
        Optional[DisplaySplice](), UInt(10), Optional[List[Span]](), True, 11,
        shared.Flow.Ltr, Optional[shared.Flow](shared.Flow.Rtl),
        shared.Top2Width.default(), shared.Top2Width.default(), True,
        shared.ShiftTable.empty(), Optional[Pointer[UInt8, MutUntrackedOrigin]](),
        UInt32(12), shared.Cell[UInt32](13),
        shared.Cell[Optional[Tuple[UInt, UInt]]](Optional[Tuple[UInt, UInt]]((UInt(14), UInt(15)))),
        shared.Cell[UInt32](16), 17, Optional[shared.LazyMeta](meta^),
        shared.Cell[Optional[Tuple[Tuple[UInt64, UInt32, UInt32, UInt64, UInt32], UInt, UInt32, UInt16]]](evict_state),
        shared.Cell[Optional[Float32]](Optional[Float32](18.0)),
    )


def opaque_ptr[T: Deinitable]() -> Pointer[T, MutUntrackedOrigin]:
    return Pointer[T, MutUntrackedOrigin](unsafe_from_address=1)


def entry_mode_name(mode: shared.RetiredEntryMode) -> String:
    match mode:
        case shared.RetiredEntryMode.ActivePerParagraph(value):
            return "ActivePerParagraph:" + String(value)
        case shared.RetiredEntryMode.WholeLease(value):
            return "WholeLease:" + String(value)


def tracker_mode_name(mode: shared.RetireTrackerMode) -> String:
    match mode:
        case shared.RetireTrackerMode.ActivePerParagraph(value):
            return "ActivePerParagraph:" + String(value)
        case shared.RetireTrackerMode.WholeLease(a, b, c, d, e):
            return "WholeLease:" + String(a) + "," + String(b) + "," + String(c) + "," + String(d) + "," + String(Int(e))


def layout_name(layout: shared.TextLayout) -> String:
    match layout:
        case shared.TextLayout.Single(_):
            return "Single"
        case shared.TextLayout.Columns(_):
            return "Columns"
        case shared.TextLayout.Paragraphs(_):
            return "Paragraphs"
        case shared.TextLayout.Custom(_):
            return "Custom"


def flow_name(flow: shared.TextFlow) -> String:
    match flow:
        case shared.TextFlow.Single(_):
            return "Single"
        case shared.TextFlow.Columns(_):
            return "Columns"
        case shared.TextFlow.Paragraphs(_):
            return "Paragraphs"
        case shared.TextFlow.Custom(_):
            return "Custom"


def flow_tag_name(flow: shared.Flow) -> String:
    match flow:
        case shared.Flow.Ltr:
            return "Ltr"
        case shared.Flow.Rtl:
            return "Rtl"


def shift_table_name(table: shared.ShiftTable) -> String:
    match table:
        case shared.ShiftTable.Empty():
            return "Empty"
        case shared.ShiftTable.One(_):
            return "One"
        case shared.ShiftTable.Many(_):
            return "Many"


def join_fields(fields: List[String]) -> String:
    var out = String("")
    for i in range(len(fields)):
        if i != 0:
            out += "|"
        out += fields[i]
    return out


def sample_paragraph() -> shared.Paragraph:
    var isolates = List[Tuple[UInt32, UInt32]]()
    isolates.append((UInt32(2), UInt32(5)))
    var extra = shared.ParagraphExtra(isolates^, (Float32(1.5), Float32(2.5)))
    return shared.Paragraph(
        UInt64(1), opaque_ptr[BrokenParagraph](), Optional[shared.ParagraphExtra](extra^),
        UInt32(5), UInt32(12), 1.5, 0.25, 4.5, (Float32(7.5), Float32(8.5)),
        UInt32(3), UInt32(2), UInt8(7), UInt16(10),
    )


def sample_range_boxes_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    var pill_lead = InlineBox.new(PILL_BOX | UInt64(2), 0, 5.0, 5.0)
    var pill_tail = InlineBox.new(PILL_BOX | UInt64(3), 2, 3.0, 5.0)
    var generic = InlineBox.new(INLINE_BOX | UInt64(1), 3, 2.0, 5.0)
    var replaced = InlineBox.new(PILL_BOX | UInt64(4), 4, 4.0, 8.0)
    replaced.baseline = Optional[Float32](3.0)
    var replaced_tail = InlineBox.new(PILL_BOX | UInt64(5), 6, 0.0, 8.0)
    var next_line = InlineBox.new(PILL_BOX | UInt64(6), 8, 5.0, 5.0)
    var boxes = List[InlineBox]()
    boxes.append(pill_lead)
    boxes.append(pill_tail)
    boxes.append(generic)
    boxes.append(replaced)
    boxes.append(replaced_tail)
    boxes.append(next_line)
    for i in range(len(boxes)):
        var ascent = Float32(3.0 if i == 3 else 2.0)
        var descent = Float32(5.0 if i == 3 else 3.0)
        layout.shaped.inline_boxes.append(
            ShapedInlineBox(boxes[i], BidiLevel(0), 0, ascent, descent, Float32(0.0))
        )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            3, 1, 0.0, 0, 0, False, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(3, 4, 0, 1, 0, 0, 0, 0, 12.0, 0.0, 0.0, 0, 0, 0, BidiLevel(UInt8(0)), False, 0)
    )
    layout.shaped.font_metrics.append(FontMetrics.fallback(12.0))
    layout.items.append(VisualItem.inline_box(0.0, 5.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(5.0, 3.0, 1, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(8.0, 2.0, 2, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(10.0, 4.0, 3, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(14.0, 0.0, 4, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(0.0, 5.0, 5, 0, BidiLevel(0)))
    layout.lines.append(
        LineRecord.new(0, 5, BreakReason.Regular, 0.0, 8.0, 12.0, 14.0).with_byte_range(0, 8)
    )
    layout.lines.append(
        LineRecord.new(5, 1, BreakReason.Regular, 8.0, 15.0, 20.0, 5.0).with_byte_range(8, 11)
    )
    return layout^


def fmt_pill_box_results(
    values: List[Tuple[InlineBoxView, Int, Optional[Int]]]
) -> String:
    var fields = List[String]()
    for i in range(len(values)):
        var end = "none"
        if values[i][2]:
            end = String(values[i][2].value())
        fields.append(
            String(values[i][1]) + "," + String(values[i][0].id) + "," + end
        )
    return join_fields(fields)


def fmt_range_boxes(values: List[Tuple[BoundingBox, UInt]]) -> String:
    var fields = List[String]()
    for i in range(len(values)):
        var box = values[i][0]
        fields.append(
            String(values[i][1])
            + ","
            + String(Int(box.x0.to_bits()))
            + ","
            + String(Int(box.x1.to_bits()))
            + ","
            + String(Int(box.y0.to_bits()))
            + ","
            + String(Int(box.y1.to_bits()))
        )
    return join_fields(fields)


def sample_newline_layout(rtl: Bool) -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    var level = BidiLevel(UInt8(1 if rtl else 0))
    layout.alignment = Alignment.Start if rtl else Alignment.Justify
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0, 1, 5.0, 0, 0, False, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            1, 1, 0.0, 0, 0, False, Whitespace.Newline, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(0, 2, 0, 2, 0, 0, 0, 0, 12.0, 3.0, 0.0, 0, 0, 0, level, False, 0)
    )
    layout.shaped.font_metrics.append(
        FontMetrics(8.0, 4.0, 0.0, 0.0, 0.0, 0.0, 0.0, None, None)
    )
    layout.line_extras.append(
        LineExtra(0, 2.0, 0.0, 0.0, 10.0, 20.0, 0.0, 12.0, 12.0, 0.0, 0, 0)
    )
    var record = LineRecord.new(0, 1, BreakReason.Explicit, 0.0, 8.0, 12.0, 3.0)
    record.set_extra_index(0)
    layout.lines.append(record.with_byte_range(0, 2))
    layout.items.append(VisualItem.text_run(0.0, 3.0, 0, 0, level))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 2))
    return layout^


def main() raises:
    var plain_style = TextStyle(12.0, 400.0)
    var plain_hit = shared.PlainHitL0.from_keys(
        "abc", plain_style, 2.0, Optional[Float32](80.0), 17, 23, 29, 31
    )
    print(
        "plain-hit|"
        + String(Int(plain_hit.text_len))
        + "|"
        + String(Int(plain_hit.text_buf[0]))
        + "|"
        + String(Int(plain_hit.text_buf[1]))
        + "|"
        + String(Int(plain_hit.text_buf[2]))
        + "|"
        + String(Int(plain_hit.scale_bits))
        + "|"
        + String(Int(plain_hit.max_width_bits.value()))
        + "|"
        + String(plain_hit.family_features_hash)
        + "|"
        + String(plain_hit.raw_sk)
        + "|"
        + String(plain_hit.shape_key)
        + "|"
        + String(plain_hit.layout_key)
        + "|"
        + String(Int(plain_hit.matches("abc", plain_style, 2.0, Optional[Float32](80.0), 17)))
        + "|"
        + String(Int(plain_hit.matches("abd", plain_style, 2.0, Optional[Float32](80.0), 17)))
        + "|"
        + String(Int(plain_hit.matches("abc", plain_style, 2.0, Optional[Float32](81.0), 17)))
        + "|"
        + String(Int(plain_hit.matches("abc", plain_style.with_italic(), 2.0, Optional[Float32](80.0), 17)))
    )
    print(
        "plain-style|"
        + String(Int(plain_hit.style.size.to_bits()))
        + "|"
        + String(Int(plain_hit.style.weight.to_bits()))
        + "|Sans|"
        + String(Int(plain_hit.style.line_height.to_bits()))
        + "|"
        + String(Int(plain_hit.style.tracking.to_bits()))
        + "|"
        + plain_hit.style.variations
        + "|"
        + plain_hit.style.features
        + "|Auto|0|"
        + String(Int(plain_hit.style.italic))
    )
    var updated_style = plain_style.with_tracking(0.5).with_italic()
    plain_hit.update("xyz", updated_style, 3.0, None, 18, 33, 34, 35)
    print(
        "plain-hit-update|"
        + String(Int(plain_hit.text_len))
        + "|"
        + String(Int(plain_hit.text_buf[0]))
        + "|"
        + String(Int(plain_hit.text_buf[1]))
        + "|"
        + String(Int(plain_hit.text_buf[2]))
        + "|"
        + String(Int(plain_hit.scale_bits))
        + "|0|"
        + String(plain_hit.family_features_hash)
        + "|"
        + String(plain_hit.raw_sk)
        + "|"
        + String(plain_hit.shape_key)
        + "|"
        + String(plain_hit.layout_key)
        + "|"
        + String(Int(plain_hit.matches("xyz", updated_style, 3.0, None, 18)))
        + "|"
        + String(Int(plain_hit.matches("xyz", plain_style, 3.0, None, 18)))
        + "|"
        + String(Int(plain_hit.style.tracking.to_bits()))
    )
    var heap_layout = BrokenParagraph.empty()
    var empty_heap_bytes = shared.layout_heap_bytes(heap_layout)
    heap_layout.shaped.text_len = 3
    print(
        "layout-heap|"
        + String(empty_heap_bytes)
        + "|"
        + String(shared.layout_heap_bytes(heap_layout))
    )
    var range_layout = sample_range_boxes_layout()
    var pill_items = List[Tuple[InlineBoxView, Int, Optional[Int]]]()
    shared.for_each_pill_box(range_layout, 0, False, pill_items)
    print("pill-box|all|" + fmt_pill_box_results(pill_items))
    shared.for_each_pill_box(range_layout, 0, True, pill_items)
    print("pill-box|replaced|" + fmt_pill_box_results(pill_items))
    var bare_layout = BrokenParagraph.empty()
    var tagged_bare = InlineBox.new(PILL_BOX | PILL_BARE | UInt64(8), 7, 2.0, 4.0)
    var bare_only = InlineBox.new(PILL_BARE | UInt64(9), 8, 2.0, 4.0)
    bare_layout.shaped.inline_boxes.append(
        ShapedInlineBox(tagged_bare, BidiLevel(0), 0, 2.0, 2.0, 0.0)
    )
    bare_layout.shaped.inline_boxes.append(
        ShapedInlineBox(bare_only, BidiLevel(0), 0, 2.0, 2.0, 0.0)
    )
    bare_layout.items.append(VisualItem.inline_box(0.0, 2.0, 0, 0, BidiLevel(0)))
    bare_layout.items.append(VisualItem.inline_box(2.0, 2.0, 1, 0, BidiLevel(0)))
    bare_layout.lines.append(
        LineRecord.new(0, 2, BreakReason.Regular, 0.0, 4.0, 6.0, 4.0).with_byte_range(7, 9)
    )
    shared.for_each_pill_box(bare_layout, 0, False, pill_items)
    print("pill-box|bare-tag|" + fmt_pill_box_results(pill_items))
    var pill_lookup = shared.PillBoxLookup()
    var pill_lookup_ready = False
    shared.for_each_pill_box_with_lookup(
        range_layout, 0, False, pill_lookup, pill_lookup_ready, pill_items
    )
    print(
        "pill-lookup|"
        + String(Int(pill_lookup_ready))
        + "|"
        + String(len(pill_lookup))
        + "|"
        + String(pill_lookup[PILL_BOX | UInt64(5)][0])
    )
    var range_rects = List[Tuple[BoundingBox, UInt]]()
    var range_intervals = List[Tuple[Float64, Float64, Float64, Float64]]()
    shared.range_boxes_into(range_layout, 0, 11, True, range_rects, range_intervals)
    print("range-boxes|all|" + fmt_range_boxes(range_rects))
    shared.range_boxes_into(range_layout, 4, 6, False, range_rects, range_intervals)
    print("range-boxes|replaced|" + fmt_range_boxes(range_rects))
    shared.range_boxes_into(range_layout, 3, 4, True, range_rects, range_intervals)
    print("range-boxes|inline-image|" + fmt_range_boxes(range_rects))
    shared.range_boxes_into(range_layout, 1, 2, True, range_rects, range_intervals)
    print("range-boxes|trailing-edge|" + fmt_range_boxes(range_rects))
    var newline_layout = sample_newline_layout(False)
    shared.range_boxes_into(newline_layout, 1, 2, False, range_rects, range_intervals)
    print("newline-boxes|ltr|" + fmt_range_boxes(range_rects))
    var rtl_newline_layout = sample_newline_layout(True)
    shared.range_boxes_into(rtl_newline_layout, 1, 2, False, range_rects, range_intervals)
    print("newline-boxes|rtl|" + fmt_range_boxes(range_rects))

    var no_u8 = shared.NonZeroU8.new(0)
    var nz8 = shared.NonZeroU8.new(4)
    var no_u64 = shared.NonZeroU64.new(0)
    var id = shared.ParagraphLayoutId.new(81)
    var no_id = shared.ParagraphLayoutId.new(0)
    var ids = shared.ParagraphLayoutIdSource.new()
    var id1 = ids.next().get().get()
    var id2 = ids.next().get().get()
    var wrapping_ids = shared.ParagraphLayoutIdSource(UInt64.max)
    var max_id = wrapping_ids.next().get().get()
    var wrap_id = wrapping_ids.next().get().get()
    var cell = shared.Cell[UInt32](7)
    cell.set(UInt32(9))
    print(
        "support|"
        + String(Int(not no_u8))
        + "|"
        + String(Int(nz8.value().get()))
        + "|"
        + String(Int(not no_u64))
        + "|"
        + String(Int(id.value().get().get()))
        + "|"
        + String(Int(not no_id))
        + "|"
        + String(Int(id1))
        + "|"
        + String(Int(id2))
        + "|"
        + String(max_id)
        + "|"
        + String(Int(wrap_id))
        + "|"
        + String(Int(cell.get()))
    )

    var delta = shared.ShiftDelta(12, -3, 2)
    var sum = delta.checked_add(shared.ShiftDelta(-5, 7, 1))
    var span = shared.ShiftSpan.new(UInt32(3), delta)
    var empty = shared.ShiftTable.empty()
    var one = shared.ShiftTable.one(span)
    var many_spans = List[shared.ShiftSpan]()
    many_spans.append(span)
    many_spans.append(
        shared.ShiftSpan.new(UInt32(4), shared.ShiftDelta(8, 6, -2))
    )
    var many = shared.ShiftTable.many(many_spans^)
    print(
        "shift|"
        + String(Int(delta.is_zero()))
        + "|"
        + fmt_delta(sum.value())
        + "|"
        + String(Int(not delta.checked_add(shared.ShiftDelta(Int32(2147483647), 0, 0))))
        + "|"
        + String(Int(span.from_index))
        + "|"
        + fmt_delta(span.delta())
        + "|"
        + fmt_delta(empty.delta_at(UInt(3)))
        + "|"
        + fmt_delta(one.delta_at(UInt(2)))
        + "|"
        + fmt_delta(one.delta_at(UInt(3)))
        + "|"
        + fmt_delta(many.delta_at(UInt(0)))
        + "|"
        + fmt_delta(many.delta_at(UInt(2)))
        + ";"
        + fmt_delta(many.delta_at(UInt(4)))
        + "|"
        + String(Int(empty.is_empty()))
        + "|"
        + String(Int(one.is_empty()))
        + "|"
        + String(Int(many.is_empty()))
    )

    var cached_clusters = List[Tuple[UInt, Float64, Float64]]()
    cached_clusters.append((UInt(7), 0.25, 8.5))
    var replaced_images = List[
        Tuple[UInt, UInt, UInt, Float64, Float64, Float64, Float64]
    ]()
    replaced_images.append((UInt(8), UInt(9), UInt(10), 1.5, 2.5, 3.5, 4.5))
    var cached_line = shared.CachedBoxLine(
        cached_clusters^,
        replaced_images^,
        Optional[Tuple[UInt, Float64, Float64]]((UInt(11), 2.0, 4.0)),
        1.25,
        9.25,
        2.5,
        12.5,
    )
    var lines = Dict[Tuple[UInt, UInt], shared.CachedBoxLine]()
    lines[(UInt(2), UInt(5))] = cached_line^
    var lookups = Dict[UInt, Optional[Dict[UInt64, Tuple[UInt, Bool]]]]()
    lookups[UInt(1)] = Optional[Dict[UInt64, Tuple[UInt, Bool]]]()
    var empty_lookup = Dict[UInt64, Tuple[UInt, Bool]]()
    lookups[UInt(2)] = Optional[Dict[UInt64, Tuple[UInt, Bool]]](
        empty_lookup^
    )
    var lookup = Dict[UInt64, Tuple[UInt, Bool]]()
    lookup[UInt64(42)] = (UInt(5), True)
    lookups[UInt(3)] = Optional[Dict[UInt64, Tuple[UInt, Bool]]](lookup^)
    var intervals = List[Tuple[Float64, Float64, Float64, Float64]]()
    intervals.append((1.5, 2.5, 3.5, 4.5))
    var cache = shared.RangeBoxCache(lines^, lookups^, intervals^)
    ref cached = cache.lines[(UInt(2), UInt(5))]
    print(
        "range-cache|"
        + String(len(cache.lines))
        + "|"
        + String(len(cache.pill_lookups))
        + "|"
        + ("true" if not cache.pill_lookups[UInt(1)] else "false")
        + "|"
        + String(len(cache.pill_lookups[UInt(2)].value()))
        + "|"
        + String(cache.pill_lookups[UInt(3)].value()[UInt64(42)][0])
        + "|"
        + String(Int(cache.pill_lookups[UInt(3)].value()[UInt64(42)][1]))
        + "|"
        + String(len(cache.intervals))
        + "|"
        + String(Int(cache.intervals[0][0].to_bits()))
        + "|"
        + String(Int(cache.intervals[0][1].to_bits()))
        + "|"
        + String(Int(cache.intervals[0][2].to_bits()))
        + "|"
        + String(Int(cache.intervals[0][3].to_bits()))
        + "|"
        + String(len(cached.clusters))
        + "|"
        + String(cached.clusters[0][0])
        + "|"
        + String(Int(cached.clusters[0][1].to_bits()))
        + "|"
        + String(Int(cached.clusters[0][2].to_bits()))
        + "|"
        + String(cached.replaced_images[0][0])
        + "|"
        + String(cached.replaced_images[0][1])
        + "|"
        + String(cached.replaced_images[0][2])
        + "|"
        + String(Int(cached.replaced_images[0][3].to_bits()))
        + "|"
        + String(Int(cached.replaced_images[0][4].to_bits()))
        + "|"
        + String(Int(cached.replaced_images[0][5].to_bits()))
        + "|"
        + String(Int(cached.replaced_images[0][6].to_bits()))
        + "|"
        + String(cached.newline.value()[0])
        + "|"
        + String(Int(cached.newline.value()[1].to_bits()))
        + "|"
        + String(Int(cached.newline.value()[2].to_bits()))
        + "|"
        + String(Int(cached.start.to_bits()))
        + "|"
        + String(Int(cached.end.to_bits()))
        + "|"
        + String(Int(cached.line_min.to_bits()))
        + "|"
        + String(Int(cached.line_max.to_bits()))
    )

    var key = sample_keyed()
    var evict = key.evict_state.get().value()
    ref meta = key.lazy_meta.value()
    var feature = meta.element_features[0]
    var key_fields = List[String]()
    key_fields.append(String(Int(Bool(key.content))))
    key_fields.append(key.content.value())
    key_fields.append(String(Int(Bool(key.model_id))))
    key_fields.append(String(key.model_id.value()))
    key_fields.append(String(Int(Bool(key.rev.get()))))
    key_fields.append(String(key.rev.get().value()))
    key_fields.append(String(key.text_hash))
    key_fields.append(String(Int(Bool(key.preedit))))
    key_fields.append(String(key.doc_len))
    key_fields.append(String(Int(Bool(key.spans))))
    key_fields.append(String(len(key.spans.value()) if key.spans else 0))
    key_fields.append(String(Int(key.disjoint_spans)))
    key_fields.append(String(key.style_key))
    key_fields.append(flow_tag_name(key.start_flow))
    key_fields.append(String(Int(Bool(key.forced))))
    key_fields.append(flow_tag_name(key.forced.value()) if key.forced else "None")
    key_fields.append(String(Int(key.width_top2.max.to_bits())))
    key_fields.append(String(Int(key.width_top2.second.to_bits())))
    key_fields.append(String(Int(key.width_top2.max_count)))
    key_fields.append(String(Int(key.full_width_top2.max.to_bits())))
    key_fields.append(String(Int(key.full_width_top2.second.to_bits())))
    key_fields.append(String(Int(key.full_width_top2.max_count)))
    key_fields.append(String(Int(key.exact_int_y)))
    key_fields.append(shift_table_name(key.shifts))
    key_fields.append(String(Int(Bool(key.primary_face))))
    key_fields.append(String(Int(key.unclean_shaped)))
    key_fields.append(String(Int(key.cost_units.get())))
    key_fields.append(String(Int(Bool(key.cost_shaped.get()))))
    key_fields.append(String(Int(key.cost_shaped.get().value()[0])))
    key_fields.append(String(Int(key.cost_shaped.get().value()[1])))
    key_fields.append(String(Int(key.tracked_bytes.get())))
    key_fields.append(String(key.cache_key))
    key_fields.append(String(Int(Bool(key.lazy_meta))))
    key_fields.append(String(Int(Bool(key.evict_state.get()))))
    key_fields.append(String(Int(evict[0][0])))
    key_fields.append(String(Int(evict[0][1])))
    key_fields.append(String(Int(evict[0][2])))
    key_fields.append(String(Int(evict[0][3])))
    key_fields.append(String(Int(evict[0][4])))
    key_fields.append(String(Int(evict[1])))
    key_fields.append(String(Int(evict[2])))
    key_fields.append(String(Int(evict[3])))
    key_fields.append(String(Int(Bool(key.recent_narrow_width.get()))))
    key_fields.append(String(Int(key.recent_narrow_width.get().value().to_bits())))
    print("keyed-main|" + join_fields(key_fields))

    var style_fields = List[String]()
    style_fields.append(String(Int(meta.style.size.to_bits())))
    style_fields.append(String(Int(meta.style.weight.to_bits())))
    style_fields.append("Mono" if meta.style.family == Family.Mono() else "Sans")
    style_fields.append(String(Int(meta.style.line_height.to_bits())))
    style_fields.append(String(Int(meta.style.tracking.to_bits())))
    style_fields.append(meta.style.variations)
    style_fields.append(meta.style.features)
    match meta.style.optical_size:
        case OpticalSize.Auto():
            style_fields.append("Auto")
            style_fields.append("0")
        case OpticalSize.FontDefault():
            style_fields.append("FontDefault")
            style_fields.append("0")
        case OpticalSize.Fixed(value):
            style_fields.append("Fixed")
            style_fields.append(String(Int(value.to_bits())))
    style_fields.append(String(Int(meta.style.italic)))
    style_fields.append(flow_tag_name(meta.forced.value()) if meta.forced else "None")
    style_fields.append(
        String(Int(feature[0])) + "," + String(Int(feature[1])) + ","
        + String(Int(feature[2])) + "," + String(Int(feature[3]))
    )
    style_fields.append(String(Int(feature[4])))
    style_fields.append(String(Int(meta.mono_tab_columns.get())))
    style_fields.append(String(Int(meta.wrap_anywhere)))
    style_fields.append(String(Int(meta.byte_order)))
    style_fields.append(String(Int(meta.by_line)))
    style_fields.append(String(Int(meta.allow_fixed_wrap)))
    style_fields.append(String(Int(meta.redacted)))
    print("lazy-style|" + join_fields(style_fields))

    var active_mode = shared.RetiredEntryMode.ActivePerParagraph(UInt32(8))
    var whole_mode = shared.RetiredEntryMode.WholeLease(UInt32(9))
    var active_tracker = shared.RetireTrackerMode.ActivePerParagraph(UInt(10))
    var whole_tracker = shared.RetireTrackerMode.WholeLease(
        UInt(11), UInt(12), UInt(13), UInt(14), True
    )
    print(
        "retire|" + entry_mode_name(active_mode) + "|" + entry_mode_name(whole_mode)
        + "|" + tracker_mode_name(active_tracker) + "|" + tracker_mode_name(whole_tracker)
        + "|" + String(Int(shared.RETIRE_SYNC_SHAPED_CAP)) + "|" + String(Int(shared.ISOLATE))
    )

    var pool_slots = List[Tuple[ArcPointer[BrokenParagraph], UInt]]()
    pool_slots.append((ArcPointer[BrokenParagraph](BrokenParagraph.empty()), UInt(3)))
    var shaped_slots = List[Tuple[ArcPointer[ShapedParagraph], UInt]]()
    shaped_slots.append((ArcPointer[ShapedParagraph](ShapedParagraph.empty()), UInt(4)))
    var owned_caps = Dict[UInt, UInt]()
    owned_caps[UInt(1)] = UInt(2)
    var pool = shared.BrokenParagraphPool(
        pool_slots^, shaped_slots^, UInt(5), opaque_ptr[UInt8](), owned_caps^
    )
    var shared_evicted = List[
        Tuple[Pointer[ShapedParagraph, MutUntrackedOrigin], UInt32, UInt64]
    ]()
    shared_evicted.append((opaque_ptr[ShapedParagraph](), UInt32(6), UInt64(7)))
    var evicted = List[Pointer[shared.ParagraphLayout, MutUntrackedOrigin]]()
    evicted.append(opaque_ptr[shared.ParagraphLayout]())
    var to_retire = List[
        Tuple[Pointer[shared.ParagraphLayout, MutUntrackedOrigin], shared.RetiredEntryMode]
    ]()
    to_retire.append((opaque_ptr[shared.ParagraphLayout](), active_mode))
    var scratch = shared.EvictScratch(
        shared_evicted^, evicted^, to_retire^, opaque_ptr[UInt8]()
    )
    var retired_paragraphs = List[shared.Paragraph]()
    retired_paragraphs.append(sample_paragraph())
    var batch = shared.RetiredBatch(retired_paragraphs^, whole_tracker)
    var batches = List[shared.RetiredBatch]()
    batches.append(batch^)
    var queue = shared.ParagraphRetireQueue(
        batches^, UInt(1), opaque_ptr[UInt8](), opaque_ptr[UInt8](), True,
        UInt32(12), UInt32(13)
    )
    print(
        "cache-queue|"
        + String(len(pool.slots))
        + "|1|"
        + String(Int(pool.slots[0][1]))
        + "|1|"
        + String(Int(pool.shaped_slots[0][1]))
        + "|"
        + String(Int(pool.bytes))
        + "|1|"
        + String(Int(pool.owned_caps[UInt(1)]))
        + "|1|"
        + String(Int(scratch.shared_evicted[0][1]))
        + "|"
        + String(scratch.shared_evicted[0][2])
        + "|1|1|"
        + entry_mode_name(scratch.to_retire[0][1])
        + "|1|"
        + String(len(queue.batches))
        + "|"
        + String(len(queue.batches[0].paragraphs))
    )
    print(
        "retire-queue|"
        + tracker_mode_name(queue.batches[0].mode)
        + "|"
        + String(Int(queue.queued_records))
        + "|1|1|"
        + String(Int(queue.stepped_in_frame))
        + "|"
        + String(Int(queue.frame_slices))
        + "|"
        + String(Int(queue.fallback_slices))
        + "|"
        + String(queue.batches[0].paragraphs[0].key)
        + "|"
        + String(queue.batches[0].paragraphs[0].byte_len())
    )

    var paragraph = sample_paragraph()
    ref extra = paragraph.extra.value()
    print(
        "paragraph|"
        + String(paragraph.key)
        + "|1|"
        + String(len(extra.isolates))
        + "|"
        + String(Int(extra.isolates[0][0]))
        + "|"
        + String(Int(extra.isolates[0][1]))
        + "|"
        + String(Int(extra.pad[0].to_bits()))
        + "|"
        + String(Int(extra.pad[1].to_bits()))
        + "|"
        + String(Int(paragraph.raw_start))
        + "|"
        + String(Int(paragraph.raw_end))
        + "|"
        + String(Int(paragraph.raw_y.to_bits()))
        + "|"
        + String(Int(paragraph.y_frac.to_bits()))
        + "|"
        + String(Int(paragraph.height.to_bits()))
        + "|"
        + String(Int(paragraph.widths[0].to_bits()))
        + "|"
        + String(Int(paragraph.widths[1].to_bits()))
        + "|"
        + String(Int(paragraph.lines))
        + "|"
        + String(Int(paragraph.raw_line_offset))
        + "|"
        + String(Int(paragraph.flags))
        + "|"
        + String(Int(paragraph.visual_lines_cap))
        + "|"
        + String(Int(paragraph.is_blank()))
        + "|"
        + String(paragraph.byte_len())
        + "|"
        + String(Int(paragraph.flow() == shared.Flow.Rtl))
        + "|"
        + String(Int(paragraph.is_shaped()) * 2 + Int(paragraph.is_run()))
    )
    var widgets = List[shared.PlacedLineWidget]()
    widgets.append(shared.PlacedLineWidget(UInt32(21), 1.25, 8.5))
    var para_list = List[shared.Paragraph]()
    para_list.append(sample_paragraph())
    var line_layouts = List[LineLayout]()
    line_layouts.append(LineLayout(3.0, 4.0, True))
    var p_layout = shared.ParagraphLayout(
        shared.ParagraphLayoutId.new(UInt64(55)).value(),
        para_list^,
        widgets^,
        40.0,
        42.0,
        18.0,
        Optional[Float32](44.0),
        Alignment.Center,
        1.0,
        2.0,
        HangingIndent.Points(2.0),
        line_layouts^,
        1.5,
        CodeBlockLayout(Optional[Float32](5.0), Optional[Float32](6.0), 7.0, True, UInt8(8)),
        UInt64(99),
        UInt64(100),
        10.0,
        (Float32(11.0), Float32(12.0), Float32(13.0)),
        True,
        SpanProof.from_resolved(True, True),
        Optional[shared.Keyed](),
        Optional[Pointer[UInt8, MutUntrackedOrigin]](),
    )
    ref widget = p_layout.line_widgets[0]
    ref layout_line = p_layout.line_layouts[0]
    print(
        "paragraph-layout|"
        + String(p_layout.id.get().get())
        + "|"
        + String(p_layout.len())
        + "|"
        + String(len(p_layout.line_widgets))
        + "|"
        + String(Int(widget.child))
        + "|"
        + String(Int(widget.y.to_bits()))
        + "|"
        + String(Int(widget.height.to_bits()))
        + "|"
        + String(Int(p_layout.width.to_bits()))
        + "|"
        + String(Int(p_layout.full_width.to_bits()))
        + "|"
        + String(Int(p_layout.height.to_bits()))
        + "|"
        + String(Int(p_layout.max_width.value().to_bits()))
        + "|3|"
        + String(Int(p_layout.text_indent.to_bits()))
        + "|"
        + String(Int(p_layout.text_indent_px.to_bits()))
        + "|2|"
        + String(Int(layout_line.first_line_x.to_bits()))
        + "|"
        + String(Int(layout_line.wrap_x.to_bits()))
        + "|"
        + String(Int(layout_line.nowrap))
        + "|"
        + String(Int(p_layout.scale.to_bits()))
        + "|"
        + String(Int(p_layout.code_block.pad_x.value().to_bits()))
        + "|"
        + String(Int(p_layout.code_block.pad_y.value().to_bits()))
        + "|"
        + String(Int(p_layout.code_block.margin_y.to_bits()))
        + "|"
        + String(Int(p_layout.code_block.line_numbers))
        + "|"
        + String(Int(p_layout.code_block.digits_override))
        + "|"
        + String(p_layout.whole)
        + "|"
        + String(p_layout.shaped_epoch)
        + "|"
        + String(Int(p_layout.newline.to_bits()))
        + "|"
        + String(Int(p_layout.blank_box[0].to_bits()))
        + "|"
        + String(Int(p_layout.blank_box[1].to_bits()))
        + "|"
        + String(Int(p_layout.blank_box[2].to_bits()))
        + "|"
        + String(Int(p_layout.disjoint_spans))
        + "|"
        + String(Int(p_layout.span_proof.is_paint_only()) + 2 * Int(p_layout.span_proof.is_sorted_disjoint()))
        + "|0|0"
    )

    var paragraph_layout_storage = List[shared.ParagraphLayout]()
    paragraph_layout_storage.append(p_layout^)
    var paragraph_layout_pointer = Pointer[
        shared.ParagraphLayout, MutUntrackedOrigin
    ](unsafe_from_address=Int(paragraph_layout_storage.unsafe_ptr()))

    var piece_isolates = List[Tuple[UInt32, UInt32]]()
    piece_isolates.append((UInt32(7), UInt32(10)))
    var piece = shared.Piece(
        opaque_ptr[BrokenParagraph](),
        Optional[Pointer[BrokenParagraph, MutUntrackedOrigin]](opaque_ptr[BrokenParagraph]()),
        UInt(3), UInt(9), 1.5, 2.5, 8.5, shared.Flow.Rtl, UInt(4), True,
        (Float32(5.5), Float32(6.5)), piece_isolates^, True, False, UInt(11), UInt(14),
    )
    print(
        "piece|1|1|"
        + String(Int(piece.start))
        + "|"
        + String(Int(piece.end))
        + "|"
        + String(Int(piece.x.to_bits()))
        + "|"
        + String(Int(piece.y.to_bits()))
        + "|"
        + String(Int(piece.height.to_bits()))
        + "|"
        + String(Int(piece.flow == shared.Flow.Rtl))
        + "|"
        + String(Int(piece.index))
        + "|"
        + String(Int(piece.shaped))
        + "|"
        + String(Int(piece.pad[0].to_bits()))
        + "|"
        + String(Int(piece.pad[1].to_bits()))
        + "|"
        + String(len(piece.isolates))
        + "|"
        + String(Int(piece.isolates[0][0]))
        + "|"
        + String(Int(piece.isolates[0][1]))
        + "|"
        + String(Int(piece.disjoint_spans))
        + "|"
        + String(Int(piece.whole))
        + "|"
        + String((Int(piece.line_start) << 16) | Int(piece.line_end))
    )
    var layouts = List[shared.TextLayout]()
    layouts.append(shared.TextLayout.Single(opaque_ptr[BrokenParagraph]()))
    layouts.append(shared.TextLayout.Columns(opaque_ptr[UInt8]()))
    layouts.append(shared.TextLayout.Paragraphs(paragraph_layout_pointer))
    layouts.append(shared.TextLayout.Custom(opaque_ptr[shared.CustomTextLayout]()))
    for i in range(len(layouts)):
        var flow = layouts[i].view()
        print(
            "layout-union|" + layout_name(layouts[i]) + "|1"
            + "|" + flow_name(flow) + "|1"
        )
        var content_key = layouts[i].content_key()
        var proof = layouts[i].span_proof()
        print(
            "layout-query|"
            + layout_name(layouts[i])
            + "|"
            + String(Int(Bool(layouts[i].single())))
            + "|"
            + String(Int(Bool(layouts[i].columns())))
            + "|"
            + String(Int(Bool(content_key)))
            + "|"
            + String(content_key.value() if content_key else 0)
            + "|"
            + String(Int(Bool(proof)))
            + "|"
            + String(
                Int(proof.value().is_paint_only())
                + 2 * Int(proof.value().is_sorted_disjoint())
                if proof
                else 0
            )
        )
    var custom_text = shared.MeasuredText()
    var custom = shared.CustomTextLayout(
        custom_text^, 1.25, 30.0, 32.0, 40.0, opaque_ptr[UInt8]()
    )
    print(
        "custom-layout|" + String(len(custom.measured.lines)) + "|"
        + String(Int(custom.scale.to_bits())) + "|"
        + String(Int(custom.width.to_bits())) + "|"
        + String(Int(custom.full_width.to_bits())) + "|"
        + String(Int(custom.height.to_bits())) + "|1"
    )
    print(
        "range-types|3|5|"
        + String(Int(Float32(-2.0).to_bits()))
        + "|"
        + String(Int(Float32(6.5).to_bits()))
    )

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
        + "|"
        + String(Int(measured_line.carets[1].x.to_bits()))
    )
    var empty_measured = shared.MeasuredText()
    print(
        "measured-empty|"
        + String(Int(empty_measured.is_empty()))
        + "|"
        + String(Int(empty_measured.width().to_bits()))
        + "|"
        + String(Int(empty_measured.full_width().to_bits()))
        + "|"
        + String(Int(empty_measured.height().to_bits()))
    )
    var edge_measured = shared.MeasuredText()
    edge_measured.lines.append(
        shared.MeasuredLine(
            shared.ByteRange(0, 0), shared.LineEnd.EndOfText,
            2.0, -4.0, 0.0, -1.0, 7.0,
            List[shared.VisualCluster](), List[shared.CaretStop](),
        )
    )
    edge_measured.lines.append(
        shared.MeasuredLine(
            shared.ByteRange(0, 0), shared.LineEnd.EndOfText,
            Float32(inf[DType.float32]()), 3.0, 0.0,
            Float32(nan[DType.float32]()), Float32(nan[DType.float32]()),
            List[shared.VisualCluster](), List[shared.CaretStop](),
        )
    )
    print(
        "measured-clamp|"
        + String(Int(edge_measured.width().to_bits()))
        + "|"
        + String(Int(edge_measured.full_width().to_bits()))
        + "|"
        + String(Int(edge_measured.height().to_bits()))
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
