# Ported from Rune (https://github.com/anomalyco/rune), rune-text-fonts core_text tests.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_true

from rune_text_fonts.sysfont_core_text_fallback import CoreTextFallback


def test_core_text_fallback_returns_an_installed_file_for_cjk() raises:
    comptime if CompilationTarget.is_macos():
        var resolver = CoreTextFallback()
        var files = resolver.fallback_family_files([0x4E2D], None)
        resolver.rest()
        assert_true(len(files) > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
