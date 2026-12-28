# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/macos/ime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure AppKit-free macOS `NSTextInputClient` and `keyDown:` IME state machines.

`&str` becomes `String`; Rust `char` checks go through `decode_all` (code points as `UInt32`)."""

from rune_text.whitespace import is_unicode_whitespace
from rune_unicode.enums import GeneralCategory
from rune_unicode.lib import general_category
from rune_unicode.utf8 import decode_all
from rune_window.window import ImePurpose


enum ImeState(Copyable, ImplicitlyCopyable, Equatable):
    case Disabled
    case Ground
    case Preedit
    case Committed


enum KeyDownPhase(Copyable, ImplicitlyCopyable, Equatable):
    case Idle
    case Active
    case Committed


enum MouseDownPhase(Copyable, ImplicitlyCopyable, Equatable):
    case Idle
    case Active
    case Committed


enum MouseDownAction(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case ClearOnly
    case CommitUnmarked
    case ClearAndCommit


enum InsertTextAction(Copyable, ImplicitlyCopyable, Equatable):
    case CommitMarked
    case CommitDirect
    case None_


enum InputContextState(Copyable, ImplicitlyCopyable, Equatable):
    case Uncreated
    case Created


enum InputContextAction(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Activate
    case DeactivateIfCurrent


struct LazyInputContext(Copyable, Defaultable, ImplicitlyCopyable):
    """Explicit state machine gating lazy `NSTextInputContext` creation and activation."""

    var state: InputContextState

    def __init__(out self):
        self.state = InputContextState.Uncreated

    def is_created(self) -> Bool:
        return self.state == InputContextState.Created

    def mark_created(mut self):
        self.state = InputContextState.Created

    def should_expose(self, ime_allowed: Bool, has_marked_text: Bool) -> Bool:
        return ime_allowed or has_marked_text

    def on_ime_allowed_changed(
        self, ime_allowed: Bool, is_active_first_responder: Bool
    ) -> InputContextAction:
        if ime_allowed:
            if is_active_first_responder:
                return InputContextAction.Activate
            return InputContextAction.None_
        if self.is_created():
            return InputContextAction.DeactivateIfCurrent
        return InputContextAction.None_


struct KeyDownFrame(Copyable, Defaultable, ImplicitlyCopyable):
    """Saved per-`keyDown:` fields restored when a (possibly nested) `keyDown:` finishes or unwinds."""

    var old_state: ImeState
    var prev_phase: KeyDownPhase
    var prev_forward: Bool
    var prev_saw_callback: Bool

    def __init__(out self):
        self.old_state = ImeState.Disabled
        self.prev_phase = KeyDownPhase.Idle
        self.prev_forward = False
        self.prev_saw_callback = False

    def __init__(
        out self,
        old_state: ImeState,
        prev_phase: KeyDownPhase,
        prev_forward: Bool,
        prev_saw_callback: Bool,
    ):
        self.old_state = old_state
        self.prev_phase = prev_phase
        self.prev_forward = prev_forward
        self.prev_saw_callback = prev_saw_callback


def has_control(text: String) -> Bool:
    """Rust `text.chars().any(char::is_control)`: general category Cc."""
    for ch in decode_all(text):
        if general_category(ch) == GeneralCategory.Control:
            return True
    return False


def is_text_insertion(text: String) -> Bool:
    """Allows `\\n`/`\\r` only alongside non-whitespace content; rejects all other control scalars."""
    var has_break = False
    var has_content = False
    for ch in decode_all(text):
        if ch == 0x0A or ch == 0x0D:
            has_break = True
        elif general_category(ch) == GeneralCategory.Control:
            return False
        elif not is_unicode_whitespace(ch):
            has_content = True
    return not has_break or has_content


struct MacosIme(Copyable, Defaultable, ImplicitlyCopyable):
    """Explicit macOS `NSTextInputClient` / `keyDown:` IME state machine."""

    var _state: ImeState
    var key_down_phase: KeyDownPhase
    var mouse_down_phase: MouseDownPhase
    var forward_key_to_app: Bool
    var saw_insert_or_command: Bool
    var purpose: ImePurpose

    def __init__(out self):
        self._state = ImeState.Disabled
        self.key_down_phase = KeyDownPhase.Idle
        self.mouse_down_phase = MouseDownPhase.Idle
        self.forward_key_to_app = False
        self.saw_insert_or_command = False
        self.purpose = ImePurpose.Normal

    def state(self) -> ImeState:
        return self._state

    def is_enabled(self) -> Bool:
        return self._state != ImeState.Disabled

    def set_purpose(mut self, purpose: ImePurpose):
        self.purpose = purpose

    def should_route_key_down_to_ime(
        self, ime_allowed: Bool, is_repeat: Bool, has_marked_text: Bool
    ) -> Bool:
        """Whether `keyDown:` should route through AppKit's input context.

        For `ImePurpose.Terminal`, auto-repeat events bypass IME dispatch when no composition is
        active so PressAndHold does not suppress repeated letters. Checking `not has_marked_text`
        also keeps repeats routed to IME if `doCommandBySelector:` reset `state` to `Ground` while
        marked text remained active."""
        var bypass = (
            self.purpose == ImePurpose.Terminal
            and is_repeat
            and not has_marked_text
            and self._state != ImeState.Preedit
            and self._state != ImeState.Committed
        )
        return ime_allowed and not bypass

    def disable(mut self) -> Bool:
        var was_enabled = self.is_enabled()
        self._state = ImeState.Disabled
        self.key_down_phase = KeyDownPhase.Idle
        self.mouse_down_phase = MouseDownPhase.Idle
        self.forward_key_to_app = False
        self.saw_insert_or_command = False
        # Preserve `self.purpose`: `ImeSync::step_input` retains the last-sent purpose across
        # blur/refocus and re-emits `SetAllowed(true)` without resending `SetPurpose`.
        return was_enabled

    def on_input_source_changed(mut self, has_marked_text: Bool) -> Bool:
        if self.is_enabled() and not has_marked_text:
            _ = self.disable()
            return True
        return False

    def begin_key_down(mut self) -> KeyDownFrame:
        var frame = KeyDownFrame(
            self._state,
            self.key_down_phase,
            self.forward_key_to_app,
            self.saw_insert_or_command,
        )
        self.key_down_phase = KeyDownPhase.Active
        self.forward_key_to_app = False
        self.saw_insert_or_command = False
        return frame

    def set_marked_text(mut self, has_marked_text: Bool) -> Bool:
        var emit_enabled = self._state == ImeState.Disabled
        if has_marked_text:
            self._state = ImeState.Preedit
            self.forward_key_to_app = False
        else:
            self._state = ImeState.Ground
        return emit_enabled

    def unmark_text(mut self) -> Bool:
        if self.is_enabled():
            self._state = ImeState.Ground
            return True
        return False

    def insert_text(mut self, has_marked_text: Bool, text: String) -> InsertTextAction:
        var control = has_control(text)
        var insertable = is_text_insertion(text)
        var empty = text.byte_length() == 0

        if has_marked_text and self.is_enabled() and insertable:
            if self.key_down_phase == KeyDownPhase.Idle:
                self._state = ImeState.Ground
            else:
                self._state = ImeState.Committed
                self.key_down_phase = KeyDownPhase.Committed
            if self.mouse_down_phase == MouseDownPhase.Active:
                self.mouse_down_phase = MouseDownPhase.Committed
            return InsertTextAction.CommitMarked

        if self.key_down_phase == KeyDownPhase.Idle and not has_marked_text and not empty and insertable:
            if self._state == ImeState.Committed:
                self._state = ImeState.Ground
            if self.mouse_down_phase == MouseDownPhase.Active:
                self.mouse_down_phase = MouseDownPhase.Committed
            return InsertTextAction.CommitDirect

        if self.key_down_phase == KeyDownPhase.Active:
            self.saw_insert_or_command = True
        elif self.key_down_phase == KeyDownPhase.Committed and not empty and not control:
            self.forward_key_to_app = True

        return InsertTextAction.None_

    def do_command_by_selector(mut self, has_marked_text: Bool, is_noop: Bool) -> Bool:
        if self.key_down_phase == KeyDownPhase.Committed and is_noop:
            return False

        var record = not is_noop and self.key_down_phase != KeyDownPhase.Idle
        if self.key_down_phase != KeyDownPhase.Idle:
            self.forward_key_to_app = True
            self.saw_insert_or_command = True

        if has_marked_text and self._state == ImeState.Preedit:
            self._state = ImeState.Ground
        return record

    def finish_key_down(mut self, frame: KeyDownFrame, handled_by_ime: Bool) -> Bool:
        var committed_in_key_down = self.key_down_phase == KeyDownPhase.Committed
        var forward = self.forward_key_to_app
        var saw_callback = self.saw_insert_or_command
        self.restore_key_down(frame)

        var had_ime_input: Bool
        if self._state == ImeState.Committed:
            self._state = ImeState.Ground
            had_ime_input = True
        elif self._state == ImeState.Preedit:
            had_ime_input = True
        else:
            had_ime_input = (
                committed_in_key_down
                or frame.old_state != self._state
                or (handled_by_ime and not saw_callback)
            )

        return (not had_ime_input) or forward

    def restore_key_down(mut self, frame: KeyDownFrame):
        self.key_down_phase = frame.prev_phase
        self.forward_key_to_app = frame.prev_forward
        self.saw_insert_or_command = frame.prev_saw_callback

    def begin_mouse_down(mut self, has_marked_text: Bool) -> Bool:
        if not has_marked_text:
            self.mouse_down_phase = MouseDownPhase.Idle
            return False
        self.mouse_down_phase = MouseDownPhase.Active
        return True

    def finish_mouse_down(mut self, has_marked_text: Bool, text: String) -> MouseDownAction:
        var phase = self.mouse_down_phase
        self.mouse_down_phase = MouseDownPhase.Idle
        if phase == MouseDownPhase.Idle:
            return MouseDownAction.None_
        var committable = text.byte_length() > 0 and is_text_insertion(text)
        if phase == MouseDownPhase.Committed:
            if has_marked_text:
                if self.is_enabled():
                    self._state = ImeState.Ground
                return MouseDownAction.ClearOnly
            return MouseDownAction.None_
        if has_marked_text:
            if self.is_enabled():
                self._state = ImeState.Ground
            if committable:
                return MouseDownAction.ClearAndCommit
            return MouseDownAction.ClearOnly
        if committable:
            return MouseDownAction.CommitUnmarked
        return MouseDownAction.None_

    def should_emit_key_up(self) -> Bool:
        return self._state == ImeState.Ground or self._state == ImeState.Disabled
