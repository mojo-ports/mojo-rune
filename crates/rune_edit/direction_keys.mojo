# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/direction_keys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ctrl+Left Shift and Ctrl+Right Shift on Windows: a field's direction.

Ctrl first, then one Shift pressed together and released with no other key or modifier
between them set the field left to right (Left Shift) or right to left (Right Shift).
Any other key or modifier while they're held disarms it. Non-Windows platforms have no
such gesture, matching Chrome.

Mapping notes:
- Mojo 1.3 has no Windows target (`CompilationTarget` has no `is_windows`), so
  `step_dir_chord` is always the non-Windows path; `step_dir_chord_win` holds the chord logic.
- `FieldDir` and the TextEdit `forced_dir`/`force_dir`/`clear_dir` methods are not ported
  yet: they need a `dir` field on TextEdit in single_line.mojo.
"""
from rune_core.keys import KeySide, Modifier
from rune_text_types.tt_direction import Flow


union DirChord(Copyable, ImplicitlyCopyable, Equatable):
    """How far the Ctrl+Shift chord has gone."""

    case Idle()
    # Ctrl is down, nothing else.
    case Ctrl()
    # Ctrl and one Shift are down, nothing else: its release sets the direction.
    case Armed(KeySide)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case DirChord.Idle():
                match other:
                    case DirChord.Idle():
                        return True
                    case _:
                        return False
            case DirChord.Ctrl():
                match other:
                    case DirChord.Ctrl():
                        return True
                    case _:
                        return False
            case DirChord.Armed(side):
                match other:
                    case DirChord.Armed(other_side):
                        return side == other_side
                    case _:
                        return False


def _is_ctrl(m: Modifier) -> Bool:
    return m == Modifier.ControlLeft or m == Modifier.ControlRight


def _is_shift(m: Modifier) -> Bool:
    return m == Modifier.ShiftLeft or m == Modifier.ShiftRight


def step_dir_chord(
    state: DirChord, modifier: Modifier, pressed: Bool, ctrl: Bool, shift: Bool
) -> Tuple[DirChord, Optional[Flow]]:
    """One modifier key going down or up: the next state, and the direction a release sets.
    Active on Windows only, matching Chrome; Mojo has no Windows target."""
    _ = state
    _ = modifier
    _ = pressed
    _ = ctrl
    _ = shift
    return (DirChord.Idle(), Optional[Flow]())


def step_dir_chord_win(
    state: DirChord, modifier: Modifier, pressed: Bool, ctrl: Bool, shift: Bool
) -> Tuple[DirChord, Optional[Flow]]:
    var none = Optional[Flow]()
    match state:
        case DirChord.Idle():
            if _is_ctrl(modifier) and pressed:
                # Shift first, then Ctrl, does not arm it (matching Chrome's InputMethodWinBase).
                if not shift:
                    return (DirChord.Ctrl(), none)
                return (DirChord.Idle(), none)
            return (DirChord.Idle(), none)
        case DirChord.Ctrl():
            if pressed:
                if modifier == Modifier.ShiftLeft and ctrl:
                    return (DirChord.Armed(KeySide.Left), none)
                if modifier == Modifier.ShiftRight and ctrl:
                    return (DirChord.Armed(KeySide.Right), none)
                if _is_ctrl(modifier):
                    return (DirChord.Ctrl(), none)
                # Any other modifier pressed while Ctrl is held (Alt, Super, Fn) disarms the chord.
                return (DirChord.Idle(), none)
            if _is_ctrl(modifier):
                if ctrl:
                    return (DirChord.Ctrl(), none)
                return (DirChord.Idle(), none)
            return (DirChord.Ctrl(), none)
        case DirChord.Armed(side):
            if not pressed and (_is_shift(modifier) or _is_ctrl(modifier)):
                var flow = Flow.Ltr if side == KeySide.Left else Flow.Rtl
                return (DirChord.Idle(), Optional[Flow](flow))
            return (DirChord.Idle(), none)
