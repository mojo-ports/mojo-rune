# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/heap_trim/probe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Detect the allocator by comparing arena and mmap counters across allocation probes.

Deviations from Rust:
- `usize` counters are `UInt`; Mojo 1.3 `-` on `UInt` wraps, matching `wrapping_sub`.
- The `alloc`, `dealloc`, `sample` and `on_retry` closures become the `ProbeHost` trait, which
  the caller implements (Mojo 1.3 has no closures).
- `Layout` is replaced by a byte size; alignment is always 8.
- `ProbeSizes.low_mem` uses 0 for `None`.
- `ProbeCache<T>` stores the handle as `Int` (a resolved C function address) instead of a
  generic `T`; the probe itself is run by the caller and passed in as its outcome.
- `on_retry` is a `ProbeHost.retry` no-op here. The `std::thread::sleep` / `yield_now` part is
  deferred with the thread machinery (117.8 thread rule).
- The real host (libc `malloc`/`free` FFI plus `mallinfo2`/`mallinfo` struct-returning FFI) is
  deferred: it is only needed by glibc, which is absent on macOS. See `glibc.mojo`.
- The `#[cfg(test)] probe_glibc_used` single-counter test wrapper is not ported (tests use
  `probe_glibc_samples` directly).
"""

# Primary probe block size (32 KiB): above glibc's 1,032 B tcache limit and below its 128 KiB
# `MMAP_THRESHOLD`.
comptime PROBE_SIZE: Int = 32 * 1024

comptime PROBE_MAX_DELTA: UInt = UInt(1) << 30
comptime PROBE_ATTEMPTS: Int = 8
# Matching alloc+dealloc pairs required to confirm glibc.
comptime PROBE_REQUIRED_HITS: Int = 2
# Consecutive zero-movement attempts required to classify a tier as definitively non-glibc.
comptime PROBE_QUIET_MISS_LIMIT: Int = 2


struct HeapSample(Copyable, ImplicitlyCopyable, Equatable):
    """Split glibc accounting snapshot so arena churn (`uordblks`) cannot cancel mmap probes
    (`hblkhd`) or vice versa."""

    # Non-mmapped allocated arena bytes (`uordblks`).
    var arena_used: UInt
    # Mmapped region bytes (`hblkhd`).
    var mmap_used: UInt

    def __init__(out self, arena_used: UInt, mmap_used: UInt):
        self.arena_used = arena_used
        self.mmap_used = mmap_used


enum ProbeOutcome(Copyable, ImplicitlyCopyable, Equatable):
    # The same counter rose on `alloc` and dropped on `dealloc` by at least `min_delta` within a
    # single attempt, repeated `PROBE_REQUIRED_HITS` times.
    case Confirmed
    # Consecutive completed attempts saw zero movement on both glibc counters.
    case NotGlibc
    # Concurrent glibc traffic moved a counter without confirming the probe.
    case Inconclusive
    # Every probe allocation returned null before completing a sample.
    case AllocFailed


struct ProbeSizes(Copyable, ImplicitlyCopyable):
    """Escalating probe sizes used by `probe_glibc_tiers`. `low_mem` 0 means `None`."""

    var primary: Int
    var mmap: Int
    var low_mem: Int

    def __init__(out self, primary: Int, mmap: Int, low_mem: Int):
        self.primary = primary
        self.mmap = mmap
        self.low_mem = low_mem


enum ProbeCacheKind(Copyable, ImplicitlyCopyable, Equatable):
    case Unknown
    case Glibc
    case NotGlibc


struct ProbeCache(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Process-wide cache for the runtime glibc probe. Definitive results are cached permanently;
    a noisy `Inconclusive` or `AllocFailed` leaves it `Unknown` so a later call retries."""

    var kind: ProbeCacheKind
    var value: Int

    def __init__(out self):
        self.kind = ProbeCacheKind.Unknown
        self.value = 0

    def resolve(mut self, outcome: ProbeOutcome, handle: Int, symbols_present: Bool) -> Optional[Int]:
        """Returns the cached handle, or records `outcome` (the probe the caller just ran).
        `symbols_present` False means the required glibc symbols are absent: `NotGlibc`."""
        if self.kind == ProbeCacheKind.Glibc:
            return Optional[Int](self.value)
        if self.kind == ProbeCacheKind.NotGlibc:
            return None
        if not symbols_present:
            self.kind = ProbeCacheKind.NotGlibc
            return None
        if outcome == ProbeOutcome.Confirmed:
            self.kind = ProbeCacheKind.Glibc
            self.value = handle
            return Optional[Int](handle)
        if outcome == ProbeOutcome.NotGlibc:
            self.kind = ProbeCacheKind.NotGlibc
        return None


