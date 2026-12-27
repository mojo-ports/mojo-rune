# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.os import getenv
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_fontconfig_paths import FontconfigPaths


def test_negative_and_neutral_results_have_distinct_cache_states() raises:
    var paths = FontconfigPaths("/dev/null")
    assert_false(Bool(paths.try_cached_family_files(["Missing"])))
    assert_equal(len(paths.family_files(["Missing"])), 0)
    assert_true(Bool(paths.try_cached_family_files(["MISSING"])))
    assert_false(Bool(paths.try_cached_family_files(["Missing", "Unqueried"])))
    assert_true(Bool(paths.try_cached_fallback_family_files([0x20, 0x300], None)))
    assert_false(Bool(paths.try_cached_fallback_family_files([0x4E00], String("zh-Hant"))))
    assert_equal(len(paths.fallback_family_files([0x4E00], String("zh-TW"))), 0)
    assert_true(Bool(paths.try_cached_fallback_family_files([0x4E00], String("zh-Hant"))))


def test_rest_retains_resolved_file_and_generic_caches() raises:
    var paths = FontconfigPaths(getenv("RUNE_FONTCONFIG_TEST_LIBRARY"))
    assert_false(Bool(paths.try_cached_monospace()))
    assert_false(Bool(paths.try_cached_emoji()))
    _ = paths.monospace()
    _ = paths.emoji()
    var before = paths.family_files(["DejaVu Sans", "Menlo"])
    var before_fallback = paths.fallback_family_files([0x4E00, 0x3042], String("zh-TW"))
    paths.rest()
    assert_true(Bool(paths.try_cached_monospace()))
    assert_true(Bool(paths.try_cached_emoji()))
    var after = paths.try_cached_family_files(["DEJAVU SANS", "MENLO"]).value().copy()
    var after_fallback = paths.try_cached_fallback_family_files([0x4E00, 0x3042], String("zh-Hant")).value().copy()
    assert_equal(len(before), len(after))
    assert_equal(len(before_fallback), len(after_fallback))
    for i in range(len(before)):
        assert_equal(before[i], after[i])
    for i in range(len(before_fallback)):
        assert_equal(before_fallback[i], after_fallback[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
