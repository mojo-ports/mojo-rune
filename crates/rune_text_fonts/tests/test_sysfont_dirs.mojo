# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/dirs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_dirs import FontFileDiscovery, font_file_name


def test_font_file_name_filters_extensions() raises:
    assert_equal(font_file_name("/fonts/DejaVu Sans.TTF").value(), "dejavusansttf")
    assert_equal(font_file_name("/fonts/Étoile.OTC/.").value(), "étoileotc")
    assert_equal(font_file_name(".ttc").value(), "ttc")
    assert_false(Bool(font_file_name("/fonts/ignored.woff2")))
    assert_false(Bool(font_file_name("/fonts/ignored.otb")))
    assert_false(Bool(font_file_name("/fonts/Alpha.ttf/..")))


def test_catalog_deduplicates_and_orders_by_first_fragment_then_path() raises:
    var paths: List[String] = [
        "/fonts/ZebraSans-Regular.ttc", "/fonts/ignored.woff2",
        "/fonts/DejaVu Sans.TTF", "/fonts//./DejaVu Sans.TTF",
        "/fonts/Alpha.otf", "/fonts/Beta.OTC", "/fonts/Alpha/One.otf",
    ]
    var discovery = FontFileDiscovery.from_paths(paths)
    var found = discovery.system_font_files(["sans", "ttf", "otf", ""])
    var expected: List[String] = [
        "/fonts/DejaVu Sans.TTF", "/fonts/ZebraSans-Regular.ttc",
        "/fonts/Alpha/One.otf", "/fonts/Alpha.otf", "/fonts/Beta.OTC",
    ]
    assert_equal(len(found), len(expected))
    for i in range(len(expected)):
        assert_equal(found[i], expected[i])
    assert_equal(len(discovery.system_font_files([])), 0)


def test_platform_finds_installed_menlo() raises:
    comptime if CompilationTarget.is_macos():
        var discovery = FontFileDiscovery()
        var fonts = discovery.system_font_files(["menlottc"])
        assert_true("/System/Library/Fonts/Menlo.ttc" in fonts)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
