# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/heap_trim/ (117.8)
# Covers the probe classification, the macOS and glibc admission wrappers and the statics.
# The upstream heap_trim_tests.rs and integration tests need the thread machinery and are deferred.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_host.window.state.heap_trim.probe import (
    HeapSample,
    ProbeCache,
    ProbeCacheKind,
    ProbeHost,
    ProbeOutcome,
    ProbeSizes,
    PROBE_SIZE,
    delta_matches,
    probe_glibc_samples,
    probe_glibc_tiers,
)
from rune_host.window.state.heap_trim.macos import MacosHeapTrim, malloc_zone_pressure_relief_ffi
from rune_host.window.state.heap_trim.glibc import GlibcHeapTrim
from rune_host.window.state.heap_trim.mod import TrimFlags, TRIM_MIN_GAP_NS, MACOS_QUIET_MIN_GAP_NS

comptime ALL_BITS: UInt = ~UInt(0)
comptime T0: Int = 10_000_000_000


struct FakeHost(ProbeHost):
    """Scripted allocator: `alloc` raises the arena counter by `size` while live, `noise` moves it
    on every sample, and `alloc_ok` False makes every allocation fail."""

    var arena: UInt
    var noise: UInt
    var alloc_ok: Bool
    var live: Int

    def __init__(out self, arena: UInt, noise: UInt, alloc_ok: Bool):
        self.arena = arena
        self.noise = noise
        self.alloc_ok = alloc_ok
        self.live = 0

    def sample(self) -> HeapSample:
        return HeapSample(self.arena, UInt(0))

    def alloc(mut self, size: Int) -> Bool:
        if not self.alloc_ok:
            return False
        self.arena += UInt(size)
        self.live = size
        return True

    def touch(mut self, size: Int):
        pass

    def release(mut self, size: Int):
        self.arena -= UInt(size)
        self.live = 0

    def retry(mut self, attempt: Int, saw_noise: Bool):
        pass


def test_delta_matches_needs_grow_and_shrink() raises:
    assert_true(delta_matches(UInt(100), UInt(100 + PROBE_SIZE), UInt(100), UInt(PROBE_SIZE), ALL_BITS))
    assert_false(delta_matches(UInt(100), UInt(100 + PROBE_SIZE), UInt(100 + PROBE_SIZE), UInt(PROBE_SIZE), ALL_BITS))
    assert_false(delta_matches(UInt(100), UInt(101), UInt(100), UInt(PROBE_SIZE), ALL_BITS))


def test_probe_confirms_on_matching_arena_churn() raises:
    var host = FakeHost(UInt(1_000_000), UInt(0), True)
    var out = probe_glibc_samples(PROBE_SIZE, UInt(PROBE_SIZE), ALL_BITS, host)
    assert_true(out == ProbeOutcome.Confirmed)


struct QuietHost(ProbeHost):
    """Allocations succeed but the counters never move: the allocator is not glibc."""

    def __init__(out self):
        pass

    def sample(mut self) -> HeapSample:
        return HeapSample(UInt(1_000_000), UInt(0))

    def alloc(mut self, size: Int) -> Bool:
        return True

    def touch(mut self, size: Int):
        pass

    def release(mut self, size: Int):
        pass

    def retry(mut self, attempt: Int, saw_noise: Bool):
        pass


def test_probe_not_glibc_when_counters_are_quiet() raises:
    var host = QuietHost()
    var out = probe_glibc_samples(PROBE_SIZE, UInt(PROBE_SIZE), ALL_BITS, host)
    assert_true(out == ProbeOutcome.NotGlibc)


def test_probe_alloc_failed_when_every_alloc_is_null() raises:
    var host = FakeHost(UInt(0), UInt(0), False)
    var out = probe_glibc_samples(PROBE_SIZE, UInt(PROBE_SIZE), ALL_BITS, host)
    assert_true(out == ProbeOutcome.AllocFailed)


def test_probe_inconclusive_under_constant_noise() raises:
    # Concurrent traffic: the counter drifts by 7 on every sample, so no attempt matches and
    # noise is seen on every attempt.
    var drift = FakeNoisyHost(UInt(0))
    var out = probe_glibc_samples(PROBE_SIZE, UInt(PROBE_SIZE), ALL_BITS, drift)
    assert_true(out == ProbeOutcome.Inconclusive)


struct FakeNoisyHost(ProbeHost):
    var arena: UInt

    def __init__(out self, arena: UInt):
        self.arena = arena

    def sample(mut self) -> HeapSample:
        self.arena += UInt(7)
        return HeapSample(self.arena, UInt(0))

    def alloc(mut self, size: Int) -> Bool:
        return True

    def touch(mut self, size: Int):
        pass

    def release(mut self, size: Int):
        pass

    def retry(mut self, attempt: Int, saw_noise: Bool):
        pass


def test_tiers_stop_at_primary_confirmation() raises:
    var host = FakeHost(UInt(1_000_000), UInt(0), True)
    var sizes = ProbeSizes(PROBE_SIZE, 64 * 1024 * 1024, 0)
    assert_true(probe_glibc_tiers(sizes, ALL_BITS, host) == ProbeOutcome.Confirmed)


