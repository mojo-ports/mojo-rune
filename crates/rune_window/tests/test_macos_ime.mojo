# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/macos/ime_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for macOS `MacosIme` purpose handling and auto-repeat IME routing."""

from std.testing import assert_true, assert_false, TestSuite
from rune_window.macos.ime import ImeState, InsertTextAction, MacosIme
from rune_window.window import ImePurpose


def test_terminal_routes_initial_press_and_bypasses_unmarked_repeat() raises:
    var ime = MacosIme()
    ime.set_purpose(ImePurpose.Terminal)

    # Initial keyDown routes through IME so CJK and dead keys still work.
    assert_true(ime.should_route_key_down_to_ime(True, False, False))

    # Unmarked repeat bypasses IME in both Disabled and Ground states and forwards KeyboardInput.
    assert_false(ime.should_route_key_down_to_ime(True, True, False))
    var frame = ime.begin_key_down()
    assert_true(ime.finish_key_down(frame, False))

    assert_true(ime.set_marked_text(False))
    assert_true(ime.state() == ImeState.Ground)
    assert_false(ime.should_route_key_down_to_ime(True, True, False))


def test_terminal_routes_repeat_while_marked_text_or_composition_is_active() raises:
    var ime = MacosIme()
    ime.set_purpose(ImePurpose.Terminal)

    assert_true(ime.set_marked_text(True))
    assert_true(ime.state() == ImeState.Preedit)
    assert_true(ime.should_route_key_down_to_ime(True, True, True))
    assert_true(ime.should_route_key_down_to_ime(True, True, False))

    # If doCommandBySelector: resets state to Ground while marked text remains, keep routing.
    var frame = ime.begin_key_down()
    assert_true(ime.do_command_by_selector(True, False))
    assert_true(ime.state() == ImeState.Ground)
    assert_true(ime.should_route_key_down_to_ime(True, True, True))
    assert_true(ime.finish_key_down(frame, True))

    # Nested repeat while state is Committed (before outer finish_key_down) also stays routed.
    assert_false(ime.set_marked_text(True))
    var outer = ime.begin_key_down()
    assert_true(ime.insert_text(True, "あ") == InsertTextAction.CommitMarked)
    assert_true(ime.state() == ImeState.Committed)
    assert_true(ime.should_route_key_down_to_ime(True, True, False))
    assert_false(ime.finish_key_down(outer, True))


def test_disable_preserves_terminal_purpose_across_blur_and_input_source_change() raises:
    var ime = MacosIme()
    ime.set_purpose(ImePurpose.Terminal)
    assert_true(ime.set_marked_text(False))

    assert_true(ime.disable())
    assert_true(ime.state() == ImeState.Disabled)
    assert_false(ime.should_route_key_down_to_ime(False, False, False))
    assert_false(ime.should_route_key_down_to_ime(False, True, False))

    # After refocus re-enables IME without resending SetPurpose, repeats still bypass IME.
    assert_true(ime.should_route_key_down_to_ime(True, False, False))
    assert_false(ime.should_route_key_down_to_ime(True, True, False))

    assert_true(ime.set_marked_text(False))
    assert_true(ime.on_input_source_changed(False))
    assert_false(ime.should_route_key_down_to_ime(True, True, False))


def test_normal_and_password_purposes_keep_routing_repeats_to_ime() raises:
    var ime = MacosIme()
    assert_true(ime.should_route_key_down_to_ime(True, True, False))
    assert_false(ime.should_route_key_down_to_ime(False, True, False))

    ime.set_purpose(ImePurpose.Terminal)
    assert_false(ime.should_route_key_down_to_ime(True, True, False))

    ime.set_purpose(ImePurpose.Password)
    assert_true(ime.should_route_key_down_to_ime(True, True, False))

    ime.set_purpose(ImePurpose.Normal)
    assert_true(ime.should_route_key_down_to_ime(True, True, False))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
