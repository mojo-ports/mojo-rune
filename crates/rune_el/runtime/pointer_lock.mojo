# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/pointer_lock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Buffered raw pointer input (`RawPointerInput`) and its button event (`PointerButtonEvent`).

Collected while programmatic pointer mode is active (`Tx::take_raw_pointer_motion`,
`Tx::take_raw_pointer_buttons`). Motion is summed logical points as `[x, y]`.
`PointerButtonEvent` is ported here because `RawPointerInput.buttons` needs it; the rest of
`input/pointer_input.rs` (part 89.15) is not ported.
"""
from rune_el.el.tx_input import PointerButton

comptime F2 = SIMD[DType.float32, 2]


struct PointerButtonEvent(Copyable, ImplicitlyCopyable, Equatable):
    """A mouse button changing state. `pressed` is True on press, False on release."""

    var button: PointerButton
    var pressed: Bool

    def __init__(out self, button: PointerButton, pressed: Bool):
        self.button = button
        self.pressed = pressed

    def __eq__(self, other: Self) -> Bool:
        return self.button == other.button and self.pressed == other.pressed


struct RawPointerInput(Equatable, Movable):
    """Summed relative motion and button events, drained by `take_motion` and `take_buttons`."""

    var motion: F2
    var buttons: List[PointerButtonEvent]

    def __init__(out self):
        self.motion = F2(0.0, 0.0)
        self.buttons = List[PointerButtonEvent]()

    def __init__(out self, motion: F2, var buttons: List[PointerButtonEvent]):
        self.motion = motion
        self.buttons = buttons^

    def is_empty(self) -> Bool:
        return self.motion[0] == 0.0 and self.motion[1] == 0.0 and len(self.buttons) == 0

    def take_motion(mut self) -> F2:
        var m = self.motion
        self.motion = F2(0.0, 0.0)
        return m

    def take_buttons(mut self) -> List[PointerButtonEvent]:
        var b = self.buttons^
        self.buttons = List[PointerButtonEvent]()
        return b^

    def __eq__(self, other: Self) -> Bool:
        if self.motion[0] != other.motion[0] or self.motion[1] != other.motion[1]:
            return False
        if len(self.buttons) != len(other.buttons):
            return False
        for i in range(len(self.buttons)):
            if not (self.buttons[i] == other.buttons[i]):
                return False
        return True
