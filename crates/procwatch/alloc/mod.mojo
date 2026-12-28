# Ported from Rune (https://github.com/anomalyco/rune), crates/procwatch/src/alloc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Allocation counters, reduced for Mojo 1.3.

Mojo 1.3 has no global allocator hook, so `Counting` cannot be installed and every reader
reports the "not installed" answer that the upstream no_allocator test expects: `None` for the
Optional readers and 0 for `thread_allocations`. Mojo has no threads, so the sharded,
thread-local counters are not ported. Only the pure `ThreadTraffic` arithmetic is live.
"""


comptime BIG: Int = 64 << 20
comptime TAGS: Int = 16
comptime I64_MAX_U: UInt64 = 0x7FFF_FFFF_FFFF_FFFF
comptime U64_MAX: UInt64 = 0xFFFF_FFFF_FFFF_FFFF


@fieldwise_init
struct ThreadTraffic(Copyable, ImplicitlyCopyable, Equatable):
    var requests: UInt64
    var bytes: UInt64
    var dealloc_bytes: UInt64

    def alloc_bytes(self) -> UInt64:
        """Gross allocated bytes (`self.bytes`)."""
        return self.bytes

    def net_bytes(self) -> Int64:
        """Signed net retained bytes (`bytes - dealloc_bytes`), clamped to Int64."""
        if self.bytes >= self.dealloc_bytes:
            var diff = self.bytes - self.dealloc_bytes
            if diff > I64_MAX_U:
                return Int64(I64_MAX_U)
            return Int64(diff)
        var neg = self.dealloc_bytes - self.bytes
        if neg >= I64_MAX_U + 1:
            return -Int64(I64_MAX_U) - 1
        return -Int64(neg)

    def delta_since(self, start: ThreadTraffic) -> ThreadTraffic:
        """Wrapping delta between two monotonic snapshots (`self - start`)."""
        return ThreadTraffic(
            self.requests - start.requests,
            self.bytes - start.bytes,
            self.dealloc_bytes - start.dealloc_bytes,
        )

    def saturating_add(self, other: ThreadTraffic) -> ThreadTraffic:
        """Saturating sum of two traffic deltas."""
        return ThreadTraffic(
            _sat_add(self.requests, other.requests),
            _sat_add(self.bytes, other.bytes),
            _sat_add(self.dealloc_bytes, other.dealloc_bytes),
        )


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    if a > U64_MAX - b:
        return U64_MAX
    return a + b


struct Heap(Copyable, ImplicitlyCopyable):
    var live: Int64
    var peak: Int64
    var allocations: UInt64
    var largest: UInt64
    var big_live: Int64
    var big_blocks: Int64


def thread_allocations() -> UInt64:
    """0 unless Counting is the global allocator (never, in Mojo 1.3)."""
    return 0


def thread_allocated_bytes() -> Optional[UInt64]:
    return None


def thread_dealloc_bytes() -> Optional[UInt64]:
    return None


def thread_traffic() -> Optional[ThreadTraffic]:
    return None


def live_bytes() -> Optional[Int64]:
    return None


def heap() -> Optional[Heap]:
    return None