def test_probe_cache_caches_confirmed_and_keeps_inconclusive_unknown() raises:
    var c = ProbeCache()
    assert_false(c.resolve(ProbeOutcome.Inconclusive, 7, True).__bool__())
    assert_true(c.kind == ProbeCacheKind.Unknown)
    var first = c.resolve(ProbeOutcome.Confirmed, 42, True)
    assert_true(first.value() == 42)
    # Cached: later outcomes are ignored.
    assert_true(c.resolve(ProbeOutcome.NotGlibc, 0, True).value() == 42)


def test_probe_cache_missing_symbols_is_not_glibc() raises:
    var c = ProbeCache()
    assert_false(c.resolve(ProbeOutcome.Confirmed, 9, False).__bool__())
    assert_true(c.kind == ProbeCacheKind.NotGlibc)


def test_macos_first_relief_admitted_then_in_flight_blocks() raises:
    var m = MacosHeapTrim()
    var f = TrimFlags()
    assert_true(m.maybe_trim_heap(f, "", T0))
    assert_true(m.is_busy())
    assert_false(m.maybe_trim_heap(f, "", T0 + 1))
    m.finish_relief(False, True, T0 + 2)
    assert_false(m.is_busy())


def test_macos_cooldown_after_completed_relief() raises:
    var m = MacosHeapTrim()
    var f = TrimFlags()
    assert_true(m.maybe_trim_heap(f, "", T0))
    m.finish_relief(False, True, T0)
    # Quiet window (last_active None counts as elapsed) but inside the 30 s cooldown: skipped.
    assert_false(m.maybe_trim_heap(f, "", T0 + 1))
    assert_true(m.maybe_trim_heap(f, "", T0 + TRIM_MIN_GAP_NS))


def test_macos_quiet_window_blocks_idle_relief() raises:
    var m = MacosHeapTrim()
    var f = TrimFlags()
    m.note_active_frame(T0)
    assert_false(m.maybe_trim_heap(f, "", T0 + 1))
    assert_true(m.maybe_trim_heap(f, "", T0 + MACOS_QUIET_MIN_GAP_NS))


def test_macos_disabled_flag_and_env_skip() raises:
    var m = MacosHeapTrim()
    var off = TrimFlags()
    off.trim_enabled = False
    assert_false(m.maybe_trim_heap(off, "", T0))
    var on = TrimFlags()
    assert_false(m.maybe_trim_heap(on, "off", T0))
    assert_false(m.maybe_trim_heap(on, "0", T0))
    assert_true(m.maybe_trim_heap(on, "", T0))


def test_macos_post_compile_is_one_shot() raises:
    var m = MacosHeapTrim()
    var f = TrimFlags()
    assert_true(m.maybe_trim_heap_post_compile(f, "", T0))
    assert_false(m.maybe_trim_heap_post_compile(f, "", T0))
    m.finish_relief(True, True, T0)
    assert_false(m.maybe_trim_heap_post_compile(f, "", T0))


def test_macos_post_compile_failed_spawn_can_retry() raises:
    var m = MacosHeapTrim()
    var f = TrimFlags()
    assert_true(m.maybe_trim_heap_post_compile(f, "", T0))
    m.finish_relief(True, False, T0)
    assert_true(m.maybe_trim_heap_post_compile(f, "", T0))


def test_macos_relief_ffi_and_counters() raises:
    _ = malloc_zone_pressure_relief_ffi()
    var m = MacosHeapTrim()
    m.run_pressure_relief()
    m.run_pressure_relief()
    assert_equal(m.relief_calls, 2)


def test_macos_reset_cooldown_only_when_idle() raises:
    var m = MacosHeapTrim()
    var f = TrimFlags()
    assert_true(m.maybe_trim_heap(f, "", T0))
    m.reset_cooldown_for_test()
    assert_true(m.coord.trim.running)
    m.finish_relief(False, True, T0)
    m.reset_cooldown_for_test()
    assert_false(m.coord.trim.last_done.__bool__())


def test_glibc_idle_trim_needs_trim_fn() raises:
    var g = GlibcHeapTrim()
    var f = TrimFlags()
    assert_false(g.maybe_trim_heap(f, False, T0))
    assert_true(g.maybe_trim_heap(f, True, T0))
    assert_false(g.maybe_trim_heap(f, True, T0 + 1))
    g.finish_trim(T0 + 2)
    g.record_trim(5)
    assert_equal(g.trim_calls, 1)
    assert_equal(g.last_trim_nanos, 5)
    assert_false(g.maybe_trim_heap(f, True, T0 + 3))
    assert_true(g.maybe_trim_heap(f, True, T0 + 2 + TRIM_MIN_GAP_NS))


def test_glibc_post_compile_one_shot() raises:
    var g = GlibcHeapTrim()
    var f = TrimFlags()
    assert_true(g.maybe_trim_heap_post_compile(f))
    assert_false(g.maybe_trim_heap_post_compile(f))
    g.finish_post_compile(True)
    assert_false(g.maybe_trim_heap_post_compile(f))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
