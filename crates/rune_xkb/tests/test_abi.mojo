# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-xkb/tests/abi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of rune-xkb/tests/abi.rs (the non-layout tests: 5 of 7 Rust test functions).

Deviations from the Rust tests:
- The `size_of` / `align_of` / `offset_of` and `Send + Sync + Copy` checks are not ported: Mojo
  handles are `Int` addresses and the struct layouts are not C structs (see types.mojo).
- `dlopen_cache_and_live_smoke_if_present` is ported as `dlopen_smoke_if_present`: it runs the
  live calls only when libxkbcommon loads (never on macOS, where the Rust crate is empty too).
- Keysym constant spot checks (`XF86_Calculater`) are kept in the keysym test."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_xkb.keysyms import (
    Keysym, NoSymbol, space, BackSpace, Return, Tab, Clear, Escape, Delete, KP_Space, KP_Tab,
    KP_Enter, KP_Equal, KP_Multiply, KP_Add, KP_0, KP_9, KP_F1, KP_F4, Home, Left, Select, Break,
    F1, F35, Shift_L, Hyper_R, ISO_Level3_Shift, Mode_switch, Num_Lock, VoidSymbol, dead_acute,
    XF86_AudioPlay, XF86_Calculater,
)
from rune_xkb.keysym_utf import keysymtab_keys, keysymtab_vals
from rune_xkb.types import (
    XKB_MOD_NAME_SHIFT, XKB_MOD_NAME_CAPS, XKB_MOD_NAME_CTRL, XKB_MOD_NAME_ALT,
    XKB_MOD_NAME_NUM, XKB_MOD_NAME_LOGO, XKB_LED_NAME_CAPS, XKB_LED_NAME_NUM, XKB_LED_NAME_SCROLL,
    XkbRuleNames, XkbStateComponent, XKB_STATE_MODS_DEPRESSED, XKB_STATE_MODS_EFFECTIVE,
    XKB_STATE_MODS_LOCKED, XKB_STATE_LAYOUT_EFFECTIVE, XKB_STATE_LEDS,
)
from rune_xkb.ffi import open_xkbcommon


def _ch(k: Keysym) -> Int:
    """`key_char()` as an Int, -1 for None."""
    var c = k.key_char()
    if c:
        return Int(c.value())
    return -1


def test_keysym_utf_table_is_sorted_and_scalar_valid() raises:
    var keys = keysymtab_keys()
    var vals = keysymtab_vals()
    assert_equal(len(keys), 763)
    assert_equal(len(vals), 763)
    for i in range(len(keys)):
        if i > 0:
            assert_true(keys[i] > keys[i - 1])
        assert_true(vals[i] < 0xD800 or vals[i] > 0xDFFF)


def test_mod_and_led_names_are_nul_free_names() raises:
    assert_equal(XKB_MOD_NAME_SHIFT, "Shift")
    assert_equal(XKB_MOD_NAME_CAPS, "Lock")
    assert_equal(XKB_MOD_NAME_CTRL, "Control")
    assert_equal(XKB_MOD_NAME_ALT, "Mod1")
    assert_equal(XKB_MOD_NAME_NUM, "Mod2")
    assert_equal(XKB_MOD_NAME_LOGO, "Mod4")
    assert_equal(XKB_LED_NAME_CAPS, "Caps Lock")
    assert_equal(XKB_LED_NAME_NUM, "Num Lock")
    assert_equal(XKB_LED_NAME_SCROLL, "Scroll Lock")


def test_rule_names_default_is_all_null() raises:
    var names = XkbRuleNames()
    assert_equal(names.rules, 0)
    assert_equal(names.model, 0)
    assert_equal(names.layout, 0)
    assert_equal(names.variant, 0)
    assert_equal(names.options, 0)


