# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/pill_chips.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List, Optional
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.layout import pill_chips as pills_mod
from rune_text.layout import justify
from rune_text.layout.decorations import range as range_mod
from rune_text.engine.breaker.mod import (
    BrokenParagraph,
    GlyphSliceRecord,
    LineRecord,
    VisualItem,
)
from rune_text.engine.breaker.align import TotalFitScratch
from rune_text.engine.shaped.mod import (
    ShapedCluster,
    ShapedInlineBox,
    ShapedParagraph,
    ShapedRun,
)
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BidiLevel, BreakReason, FontMetrics, InlineBox
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_pill import BareIcon, PillChip, Replace
from rune_core.color import Color
from rune_text_types.tt_span import PILL_BARE, PILL_BOX


def make_pill(start: UInt32, end: UInt32, bare: Bool) -> PillChip[Int]:
    var pill = PillChip[Int](start, end)
    if bare:
        pill.bare = Optional[BareIcon[Int]](
            BareIcon[Int](
                14.0,
                4.0,
                0.0,
                Optional[Int](),
                Optional[Replace](),
                Optional[String](),
                Optional[String](),
            )
        )
    return pill^


def make_pills(raw: List[Tuple[UInt32, UInt32, Bool]]) -> List[PillChip[Int]]:
    var pills = List[PillChip[Int]]()
    for i in range(len(raw)):
        pills.append(make_pill(raw[i][0], raw[i][1], raw[i][2]))
    return pills^


def test_pill_straddle_matches_linear_oracle() raises:
    var cases = List[List[PillChip[Int]]]()
    cases.append(
        make_pills(
            [
                (UInt32(0), UInt32(10), False),
                (UInt32(5), UInt32(20), False),
                (UInt32(2), UInt32(12), True),
            ]
        )
    )
    var disjoint = List[Tuple[UInt32, UInt32, Bool]]()
    for k in range(16):
        disjoint.append((UInt32(k * 10), UInt32(k * 10 + 6), k % 5 == 0))
    cases.append(make_pills(disjoint))
    cases.append(
        make_pills(
            [
                (UInt32(0), UInt32(100), True),
                (UInt32(0), UInt32(12), False),
                (UInt32(0), UInt32(40), False),
                (UInt32(5), UInt32(5), False),
                (UInt32(10), UInt32(6), False),
                (UInt32(10), UInt32(25), False),
                (UInt32(10), UInt32(18), False),
                (UInt32(15), UInt32(30), False),
                (UInt32(20), UInt32(50), False),
                (UInt32(20), UInt32(20), False),
                (UInt32(35), UInt32(35), False),
                (UInt32(40), UInt32.max, False),
            ]
        )
    )
    var reversed = List[Tuple[UInt32, UInt32, Bool]]()
    for k in range(16):
        var n = 15 - k
        reversed.append((UInt32(n * 4), UInt32(n * 4 + 20), n % 7 == 0))
    cases.append(make_pills(reversed))
    var all_bare = List[Tuple[UInt32, UInt32, Bool]]()
    for k in range(14):
        all_bare.append((UInt32(k * 3), UInt32(k * 3 + 10), True))
    cases.append(make_pills(all_bare))

    var queries: List[Int] = [0, 1, 5, 6, 10, 12, 15, 20, 25, 40, 99, Int(UInt32.max) - 1, Int(UInt32.max)]
    for ci in range(len(cases)):
        for remaining in [1, 4]:
            var lookup = pills_mod.PillStraddle()
            for qi in range(len(queries)):
                var got = lookup.matches_at(cases[ci], queries[qi], remaining)
                var want = List[Int]()
                for i in range(len(cases[ci])):
                    ref p = cases[ci][i]
                    if not p.bare and Int(p.start) < queries[qi] and queries[qi] < Int(p.end):
                        want.append(i)
                assert_equal(got, want)


def cache_from_raw(
    raw: List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]
) -> pills_mod.LineRunCache:
    var runs = List[pills_mod.RunSummary]()
    var sorted = True
    var prev_start = 0
    var max_end = 0
    for i in range(len(raw)):
        var item = raw[i]
        if item[0] < prev_start:
            sorted = False
        prev_start = item[0]
        max_end = max(max_end, item[1])
        runs.append(
            pills_mod.RunSummary(
                item[0], item[1], max_end, item[2], item[3], item[4], item[5]
            )
        )
    var cache = pills_mod.LineRunCache()
    cache.load(runs, sorted)
    return cache^


