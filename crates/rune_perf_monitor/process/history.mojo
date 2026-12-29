# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/process/history.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded per-process memory history and the opt-in export ring.

Deviations: `Option` is `Optional`; `Instant` and `Duration` are `Int` nanoseconds. The live
sparkline is a fixed `List` of 24 `Optional` slots. The export ring is a `List` with an
`export_active` flag (Rust `ExportMemoryState::Active(Box<ring>)`); `try_reserve_exact` becomes
`List.reserve`, which cannot fail here. `RssTrend::clear` is not in the Mojo `rune_perf.live`
port, so `clear` rebuilds the trend with its constructor arguments (same empty state).
Iterators return `List`s in chronological order (`samples`, `export_samples`).
"""
from std.collections import Optional
from rune_perf.live import RssTrend
from rune_perf_monitor.process.mod import EXPORT_MEMORY_CAPACITY, MemorySample, RestReclaim
from rune_time.clock import Instant

comptime HISTORY_CAPACITY: Int = 24
comptime TREND_HORIZON_NS: Int = 30_000_000_000
comptime TREND_MIN_SPAN_NS: Int = 2_000_000_000


struct ExportMemoryRing(Movable):
    """Fixed-capacity ring of deduplicated export memory samples."""

    var samples: List[MemorySample]
    var head: Int
    var len: Int

    def __init__(out self):
        self.samples = List[MemorySample]()
        self.samples.reserve(EXPORT_MEMORY_CAPACITY)
        self.head = 0
        self.len = 0

    def push(mut self, sample: MemorySample):
        if self.len > 0:
            var back_idx = (self.head + self.len - 1) % len(self.samples)
            var last = self.samples[back_idx]
            if sample.at.nanos < last.at.nanos:
                return
            if sample.at.nanos == last.at.nanos:
                self.samples[back_idx] = sample
                return
        if len(self.samples) < EXPORT_MEMORY_CAPACITY:
            self.samples.append(sample)
            self.len = len(self.samples)
        else:
            self.samples[self.head] = sample
            self.head = (self.head + 1) % EXPORT_MEMORY_CAPACITY
            self.len = EXPORT_MEMORY_CAPACITY


struct ProcessHistory(Movable):
    """Bounded per-process memory history with an OLS RSS trend, the last rest reclaim, and an
    opt-in 240-sample export ring (zero storage until enabled)."""

    var samples: List[Optional[MemorySample]]
    var head: Int
    var len: Int
    var origin: Optional[Int]
    var trend: RssTrend
    var last_rest: Optional[RestReclaim]
    var export_active: Bool
    var export_ring: ExportMemoryRing

    def __init__(out self):
        self.samples = List[Optional[MemorySample]]()
        for _ in range(HISTORY_CAPACITY):
            self.samples.append(None)
        self.head = 0
        self.len = 0
        self.origin = None
        self.trend = RssTrend(TREND_HORIZON_NS, TREND_MIN_SPAN_NS)
        self.last_rest = None
        self.export_active = False
        self.export_ring = ExportMemoryRing()

    def set_export_recording(mut self, active: Bool):
        """Enables or disables the export ring. Disabling frees it immediately."""
        if active:
            if not self.export_active:
                self.export_ring = ExportMemoryRing()
                self.export_active = True
        else:
            self.export_active = False
            self.export_ring = ExportMemoryRing()

    def push(mut self, sample: MemorySample):
        if self.len > 0:
            var back_idx = (self.head + self.len - 1) % HISTORY_CAPACITY
            var last_opt = self.samples[back_idx]
            if last_opt:
                var last = last_opt.value()
                if sample.at.nanos < last.at.nanos:
                    return
                if sample.at.nanos == last.at.nanos:
                    self.samples[back_idx] = Optional[MemorySample](sample)
                    if self.export_active:
                        self.export_ring.push(sample)
                    if self.origin and sample.usage.resident:
                        self.trend.push(
                            Int(sample.at.nanos - self.origin.value()),
                            Int(sample.usage.resident.value()),
                        )
                    return
        if not self.origin:
            self.origin = Optional[Int](sample.at.nanos)
        var origin = self.origin.value()
        if self.len == HISTORY_CAPACITY:
            self.samples[self.head] = Optional[MemorySample](sample)
            self.head = (self.head + 1) % HISTORY_CAPACITY
        else:
            var idx = (self.head + self.len) % HISTORY_CAPACITY
            self.samples[idx] = Optional[MemorySample](sample)
            self.len += 1
        if self.export_active:
            self.export_ring.push(sample)
        if sample.usage.resident:
            self.trend.push(
                max(sample.at.nanos - origin, 0), Int(sample.usage.resident.value())
            )

    def samples_chronological(self) -> List[MemorySample]:
        """`samples()`: retained live samples, oldest first."""
        var out = List[MemorySample]()
        for offset in range(self.len):
            var idx = (self.head + offset) % HISTORY_CAPACITY
            var item = self.samples[idx]
            if item:
                out.append(item.value())
        return out^

    def export_samples(self) -> List[MemorySample]:
        """`export_samples()`: chronological export ring (empty when inactive)."""
        var out = List[MemorySample]()
        if not self.export_active:
            return out^
        var ring_len = len(self.export_ring.samples)
        for offset in range(self.export_ring.len):
            var idx = (self.export_ring.head + offset) % ring_len
            out.append(self.export_ring.samples[idx])
        return out^

    def export_sample_count(self) -> Int:
        if self.export_active:
            return self.export_ring.len
        return 0

    def is_export_history_allocated(self) -> Bool:
        return self.export_active

    def release_export_history(mut self):
        """Drops the export ring, keeping the live sparkline."""
        self.export_active = False
        self.export_ring = ExportMemoryRing()

    def rss_bytes_per_second(self) -> Optional[Float64]:
        return self.trend.bytes_per_second()

    def record_rest_reclaim(mut self, at: Instant, before_rss: UInt64, after_rss: UInt64):
        """Records `before_rss - after_rss` as a signed delta (Int128)."""
        var delta = Int128(before_rss) - Int128(after_rss)
        self.last_rest = Optional[RestReclaim](RestReclaim(at, delta))

    def last_rest_reclaim(self) -> Optional[RestReclaim]:
        return self.last_rest

    def last_rest_rss_drop_bytes(self) -> Optional[Int128]:
        if self.last_rest:
            return Optional[Int128](self.last_rest.value().delta_bytes)
        return None

    def clear(mut self):
        """Clears retained samples, trend and rest-reclaim state; keeps export recording on/off."""
        self.head = 0
        self.len = 0
        self.origin = None
        self.trend = RssTrend(TREND_HORIZON_NS, TREND_MIN_SPAN_NS)
        self.last_rest = None
        if self.export_active:
            self.export_ring.samples.clear()
            self.export_ring.head = 0
            self.export_ring.len = 0
