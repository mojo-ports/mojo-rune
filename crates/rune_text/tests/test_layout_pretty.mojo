# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/pretty_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List, Optional
from std.testing import TestSuite, assert_equal, assert_true

from rune_text.layout.pretty import (
    BoxInfo,
    Candidate,
    NoWrapCursor,
    PrettyScratch,
    build_box_forbid,
    filter_breaks_by_forbid,
    is_hws,
    is_normalized_no_wrap,
    line_breaks,
    merge_os_sea_line_breaks,
    normalize_no_wrap_into,
    optimal,
    with_caps,
)
from rune_text.layout.rich.mod import RichLayoutOptions
from rune_text.analyze import analyze_with
from rune_text.analyze_core import (
    Analysis,
    AnalysisMode,
    Analyzer,
    LineBreakConfig,
    NoWrapRange,
)
from rune_text.engine.breaker.mod import (
    BrokenParagraph,
    GlyphSliceRecord,
    LineRecord,
    VisualItem,
)
from rune_text.engine.shaped.mod import ShapedCluster, ShapedParagraph, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text.segmenter_os import OsSegmenter
from rune_text_types.engine_types import Alignment, BaseDirection, BidiLevel, BreakReason
from rune_text_types.tt_direction import Direction, Flow, TextDir
from rune_text_types.tt_span import LineHeightMode
from rune_unicode.utf8 import cp_at, cp_len


def engine_soft_breaks(text: String) -> List[Int]:
    var analyzer = Analyzer()
    var analysis = Analysis()
    var segmenter = OsSegmenter()
    analyze_with(
        analyzer,
        text,
        BaseDirection.Auto,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        List[NoWrapRange](),
        analysis,
        segmenter,
    )
    var out = List[Int]()
    var bytes = text.as_bytes()
    var pos = 0
    var ci = 0
    while pos < len(bytes) and ci < len(analysis.info):
        if analysis.info[ci].is_soft_wrap_before():
            out.append(pos)
        pos += cp_len(cp_at(bytes, pos))
        ci += 1
    return out^


def test_line_breaks_are_repeatable_and_interior() raises:
    var text = "alpha beta gamma delta"
    var breaks = line_breaks(text, 0, text.byte_length(), List[Tuple[Int, Int]]())
    assert_equal(breaks, [6, 11, 17])
    assert_equal(
        line_breaks(text, 0, text.byte_length(), List[Tuple[Int, Int]]()),
        breaks,
    )
    var sample = "Short prose line one."
    var unicode = line_breaks(sample, 0, sample.byte_length(), List[Tuple[Int, Int]]())
    for i in range(len(unicode)):
        assert_true(unicode[i] > 0 and unicode[i] < sample.byte_length())


def test_line_breaks_respect_span_and_no_wrap_ranges() raises:
    var text = "prefix alpha beta gamma suffix"
    var start = 7
    var end = text.byte_length() - 7
    var all = line_breaks(text, start, end, List[Tuple[Int, Int]]())
    assert_equal(all, [13, 18])
    var no_wrap = List[Tuple[Int, Int]]()
    no_wrap.append((start, 18))
    assert_equal(line_breaks(text, start, end, no_wrap), [18])


def test_no_wrap_cursor_normalizes_overlap_and_keeps_touching_seams() raises:
    var touching = List[Tuple[Int, Int]]()
    touching.append((2, 5))
    touching.append((5, 8))
    assert_true(is_normalized_no_wrap(List[Tuple[Int, Int]]()))
    assert_true(is_normalized_no_wrap(touching))
    var overlap = List[Tuple[Int, Int]]()
    overlap.append((2, 5))
    overlap.append((4, 8))
    assert_true(not is_normalized_no_wrap(overlap))
    assert_true(not is_normalized_no_wrap([(5, 8), (2, 5)]))
    assert_true(not is_normalized_no_wrap([(5, 5)]))
    assert_true(not is_normalized_no_wrap([(8, 5)]))
    assert_equal(line_breaks("aa bb cc dd", 0, 11, [(0, 6), (6, 11)]), [6])
    var dirty = List[Tuple[Int, Int]]()
    dirty.append((5, 8))
    dirty.append((5, 5))
    dirty.append((9, 2))
    dirty.append((2, 5))
    dirty.append((2, 5))
    dirty.append((5, 6))
    var normalized = List[Tuple[Int, Int]]()
    normalize_no_wrap_into(dirty, normalized)
    assert_equal(len(normalized), 2)
    assert_equal(normalized[0], (2, 5))
    assert_equal(normalized[1], (5, 8))
    var cursor = NoWrapCursor(normalized.copy())
    for at in [0, 2, 3, 5, 6, 8, 6, 2, 0]:
        var expected = (2 < at and at < 5) or (5 < at and at < 8)
        assert_equal(cursor.contains(at), expected)


