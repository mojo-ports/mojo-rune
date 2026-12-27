# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_fonts.golden.golden_sysfont_default_face_cache import (
    default_face_cache_cost_cases,
    default_face_cache_eviction_expected,
)
from rune_text_fonts.sysfont_default_face_cache import DefaultFaceResolutionCache


def test_default_face_cache_cost_and_fifo_policy_match_rust() raises:
    for key, path, overhead, expected in default_face_cache_cost_cases():
        var cache = DefaultFaceResolutionCache(8, 4096, overhead)
        var maybe_path = Optional[String](path) if path else Optional[String]()
        assert_equal(cache.entry_bytes(key, maybe_path), expected)

    var cache = DefaultFaceResolutionCache(2, 4096, 32)
    cache.insert("a", Optional[String]("a.ttf"), UInt32(0))
    cache.insert("b", Optional[String]("b.ttf"), UInt32(1))
    cache.insert("c", Optional[String]("c.ttf"), UInt32(2))
    assert_equal(cache.len(), 2)
    assert_equal(cache.get("a").cached, False)
    assert_true(cache.get("b").cached and cache.get("b").found)
    assert_equal(cache.get("b").index, UInt32(1))
    assert_equal(cache.get("c").index, UInt32(2))
    var paths = default_face_cache_eviction_expected()
    assert_equal(cache.get("b").path, paths[0])
    assert_equal(cache.get("c").path, paths[1])


def test_default_face_cache_negative_memory_and_oversize_entries() raises:
    var cache = DefaultFaceResolutionCache(4, 4096, 32)
    cache.insert("missing", Optional[String]())
    assert_true(cache.get("missing").cached)
    assert_false(cache.get("missing").found)
    cache.insert("memory", Optional[String]("ignored.ttf"), UInt32(0), True)
    assert_false(cache.get("memory").cached)
    var tiny = DefaultFaceResolutionCache(8, 8, 32)
    tiny.insert("huge", Optional[String]("long-path.ttf"), UInt32(0))
    assert_equal(tiny.len(), 0)
    assert_equal(tiny.bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
