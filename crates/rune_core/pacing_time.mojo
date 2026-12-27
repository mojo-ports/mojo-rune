# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/time.rs (Instant) and std::time::Duration
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Clock values for the pure pacing state machines.

`Instant` and `Duration` are plain `Int` nanoseconds (an Instant is nanoseconds since an arbitrary
epoch chosen by the caller). Deviations from Rust: Duration is signed 64-bit nanoseconds (about 292
years, not u64 seconds); `Duration::MAX` is `DURATION_MAX` (Int.max); `Instant + Duration` overflow
is detected at the Int64 limit instead of the platform clock's limit.
"""

comptime DURATION_MAX = Int.max


def from_millis(ms: Int) -> Int:
    return ms * 1_000_000


def from_secs(s: Int) -> Int:
    return s * 1_000_000_000


def saturating_duration_since(now: Int, earlier: Int) -> Int:
    """`Instant::saturating_duration_since`."""
    if now > earlier:
        return now - earlier
    return 0


def checked_add(t: Int, d: Int) -> Optional[Int]:
    """`Instant::checked_add`: `None` on overflow."""
    if d > 0 and t > Int.max - d:
        return Optional[Int]()
    return Optional[Int](t + d)


def saturating_add(a: Int, b: Int) -> Int:
    if b > 0 and a > Int.max - b:
        return Int.max
    return a + b


def saturating_sub(a: Int, b: Int) -> Int:
    """`Duration::saturating_sub`."""
    if a > b:
        return a - b
    return 0


def saturating_mul(d: Int, n: Int) -> Int:
    """`Duration::saturating_mul` for a non-negative factor."""
    if n != 0 and d > Int.max // n:
        return Int.max
    return d * n


def abs_diff(a: Int, b: Int) -> Int:
    if a > b:
        return a - b
    return b - a


def opt_min(a: Optional[Int], b: Optional[Int]) -> Optional[Int]:
    """`Option` min helper used by `chain().min()`: smallest present value."""
    if a and b:
        if a.value() <= b.value():
            return a
        return b
    if a:
        return a
    return b


def from_secs_f64(secs: Float64) -> Int:
    """`Duration::from_secs_f64` for the small positive values pacing uses (rounded to nanoseconds)."""
    var ns = secs * 1_000_000_000.0
    return Int(ns + 0.5) if ns - Float64(Int(ns)) != 0.5 else (Int(ns) + (Int(ns) & 1))
