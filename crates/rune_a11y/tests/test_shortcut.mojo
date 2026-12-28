# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/shortcut.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true

from rune_a11y.shortcut import MacMenuCmd, normalize_mac_key_shortcuts, parse_mac_menu_cmd


def _cp(v: UInt32) -> String:
    return chr(Int(v))


def _check_cmd(
    input: String, ch: String, mods: UInt32, glyph: Int
) raises:
    var got = parse_mac_menu_cmd(input)
    assert_true(Bool(got), "expected Some for " + input)
    var c = got.value().copy()
    assert_equal(c.cmd_char, ch)
    assert_equal(c.modifiers, mods)
    if glyph < 0:
        assert_true(not Bool(c.glyph), "expected no glyph for " + input)
    else:
        assert_true(Bool(c.glyph), "expected glyph for " + input)
        assert_equal(Int(c.glyph.value()), glyph)


def test_parse_mac_menu_cmd_handles_glyphs_chords_and_special_keys() raises:
    _check_cmd("⌘B", "B", 0, -1)
    _check_cmd("  ⌘b  ", "B", 0, -1)
    _check_cmd("⇧⌘Z", "Z", 1, -1)
    _check_cmd("⌃⌘F", "F", 4, -1)
    _check_cmd("⌥⇧⌘K", "K", 3, -1)
    _check_cmd("Ctrl+S", "S", 12, -1)
    _check_cmd("Cmd+Shift+P", "P", 1, -1)
    _check_cmd("Meta+Alt+x", "X", 2, -1)
    _check_cmd("Super+Ctrl+1", "1", 4, -1)
    _check_cmd("Ctrl++", "+", 12, -1)
    _check_cmd("Ctrl+Plus", "+", 12, -1)
    _check_cmd("⌘+", "+", 0, -1)
    _check_cmd("+", "+", 8, -1)
    _check_cmd("?", "?", 8, -1)
    _check_cmd("=", "=", 8, -1)
    _check_cmd("⌘⌫", _cp(0x08), 0, 0x17)
    _check_cmd("⌘↩", _cp(0x0D), 0, 0x0B)
    _check_cmd("⌘⏎", _cp(0x0D), 0, 0x0B)
    _check_cmd("⌘⎋", _cp(0x1B), 0, 0x1B)
    _check_cmd("⌘⇥", _cp(0x09), 0, 0x02)
    _check_cmd("⌘⌦", _cp(0xF728), 0, 0x0A)
    _check_cmd("⌘↑", _cp(0xF700), 0, 0x68)
    _check_cmd("⌘↓", _cp(0xF701), 0, 0x6A)
    _check_cmd("⌘←", _cp(0xF702), 0, 0x64)
    _check_cmd("⌘→", _cp(0xF703), 0, 0x65)
    _check_cmd("⌘↖", _cp(0xF729), 0, 0x66)
    _check_cmd("⌘↘", _cp(0xF72B), 0, 0x69)
    _check_cmd("⌘⇞", _cp(0xF72C), 0, 0x62)
    _check_cmd("⌘⇟", _cp(0xF72D), 0, 0x6B)
    _check_cmd("⌘␣", " ", 0, 0x09)
    _check_cmd("Ctrl+Space", " ", 12, 0x09)
    _check_cmd("Shift+Tab", _cp(0x09), 9, 0x02)
    _check_cmd("Ins", _cp(0xF727), 8, -1)
    _check_cmd("Alt+F4", _cp(0xF707), 10, 0x72)
    _check_cmd("F5", _cp(0xF708), 8, 0x73)
    _check_cmd("F13", _cp(0xF710), 8, 0x87)
    _check_cmd("F16", _cp(0xF713), 8, 0x8F)
    _check_cmd("F20", _cp(0xF717), 8, 0x93)
    _check_cmd("F21", _cp(0xF718), 8, -1)
    _check_cmd("F24", _cp(0xF71B), 8, -1)


def test_parse_mac_menu_cmd_rejects_blank_multi_chord_and_invalid_inputs() raises:
    var bad: List[String] = [
        "", "   ", "⌘", "Ctrl", "Ctrl+", "Ctrl+Shift+", "⇧⌘", "++", "Ctrl+++",
        "+S", "⌘K ⌘S", "Ctrl+S Ctrl+K", "HTTP/2", "Ctrl+Foo", "Foo+S", "F0", "F01", "F25", "⌘ ",
    ]
    for i in range(len(bad)):
        assert_true(not Bool(parse_mac_menu_cmd(bad[i])), "expected None for " + bad[i])


def test_normalize_mac_key_shortcuts_maps_modifiers_and_preserves_display_text() raises:
    var cases: List[Tuple[String, String]] = [
        ("", ""), ("  \t ", ""), ("⌘K ⌘S", "Command+K Command+S"),
        ("Ctrl+Shift+P", "Control+Shift+P"), ("Meta+Alt+S", "Command+Option+S"),
        ("Super+Opt+X", "Command+Option+X"), ("Ctrl++", "Control++"),
        ("⌘+", "Command++"), ("⇧⌘Z", "Shift+Command+Z"), ("HTTP/2", "HTTP/2"),
    ]
    cases.append(("⌘K" + _cp(0xA0) + "⌘S", "Command+K Command+S"))
    for i in range(len(cases)):
        var input = cases[i][0]
        var want = cases[i][1]
        var got = normalize_mac_key_shortcuts(input)
        if want == "":
            assert_true(not Bool(got), "expected None for " + input)
        else:
            assert_true(Bool(got), "expected Some for " + input)
            assert_equal(got.value(), want)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
