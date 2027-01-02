# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The panic half of tracked_id_is_u64_and_crosses_u32_max_without_panicking (the u32 boundary half
# is in test_tracked.mojo). Rust catches the exhaustion panic with catch_unwind; this port aborts,
# so the call runs in a forked child through rune_thread.isolate.run_isolated.
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.tracked.slab import SlabState
from rune_thread.isolate import run_isolated


def exhaust_then_alloc(ctx: Int) raises:
    var slab = SlabState()
    slab.next_id = UInt64.max
    _ = slab.alloc_id()


def test_id_exhaustion_panics_instead_of_wrapping() raises:
    # Upstream: `catch_unwind(|| alloc_id_from(&exhausted)).is_err()`.
    var out = run_isolated[exhaust_then_alloc](0)
    assert_true(out.panicked(), "u64::MAX exhaustion must not wrap silently")
    assert_true(out.message_contains("Tracked cell id space exhausted"))


def test_id_exhaustion_leaves_counter_unchanged() raises:
    # Upstream: `exhausted.load() == u64::MAX` after the panic. alloc_id checks before it writes;
    # the largest id is still handed out, leaving the counter at u64::MAX.
    var slab = SlabState()
    slab.next_id = UInt64.max - 1
    assert_equal(slab.alloc_id(), UInt64.max - 1)
    assert_equal(slab.next_id, UInt64.max)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