def test_pretty_scratch_is_explicit_and_reentrant_safe() raises:
    var outer = PrettyScratch()
    outer.breaks.append(7)
    outer.norm_no_wrap.append((1, 4))
    var nested = PrettyScratch()
    nested.breaks.append(99)
    assert_equal(outer.breaks[0], 7)
    assert_equal(nested.breaks[0], 99)
    outer.clear()
    assert_equal(len(outer.breaks), 0)
    assert_equal(len(outer.norm_no_wrap), 0)
    assert_equal(len(nested.breaks), 1)


def test_sea_breaker_skips_non_sea_reuses_and_clears_analysis() raises:
    var breaks = List[Int]()
    var analyzer = Analyzer()
    var analysis = Analysis()
    var segmenter = OsSegmenter()
    var none = List[Tuple[Int, Int]]()
    for sample in ["plain ascii", "café 😀", "日本語と中文テスト", "ก ๑๒๓"]:
        merge_os_sea_line_breaks(
            sample,
            0,
            sample.byte_length(),
            none,
            breaks,
            analyzer,
            analysis,
            segmenter,
        )
        assert_equal(analyzer.analyze_calls, 0)
    var thai = "ภาษาไทยเป็นภาษาประจำชาติ"
    merge_os_sea_line_breaks(
        thai,
        0,
        thai.byte_length(),
        none,
        breaks,
        analyzer,
        analysis,
        segmenter,
    )
    var fresh_breaks = List[Int]()
    var fresh_analyzer = Analyzer()
    var fresh_analysis = Analysis()
    var fresh_segmenter = OsSegmenter()
    merge_os_sea_line_breaks(
        thai,
        0,
        thai.byte_length(),
        none,
        fresh_breaks,
        fresh_analyzer,
        fresh_analysis,
        fresh_segmenter,
    )
    assert_equal(breaks, fresh_breaks)
    assert_equal(analyzer.analyze_calls, 1)
    for sample in ["สวัสดี", "日本語ภาษาไทยสวัสดี"]:
        merge_os_sea_line_breaks(
            sample,
            0,
            sample.byte_length(),
            none,
            breaks,
            analyzer,
            analysis,
            segmenter,
        )
        assert_equal(len(analysis.info) > 0, True)
    assert_equal(analyzer.analyze_calls, 3)
    var samples: List[String] = [
        "ภาษาไทยเป็นภาษาประจำชาติของประเทศไทย",
        "ພາສາລາວເປັນພາສາທາງການຂອງປະເທດລາວ",
        "ភាសាខ្មែរជាភាសាផ្លូវការរបស់ប្រទេសកម្ពុជា",
        "မြန်မာဘာသာစကားသည်မြန်မာနိုင်ငံ၏ရုံးသုံးဘာသာစကားဖြစ်သည်",
    ]
    for i in range(len(samples)):
        var pretty = line_breaks(samples[i], 0, samples[i].byte_length(), none)
        var engine = engine_soft_breaks(samples[i])
        assert_equal(pretty, engine)
        assert_true(len(pretty) > 0)
    var thai_all = line_breaks(samples[0], 0, samples[0].byte_length(), none)
    if len(thai_all) > 0:
        var no_wrap = List[Tuple[Int, Int]]()
        no_wrap.append((0, thai_all[0] + 3))
        var suppressed = line_breaks(
            samples[0], 0, samples[0].byte_length(), no_wrap
        )
        for i in range(len(suppressed)):
            assert_true(suppressed[i] != thai_all[0])


def test_with_caps_empty_layout_is_empty() raises:
    var layout = BrokenParagraph.empty()
    var scratch = PrettyScratch()
    var rooms = with_caps(
        layout,
        "",
        List[Tuple[Int, Int]](),
        14.0,
        1.0,
        80.0,
        scratch,
    )
    assert_equal(len(rooms), 0)


