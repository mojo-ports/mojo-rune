# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/input_scope.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Input dispatch scopes: the arrival time of the input being dispatched and the platform's
window-activation verdict for mouse presses.

Upstream keeps these in thread-locals with RAII `Scope` guards. Mojo 1.3 has no thread-locals or
Drop-based restore in this port, so the state is an explicit `InputScope` value. `scope_*` returns
the previous value, which the caller passes back to restore it (the guard's Drop).
"""
from rune_time.clock import Instant
from rune_core.time.mod import now


enum PlatformActivation(Copyable, ImplicitlyCopyable, Equatable):
    """What the host platform knows about whether the mouse-down being dispatched activated its window."""

    case Unknown
    case Ordinary
    case Activating


struct InputScope(Copyable):
    var current_: Optional[Instant]
    var last_: Optional[Instant]
    var activation_: PlatformActivation

    def __init__(out self):
        self.current_ = None
        self.last_ = None
        self.activation_ = PlatformActivation.Unknown

    def last_input(self) -> Optional[Instant]:
        return self.last_

    def record_last(mut self, at: Instant):
        self.last_ = Optional[Instant](at)

    def arrived_now(mut self) -> Optional[Instant]:
        """Stamps now, records it as the last input and dispatches with it. Returns the previous
        arrival time for the caller to restore."""
        var at = now()
        self.record_last(at)
        return self.scope(Optional[Instant](at))

    def current(self) -> Optional[Instant]:
        return self.current_

    def scope(mut self, at: Optional[Instant]) -> Optional[Instant]:
        """Dispatches with `at` as the arrival time; returns the one before it."""
        var prev = self.current_
        self.current_ = at
        return prev

    def activation(self) -> PlatformActivation:
        return self.activation_

    def scope_activation(mut self, a: PlatformActivation) -> PlatformActivation:
        """Dispatches with `a` as the verdict for mouse presses; returns the previous verdict."""
        var prev = self.activation_
        self.activation_ = a
        return prev
