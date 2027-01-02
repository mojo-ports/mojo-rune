# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/direction_keys_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The clear_dir test omits the Rust hash comparison (TextEdit is not hashable here) and uses
# replace_text for clear(). step_dir_chord_is_windows_only checks the non-Windows branch, the only
# one Mojo 1.3 can build.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.single_line import TextEdit
from rune_core.keys import KeySide, Modifier
from rune_edit.direction_keys import DirChord, step_dir_chord, step_dir_chord_win
from rune_text_types.tt_direction import Flow


def _same(got: Tuple[DirChord, Optional[Flow]], state: DirChord, want: Optional[Flow]) -> Bool:
    if got[0] != state:
        return False
    if got[1] and want:
        return got[1].value() == want.value()
    return not got[1] and not want


def test_ctrl_then_shift_release_sets_ltr_or_rtl() raises:
    var none = Optional[Flow]()
    var r = step_dir_chord_win(DirChord.Idle(), Modifier.ControlLeft, True, True, False)
    assert_true(_same(r, DirChord.Ctrl(), none))
    r = step_dir_chord_win(r[0], Modifier.ShiftRight, True, True, True)
    assert_true(_same(r, DirChord.Armed(KeySide.Right), none))
    r = step_dir_chord_win(r[0], Modifier.ShiftRight, False, True, False)
    assert_true(_same(r, DirChord.Idle(), Optional[Flow](Flow.Rtl)))

    r = step_dir_chord_win(DirChord.Idle(), Modifier.ControlRight, True, True, False)
    r = step_dir_chord_win(r[0], Modifier.ShiftLeft, True, True, True)
    r = step_dir_chord_win(r[0], Modifier.ControlRight, False, False, True)
    assert_true(_same(r, DirChord.Idle(), Optional[Flow](Flow.Ltr)))


def test_shift_first_or_extra_modifiers_disarm_the_chord() raises:
    var none = Optional[Flow]()
    # Shift first, then Ctrl, does not arm.
    var r = step_dir_chord_win(DirChord.Idle(), Modifier.ShiftRight, True, False, True)
    assert_true(_same(r, DirChord.Idle(), none))
    r = step_dir_chord_win(r[0], Modifier.ControlLeft, True, True, True)
    assert_true(_same(r, DirChord.Idle(), none))

    # Alt, Super or Fn pressed while Ctrl is held disarms before Shift arrives.
    var others: List[Modifier] = [Modifier.AltLeft, Modifier.AltRight, Modifier.SuperLeft, Modifier.Fn]
    for other in others:
        r = step_dir_chord_win(DirChord.Idle(), Modifier.ControlLeft, True, True, False)
        r = step_dir_chord_win(r[0], other, True, True, False)
        assert_true(_same(r, DirChord.Idle(), none), "pressed after Ctrl must disarm")
        r = step_dir_chord_win(r[0], Modifier.ShiftRight, True, True, True)
        r = step_dir_chord_win(r[0], Modifier.ShiftRight, False, True, False)
        assert_true(_same(r, DirChord.Idle(), none), "chord must stay idle")

    # Pressing a second Shift or Alt while armed disarms it.
    var armed_others: List[Modifier] = [Modifier.ShiftLeft, Modifier.AltLeft, Modifier.SuperRight]
    for other in armed_others:
        r = step_dir_chord_win(DirChord.Idle(), Modifier.ControlLeft, True, True, False)
        r = step_dir_chord_win(r[0], Modifier.ShiftRight, True, True, True)
        r = step_dir_chord_win(r[0], other, True, True, True)
        assert_true(_same(r, DirChord.Idle(), none), "while armed must disarm")


def test_step_dir_chord_is_windows_only() raises:
    var r = step_dir_chord(DirChord.Idle(), Modifier.ControlLeft, True, True, False)
    r = step_dir_chord(r[0], Modifier.ShiftRight, True, True, True)
    r = step_dir_chord(r[0], Modifier.ShiftRight, False, True, False)
    # Mojo 1.3 has no Windows target, so the chord never sets a direction.
    assert_true(not r[1])


def test_clear_dir_resets_forced_direction_without_losing_text_or_history() raises:
    var edit = TextEdit(String(""))
    edit.key_text(String("hello"))
    assert_true(edit.history_len()[0] > 0)
    assert_true(not edit.forced_dir())

    edit.force_dir(Flow.Rtl)
    assert_true(edit.forced_dir() and edit.forced_dir().value() == Flow.Rtl)

    # Clearing text keeps the forced direction.
    var cleared = edit.copy()
    cleared.replace_text(String(""))
    assert_true(cleared.forced_dir() and cleared.forced_dir().value() == Flow.Rtl)
    cleared.clear_dir()
    assert_true(not cleared.forced_dir())

    edit.clear_dir()
    assert_true(not edit.forced_dir())
    assert_equal(edit.text, "hello")
    assert_true(edit.history_len()[0] > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