def test_state_component_bitops() raises:
    var flags = XkbStateComponent.empty()
    assert_true(flags.is_empty())
    assert_false(flags.contains(XKB_STATE_MODS_EFFECTIVE))
    assert_true(flags.contains(XkbStateComponent.empty()))

    flags |= XKB_STATE_MODS_DEPRESSED
    flags |= XKB_STATE_MODS_EFFECTIVE
    assert_equal(flags.bits(), 0x009)
    assert_true(flags.contains(XKB_STATE_MODS_EFFECTIVE))
    assert_true(flags.intersects(XKB_STATE_MODS_DEPRESSED | XKB_STATE_LAYOUT_EFFECTIVE))
    assert_true((flags & XKB_STATE_MODS_EFFECTIVE) == XKB_STATE_MODS_EFFECTIVE)

    flags &= XKB_STATE_MODS_EFFECTIVE
    assert_true(flags == XKB_STATE_MODS_EFFECTIVE)

    flags ^= XKB_STATE_MODS_EFFECTIVE | XKB_STATE_LEDS
    assert_true(flags == XKB_STATE_LEDS)
    assert_true(flags.union_with(XKB_STATE_MODS_LOCKED) == (XKB_STATE_LEDS | XKB_STATE_MODS_LOCKED))
    assert_true(flags.intersection(XkbStateComponent.all()) == XKB_STATE_LEDS)
    assert_equal(XkbStateComponent.from_bits_truncate(0xFFFF).bits(), 0x1FF)
    assert_equal(XkbStateComponent.from_bits_retain(0x8000).bits(), 0x8000)


def test_keysym_predicates_and_conversions() raises:
    assert_true(Keysym.no_symbol() == Keysym(NoSymbol))
    assert_equal(Keysym(0xFF08).raw(), BackSpace)
    assert_equal(Keysym(Return).raw(), 0xFF0D)

    assert_true(Keysym(KP_0).is_keypad_key())
    assert_true(Keysym(KP_Space).is_keypad_key())
    assert_true(Keysym(KP_Equal).is_keypad_key())
    assert_false(Keysym(Return).is_keypad_key())

    assert_true(Keysym(0x1100_0000).is_private_keypad_key())
    assert_true(Keysym(0x1100_FFFF).is_private_keypad_key())
    assert_false(Keysym(0x1101_0000).is_private_keypad_key())

    assert_true(Keysym(Home).is_cursor_key())
    assert_true(Keysym(Left).is_cursor_key())
    assert_false(Keysym(Tab).is_cursor_key())

    assert_true(Keysym(KP_F1).is_pf_key())
    assert_true(Keysym(KP_F4).is_pf_key())
    assert_false(Keysym(F1).is_pf_key())

    assert_true(Keysym(F1).is_function_key())
    assert_true(Keysym(F35).is_function_key())
    assert_false(Keysym(Escape).is_function_key())

    assert_true(Keysym(Select).is_misc_function_key())
    assert_true(Keysym(Break).is_misc_function_key())
    assert_false(Keysym(Home).is_misc_function_key())

    assert_true(Keysym(Shift_L).is_modifier_key())
    assert_true(Keysym(Hyper_R).is_modifier_key())
    assert_true(Keysym(ISO_Level3_Shift).is_modifier_key())
    assert_true(Keysym(Mode_switch).is_modifier_key())
    assert_true(Keysym(Num_Lock).is_modifier_key())
    assert_false(Keysym(space).is_modifier_key())


