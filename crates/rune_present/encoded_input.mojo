# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/encoded/input.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-window dispatch-to-encode input latency state machine behind `FrameEncoded.input_to_frame`.

Deviation: the Rust enum `InputState` (Idle | Pending(at) | LatchedNone{next} | Latched{latched, next}) is a
`kind` tag plus `at` (the Pending or Latched instant) and `next`. Instants are `Int` ns.
`on_skipped` is the non-wasm variant (Mojo targets Linux and macOS).
"""

comptime IDLE: Int = 0
comptime PENDING: Int = 1
comptime LATCHED_NONE: Int = 2
comptime LATCHED: Int = 3


struct InputLatency(Copyable, ImplicitlyCopyable):
    var kind: Int
    var at: Int
    var has_next: Bool
    var next: Int

    def __init__(out self):
        self.kind = IDLE
        self.at = 0
        self.has_next = False
        self.next = 0

    def _set_pending(mut self, at: Int):
        self.kind = PENDING
        self.at = at
        self.has_next = False

    def _set_next_or_idle(mut self, has: Bool, value: Int):
        if has:
            self._set_pending(value)
        else:
            self.kind = IDLE
            self.has_next = False

    def on_input(mut self, at: Int):
        if self.kind == IDLE or self.kind == PENDING:
            self._set_pending(at)
        elif self.kind == LATCHED_NONE:
            self.kind = LATCHED_NONE
            self.has_next = True
            self.next = at
        else:
            self.has_next = True
            self.next = at

    def on_runtime_latch(mut self):
        if self.kind == IDLE:
            self.kind = LATCHED_NONE
            self.has_next = False
        elif self.kind == PENDING:
            self.kind = LATCHED
            self.has_next = False
        elif self.kind == LATCHED_NONE:
            if self.has_next:
                self.kind = LATCHED
                self.at = self.next
                self.has_next = False
        else:
            var latched = self.next if self.has_next else self.at
            self.kind = LATCHED
            self.at = latched
            self.has_next = False

    def on_drawn(mut self, encode_at: Int) -> Optional[Int]:
        """Returns the input-to-encode duration when a latched input belongs to this frame."""
        if self.kind == IDLE:
            return Optional[Int]()
        var has_latched = False
        var latched = 0
        var nxt_has = False
        var nxt = 0
        if self.kind == PENDING:
            has_latched = True
            latched = self.at
        elif self.kind == LATCHED_NONE:
            nxt_has = self.has_next
            nxt = self.next
        else:
            has_latched = True
            latched = self.at
            nxt_has = self.has_next
            nxt = self.next
        self._set_next_or_idle(nxt_has, nxt)
        if has_latched:
            return Optional[Int](max(0, encode_at - latched))
        return Optional[Int]()

    def on_unchanged(mut self):
        """Retires the input already stepped by an `Unchanged` frame while keeping any post-latch arrival."""
        if self.kind == IDLE or self.kind == PENDING:
            self.kind = IDLE
            self.has_next = False
        else:
            self._set_next_or_idle(self.has_next, self.next)

    def on_skipped(mut self) -> Bool:
        """Drops stale input when a frame is skipped; true iff any pending, latched or post-latch input was cleared."""
        var retired = (
            self.kind == PENDING or self.kind == LATCHED
            or (self.kind == LATCHED_NONE and self.has_next)
        )
        self.clear()
        return retired

    def clear(mut self):
        self.kind = IDLE
        self.has_next = False
