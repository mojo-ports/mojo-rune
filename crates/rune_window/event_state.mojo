# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/event.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pressed or released state, split out of event.mojo.

Upstream `keyboard.rs` uses `ElementState` (through `event.rs`) and `event.rs` re-exports keyboard
types. Mojo rejects the import cycle, so this leaf module holds the shared type and both files
import it. `event.mojo` re-exports it.
"""


enum ElementState(Copyable, ImplicitlyCopyable, Equatable):
    case Pressed
    case Released

    def is_pressed(self) -> Bool:
        match self:
            case Self.Pressed:
                return True
            case _:
                return False
