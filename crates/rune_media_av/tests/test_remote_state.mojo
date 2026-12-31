# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 154.14 port tests for the CancelSignal part of remote/state.mojo. Upstream state.rs has no
# #[test] functions; these cover the Rust CancelSignal semantics with rune_thread Mutex/Condvar.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.time import perf_counter_ns

from rune_media_av.remote.state import CancelSignal
from rune_thread.job import spawn_job
from rune_thread.thread import addr_of


def test_wait_timeout_elapses_when_uncancelled() raises:
    var sig = CancelSignal()
    var t0 = Int(perf_counter_ns())
    assert_true(sig.wait_timeout(5_000_000))
    assert_true(Int(perf_counter_ns()) - t0 >= 5_000_000)


def test_zero_duration_wait_reports_state() raises:
    var sig = CancelSignal()
    assert_true(sig.wait_timeout(0))
    sig.cancel()
    assert_false(sig.wait_timeout(0))


def test_cancel_before_wait_returns_false() raises:
    var sig = CancelSignal()
    sig.cancel()
    assert_true(sig.is_cancelled())
    assert_false(sig.wait_timeout(1_000_000_000))


def test_reset_clears_cancel() raises:
    var sig = CancelSignal()
    sig.cancel()
    sig.reset()
    assert_false(sig.is_cancelled())
    assert_true(sig.wait_timeout(1_000_000))


def test_cancel_wakes_waiter_thread() raises:
    var sig = CancelSignal()
    var sig_addr = addr_of(Pointer(to=sig))

    def waiter() raises {var sig_addr} -> Int:
        var p = Pointer[CancelSignal, MutUntrackedOrigin](unsafe_from_address=sig_addr)
        # 10 s budget: returns False only if the cancel wakes it, which keeps the test fast.
        if p[].wait_timeout(10_000_000_000):
            return 0
        return 1

    var h = spawn_job(waiter)
    # Wait for the waiter to block, then cancel. Epoch semantics cover a cancel that lands first.
    var t0 = Int(perf_counter_ns())
    while Int(perf_counter_ns()) - t0 < 20_000_000:
        pass
    sig.cancel()
    var r = h^.join()
    assert_true(r.ok)
    assert_equal(r.value, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
