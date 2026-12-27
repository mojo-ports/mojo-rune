# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.os import getenv
from std.testing import TestSuite, assert_equal, assert_false

from rune_text_fonts.sysfont_fontconfig import FontconfigSystem
from rune_text_fonts.sysfont_fontconfig_script_query import FontconfigScriptQuery
from rune_text_types.tt_locale import Script, language_parse


def test_unavailable_fontconfig_returns_no_script_fallbacks() raises:
    var query = FontconfigScriptQuery("/dev/null")
    assert_false(query.is_available())
    assert_equal(len(query.fallback_family_files(FontconfigSystem(), Script.from_str("Arab"), None)), 0)


def test_equivalent_chinese_locales_choose_the_same_files() raises:
    var library = getenv("RUNE_FONTCONFIG_TEST_LIBRARY")
    var query = FontconfigScriptQuery(library)
    if not query.is_available():
        assert_false(Bool(library))
        return
    var system = FontconfigSystem.load(library)
    var han = Script.from_str("Hani")
    var traditional = query.fallback_family_files(system, han, language_parse("zh-Hant"))
    _ = query.fallback_family_files(system, Script.from_str("Arab"), language_parse("ar"))
    var taiwan = query.fallback_family_files(system, han, language_parse("zh-TW"))
    assert_equal(len(traditional), len(taiwan))
    for i in range(len(traditional)):
        assert_equal(traditional[i], taiwan[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
