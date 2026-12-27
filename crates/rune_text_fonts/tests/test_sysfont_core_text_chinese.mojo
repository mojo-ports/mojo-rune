# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/{apple_names_tests,core_text_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_false, assert_true

from rune_text_fonts.sysfont_core_text import CFRef, _OwnedCF, _Pool
from rune_text_fonts.sysfont_core_text_chinese import _has_supported_outlines, chinese_family_paths, is_pingfang


def test_pingfang_matches_the_resolved_family_or_file_name() raises:
    assert_true(is_pingfang(".pInGfAnG UI SC", ""))
    assert_true(is_pingfang("Heiti SC", "/Fonts/Resolved/PingFangUI.ttc"))
    assert_true(is_pingfang("Heiti SC", "/Fonts/PingFangUI.ttc/."))
    assert_false(is_pingfang("Heiti SC", "/Fonts/PingFang/Other.ttc"))
    assert_false(is_pingfang("Heiti SC", "/Fonts/PingFang.ttc/.."))


def test_core_text_resolves_chinese_family_files() raises:
    comptime if CompilationTarget.is_macos():
        var heiti = chinese_family_paths("Heiti SC")
        assert_true(len(heiti) > 0)
        assert_false(Bool(chinese_family_paths("☃ Rune Missing Family")))


def test_core_text_system_font_has_supported_outlines() raises:
    comptime if CompilationTarget.is_macos():
        var pool = _Pool()
        var font = _OwnedCF(external_call["CTFontCreateUIFontForLanguage", CFRef](UInt32(2), Float64(0), UInt(0)))
        var supported = _has_supported_outlines(font.ref_) if font.ref_ else False
        font^.close()
        pool^.close()
        assert_true(supported)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