def brute_runs(
    raw: List[Tuple[Int, Int, Float32, Float32, Float32, Float32]],
    start: Int,
    end: Int,
) -> Tuple[Float32, Float32, Float32, Float32]:
    var asc: Float32 = 0.0
    var desc: Float32 = 0.0
    var x0 = Float32.max_finite
    var x1 = -Float32.max_finite
    for i in range(len(raw)):
        var r = raw[i]
        if r[0] < end and start < r[1]:
            asc = max(asc, r[2])
            desc = max(desc, r[3])
            x0 = min(x0, r[4])
            x1 = max(x1, r[5])
    return (asc, desc, x0, x1)


def test_line_run_cache_matches_linear_oracle() raises:
    var sorted_large = List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]()
    for k in range(16):
        var n = Float32(k)
        sorted_large.append((k * 5, k * 5 + 8, Float32(10.0) + n * 0.25, Float32(3.0), n * 10.0, n * 10.0 + Float32(7.5)))
    var rtl_large = List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]()
    for k in range(16):
        rtl_large.append(sorted_large[15 - k])
    var edge_cases = List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]()
    edge_cases.append((0, 20, Float32(12.0), Float32(3.0), Float32(1.0), Float32(50.0)))
    edge_cases.append((5, 5, Float32(18.0), Float32(4.0), Float32(2.0), Float32(60.0)))
    edge_cases.append((8, 5, Float32(15.0), Float32(2.0), Float32(0.5), Float32(40.0)))
    edge_cases.append((10, 15, Float32(11.0), Float32(5.0), Float32(10.0), Float32(30.0)))
    edge_cases.append((10, 12, Float32(13.0), Float32(1.0), Float32(12.0), Float32(22.0)))
    edge_cases.append((20, 25, Float32(9.0), Float32(2.0), Float32(55.0), Float32(70.0)))
    edge_cases.append((25, 30, Float32(14.0), Float32(6.0), Float32(70.0), Float32(90.0)))
    edge_cases.append((30, 35, Float32(16.0), Float32(3.0), Float32(90.0), Float32(110.0)))
    edge_cases.append((35, 40, Float32(17.0), Float32(2.0), Float32(110.0), Float32(130.0)))
    edge_cases.append((40, 45, Float32(19.0), Float32(1.0), Float32(130.0), Float32(150.0)))
    var edge_unsorted = List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]()
    for k in range(len(edge_cases)):
        edge_unsorted.append(edge_cases[len(edge_cases) - k - 1])
    var cases = List[List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]]()
    cases.append(List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]())
    cases.append(List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]())
    for k in range(4):
        cases[0].append(sorted_large[k])
    var sorted_copy = List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]()
    for k in range(len(sorted_large)):
        sorted_copy.append(sorted_large[k])
    cases[1] = sorted_copy^
    cases.append(List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]())
    for k in range(4):
        cases[2].append(rtl_large[k])
    var rtl_copy = List[Tuple[Int, Int, Float32, Float32, Float32, Float32]]()
    for k in range(len(rtl_large)):
        rtl_copy.append(rtl_large[k])
    cases.append(rtl_copy^)
    cases.append(edge_cases^)
    cases.append(edge_unsorted^)
    var probes: List[Tuple[Int, Int]] = [
        (0, 0), (0, 10), (5, 5), (10, 5), (10, 12), (12, 14),
        (20, 20), (30, 60), (200, 250),
    ]
    for ci in range(len(cases)):
        var cache = cache_from_raw(cases[ci])
        for pass_index in range(2):
            if pass_index == 1:
                cache.ensure_indexed()
            for qi in range(len(probes)):
                var p = probes[qi]
                var got = cache.query(p[0], p[1])
                var want = brute_runs(cases[ci], p[0], p[1])
                assert_equal(got[0].to_bits[DType.uint32](), want[0].to_bits[DType.uint32]())
                assert_equal(got[1].to_bits[DType.uint32](), want[1].to_bits[DType.uint32]())
                assert_equal(got[2].to_bits[DType.uint32](), want[2].to_bits[DType.uint32]())
                assert_equal(got[3].to_bits[DType.uint32](), want[3].to_bits[DType.uint32]())


def test_has_lead_matches_membership_at_both_sides_of_threshold() raises:
    for count in [0, 8, 16]:
        var leads = List[Tuple[Int, Optional[Int]]]()
        for k in range(count):
            leads.append(((k * 3) % 11, Optional[Int](k)))
        var seen = List[Int]()
        var built = False
        for probe in range(16):
            var got = pills_mod.has_lead(leads, seen, built, probe)
            var want = False
            for k in range(len(leads)):
                if leads[k][0] == probe:
                    want = True
            assert_equal(got[0], want)
            built = got[1]
        assert_equal(built, count > pills_mod.LINEAR_SCAN_MAX)


