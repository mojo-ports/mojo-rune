# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs/storage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Browser durable-storage helpers over `navigator.storage` (persist, persisted, estimate).

Upstream reads these through `js_sys` on wasm32 browsers. This port is the native target, where
upstream resolves every helper to `None`, so the three async helpers are plain functions returning
`None`. The pure parsing (`parse_storage_estimate`) is ported as upstream has it, for tests.
Mojo 1.3 has no async here, so no `await`.
"""

from std.collections import Optional


@fieldwise_init
struct StorageEstimate(Copyable, Equatable):
    """Approximate origin storage usage and quota, in bytes; each may be unknown."""

    var usage: Optional[UInt64]
    var quota: Optional[UInt64]

    def __eq__(self, o: StorageEstimate) -> Bool:
        if not self.usage and o.usage:
            return False
        if self.usage and not o.usage:
            return False
        if self.usage and o.usage and self.usage.value() != o.usage.value():
            return False
        if not self.quota and o.quota:
            return False
        if self.quota and not o.quota:
            return False
        if self.quota and o.quota and self.quota.value() != o.quota.value():
            return False
        return True

    def remaining(self) -> Optional[UInt64]:
        """`quota - usage` saturating at 0, when both are known."""
        if self.usage and self.quota:
            var u = self.usage.value()
            var q = self.quota.value()
            return Optional[UInt64](q - u if q > u else 0)
        return None


def _parse_byte_count(value: Optional[Float64]) -> Optional[UInt64]:
    if not value:
        return None
    var n = value.value()
    # Not finite: NaN and infinities fail `n - n == 0`.
    if not (n - n == 0.0) or n < 0.0:
        return None
    return Optional[UInt64](UInt64(n))


def parse_storage_estimate(usage: Optional[Float64], quota: Optional[Float64]) -> Optional[StorageEstimate]:
    """Parses the numeric `usage` and `quota` of a browser `StorageEstimate`. None when neither
    holds a finite, non-negative number."""
    var u = _parse_byte_count(usage)
    var q = _parse_byte_count(quota)
    if not u and not q:
        return None
    return Optional[StorageEstimate](StorageEstimate(u, q))


def storage_persist() -> Optional[Bool]:
    """`navigator.storage.persist()`. None on native targets (upstream's non-browser branch)."""
    return None


def storage_persisted() -> Optional[Bool]:
    """`navigator.storage.persisted()`. None on native targets."""
    return None


def storage_estimate() -> Optional[StorageEstimate]:
    """`navigator.storage.estimate()`. None on native targets."""
    return None
