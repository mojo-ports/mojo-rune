# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/trim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Focused checks for logical CPU page residency and post-eviction trimming."""

from std.collections import List, Optional
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_paint.atlas import ATLAS_SIZE
from rune_text_raster.atlas.mod import Atlas
from rune_text_raster.atlas.trim import logical_page_residency, shrink_page_data


def test_evicted_page_shrinks_to_required_power_of_two_rows() raises:
    var data = List[UInt8](length=Int(ATLAS_SIZE) * 512, fill=9)
    var still_evicted = shrink_page_data(
        data,
        Optional[Tuple[UInt32, UInt32]]((UInt32(0), UInt32(130))),
        None,
        True,
    )
    assert_false(still_evicted)
    assert_equal(len(data), Int(ATLAS_SIZE) * 256)

    var untouched = List[UInt8](length=Int(ATLAS_SIZE) * 256, fill=1)
    _ = shrink_page_data(untouched, None, None, False)
    assert_equal(len(untouched), Int(ATLAS_SIZE) * 256)


def test_logical_residency_does_not_claim_unobservable_capacity() raises:
    var data = List[UInt8](length=Int(ATLAS_SIZE) * 128, fill=0)
    var page = logical_page_residency(
        data,
        Optional[Tuple[UInt32, UInt32]]((UInt32(0), UInt32(64))),
        None,
    )
    assert_equal(page.allocated_bytes, UInt64(Int(ATLAS_SIZE) * 128))
    assert_equal(page.used_bytes, UInt64(Int(ATLAS_SIZE) * 64))
    assert_equal(page.pinned_bytes, page.allocated_bytes)
    assert_equal(page.evictable_bytes, UInt64(0))

    var atlas = Atlas()
    assert_equal(atlas.page_used_rows(0), UInt32(0))
    assert_equal(atlas.cpu_residency().allocated_bytes, UInt64(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
