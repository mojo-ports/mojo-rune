# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/headless.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Headless runtime signaling shared across Rune workspace crates.

Upstream keeps this in process-wide statics (`AtomicBool`, `AtomicUsize`) and a thread-local
override. Mojo 1.3 has no global variables and the port is single-threaded, so the state lives
in one `HeadlessState` value that the owner passes explicitly: the process latch is
`process_headless`, the thread-local override is `thread_override`, and the scoped-run counter
is `scoped_active`.
"""


struct HeadlessState(Movable):
    """All headless signaling state for one runtime."""
    var process_headless: Bool
    var thread_override: Optional[Bool]
    var scoped_active: Int

    def __init__(out self):
        self.process_headless = False
        self.thread_override = None
        self.scoped_active = 0

    def set_headless(mut self, headless: Bool):
        """Latches process-wide headless mode so workspace crates avoid host OS side effects."""
        self.process_headless = headless

    def is_headless(self) -> Bool:
        """The thread override when set, otherwise the process latch."""
        if self.thread_override:
            return self.thread_override.value()
        return self.process_headless

    def any_scoped_headless_active(self) -> Bool:
        """Whether any scoped headless run guard is active."""
        return self.scoped_active > 0

    def set_headless_for_thread(mut self, headless: Optional[Bool]):
        """Replaces the override (isolation for tests)."""
        self.thread_override = headless

    def swap_headless_for_thread(mut self, headless: Optional[Bool]) -> Optional[Bool]:
        """Replaces the override and returns the previous value so scoped runs can restore it."""
        var prev = self.thread_override
        self.thread_override = headless
        return prev

    def enter_scoped_headless(mut self):
        self.scoped_active += 1

    def exit_scoped_headless(mut self):
        self.scoped_active -= 1
