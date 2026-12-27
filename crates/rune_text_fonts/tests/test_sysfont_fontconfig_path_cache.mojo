# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_fonts.sysfont_fontconfig_path_cache import PathCache


def test_empty_and_duplicate_results_are_cached_without_refreshing_order() raises:
    var cache = PathCache(2, 1000)
    cache.insert("missing", [])
    cache.insert("present", ["old.ttf"])
    cache.insert("missing", ["late.ttf"])
    assert_true(Bool(cache.get("missing")))
    assert_equal(len(cache.get("missing").value()), 0)
    cache.insert("new", ["new.ttf"])
    assert_false(Bool(cache.get("missing")))
    assert_equal(cache.get("present").value()[0], "old.ttf")


def test_byte_budget_counts_utf8_paths_and_preserves_hits_on_oversize() raises:
    var cache = PathCache(4, 7)
    cache.insert("first", ["a.ttf"])
    cache.insert("too-big", ["éééé"])
    assert_false(Bool(cache.get("too-big")))
    assert_true(Bool(cache.get("first")))
    cache.insert("second", ["é", "Z"])
    assert_false(Bool(cache.get("first")))
    assert_equal(cache.get("second").value()[0], "é")
    assert_equal(cache.get("second").value()[1], "Z")
    var zero = PathCache(0, 1000)
    zero.insert("empty", [])
    assert_false(Bool(zero.get("empty")))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
