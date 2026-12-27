# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_false

from rune_text_fonts.sysfont_fontconfig import FontconfigSystem, _FcFamily, _FcFace
from rune_text_fonts.sysfont_fontconfig_generic import emoji, monospace, sort_generic_families
from rune_text_fonts.sysfont_installed import FamilyFace


def _face(path: String, index: UInt32 = 0) -> _FcFace:
    return _FcFace(FamilyFace(path.copy(), index), 400, 400, 0, None)


def test_generic_monospace_resolves_catalog_aliases_and_deduplicates_paths() raises:
    var system = FontconfigSystem()
    system.families.append(_FcFamily("Example Mono", [_face("/fonts/Mono.ttc"), _face("/fonts/./Mono.ttc", 1)]))
    system.aliases["example mono"] = 0
    system.aliases["mono alias"] = 0
    var prepared: List[String] = ["Missing", "Mono Alias", "EXAMPLE MONO"]
    assert_equal(len(sort_generic_families(system, prepared)), 1)
    var match_ = monospace(system, prepared).value().copy()
    assert_equal(match_.name, "Example Mono")
    assert_equal(len(match_.paths), 1)
    assert_equal(match_.paths[0], "/fonts/Mono.ttc")
    assert_false(Bool(monospace(system, ["Missing"])))


def test_emoji_checks_the_first_face_before_accepting_a_family() raises:
    comptime if CompilationTarget.is_macos():
        var system = FontconfigSystem()
        var color = String("/System/Library/Fonts/Apple Color Emoji.ttc")
        var inter = String("upstream/src/crates/rune/assets/Inter-Regular.ttf")
        system.families.append(_FcFamily("Mixed", [_face(inter), _face(color)]))
        system.families.append(_FcFamily("Color", [_face(color)]))
        system.aliases["mixed"] = 0
        system.aliases["color"] = 1
        assert_false(Bool(emoji(system, ["Mixed"])))
        assert_equal(emoji(system, ["Mixed", "Color"]).value().name, "Color")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
