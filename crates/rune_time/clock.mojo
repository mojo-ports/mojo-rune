# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/src/lib.rs (native re-exports of std::time)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Monotonic Instant and wall-clock SystemTime for native Linux and macOS.

Deviations: Rust Duration (u64 seconds plus nanos) is represented as a signed Int of nanoseconds,
so it covers about +-292 years; checked_* return Optional instead of Option, and overflow is
reported as None only where Rust reports None within that range.
"""
from std.ffi import external_call
from std.time import perf_counter_ns

comptime CLOCK_REALTIME: Int32 = 0


@fieldwise_init
struct Instant(Copyable, ImplicitlyCopyable):
    var nanos: Int

    @staticmethod
    def now() -> Instant:
        return Instant(Int(perf_counter_ns()))

    def checked_duration_since(self, earlier: Instant) -> Optional[Int]:
        if self.nanos >= earlier.nanos:
            return self.nanos - earlier.nanos
        return None

    def duration_since(self, earlier: Instant) -> Int:
        return max(0, self.nanos - earlier.nanos)

    def checked_add(self, duration_nanos: Int) -> Optional[Instant]:
        var total = self.nanos + duration_nanos
        if duration_nanos > 0 and total < self.nanos:
            return None
        return Instant(total)

    def checked_sub(self, duration_nanos: Int) -> Optional[Instant]:
        var total = self.nanos - duration_nanos
        if duration_nanos > 0 and total > self.nanos:
            return None
        return Instant(total)


@fieldwise_init
struct SystemTime(Copyable, ImplicitlyCopyable):
    """Nanoseconds since 1970-01-01T00:00:00Z (UNIX_EPOCH is 0)."""

    var nanos: Int128

    @staticmethod
    def now() raises -> SystemTime:
        var ts = List[Int64](length=2, fill=0)
        var rc = external_call["clock_gettime", Int32](CLOCK_REALTIME, ts.unsafe_ptr())
        if rc != 0:
            raise Error("clock_gettime failed")
        return SystemTime(Int128(ts[0]) * 1000000000 + Int128(ts[1]))

    def duration_since_epoch(self) -> Optional[Int128]:
        if self.nanos >= 0:
            return self.nanos
        return None


comptime UNIX_EPOCH = SystemTime(0)
