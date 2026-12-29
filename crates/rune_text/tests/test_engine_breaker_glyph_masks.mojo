# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/glyph_masks_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.breaker.glyph_masks import (
    BrokenGlyph,
    InlineGlyphStorage,
    MASK_COLOR,
    MASK_EMPTY,
    MASK_PLACED,
    MaskEpochStamp,
    PackedMask,
)
from rune_text.engine.breaker.mod import BrokenParagraph, LineExtra, LineRecord, VisualItem
from rune_text_raster.atlas.mod import AtlasGlyph, ColorGlyph
from rune_text_types.engine_types import BidiLevel, BreakReason


def test_packed_mask_roundtrips_atlas_empty_color_and_rejects_oversized() raises:
    var atlas = AtlasGlyph.new(3, 101, 202, 64, 32, -9, 27, True)
    var sub = (UInt8(17), UInt8(2))
    var bucket = UInt8(5)
    var placed = PackedMask.pack_atlas(atlas, sub, bucket)
    assert_true(placed)
    assert_equal(placed.value().state(), MASK_PLACED)
    assert_equal(placed.value().page(), 3)
    assert_true(placed.value().matches_bucket_sub(PackedMask.bucket_sub_key(bucket, sub).value()))
    var unpacked = placed.value().unpack_atlas()
    assert_equal(unpacked.x, 101)
    assert_equal(unpacked.y, 202)
    assert_equal(unpacked.w, 64)
    assert_equal(unpacked.h, 32)
    assert_equal(unpacked.left, -9)
    assert_equal(unpacked.top, 27)
    assert_true(unpacked.lcd)

    var empty = PackedMask.pack_empty(sub, bucket)
    assert_true(empty)
    assert_equal(empty.value().state(), MASK_EMPTY)
    var color = ColorGlyph(123456, False, -24, 64, 96, 48)
    var packed_color = PackedMask.pack_color(color)
    assert_true(packed_color)
    assert_equal(packed_color.value().state(), MASK_COLOR)
    var unpacked_color = packed_color.value().unpack_color()
    assert_equal(unpacked_color.index, 123456)
    assert_equal(unpacked_color.left, -24)
    assert_equal(unpacked_color.top, 64)
    assert_equal(unpacked_color.w, 96)
    assert_equal(unpacked_color.h, 48)
    assert_true(unpacked_color.used)
    var oversized = AtlasGlyph.new(0, 0, 0, 129, 1, 0, 0, False)
    assert_true(not PackedMask.pack_atlas(oversized, (UInt8(0), UInt8(0)), UInt8(0)))


def test_inline_glyph_storage_clear_resets_stamp_and_geometry() raises:
    var storage = InlineGlyphStorage()
    storage.broken_glyphs.append(BrokenGlyph(1.0, 2.0, 3, 4, 5))
    storage.mask_stamp.owner_id = 99
    storage.clear()
    assert_equal(len(storage.broken_glyphs), 0)
    assert_equal(storage.mask_stamp.owner_id, 0)


def test_breaker_line_and_visual_records_roundtrip_packed_fields() raises:
    var line = LineRecord.new(7, 3, BreakReason.Emergency, 1.0, 2.0, 3.0, 4.0)
    assert_true(line.break_reason() == BreakReason.Emergency)
    assert_true(not line.has_extra())
    line.set_extra_index(12)
    assert_true(line.has_extra())
    assert_equal(line.extra_pos(0, List[LineExtra]()).value(), 12)

    var visual = VisualItem.inline_box(4.0, 8.0, 19, 42, BidiLevel(3))
    assert_true(visual.is_inline_box())
    assert_equal(visual.index, 19)
    assert_true(visual.bidi_level() == BidiLevel(3))
    var paragraph = BrokenParagraph.empty()
    paragraph.lines.append(line)
    var item_range = paragraph.line_item_range(0)
    assert_equal(item_range[0], 7)
    assert_equal(item_range[1], 10)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
