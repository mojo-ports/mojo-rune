# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/steady_pages_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_raster.atlas.mod import (
    Atlas,
    MAX_OVERFLOW_PAGES,
    MAX_STEADY_PAGES,
    MAX_STEADY_PAGES_LCD,
)


def _assert_steady_cap_behavior(lcd: Bool, steady: Int) raises:
    var atlas = Atlas.new()
    atlas.lcd = lcd
    assert_equal(atlas.steady_pages(), steady)

    for page in range(steady):
        if page > 0:
            atlas.begin_frame(0)
            for prev in range(page):
                atlas.touch(prev, 100)
            atlas.begin_frame(0)
            assert_equal(atlas.resets(), 0)
            assert_equal(atlas.page_count(), page)
        var placed = atlas.place(1500, 1500)
        assert_true(placed)
        assert_equal(placed.value()[0], page)
        assert_equal(atlas.page_count(), page + 1)
        assert_equal(atlas.resets(), 0)

    atlas.begin_frame(0)
    for page in range(steady):
        atlas.shelf_set_full(page, True)
        atlas.touch(page, UInt32(100 if page == 1 else 1000))
    var gens_before = atlas.page_gens()
    var resets_before = atlas.resets()
    atlas.begin_frame(0)
    assert_equal(atlas.page_count(), steady)
    assert_equal(atlas.resets(), resets_before + 1)
    for page in range(steady):
        if page == 1:
            assert_true(atlas.page_gen(page) != gens_before[page])
        else:
            assert_equal(atlas.page_gen(page), gens_before[page])

    var refill = atlas.place(1500, 1500)
    assert_true(refill)
    assert_equal(refill.value()[0], 1)
    atlas.begin_frame(0)
    for page in range(steady):
        atlas.touch(page, UInt32(100 if page == 0 else 1000))
    var gens_mid = atlas.page_gens()
    var resets_mid = atlas.resets()
    atlas.begin_frame(0)
    assert_equal(atlas.resets(), resets_mid)
    var recycled = atlas.place(1500, 1500)
    assert_true(recycled)
    assert_equal(recycled.value()[0], 0)
    assert_equal(atlas.page_count(), steady)
    assert_equal(atlas.resets(), resets_mid + 1)
    for page in range(steady):
        if page == 0:
            assert_true(atlas.page_gen(page) != gens_mid[page])
        else:
            assert_equal(atlas.page_gen(page), gens_mid[page])

    atlas.begin_frame(0)
    atlas.begin_frame(0)
    assert_true(atlas.reclaim_idle_pages())
    assert_equal(atlas.page_count(), 1)


def test_steady_page_caps_match_target_architecture() raises:
    var atlas = Atlas.new()
    assert_equal(MAX_STEADY_PAGES, 4)
    assert_equal(MAX_STEADY_PAGES_LCD, 5)
    assert_equal(atlas.steady_pages(), MAX_STEADY_PAGES)
    atlas.lcd = True
    assert_equal(atlas.steady_pages(), MAX_STEADY_PAGES_LCD)
    assert_true(MAX_STEADY_PAGES <= MAX_OVERFLOW_PAGES)
    assert_true(MAX_STEADY_PAGES_LCD <= MAX_OVERFLOW_PAGES)


def test_steady_pages_grow_evict_coldest_and_reclaim_when_idle() raises:
    _assert_steady_cap_behavior(False, MAX_STEADY_PAGES)
    _assert_steady_cap_behavior(True, MAX_STEADY_PAGES_LCD)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
