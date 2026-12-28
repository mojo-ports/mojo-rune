# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/headless.rs (tests)
# and crates/rune-core/src/hosted_surface.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED: platform check (upstream headless/hosted_surface tests are host-OS independent, but the
# Done-when platform check needs the macOS build of the workspace; run it with the 57.3 platform pass).
from std.testing import assert_true, assert_equal, assert_raises, TestSuite
from rune_core.headless import HeadlessState
from rune_core.hosted_surface import NativeSurfaceIdSource, U64_MAX


def test_thread_local_override_isolates_and_restores() raises:
    var h = HeadlessState()
    var prev = h.swap_headless_for_thread(Optional[Bool](False))
    assert_true(not h.is_headless())
    var mid = h.swap_headless_for_thread(Optional[Bool](True))
    assert_true(mid.value() == False)
    assert_true(h.is_headless())
    h.set_headless_for_thread(prev)


def test_scoped_active_counter_tracks_nested_entries() raises:
    var h = HeadlessState()
    h.enter_scoped_headless()
    assert_true(h.any_scoped_headless_active())
    h.enter_scoped_headless()
    assert_true(h.any_scoped_headless_active())
    h.exit_scoped_headless()
    assert_true(h.any_scoped_headless_active())
    h.exit_scoped_headless()


def test_native_surface_id_exhaustion() raises:
    var src = NativeSurfaceIdSource(U64_MAX - 1)
    assert_equal(src.next().get(), U64_MAX - 1)
    assert_equal(src.counter, U64_MAX)
    for _ in range(2):
        with assert_raises():
            _ = src.next()
        assert_equal(src.counter, U64_MAX)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
