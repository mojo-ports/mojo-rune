# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/dispatch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_fontconfig_paths import FontconfigPaths
from rune_text_fonts.sysfont_system_mono_paths import (
    _fallback_paths,
    collect_core_text_system_mono_paths,
    collect_fontconfig_system_mono_paths,
    primary_core_text_system_mono_file,
)


def test_system_mono_caps_platform_paths_before_deduplication() raises:
    var paths: List[String] = ["/fonts/Mono.ttc", "/fonts/./Mono.ttc"]
    for index in range(11):
        paths.append("/fonts/Mono-" + String(index) + ".ttc")
    var collected = _fallback_paths(paths)
    assert_equal(len(collected), 11)
    assert_equal(collected[0], "/fonts/Mono.ttc")
    assert_equal(collected[10], "/fonts/Mono-9.ttc")


def test_core_text_system_mono_includes_the_primary_file() raises:
    comptime if CompilationTarget.is_macos():
        var choice = collect_core_text_system_mono_paths()
        assert_false(Bool(choice.preferred))
        assert_true(Bool(choice.paths))
        assert_equal(choice.paths[0], primary_core_text_system_mono_file().value())


def test_unavailable_fontconfig_has_no_system_mono() raises:
    var fontconfig = FontconfigPaths("/dev/null")
    var choice = collect_fontconfig_system_mono_paths(fontconfig)
    assert_false(Bool(choice.preferred))
    assert_equal(len(choice.paths), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