def test_empty_layout_windows_are_noops() raises:
    var layout = BrokenParagraph.empty()
    var empty_pills = List[PillChip[Int]]()
    var boxes = List[Tuple[Int, Tuple[Float32, Float32, Float32, Float32]]]()
    var icons = List[Tuple[Int, Tuple[Float32, Float32], Tuple[Float32, Float32]]]()
    pills_mod.pill_chip_boxes(
        layout, 0, 1, empty_pills, 14.0, 2.0, (Float32(0.5), Float32(1.5)), boxes
    )
    pills_mod.bare_icons(
        layout, empty_pills, 2.0, (Float32(0.5), Float32(1.5)), icons
    )
    assert_equal(len(boxes), 0)
    assert_equal(len(icons), 0)


def test_snap_range_expands_to_whole_shaped_clusters() raises:
    var shaped = ShapedParagraph.empty()
    shaped.text_len = 7
    shaped.clusters.append(
        ShapedCluster.new(0, 2, 1.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 1.0, 1, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(3, 4, 1.0, 2, 1, True, Whitespace.None_, False, False, False, True)
    )
    var layout = BrokenParagraph.empty()
    layout.shaped = shaped^
    assert_equal(range_mod.snap_range_to_clusters(layout, 1, 4), (0, 7))
    assert_equal(range_mod.snap_range_to_clusters(layout, 2, 3), (2, 3))
    assert_equal(range_mod.snap_range_to_clusters(layout, 4, 4), (4, 4))


def test_wrapped_nonbare_chip_geometry_and_paint_metadata() raises:
    var shaped = ShapedParagraph(4, BidiLevel(0), False)
    for i in range(4):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i), 1, 5.0, UInt32(i), 1, True,
                Whitespace.None_, False, False, False, True,
            )
        )
    shaped.runs.append(
        ShapedRun(
            0, 4, 0, 4, 0, 4, 0, 0, 12.0, 20.0, 0.0,
            0, 0, 0, BidiLevel(0), False, 0,
        )
    )
    shaped.font_metrics.append(FontMetrics.fallback(12.0))
    var layout = BrokenParagraph.empty()
    layout.shaped = shaped^
    layout.width = 20.0
    layout.lines.append(
        LineRecord.new(0, 1, BreakReason.NoBreak, 0.0, 10.0, 14.0, 20.0)
            .with_byte_range(2, 4)
    )
    layout.items.append(VisualItem.text_run(0.0, 20.0, 0, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 4))
    var pills = List[PillChip[Int]]()
    pills.append(PillChip[Int](0, 4))

    var boxes = List[Tuple[Int, Tuple[Float32, Float32, Float32, Float32]]]()
    pills_mod.pill_chip_boxes(
        layout, 0, 1, pills, 14.0, 1.0, (Float32(0.0), Float32(0.0)), boxes
    )
    assert_equal(len(boxes), 1)
    assert_equal(boxes[0][0], 0)
    assert_equal(
        boxes[0][1],
        (Float32(0.0), Float32(-1.0), Float32(20.0), Float32(14.0)),
    )

    var paint = List[pills_mod.PillChipPaint]()
    var icons = List[pills_mod.PillIcon]()
    var images = List[pills_mod.PillChipImage[Int]]()
    pills_mod.pill_chips_with_images_in_lines(
        layout, 0, 1, pills, 14.0, 1.0, (Float32(0.0), Float32(0.0)),
        Color.BLACK(), paint, icons, images,
    )
    assert_equal(len(paint), 1)
    assert_equal(paint[0].line_index, UInt32(0))
    assert_equal(paint[0].byte, UInt32(3))
    assert_equal(paint[0].start_byte, UInt32(2))
    assert_equal(paint[0].end_byte, UInt32(4))
    assert_equal(len(icons), 0)
    assert_equal(len(images), 0)

    var all_paint = List[pills_mod.PillChipPaint]()
    var all_icons = List[pills_mod.PillIcon]()
    var all_images = List[pills_mod.PillChipImage[Int]]()
    pills_mod.pill_chips_with_images(
        layout, pills, 14.0, 1.0, (Float32(0.0), Float32(0.0)),
        Color.BLACK(), all_paint, all_icons, all_images,
    )
    assert_equal(len(all_paint), len(paint))
    assert_equal(all_paint[0].x.to_bits(), paint[0].x.to_bits())
    assert_equal(all_paint[0].width.to_bits(), paint[0].width.to_bits())
    assert_equal(all_paint[0].start_byte, paint[0].start_byte)
    assert_equal(len(all_icons), len(icons))
    assert_equal(len(all_images), len(images))


