# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.os import getenv
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_fontconfig_sort import FontconfigGenericQuery


def test_unavailable_library_has_no_prepared_names() raises:
    var query = FontconfigGenericQuery("/dev/null")
    assert_false(query.is_available())
    assert_equal(len(query.prepared_names("monospace")), 0)


def test_repeated_queries_keep_fontconfig_order() raises:
    var library = getenv("RUNE_FONTCONFIG_TEST_LIBRARY")
    var query = FontconfigGenericQuery(library)
    if not query.is_available():
        assert_false(Bool(library))
        return
    var first = query.prepared_names("monospace")
    assert_true(Bool(first))
    _ = query.prepared_names("emoji")
    assert_equal(len(query.prepared_names("x\0y")), 0)
    var second = query.prepared_names("monospace")
    assert_equal(len(first), len(second))
    for i in range(len(first)):
        assert_equal(first[i], second[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