def test_keysym_key_char_mappings() raises:
    # ASCII and Latin-1 1:1 mappings, excluding C0/C1 gaps.
    assert_equal(_ch(Keysym(space)), 0x20)
    assert_equal(_ch(Keysym(0x41)), 0x41)
    assert_equal(_ch(Keysym(0x7E)), 0x7E)
    assert_equal(_ch(Keysym(0x00A0)), 0x00A0)
    assert_equal(_ch(Keysym(0x00FF)), 0x00FF)
    assert_equal(_ch(Keysym(0x0001)), -1)
    assert_equal(_ch(Keysym(0x007F)), -1)
    assert_equal(_ch(Keysym(0x009F)), -1)

    # Special ASCII control and keypad keysyms.
    assert_equal(_ch(Keysym(KP_Space)), 0x20)
    assert_equal(_ch(Keysym(BackSpace)), 0x08)
    assert_equal(_ch(Keysym(Tab)), 0x09)
    assert_equal(_ch(Keysym(Clear)), 0x0B)
    assert_equal(_ch(Keysym(Return)), 0x0D)
    assert_equal(_ch(Keysym(Escape)), 0x1B)
    assert_equal(_ch(Keysym(Delete)), 0x7F)
    assert_equal(_ch(Keysym(KP_Tab)), 0x09)
    assert_equal(_ch(Keysym(KP_Enter)), 0x0D)
    assert_equal(_ch(Keysym(KP_Equal)), 0x3D)
    assert_equal(_ch(Keysym(KP_Multiply)), 0x2A)
    assert_equal(_ch(Keysym(KP_Add)), 0x2B)
    assert_equal(_ch(Keysym(KP_0)), 0x30)
    assert_equal(_ch(Keysym(KP_9)), 0x39)

    # Direct Unicode encoding and surrogate rejection.
    assert_equal(_ch(Keysym(0x0100_0000)), 0)
    assert_equal(_ch(Keysym(0x0100_20AC)), 0x20AC)
    assert_equal(_ch(Keysym(0x0101_F600)), 0x1F600)
    assert_equal(_ch(Keysym(0x0110_FFFF)), 0x10FFFF)
    assert_equal(_ch(Keysym(0x0100_D800)), -1)
    assert_equal(_ch(Keysym(0x0100_DFFF)), -1)
    assert_equal(_ch(Keysym(0x0111_0000)), -1)

    # Legacy KEYSYMTAB entries (Latin-2, Katakana, Cyrillic, Greek, EuroSign).
    assert_equal(_ch(Keysym(0x01A1)), 0x0104)
    assert_equal(_ch(Keysym(0x04B1)), 0x30A2)
    assert_equal(_ch(Keysym(0x06C1)), 0x0430)
    assert_equal(_ch(Keysym(0x07E1)), 0x03B1)
    assert_equal(_ch(Keysym(0x20AC)), 0x20AC)

    # Unmapped, modifiers, dead keys, and XF86 keys.
    assert_equal(_ch(Keysym.no_symbol()), -1)
    assert_equal(_ch(Keysym(VoidSymbol)), -1)
    assert_equal(_ch(Keysym(Shift_L)), -1)
    assert_equal(_ch(Keysym(dead_acute)), -1)
    assert_equal(_ch(Keysym(XF86_AudioPlay)), -1)


def test_keysym_from_char_mappings() raises:
    assert_true(Keysym.from_char(0x20) == Keysym(space))
    assert_true(Keysym.from_char(0x7A) == Keysym(0x7A))
    assert_true(Keysym.from_char(0xFF) == Keysym(0x00FF))

    assert_true(Keysym.from_char(0x08) == Keysym(BackSpace))
    assert_true(Keysym.from_char(0x09) == Keysym(Tab))
    assert_equal(Keysym.from_char(0x0A).raw(), 0xFF0A)
    assert_true(Keysym.from_char(0x0B) == Keysym(Clear))
    assert_true(Keysym.from_char(0x0D) == Keysym(Return))
    assert_true(Keysym.from_char(0x1B) == Keysym(Escape))
    assert_true(Keysym.from_char(0x7F) == Keysym(Delete))

    # Unicode noncharacters map to NoSymbol.
    var nonchars: List[UInt32] = [0xFDD0, 0xFDEF, 0xFFFE, 0xFFFF, 0x10FFFE, 0x10FFFF]
    for i in range(len(nonchars)):
        assert_true(Keysym.from_char(nonchars[i]) == Keysym.no_symbol())

    # Legacy keysyms are preferred over direct Unicode encoding.
    assert_true(Keysym.from_char(0x0104) == Keysym(0x01A1))
    assert_true(Keysym.from_char(0x30A2) == Keysym(0x04B1))
    assert_true(Keysym.from_char(0x0430) == Keysym(0x06C1))
    assert_true(Keysym.from_char(0x03B1) == Keysym(0x07E1))
    assert_true(Keysym.from_char(0x20AC) == Keysym(0x20AC))
    assert_true(Keysym.from_char(0x1F600) == Keysym(0x0101_F600))

    var round_trip: List[UInt32] = [0x61, 0x20, 0xE9, 0x0104, 0x03B1, 0x0430, 0x30A2, 0x20AC,
                                    0x1F600, 0x09, 0x0D, 0x1B, 0x7F]
    for i in range(len(round_trip)):
        assert_equal(_ch(Keysym.from_char(round_trip[i])), Int(round_trip[i]))


def test_keysym_xf86_constant_spot_check() raises:
    assert_equal(XF86_Calculater, 0x1008_FF54)


def test_dlopen_smoke_if_present() raises:
    # Live calls only when libxkbcommon loads. Never on macOS (no system libxkbcommon there).
    var lib = open_xkbcommon()
    if lib:
        var x = lib.take()
        var ch = x.keysym_to_utf32(0x61)
        assert_equal(Int(ch), 0x61)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
