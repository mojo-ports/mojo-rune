# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-psychoscript/src/workers/budget.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-script binary completion budget (entry and byte admission limits).

Upstream reserves through atomics and returns an RAII ChargeGuard that releases on drop. This
single-threaded port uses plain Ints and an explicit `release` call, since Mojo has no threads
here and the guard is tied to upstream's Completer and Data::Bytes types, which are not ported.
"""
from std.collections import Optional


comptime DEFAULT_MAX_ENTRIES = 64
comptime DEFAULT_MAX_BYTES = 256 * 1024 * 1024


struct CompletionLimits(Copyable, ImplicitlyCopyable, Equatable):
    """Admission limits for queued binary async completions."""

    var max_entries: Int
    var max_bytes: Int

    def __init__(out self, max_entries: Int, max_bytes: Int):
        self.max_entries = max_entries
        self.max_bytes = max_bytes

    @staticmethod
    def default() -> CompletionLimits:
        return CompletionLimits(DEFAULT_MAX_ENTRIES, DEFAULT_MAX_BYTES)


struct CompletionUsage(Copyable, ImplicitlyCopyable, Equatable):
    """Snapshot of currently retained binary async completions."""

    var entries: Int
    var bytes: Int

    def __init__(out self, entries: Int, bytes: Int):
        self.entries = entries
        self.bytes = bytes


@fieldwise_init
struct BudgetExceeded(Copyable, ImplicitlyCopyable, Equatable):
    """Reason a binary completion was rejected. `is_entries` selects the entry-count variant;
    otherwise the byte variant with `requested`, `used` and `limit` is meant."""

    var is_entries: Bool
    var requested: Int
    var used: Int
    var limit: Int

    def message(self) -> String:
        if self.is_entries:
            return "binary completion entry budget exceeded (limit " + String(self.limit) + ")"
        return (
            "binary completion byte budget exceeded (requested " + String(self.requested)
            + ", used " + String(self.used) + ", limit " + String(self.limit) + ")"
        )


struct Budget(Movable):
    """Tracks retained entries and bytes against CompletionLimits."""

    var limits: CompletionLimits
    var entries: Int
    var bytes: Int

    def __init__(out self, limits: CompletionLimits):
        self.limits = limits
        self.entries = 0
        self.bytes = 0

    def usage(self) -> CompletionUsage:
        return CompletionUsage(self.entries, self.bytes)

    def try_reserve(mut self, payload_bytes: Int) -> Optional[BudgetExceeded]:
        """Reserves one entry and `payload_bytes`. Returns the rejection reason, or None on success.
        Bytes are checked before entries, matching upstream. Call `release` to undo a reservation."""
        if self.limits.max_entries == 0:
            return BudgetExceeded(True, 0, 0, 0)
        if self.bytes + payload_bytes > self.limits.max_bytes:
            return BudgetExceeded(False, payload_bytes, self.bytes, self.limits.max_bytes)
        if self.entries >= self.limits.max_entries:
            return BudgetExceeded(True, 0, 0, self.limits.max_entries)
        self.entries += 1
        self.bytes += payload_bytes
        return None

    def release(mut self, payload_bytes: Int):
        """Releases one entry and `payload_bytes` previously reserved by `try_reserve`."""
        self.entries -= 1
        self.bytes -= payload_bytes
