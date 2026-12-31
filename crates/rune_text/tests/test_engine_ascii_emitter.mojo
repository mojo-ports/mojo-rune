# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/cluster_map.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text.analyze_core import CharInfo
from rune_text.engine.ascii_table.mod import AsciiShapeTable
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaped.mod import ShapedParagraphBuilder
from rune_text.engine.shaper.cluster_map import emit_ascii_run_with_hint
from rune_text.engine.spans import SpanInput
from rune_text_types.engine_types import BidiLevel


def _infos(text: String) -> List[CharInfo]:
    var out = List[CharInfo]()
    var bytes = text.as_bytes()
    for i in range(len(bytes)):
        out.append(CharInfo.from_ascii(bytes[i], UInt8(1)))
    return out^


def test_ascii_emitter_builds_inline_clusters_with_spacing_and_coords() raises:
    var table = AsciiShapeTable(UInt64(1))
    table.set_entry(UInt8(65), UInt16(11), Int32(600))
    table.set_entry(UInt8(32), UInt16(3), Int32(250))
    table.set_entry(UInt8(66), UInt16(12), Int32(500))

    var text = String("A B")
    var infos = _infos(text)
    var stack = FamilyStack()
    var style = SpanInput.plain(stack^, 10.0)
    style.span_id = 17
    style.letter_spacing = 0.5
    style.word_spacing = 0.25
    var builder = ShapedParagraphBuilder(UInt32(3), BidiLevel(0), False)
    var coords: List[Int16] = [100, -200]
    var char_offsets = List[UInt32]()

    assert_true(
        emit_ascii_run_with_hint(
            builder,
            text,
            0,
            3,
            0,
            3,
            infos,
            List[UInt32](),
            style,
            4,
            5,
            6,
            1000.0,
            BidiLevel(0),
            table,
            coords,
            char_offsets,
        )
    )

    assert_equal(len(builder.runs), 1)
    assert_equal(builder.runs[0].byte_start, UInt32(0))
    assert_equal(builder.runs[0].byte_end, UInt32(3))
    assert_equal(builder.runs[0].span_id, UInt32(17))
    assert_equal(builder.runs[0].advance.to_bits(), Float32(15.25).to_bits())
    assert_equal(builder.runs[0].coords_len, UInt16(2))
    assert_equal(builder.normalized_coords[0], Int16(100))
    assert_equal(builder.normalized_coords[1], Int16(-200))
    assert_equal(len(builder.clusters), 3)
    assert_equal(builder.clusters[0].glyph_data, UInt32(11))
    assert_equal(builder.clusters[0].glyph_len(), 1)
    assert_true(builder.clusters[0].is_inline_glyph())
    assert_equal(builder.clusters[1].glyph_data, UInt32(3))
    assert_equal(
        builder.clusters[1].whitespace().to_bits(),
        CharInfo.space().whitespace.to_bits(),
    )
    assert_equal(builder.clusters[0].advance.to_bits(), Float32(6.5).to_bits())
    assert_equal(builder.clusters[1].advance.to_bits(), Float32(3.25).to_bits())
    assert_equal(builder.clusters[2].advance.to_bits(), Float32(5.5).to_bits())


def test_ascii_emitter_marks_notdef_and_rejects_non_ascii_without_mutation() raises:
    var table = AsciiShapeTable(UInt64(2))
    table.set_entry(UInt8(63), UInt16(0), Int32(400))
    var text = String("?")
    var infos = _infos(text)
    var stack = FamilyStack()
    var style = SpanInput.plain(stack^, 12.0)
    var builder = ShapedParagraphBuilder(UInt32(1), BidiLevel(0), False)
    var char_offsets = List[UInt32]()
    assert_true(
        emit_ascii_run_with_hint(
            builder,
            text,
            0,
            1,
            0,
            1,
            infos,
            List[UInt32](),
            style,
            0,
            0,
            0,
            1000.0,
            BidiLevel(0),
            table,
            List[Int16](),
            char_offsets,
        )
    )
    assert_true(builder.has_notdef)
    assert_equal(builder.clusters[0].glyph_data, UInt32(0))

    var mixed = String("A\u00e9")
    var mixed_infos = _infos(mixed)
    var before_runs = len(builder.runs)
    var before_clusters = len(builder.clusters)
    assert_false(
        emit_ascii_run_with_hint(
            builder,
            mixed,
            0,
            mixed.byte_length(),
            0,
            len(mixed_infos),
            mixed_infos,
            List[UInt32](),
            style,
            1,
            0,
            0,
            1000.0,
            BidiLevel(0),
            table,
            List[Int16](),
            char_offsets,
        )
    )
    assert_equal(len(builder.runs), before_runs)
    assert_equal(len(builder.clusters), before_clusters)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