def delta_matches(before: UInt, during: UInt, after: UInt, min_delta: UInt, mask: UInt) -> Bool:
    """Whether a counter grew and then shrank by at least `min_delta` (masked)."""
    var grew = (during - before) & mask
    var shrank = (during - after) & mask
    return grew >= min_delta and grew < PROBE_MAX_DELTA and shrank >= min_delta and shrank < PROBE_MAX_DELTA


trait ProbeHost:
    """Stands in for the Rust closures `sample`, `alloc`, `dealloc` and `on_retry`."""

    def sample(mut self) -> HeapSample:
        """Reads the allocator counters."""
        ...

    def alloc(mut self, size: Int) -> Bool:
        """Allocates `size` bytes (8-aligned). False means the allocation returned null."""
        ...

    def touch(mut self, size: Int):
        """Writes the first and last bytes of the live allocation of `size` bytes."""
        ...

    def release(mut self, size: Int):
        """Frees the allocation made by the matching `alloc`."""
        ...

    def retry(mut self, attempt: Int, saw_noise: Bool):
        """Called before each attempt after the first. The thread sleep or yield is deferred."""
        ...


def probe_glibc_samples[H: ProbeHost](size: Int, min_delta: UInt, mask: UInt, mut host: H) -> ProbeOutcome:
    """Core allocator probe. Allocates `size` bytes, touches only the first and last bytes, and
    checks whether `mmap_used` or `arena_used` independently grows and drops by at least
    `min_delta` (masked) in the same attempt. Needs `PROBE_REQUIRED_HITS` matches to confirm,
    exits early as `NotGlibc` after `PROBE_QUIET_MISS_LIMIT` quiet attempts, and reports
    `Inconclusive` when concurrent traffic hides the probe."""
    if size == 0 or min_delta == 0 or min_delta >= PROBE_MAX_DELTA:
        return ProbeOutcome.Inconclusive
    var hits = 0
    var quiet_misses = 0
    var completed = 0
    var saw_noise = False
    for attempt in range(PROBE_ATTEMPTS):
        if attempt > 0:
            host.retry(attempt, saw_noise)
        var before = host.sample()
        if not host.alloc(size):
            continue
        host.touch(size)
        var during = host.sample()
        host.release(size)
        var after = host.sample()
        completed += 1

        var matched = delta_matches(before.mmap_used, during.mmap_used, after.mmap_used, min_delta, mask) or delta_matches(
            before.arena_used, during.arena_used, after.arena_used, min_delta, mask
        )
        if matched:
            hits += 1
            if hits >= PROBE_REQUIRED_HITS:
                return ProbeOutcome.Confirmed
            quiet_misses = 0
            continue

        var moved = ((during.arena_used ^ before.arena_used) & mask) != 0 or ((after.arena_used ^ during.arena_used) & mask) != 0 or (
            (during.mmap_used ^ before.mmap_used) & mask
        ) != 0 or ((after.mmap_used ^ during.mmap_used) & mask) != 0
        if moved:
            saw_noise = True
            quiet_misses = 0
        else:
            quiet_misses += 1
            if not saw_noise and hits == 0 and quiet_misses >= PROBE_QUIET_MISS_LIMIT:
                return ProbeOutcome.NotGlibc
    if completed == 0:
        return ProbeOutcome.AllocFailed
    if saw_noise or hits > 0 or quiet_misses < PROBE_QUIET_MISS_LIMIT:
        return ProbeOutcome.Inconclusive
    return ProbeOutcome.NotGlibc


def probe_glibc_tiers[H: ProbeHost](sizes: ProbeSizes, mask: UInt, mut host: H) -> ProbeOutcome:
    """Escalating probe tiers: an exact `sizes.primary` check, then a large `sizes.mmap` check with
    `size / 2` tolerance, then `sizes.low_mem` only if `sizes.mmap` failed to allocate."""
    var tier1 = probe_glibc_samples(sizes.primary, UInt(sizes.primary), mask, host)
    if tier1 == ProbeOutcome.Confirmed:
        return ProbeOutcome.Confirmed
    var tier2 = probe_glibc_samples(sizes.mmap, UInt(sizes.mmap // 2), mask, host)
    if tier2 != ProbeOutcome.AllocFailed:
        return tier2
    if sizes.low_mem != 0:
        var tier3 = probe_glibc_samples(sizes.low_mem, UInt(sizes.low_mem // 2), mask, host)
        if tier3 != ProbeOutcome.AllocFailed:
            return tier3
    if tier1 == ProbeOutcome.NotGlibc:
        return ProbeOutcome.NotGlibc
    return ProbeOutcome.Inconclusive