def test_chip_paint_interface_emits_leading_monochrome_icon() raises:
    var icon = Icon("dot", 24.0, "<circle cx=\"12\" cy=\"12\" r=\"8\"/>")
    var shaped = ShapedParagraph(8, BidiLevel(0), False)
    for i in range(8):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i), 1, 5.0, UInt32(i), 1, True,
                Whitespace.None_, False, False, False, True,
            )
        )
    shaped.runs.append(
        ShapedRun(
            0, 8, 0, 8, 0, 8, 0, 0, 12.0, 40.0, 0.0,
            0, 0, 0, BidiLevel(0), False, 0,
        )
    )
    shaped.font_metrics.append(FontMetrics.fallback(12.0))
    shaped.inline_boxes.append(
        ShapedInlineBox(
            InlineBox.new(PILL_BOX, 0, 6.0, 10.0),
            BidiLevel(0), 0, 9.0, 2.0, 0.0,
        )
    )
    var layout = BrokenParagraph.empty()
    layout.shaped = shaped^
    layout.width = 26.0
    layout.lines.append(
        LineRecord.new(0, 2, BreakReason.Regular, 0.0, 10.0, 14.0, 26.0)
            .with_byte_range(0, 4)
    )
    layout.lines.append(
        LineRecord.new(2, 1, BreakReason.NoBreak, 14.0, 24.0, 28.0, 20.0)
            .with_byte_range(4, 8)
    )
    layout.items.append(VisualItem.inline_box(0.0, 6.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.text_run(6.0, 20.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.text_run(0.0, 20.0, 1, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 4))
    layout.glyph_slices.append(GlyphSliceRecord(0, 4, 8))
    var pill = PillChip[Int](0, 8)
    pill.icon = Optional[Icon](icon)
    var pills = List[PillChip[Int]]()
    pills.append(pill^)

    var paint = List[pills_mod.PillChipPaint]()
    var icons = List[pills_mod.PillIcon]()
    var images = List[pills_mod.PillChipImage[Int]]()
    pills_mod.pill_chips_with_images_in_lines(
        layout, 0, 2, pills, 14.0, 1.0, (Float32(0.0), Float32(0.0)),
        Color.BLACK(), paint, icons, images,
    )
    assert_equal(len(paint), 2)
    assert_equal(len(icons), 1)
    assert_equal(icons[0].px, UInt32(13))
    assert_equal(icons[0].start, UInt32(0))
    assert_equal(len(images), 0)

    var plain_paint = List[pills_mod.PillChipPaint]()
    var plain_icons = List[pills_mod.PillIcon]()
    pills_mod.pill_chips(
        layout, pills, 14.0, 1.0, (Float32(0.0), Float32(0.0)),
        Color.BLACK(), plain_paint, plain_icons,
    )
    assert_equal(len(plain_paint), 2)
    assert_equal(len(plain_icons), 1)

    var window_paint = List[pills_mod.PillChipPaint]()
    var window_icons = List[pills_mod.PillIcon]()
    var window_images = List[pills_mod.PillChipImage[Int]]()
    for li in range(len(layout.lines)):
        pills_mod.pill_chips_with_images_in_lines(
            layout, li, li + 1, pills, 14.0, 1.0,
            (Float32(0.0), Float32(0.0)), Color.BLACK(),
            window_paint, window_icons, window_images,
        )
    assert_equal(len(window_paint), len(paint))
    assert_equal(len(window_icons), len(icons))
    for i in range(len(paint)):
        assert_equal(window_paint[i].x.to_bits(), paint[i].x.to_bits())
        assert_equal(window_paint[i].y.to_bits(), paint[i].y.to_bits())
        assert_equal(window_paint[i].width.to_bits(), paint[i].width.to_bits())
        assert_equal(window_paint[i].height.to_bits(), paint[i].height.to_bits())
        assert_equal(window_paint[i].box_y0.to_bits(), paint[i].box_y0.to_bits())
        assert_equal(window_paint[i].box_y1.to_bits(), paint[i].box_y1.to_bits())
        assert_equal(window_paint[i].line_index, paint[i].line_index)
        assert_equal(window_paint[i].byte, paint[i].byte)
        assert_equal(window_paint[i].start_byte, paint[i].start_byte)
        assert_equal(window_paint[i].end_byte, paint[i].end_byte)
    for i in range(len(icons)):
        assert_equal(window_icons[i].px, icons[i].px)
        assert_equal(window_icons[i].at[0].to_bits(), icons[i].at[0].to_bits())
        assert_equal(window_icons[i].at[1].to_bits(), icons[i].at[1].to_bits())
        assert_equal(window_icons[i].start, icons[i].start)

    var image_pill = PillChip[Int](0, 8)
    image_pill.image = Optional[Int](42)
    var image_pills = List[PillChip[Int]]()
    image_pills.append(image_pill^)
    paint.clear()
    icons.clear()
    images.clear()
    pills_mod.pill_chips_with_images_in_lines(
        layout, 0, 2, image_pills, 14.0, 1.0,
        (Float32(0.0), Float32(0.0)), Color.BLACK(), paint, icons, images,
    )
    assert_equal(len(paint), 2)
    assert_equal(len(icons), 0)
    assert_equal(len(images), 1)
    assert_equal(images[0].pixels, 42)
    assert_equal(images[0].size, 13.0)
    assert_equal(images[0].start, UInt32(0))

    var full_image_paint = List[pills_mod.PillChipPaint]()
    var full_image_icons = List[pills_mod.PillIcon]()
    var full_images = List[pills_mod.PillChipImage[Int]]()
    pills_mod.pill_chips_with_images(
        layout, image_pills, 14.0, 1.0, (Float32(0.0), Float32(0.0)),
        Color.BLACK(), full_image_paint, full_image_icons, full_images,
    )
    assert_equal(len(full_image_paint), len(paint))
    assert_equal(len(full_image_icons), len(icons))
    assert_equal(len(full_images), len(images))
    assert_equal(full_images[0].pixels, images[0].pixels)
    assert_equal(full_images[0].size.to_bits(), images[0].size.to_bits())
    assert_equal(full_images[0].at[0].to_bits(), images[0].at[0].to_bits())
    assert_equal(full_images[0].at[1].to_bits(), images[0].at[1].to_bits())
    assert_equal(full_images[0].start, images[0].start)

    ref leading_box = layout.shaped.inline_boxes[0]
    leading_box.inline_box.id = PILL_BOX | PILL_BARE
    var bare_pills = List[PillChip[Int]]()
    bare_pills.append(make_pill(0, 8, True))
    var all_bare = List[Tuple[Int, Tuple[Float32, Float32], Tuple[Float32, Float32]]]()
    var window_bare = List[Tuple[Int, Tuple[Float32, Float32], Tuple[Float32, Float32]]]()
    pills_mod.bare_icons(layout, bare_pills, 1.0, (Float32(0.0), Float32(0.0)), all_bare)
    for li in range(len(layout.lines)):
        pills_mod.bare_icons_in_lines(
            layout, li, li + 1, bare_pills, 1.0,
            (Float32(0.0), Float32(0.0)), window_bare,
        )
    assert_equal(len(all_bare), 1)
    assert_equal(window_bare, all_bare)


def test_justify_uses_per_paragraph_first_and_continuation_rooms() raises:
    var shaped = ShapedParagraph(11, BidiLevel(0), False)
    var advances: List[Float32] = [
        6.0, 3.0, 6.0, 0.0, 8.0, 3.0, 8.0, 0.0, 4.0, 3.0, 4.0,
    ]
    for i in range(11):
        var ws = Whitespace.None_
        if i == 1 or i == 5 or i == 9:
            ws = Whitespace.Space
        elif i == 3 or i == 7:
            ws = Whitespace.Newline
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i), 1, advances[i], UInt32(i), 1,
                ws != Whitespace.Newline, ws, False, False, False, True,
            )
        )
    shaped.runs.append(
        ShapedRun(
            0, 11, 0, 11, 0, 11, 0, 0, 12.0, 45.0, 0.0,
            0, 0, 0, BidiLevel(0), False, 0,
        )
    )
    shaped.run_style_indices.append(0)
    var no_wrap = List[Tuple[Int, Int]]()
    var rooms = List[Tuple[Optional[Float32], Optional[Float32]]]()
    rooms.append((Optional[Float32](10.0), Optional[Float32](8.0)))
    rooms.append((Optional[Float32](20.0), Optional[Float32](20.0)))
    rooms.append((Optional[Float32](), Optional[Float32]()))
    var scratch = TotalFitScratch()
    var plan = justify.plan(
        shaped, StringSpan("a b\nc d\ne f"), no_wrap, 0.0, rooms, scratch
    )
    assert_equal(len(plan), 4)
    assert_equal(plan[0][0], (0, 0))
    assert_equal(plan[1][0], (0, 1))
    assert_equal(plan[2][0], (1, 0))
    assert_equal(plan[3][0], (2, 0))
    assert_equal(plan[0][1].width, 6.0)
    assert_equal(plan[1][1].width, 6.0)
    assert_equal(plan[2][1].width, 19.0)
    assert_equal(plan[3][1].width, 11.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
