# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/scroll/watch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scroll watch state (`SCROLL_WATCH_STATE`), part 89.20.

Upstream keeps this in a thread-local `Cell<(bool, bool, f64)>`. The thread rule (no threads in
this port) turns it into an explicit per-runtime value: the runtime owns one `ScrollWatchState`
and passes it where `scroll_watch_state()` was read. The first field is `by_hand`, the last is
the unscaled runtime clock in seconds. The middle flag is stored unchanged; its writer is not
ported yet.
"""


struct ScrollWatchState(Copyable, Movable):
    """Per-runtime scroll watch state, starting as `(false, false, 0.0)`."""

    var by_hand: Bool
    """Whether the last scroll motion was hand-driven (`ScrollSource::Direct`)."""
    var flag: Bool
    """The middle flag of the upstream tuple."""
    var clock_secs: Float64
    """Unscaled runtime clock, in seconds, last published by the runtime."""

    def __init__(out self):
        self.by_hand = False
        self.flag = False
        self.clock_secs = 0.0

    def get(self) -> Tuple[Bool, Bool, Float64]:
        """`scroll_watch_state()`: the current `(by_hand, flag, clock_secs)` triple."""
        return (self.by_hand, self.flag, self.clock_secs)

    def set(mut self, by_hand: Bool, flag: Bool, clock_secs: Float64):
        """Replaces all three fields."""
        self.by_hand = by_hand
        self.flag = flag
        self.clock_secs = clock_secs

    def reset(mut self):
        """Restores the initial `(false, false, 0.0)` triple."""
        self.set(False, False, 0.0)
