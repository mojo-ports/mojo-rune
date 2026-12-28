# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/offscreen_latch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Suppression latches for offscreen automation turns (no native dialogs, no synthetic refusal keys).

Upstream keeps these as thread-local counters behind RAII guards. Mojo 1.3 has no closures and this
port is single-threaded, so the state lives in one `OffscreenLatch` that the host owns, and the guard
becomes an explicit enter/leave pair. Counters are re-entrant; leave saturates at zero like upstream.
"""


struct OffscreenLatch(Movable):
    var dialogs_depth: Int
    var refusal_keys_depth: Int

    def __init__(out self):
        self.dialogs_depth = 0
        self.refusal_keys_depth = 0

    def enter_dialogs_suppressed(mut self):
        """Start suppressing native dialogs, print sheets and external launches (re-entrant)."""
        self.dialogs_depth += 1

    def leave_dialogs_suppressed(mut self):
        if self.dialogs_depth > 0:
            self.dialogs_depth -= 1

    def dialogs_suppressed(self) -> Bool:
        return self.dialogs_depth > 0

    def enter_refusal_keys_suppressed(mut self):
        """Start dropping synthetic key requests made inside a refusal callback (re-entrant)."""
        self.refusal_keys_depth += 1

    def leave_refusal_keys_suppressed(mut self):
        if self.refusal_keys_depth > 0:
            self.refusal_keys_depth -= 1

    def refusal_keys_suppressed(self) -> Bool:
        return self.refusal_keys_depth > 0
