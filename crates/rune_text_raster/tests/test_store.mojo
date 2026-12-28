# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/store.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the outline store: insert and cache, empty records, hint dedupe, row limit and
dirty-range drains. The Rust-vs-Mojo operation trace is golden/outline/store_golden.mojo."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_paint.atlas import OutlineBacking
from rune_text_raster.outline.build.mod import Texel
from rune_text_raster.outline.mod import V4
from rune_text_raster.outline.store.mod import (
    OutlineStore, Key, FOUND_OUTLINE, FOUND_EMPTY, FOUND_FULL, FOUND_MISS,
)


def _record(bands: UInt32) -> List[Texel]:
    """A header with `bands` band texels and one 2-texel element per band, relative offsets 1."""
    var out: List[Texel] = [Texel(1, bands, 0, 0)]
    for _ in range(bands):
        out.append(Texel(0, 1, 0, 0))
    for _ in range(bands):
        out.append(Texel(0, 0, 0, 0))
        out.append(Texel(0, 0, 0, 0))
    return out^


def _key(glyph: UInt32) -> Key:
    return Key(1, 0, glyph, 0, 0, 0)


def test_insert_then_cached_lookup() raises:
    var s = OutlineStore()
    var f = s.insert_glyph_texels(_key(3), _record(1), V4(0.0, 0.0, 10.0, 10.0), 1000.0)
    assert_equal(f.kind, FOUND_OUTLINE)
    assert_equal(f.glyph.record, 1)
    assert_equal(s.used, 5)
    assert_equal(s.cached_glyph(_key(3)).kind, FOUND_OUTLINE)
    assert_equal(s.cached_glyph(_key(4)).kind, FOUND_MISS)
    # The header's band base was relocated to the record's start texel.
    assert_equal(Int(s.texel(1)[0]), 2)


def test_empty_glyph_is_cached_as_empty() raises:
    var s = OutlineStore()
    s.record_empty(_key(9))
    assert_equal(s.cached_glyph(_key(9)).kind, FOUND_EMPTY)
    assert_equal(s.empty_glyphs, 1)


def test_hint_records_are_deduplicated() raises:
    var s = OutlineStore()
    var values = SIMD[DType.float64, 16](0.0)
    values[0] = 1.5
    var a = s.hint(values)
    var b = s.hint(values)
    assert_true(a != 0)
    assert_equal(a, b)
    values[1] = 2.0
    assert_true(s.hint(values) != a)


def test_row_limit_makes_store_full_and_begin_frame_resets() raises:
    var s = OutlineStore()
    s.limit_rows(1)
    var big = _record(400)
    var f = s.insert_glyph_texels(_key(1), big, V4(0.0), 1000.0)
    assert_equal(f.kind, FOUND_FULL)
    assert_true(s.full)
    assert_false(s.begin_frame(True))
    assert_true(s.begin_frame(False))
    assert_false(s.full)
    assert_equal(len(s.glyphs), 0)


def test_gpu_backing_drops_uploaded_texels() raises:
    var s = OutlineStore()
    _ = s.insert_glyph_texels(_key(1), _record(2), V4(0.0), 1000.0)
    var rects = s.drain_dirty_rects()
    assert_equal(len(rects), 1)
    assert_equal(Int(rects[0].height), 1)
    assert_true(not s.has_dirty_texels())
    assert_true(s.set_backing(OutlineBacking.Gpu) == False)
    assert_equal(s.texel_base, s.used)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
