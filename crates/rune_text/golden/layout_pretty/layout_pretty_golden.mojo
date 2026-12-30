from std.collections import List, Optional
from rune_text.layout.pretty import Candidate, PrettyScratch, optimal, with_caps
from rune_text.layout.rich.mod import RichLayoutOptions, keep_cache
from rune_text.shared_types_47_1 import Keep
from rune_text.engine.breaker.mod import BrokenParagraph, GlyphSliceRecord, LineRecord, VisualItem
from rune_text.engine.shaped.mod import ShapedCluster, ShapedParagraph, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import Alignment
from rune_text_types.engine_types import BidiLevel, BreakReason
from rune_text_types.tt_direction import Direction, Flow, TextDir
from rune_text_types.tt_locale import Language
from rune_text_types.tt_span import LineHeightMode
from rune_text_types.tt_text_input import MonoTabColumns


def align_id(value: Alignment) -> Int:
    if value == Alignment.Start:
        return 0
    if value == Alignment.End:
        return 1
    if value == Alignment.Left:
        return 2
    if value == Alignment.Center:
        return 3
    if value == Alignment.Right:
        return 4
    return 5


def text_dir_id(value: TextDir) -> Int:
    match value:
        case TextDir.Auto():
            return 0
        case TextDir.Fixed(flow):
            return 1 if flow == Flow.Ltr else 2
        case TextDir.ByteOrder():
            return 3
        case TextDir.Plaintext(_):
            return 4


def line_height_id(value: LineHeightMode) -> Int:
    if value == LineHeightMode.Relative:
        return 0
    if value == LineHeightMode.Absolute:
        return 1
    if value == LineHeightMode.FontMetrics:
        return 2
    return 3


def main():
    for case_idx in range(1200):
        var n = 5 + case_idx % 5
        var cands = List[Candidate]()
        for i in range(n):
            var base = i * 25 + (case_idx * 7 + i * 3) % 9
            cands.append(
                Candidate(
                    i * 4,
                    Float32(base),
                    Float32(base - ((case_idx + i * 5) % 12)),
                    Float32((case_idx + i * 3) % 5),
                )
            )
        var fit = Float32(70 + case_idx % 41)
        var first_indent = Float32(case_idx % 13)
        var cont_indent = Float32((case_idx * 7) % 14)
        var line_penalty = Float32(case_idx % 3)
        var expected = 1 + case_idx % 4
        var scores = List[Tuple[Float32, Int, Int]]()
        var chosen = optimal(
            cands,
            fit,
            first_indent,
            cont_indent,
            line_penalty,
            expected,
            scores,
        )
        var path = String("none")
        if chosen:
            path = String("")
            for j in range(expected):
                if j > 0:
                    path += ","
                path += String(chosen.value()[j])
        var score_text = String("")
        for i in range(len(scores)):
            if i > 0:
                score_text += ";"
            score_text += (
                String(Int(scores[i][0].to_bits()))
                + ":"
                + String(scores[i][1])
                + ":"
                + String(scores[i][2])
            )
        print(String(case_idx) + "|" + path + "|" + score_text)

    var tags: List[String] = ["", "fr", "ZH_hant", "en-US", "bad--tag", "  de  "]
    for i in range(24):
        var options = RichLayoutOptions.new()
        var align = Alignment.Start
        if i % 6 == 1:
            align = Alignment.End
        elif i % 6 == 2:
            align = Alignment.Left
        elif i % 6 == 3:
            align = Alignment.Center
        elif i % 6 == 4:
            align = Alignment.Right
        elif i % 6 == 5:
            align = Alignment.Justify
        options = options.align(align)
        if i % 3 == 0:
            options = options.direction(Direction.Ltr)
        elif i % 3 == 1:
            options = options.direction(Direction.Rtl)
        else:
            options = options.direction(Direction.Auto)
        var flow = Optional[Flow]()
        if i % 3 == 1:
            flow = Optional[Flow](Flow.Ltr)
        elif i % 3 == 2:
            flow = Optional[Flow](Flow.Rtl)
        options = options.flow(flow)
        var anywhere = i % 2 == 1
        if anywhere:
            options = options.wrap_anywhere()
        var byte_order = i % 5 == 0
        options = options.byte_order(byte_order)
        var height_mode = LineHeightMode.Relative
        if i % 4 == 1:
            height_mode = LineHeightMode.Absolute
        elif i % 4 == 2:
            height_mode = LineHeightMode.FontMetrics
        elif i % 4 == 3:
            height_mode = LineHeightMode.TopAligned
        options = options.line_height_mode(height_mode)
        var tabs = (i * 7) % 255 + 1
        var columns = MonoTabColumns.new(UInt8(tabs)).value()
        options = options.mono_tab_columns(columns)
        var tag = tags[i % len(tags)]
        options = options.language(tag)
        var language = String("-")
        if options.language_value():
            language = options.language_value().value().as_str()
        var cache = keep_cache(i % 2 == 0)
        var cache_name = String("secret")
        if cache == Keep.Cached:
            cache_name = "cached"
        print(
            "options|"
            + String(i)
            + "|"
            + String(align_id(options.alignment()))
            + "|"
            + String(Int(options.is_wrap_anywhere()))
            + "|"
            + String(text_dir_id(options.text_dir_value()))
            + "|"
            + String(line_height_id(options.line_height_mode_value()))
            + "|"
            + String(Int(options.mono_tab_columns_value().get()))
            + "|"
            + language
            + "|"
            + cache_name
        )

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
            VisualItem.text_run(0.0, advance, UInt32(i), 0, BidiLevel(0))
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
    var room_text = String("")
    for i in range(len(rooms)):
        if i > 0:
            room_text += ";"
        room_text += (
            "0:"
            + String(rooms[i][0][1])
            + ":"
            + String(rooms[i][1])
        )
    print("caps|" + room_text)
