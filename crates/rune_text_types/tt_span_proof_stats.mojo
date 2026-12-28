# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/proof.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owner-held snapshot and saturating updates for span-proof counters."""


@fieldwise_init
struct SpanProofStats(Copyable, ImplicitlyCopyable, Equatable):
    var converted: UInt64
    var classified: UInt64
    var scanned: UInt64
    var allocated: UInt64

    @staticmethod
    def zero() -> SpanProofStats:
        return SpanProofStats(0, 0, 0, 0)

    def __eq__(self, other: Self) -> Bool:
        return (
            self.converted == other.converted
            and self.classified == other.classified
            and self.scanned == other.scanned
            and self.allocated == other.allocated
        )


def _saturating_add(a: UInt64, b: UInt64) -> UInt64:
    if b > UInt64.max - a:
        return UInt64.max
    return a + b


struct SpanProofCounters(Copyable, ImplicitlyCopyable):
    var _stats: SpanProofStats

    def __init__(out self):
        self._stats = SpanProofStats.zero()

    def snapshot(self) -> SpanProofStats:
        return self._stats

    def reset(mut self) -> SpanProofStats:
        var previous = self._stats
        self._stats = SpanProofStats.zero()
        return previous

    def record_converted(mut self, count: UInt64):
        self._stats.converted = _saturating_add(self._stats.converted, count)

    def record_classified(mut self, count: UInt64):
        self._stats.classified = _saturating_add(self._stats.classified, count)

    def record_scanned(mut self, count: UInt64):
        self._stats.scanned = _saturating_add(self._stats.scanned, count)

    def record_allocated(mut self, count: UInt64):
        self._stats.allocated = _saturating_add(self._stats.allocated, count)
