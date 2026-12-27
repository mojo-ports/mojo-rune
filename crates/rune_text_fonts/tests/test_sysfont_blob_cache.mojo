# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/blobs_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.sysfont_blob_cache import SystemFontBlob, SystemFontBlobCache
from rune_text_fonts.sysfont_file_loader import SystemFontFile


def _synthetic(length: Int, mut ids: BlobIds) -> SystemFontBlob:
    return SystemFontBlob(SystemFontFile(List[UInt8](length=length, fill=7)), ids)


def test_fifo_and_byte_limit_keep_the_first_cached_result() raises:
    var ids = BlobIds()
    var cache = SystemFontBlobCache(2, 100)
    cache.insert("a.ttf", _synthetic(20, ids))
    cache.insert("b.ttf", None)
    cache.insert("c.ttf", _synthetic(20, ids))
    assert_equal(cache.len(), 2)
    assert_false(Bool(cache.try_cached_blob("a.ttf")))
    var b = cache.try_cached_blob("b.ttf")
    assert_true(Bool(b))
    assert_false(Bool(b.value()))
    cache.insert("large.ttf", _synthetic(100, ids))
    assert_equal(cache.len(), 2)
    assert_false(Bool(cache.try_cached_blob("large.ttf")))
    assert_equal(cache.mapped_file_bytes(), 20)


def test_rest_retains_shared_bytes_until_callers_release_them() raises:
    var ids = BlobIds()
    var cache = SystemFontBlobCache()
    var font = String("upstream/src/crates/rune/assets/Inter-Regular.ttf")
    var missing = String("/dev/null/rune-font.ttf")
    var held = cache.load_blob(font, ids)
    assert_true(Bool(held))
    assert_false(Bool(cache.load_blob(missing, ids)))
    var both = cache.try_cached_paths([font.copy(), missing.copy()]).value().copy()
    assert_equal(len(both), 1)
    assert_equal(held.value().id(), both[0].blob.id())
    assert_equal(Int(held.value().as_bytes().unsafe_ptr()), Int(both[0].blob.as_bytes().unsafe_ptr()))
    cache.rest()
    assert_equal(cache.len(), 1)
    assert_equal(cache.path_for_blob(held.value().id()).value(), font)
    assert_false(Bool(cache.try_cached_blob(missing)))
    cache.rest()
    assert_equal(cache.len(), 0)


def test_repeated_owned_blob_drops_leave_the_cache_usable() raises:
    var ids = BlobIds()
    var cache = SystemFontBlobCache(0, 0)
    var sizes: List[Int] = [35, 2000, 13, 35, 100, 1, 120]
    for size in sizes:
        cache.insert("disabled.ttf", _synthetic(size, ids))
    assert_equal(cache.len(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
