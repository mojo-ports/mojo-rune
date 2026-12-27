# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_core_text_mono import primary_mono_file


def test_primary_mono_uses_first_installed_family() raises:
    comptime if CompilationTarget.is_macos():
        var menlo = primary_mono_file(["Menlo"]).value()
        assert_true(menlo.endswith("/Menlo.ttc"))
        assert_equal(primary_mono_file([".SF NS Rune Missing", "Menlo", "Monaco"]).value(), menlo)
        assert_false(Bool(primary_mono_file([".Rune Missing Family"])))
        assert_false(Bool(primary_mono_file([])))


def test_apple_system_aliases_resolve_to_the_same_primary_file() raises:
    comptime if CompilationTarget.is_macos():
        var ui = primary_mono_file(["System Font"]).value()
        assert_equal(primary_mono_file([".SF NS"]).value(), ui)
        assert_equal(primary_mono_file([".SF UI"]).value(), ui)
        var mono = primary_mono_file([".SF NS Mono"])
        var mono_alias = primary_mono_file([".SF UI Mono"])
        assert_equal(Bool(mono), Bool(mono_alias))
        if mono:
            assert_equal(mono.value(), mono_alias.value())
            assert_true(mono.value().endswith("Mono.ttf"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
