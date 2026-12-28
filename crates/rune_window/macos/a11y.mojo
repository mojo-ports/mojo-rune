# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/macos/a11y.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MacOS accessibility handler registration: the token counter and token matching (AppKit-free).

`HandlerTokenSource` replaces the thread-local `NEXT_HANDLER_TOKEN` (no globals or threads in
Mojo 1.3); the owner keeps the source and passes it explicitly. Tokens start at 1 and never 0.
"""


struct HandlerTokenSource(Movable):
    var counter: UInt64

    def __init__(out self):
        self.counter = 1

    def next(mut self) -> UInt64:
        """Returns the current token and advances; wraps to 1 instead of 0 (upstream `max(1)`)."""
        var token = self.counter
        if self.counter == 0xFFFFFFFFFFFFFFFF:
            self.counter = 1
        else:
            self.counter = token + 1
        return token


def clear_token_matches(installed: Optional[UInt64], token: UInt64) -> Bool:
    """True when the installed registration carries `token`, so the slot may be cleared."""
    if installed:
        return installed.value() == token
    return False


# DEFERRED: clear_slot_if_token, set_a11y_handler and clear_a11y_handler_if_token store
#           Rc<dyn MacosA11yViewHandler> (trait objects are not available in Mojo 1.3).
# DEFERRED: focused_native_subview, is_self_or_ancestor, NativeFocusGuard and the accessibility
#           delegation use NSView/NSWindow msg_send FFI and a thread_local re-entry flag.
