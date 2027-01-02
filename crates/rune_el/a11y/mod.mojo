# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/a11y/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Accessibility types shared by the element tree: `Role` and `Action` (re-exported from
rune_a11y, the `a11y-tree` feature is always on in this port), `A11yTextAction`,
`A11yTextActions` and the `actions` arrays.

Deviations: the `not(a11y-tree)` fallback `Role`/`Action` enums are not ported (rune_a11y's are
used). `actions::EXPLICIT` and `actions::TEXT` are functions returning a `List[Action]`."""
from rune_a11y.roles import Action, Role


union A11yTextAction(Copyable):
    """A delegated assistive-technology text request. Selection offsets are UTF-8 byte offsets
    into the element's published text, preserving direction when `anchor > focus`."""

    # SetTextSelection(anchor, focus), ReplaceSelectedText(text), SetValue(value).
    case SetTextSelection(Int, Int)
    case ReplaceSelectedText(String)
    case SetValue(String)

    def action(self) -> Action:
        """The corresponding `Action` kind for this delegated text request."""
        match self:
            case Self.SetTextSelection(_, _):
                return Action.SetTextSelection
            case Self.ReplaceSelectedText(_):
                return Action.ReplaceSelectedText
            case Self.SetValue(_):
                return Action.SetValue


comptime _SET_TEXT_SELECTION: UInt8 = 1
comptime _REPLACE_SELECTED_TEXT: UInt8 = 2
comptime _SET_VALUE: UInt8 = 4
comptime _EDIT_MASK: UInt8 = 6
comptime _EXPLICIT: UInt8 = 128


@fieldwise_init
struct A11yTextActions(Copyable, ImplicitlyCopyable, Equatable):
    """Compact 1-byte bitmask for `El::a11y_text_actions`."""

    var bits: UInt8

    @staticmethod
    def EMPTY() -> A11yTextActions:
        return A11yTextActions(0)

    @staticmethod
    def from_slice(actions: List[Action]) -> A11yTextActions:
        var bits = _EXPLICIT
        for i in range(len(actions)):
            var a = actions[i]
            if a == Action.SetTextSelection:
                bits |= _SET_TEXT_SELECTION
            elif a == Action.ReplaceSelectedText:
                bits |= _REPLACE_SELECTED_TEXT
            elif a == Action.SetValue:
                bits |= _SET_VALUE
        return A11yTextActions(bits)

    def is_set(self) -> Bool:
        return (self.bits & _EXPLICIT) != 0

    def allows_edit(self) -> Bool:
        return (self.bits & _EDIT_MASK) != 0

    def contains(self, action: Action) -> Bool:
        if action == Action.SetTextSelection:
            return (self.bits & _SET_TEXT_SELECTION) != 0
        if action == Action.ReplaceSelectedText:
            return (self.bits & _REPLACE_SELECTED_TEXT) != 0
        if action == Action.SetValue:
            return (self.bits & _SET_VALUE) != 0
        return False


def explicit_actions() -> List[Action]:
    """`actions::EXPLICIT`."""
    var out = List[Action]()
    out.append(Action.Click)
    out.append(Action.Focus)
    return out^


def text_actions() -> List[Action]:
    """`actions::TEXT`."""
    var out = List[Action]()
    out.append(Action.SetTextSelection)
    out.append(Action.ReplaceSelectedText)
    out.append(Action.SetValue)
    return out^
