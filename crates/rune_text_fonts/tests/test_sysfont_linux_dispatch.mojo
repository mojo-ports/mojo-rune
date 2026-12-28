# Linux integration test for the production Fontconfig -> file -> collection path.
# Run with tests/run_linux_sysfont_dispatch.sh on a Linux host with Mojo and Fontconfig.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_true

from rune_text_fonts.fonts_state import FontState
from rune_text_fonts.sysfont_fontconfig import FontconfigSystem


def test_fontconfig_installed_family_registers_in_font_state() raises:
    comptime if CompilationTarget.is_linux():
        var families = FontconfigSystem.load().raw_installed_families()
        assert_true(len(families) > 0)
        var requested = families[0].name.copy()
        var family_list = String("'") + requested + String("'")

        var state = FontState()
        state.system_fonts = Optional[Bool](True)
        state.load_installed(("sans-serif", "monospace"), family_list)

        assert_true(Bool(state.fonts.family_id(requested)))
        assert_true(state.font_files.len() > 0)
        state.load_slot_fallbacks(("Missing sans", "Missing mono"))
        for name in state.symbol_families:
            assert_true(Bool(state.fonts.family_id(name)))


def test_fontconfig_script_fallback_registers_in_font_state() raises:
    comptime if CompilationTarget.is_linux():
        var state = FontState()
        state.system_fonts = Optional[Bool](True)
        assert_true(state.load_system_fallback_chars([UInt32(0x0041)], None))
        assert_true(state.font_files.len() > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
