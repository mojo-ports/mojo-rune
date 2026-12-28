# Ported from Rune (https://github.com/anomalyco/rune), system_fonts/dispatch.rs and state.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_true

from rune_text_fonts.fonts_state import FontState
from rune_text_fonts.golden.golden_sysfont_50_family_parity import system_state_dispatch_cases


def test_core_text_system_fonts_load_through_font_state_paths() raises:
    comptime if CompilationTarget.is_macos():
        var state = FontState()
        var sans = String("Helvetica")
        var mono = String("Menlo")
        assert_true(state.set_families(sans, mono, "Helvetica", "Menlo"))
        assert_true(Bool(state.fonts.family_id("Helvetica")))
        assert_true(Bool(state.fonts.family_id("Menlo")))
        assert_true(state.font_files.len() > 0)

        state.load_slot_fallbacks(("NoSuchSansSlot", "NoSuchMonoSlot"))
        assert_true(
            Bool(state.fonts.family_id("System Font"))
            or Bool(state.fonts.family_id(".SF NS"))
            or Bool(state.fonts.family_id(".SF UI"))
        )

        var fallback = FontState()
        fallback.load_installed(("", ""), "Helvetica")
        fallback.has_unresolved_fallback = True
        fallback.fallbacks.record_unresolved_char(UInt32(0x4E2D))
        fallback.note_sync_fallback_resolved()
        var maps_han = False
        var actual_names = List[String]()
        for family in fallback.fonts.families:
            actual_names.append(family.name.copy())
            for face in family.faces:
                if fallback.fonts.glyph_for(face, UInt32(0x4E2D)):
                    maps_han = True
        assert_true(maps_han)
        assert_true(actual_names == system_state_dispatch_cases())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