def test_with_caps_returns_rooms_for_short_last_line() raises:
    var text = "alpha bravo charlie delta echo foxtrot golf x"
    var shaped = ShapedParagraph.empty()
    var total: Float32 = 0.0
    var bytes = text.as_bytes()
    for i in range(len(bytes)):
        var is_space = bytes[i] == 32
        var advance = Float32(2.0) if is_space else Float32(5.0)
        total += advance
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i),
                UInt16(1),
                advance,
                UInt32(bytes[i]),
                UInt8(1),
                False,
                Whitespace.Space if is_space else Whitespace.None_,
                False,
                False,
                False,
                True,
            )
        )
    shaped.runs.append(
        ShapedRun(
            0,
            UInt32(len(bytes)),
            0,
            UInt32(len(bytes)),
            0,
            UInt32(len(bytes)),
            0,
            0,
            14.0,
            total,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    var layout = BrokenParagraph.empty()
    layout.shaped = shaped^
    layout.width = 80.0
    layout.max_width = Optional[Float32](80.0)
    var starts: List[Int] = [0, 12, 26, 44]
    var ends: List[Int] = [12, 26, 44, 45]
    for i in range(4):
        var advance: Float32 = 0.0
        for ci in range(starts[i], ends[i]):
            advance += layout.shaped.clusters[ci].advance
        layout.lines.append(
            LineRecord.new(
                UInt32(i),
                UInt16(1),
                BreakReason.Regular,
                Float32(i * 16),
                Float32(i * 16 + 12),
                Float32(i * 16 + 16),
                advance,
            ).with_byte_range(UInt32(starts[i]), UInt32(ends[i]))
        )
        layout.glyph_slices.append(
            GlyphSliceRecord(0, UInt32(starts[i]), UInt32(ends[i]))
        )
        layout.items.append(
            VisualItem.text_run(
                0.0,
                advance,
                UInt32(i),
                0,
                BidiLevel(0),
            )
        )
    var scratch = PrettyScratch()
    var rooms = with_caps(
        layout,
        text,
        List[Tuple[Int, Int]](),
        14.0,
        1.0,
        80.0,
        scratch,
    )
    assert_equal(len(rooms), 3)
    assert_equal(rooms[0][0], (0, 0))
    assert_equal(rooms[1][0], (0, 1))
    assert_equal(rooms[2][0], (0, 2))
    assert_equal(rooms[0][1], Float32(52.5))
    assert_equal(rooms[1][1], Float32(62.5))
    assert_equal(rooms[2][1], Float32(57.5))


def test_box_forbid_and_break_filter_follow_inline_box_edges() raises:
    var text = "a  " + chr(0x00A0) + "b\n\t" + chr(0x3000) + "c"
    var boxes = List[BoxInfo]()
    boxes.append(BoxInfo(0, True, False, False))
    boxes.append(BoxInfo(3, True, True, False))
    boxes.append(BoxInfo(4, False, True, False))
    boxes.append(BoxInfo(6, False, True, False))
    boxes.append(BoxInfo(8, True, False, False))
    var forbid = List[Tuple[Int, Int]]()
    build_box_forbid(text, boxes, forbid)
    var breaks = List[Int]()
    for at in range(text.byte_length() + 1):
        breaks.append(at)
    filter_breaks_by_forbid(forbid, breaks)
    for i in range(len(breaks)):
        for j in range(len(forbid)):
            assert_true(not (forbid[j][0] <= breaks[i] and breaks[i] <= forbid[j][1]))
    assert_true(is_hws(UInt32(0x3000)))
    assert_true(not is_hws(UInt32(0x2028)))


def test_optimal_breaker_filters_line_count_and_preserves_ties() raises:
    var cands = List[Candidate]()
    cands.append(Candidate(0, 0.0, 0.0, 0.0))
    cands.append(Candidate(4, 40.0, 30.0, 0.0))
    cands.append(Candidate(8, 80.0, 70.0, 0.0))
    cands.append(Candidate(12, 120.0, 110.0, 0.0))
    cands.append(Candidate(16, 150.0, 150.0, 0.0))
    var scores = List[Tuple[Float32, Int, Int]]()
    assert_true(not optimal(cands, 100.0, 0.0, 0.0, 0.0, 3, scores))
    var chosen = optimal(cands, 100.0, 0.0, 0.0, 0.0, 2, scores)
    assert_true(Bool(chosen))
    assert_equal(chosen.value()[0], 2)
    assert_equal(chosen.value()[1], 4)
    assert_equal((scores[3][1], scores[3][2]), (2, 2))

    var options = RichLayoutOptions.new()
    options = options.align(Alignment.Center)
    options = options.wrap_anywhere()
    options = options.direction(Direction.Rtl)
    options = options.byte_order(True)
    options = options.line_height_mode(LineHeightMode.Absolute)
    assert_true(options.alignment() == Alignment.Center)
    assert_true(options.is_wrap_anywhere())
    assert_true(options.text_dir_value() == TextDir.ByteOrder())
    assert_true(options.line_height_mode_value() == LineHeightMode.Absolute)
    var ltr_options = RichLayoutOptions.new()
    var ltr = ltr_options.flow(Optional[Flow](Flow.Ltr))
    assert_true(ltr.text_dir_value() == TextDir.Fixed(Flow.Ltr))
    var language = RichLayoutOptions.new()
    language = language.language(chr(0x00A0) + "de" + chr(0x00A0))
    assert_true(Bool(language.language_value()))
    assert_equal(language.language_value().value().as_str(), "de")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
