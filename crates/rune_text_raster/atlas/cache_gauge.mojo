# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/cache_gauge.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared `rune.text.caches` heap gauge, lease wrapper, and hashbrown bucket-size estimator.

Deviations (correctness-only rule):
- The `procwatch::Gauge` / `procwatch::Lease` pair is not ported (the procwatch gauges are not
  part of this port). `CacheLease` keeps the accounted byte count itself; `set` and `bytes` have
  the same meaning as upstream, but nothing is published to a process-wide gauge.
"""


@fieldwise_init
struct CacheLease(Movable):
    """Per-cache lease feeding `rune.text.caches`, defaulting to zero bytes so owners can start
    empty and sum across multiple `TextSystem` instances without overwriting."""
    var accounted: Int

    def __init__(out self):
        self.accounted = 0

    def set(mut self, bytes: Int):
        """Records the cache's current accounted bytes."""
        self.accounted = bytes

    def bytes(self) -> Int:
        """The bytes last recorded with `set` (0 when never set)."""
        return self.accounted


def hashbrown_map_bytes(cap: Int, entry_size: Int) -> Int:
    """Hashbrown physical bucket + control-byte + group-padding overhead for a map with `cap`
    logical capacity and `entry_size` bytes per `(K, V)` slot."""
    if cap == 0:
        return 0
    var buckets: Int
    if cap < 8:
        buckets = _next_power_of_two(cap + 1)
    else:
        buckets = _next_power_of_two((cap * 8) // 7)
    return buckets * (entry_size + 1) + 16


def _next_power_of_two(x: Int) -> Int:
    """Rust `usize::next_power_of_two` for x >= 1."""
    var p = 1
    while p < x:
        p *= 2
    return p
