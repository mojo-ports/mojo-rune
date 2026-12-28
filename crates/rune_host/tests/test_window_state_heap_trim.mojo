# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/heap_trim.rs
# Covers the pure cooldown, post-compile, coordinator and env-gate parts (heap_trim_tests.rs
# covers the allocator wrappers, which are deferred to 117.8).
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_host.window.state.heap_trim.mod import (
    TRIM_MIN_GAP_NS,
    MACOS_QUIET_MIN_GAP_NS,
    PostCompileTrim,
    TrimState,
    TrimEvent,
    TrimEffect,
    MacosCoordinatorState,
    quiet_window_elapsed,
    env_allows_trim,
    trim_enabled,
    step,
)
from rune_host.window.state.rest import REST_AFTER_NS

comptime T0: Int = 10_000_000_000


def test_first_rest_trims_immediately() raises:
    var s = TrimState()
    var eff = step(s, TrimEvent.rested(T0))
    assert_equal(len(eff), 1)
    assert_true(eff.items[0] == TrimEffect.Trim)
    assert_true(s.running)


def test_concurrent_rests_coalesce_into_the_in_flight_trim() raises:
    var s = TrimState()
    _ = step(s, TrimEvent.rested(T0))
    assert_equal(len(step(s, TrimEvent.rested(T0 + 1))), 0)


def test_rests_within_the_cooldown_skip_and_after_it_trim_once() raises:
    var s = TrimState()
    _ = step(s, TrimEvent.rested(T0))
    _ = step(s, TrimEvent.finished(T0 + 1))
    assert_equal(len(step(s, TrimEvent.rested(T0 + 2))), 0)
    assert_equal(len(step(s, TrimEvent.rested(T0 + 1 + TRIM_MIN_GAP_NS))), 1)


def test_finished_while_idle_is_silent() raises:
    var s = TrimState()
    assert_equal(len(step(s, TrimEvent.finished(T0))), 0)
    assert_false(s.running)


def test_post_compile_runs_once() raises:
    var p = PostCompileTrim()
    assert_true(p.try_start())
    assert_false(p.try_start())
    p.finish(False)
    assert_true(p.try_start())
    p.finish(True)
    assert_false(p.try_start())


def test_coordinator_skips_during_cooldown_without_setting_in_flight() raises:
    var c = MacosCoordinatorState()
    assert_true(c.try_admit(False, T0))
    assert_true(c.is_busy())
    c.finish(False, T0 + 1)
    assert_false(c.is_busy())
    assert_false(c.try_admit(False, T0 + 2))
    assert_false(c.in_flight)


def test_post_compile_shares_in_flight_but_not_the_cooldown() raises:
    var c = MacosCoordinatorState()
    assert_true(c.try_admit(True, T0))
    assert_false(c.try_admit(False, T0))
    c.finish(True, T0)
    assert_true(c.try_admit(False, T0))


def test_quiet_window() raises:
    assert_true(quiet_window_elapsed(T0, None, MACOS_QUIET_MIN_GAP_NS))
    assert_false(quiet_window_elapsed(T0, Optional[Int](T0 - 1), MACOS_QUIET_MIN_GAP_NS))
    assert_true(quiet_window_elapsed(T0 + REST_AFTER_NS, Optional[Int](T0), MACOS_QUIET_MIN_GAP_NS))


def test_env_values() raises:
    assert_true(env_allows_trim(None))
    assert_true(env_allows_trim(Optional[String]("")))
    assert_true(env_allows_trim(Optional[String]("1")))
    assert_false(env_allows_trim(Optional[String]("0")))
    assert_false(env_allows_trim(Optional[String](" OFF ")))
    assert_false(env_allows_trim(Optional[String]("No")))
    assert_false(trim_enabled(False, None))
    assert_true(trim_enabled(True, None))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
