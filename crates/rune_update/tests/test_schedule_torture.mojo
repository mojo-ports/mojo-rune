# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/tests/schedule_torture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: both upstream tests.
#   - schedule_exact_boundary_invariants_is1_to_is4
#   - schedule_1000_seeded_30_day_virtual_clock_storms
#
# Deviations:
#   - Instant and Duration are Int nanoseconds (rune_core.pacing_time), as in schedule.mojo.
#   - BuildChannel is not ported (model.rs is step 148.1). Dev is is_dev=True and the other four
#     channels are is_dev=False, which is the only split ready_refresh_interval uses.
#   - SplitMix64 is copied here (tests/rng.rs is not ported yet). Its fuzz_seed and fuzz_iters
#     environment overrides are dropped: the seed is fixed at 0x5255_4e45_0002_b102 and the
#     storm count is 1000.
#   - Virtual base instant is a fixed nonzero value, not rune_core::time::now().
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_core.pacing_time import from_secs
from rune_update.schedule import (
    ACTIVE_GRACE,
    AUTO_ACTIVE,
    AUTO_DEFERRED,
    AUTO_READY_COOLDOWN,
    AutoCheckState,
    BACKOFF_FIRST,
    BACKOFF_SECOND,
    EFFECT_CHECK_NOW,
    EFFECT_NONE,
    READY_REFRESH_DEV,
    READY_REFRESH_RELEASE,
    StageBackoff,
    entered_ready_event,
    focus_event,
    left_ready_event,
    ready_refresh_interval,
    tick_event,
)


comptime BASE_INSTANT = 1_000_000_000_000


struct SplitMix64(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next_u64(mut self) -> UInt64:
        self.state = self.state + UInt64(0x9E37_79B9_7F4A_7C15)
        var z = self.state
        z = (z ^ (z >> 30)) * UInt64(0xBF58_476D_1CE4_E5B9)
        z = (z ^ (z >> 27)) * UInt64(0x94D0_49BB_1331_11EB)
        return z ^ (z >> 31)

    def next_usize(mut self, bound: Int) -> Int:
        return Int(self.next_u64() % UInt64(bound))

    def next_bool(mut self) -> Bool:
        return (self.next_u64() & 1) != 0


def instant_at(secs: Int) -> Int:
    """`base + Duration::from_secs(secs)` for the fixed virtual base."""
    return BASE_INSTANT + from_secs(secs)


def opt_str_is(value: Optional[String], expected: String) -> Bool:
    return Bool(value) and value.value() == expected


def opt_int_is(value: Optional[Int], expected: Int) -> Bool:
    return Bool(value) and value.value() == expected


def test_schedule_exact_boundary_invariants_is1_to_is4() raises:
    # I-S1: channel cooldown durations.
    assert_equal(ready_refresh_interval(True), READY_REFRESH_DEV)
    assert_equal(ready_refresh_interval(False), READY_REFRESH_RELEASE)
    assert_equal(READY_REFRESH_DEV, from_secs(6 * 3600))
    assert_equal(READY_REFRESH_RELEASE, from_secs(3600))
    assert_equal(ACTIVE_GRACE, from_secs(1800))

    # Exact 6 h boundary on dev.
    var st = AutoCheckState()
    assert_equal(st.step(entered_ready_event(instant_at(100))), EFFECT_NONE)
    assert_equal(
        st.step(tick_event(instant_at(100 + 6 * 3600 - 1), READY_REFRESH_DEV)), EFFECT_NONE
    )
    assert_equal(
        st.step(tick_event(instant_at(100 + 6 * 3600), READY_REFRESH_DEV)), EFFECT_CHECK_NOW
    )
    # Re-armed for another full 6 h immediately.
    assert_equal(
        st.step(tick_event(instant_at(100 + 12 * 3600 - 1), READY_REFRESH_DEV)), EFFECT_NONE
    )

    # I-S2 and I-S3: exact 1800 s unfocused cutoff, then immediate refocus wake.
    var st2 = AutoCheckState()
    assert_false(st2.needs_focus_update(True))
    assert_true(st2.needs_focus_update(False))
    assert_equal(st2.step(focus_event(False, instant_at(10))), EFFECT_NONE)
    assert_false(st2.needs_focus_update(False))
    assert_true(st2.needs_focus_update(True))
    # 1799 s unfocused: still active, so CheckNow.
    assert_equal(
        st2.step(tick_event(instant_at(10 + 1799), READY_REFRESH_RELEASE)), EFFECT_CHECK_NOW
    )
    # 1800 s unfocused: defers until focus.
    assert_equal(
        st2.step(tick_event(instant_at(10 + 1800), READY_REFRESH_RELEASE)), EFFECT_NONE
    )
    assert_equal(st2.kind, AUTO_DEFERRED)
    assert_false(st2.needs_focus_update(False))
    assert_true(st2.needs_focus_update(True))
    # Refocus wakes immediately.
    assert_equal(st2.step(focus_event(True, instant_at(5000))), EFFECT_CHECK_NOW)
    assert_equal(st2.kind, AUTO_ACTIVE)
    assert_true(st2.focus.focused)

    # I-S4: StageBackoff 1 h -> 4 h -> stop ladder, version isolation, manual reset.
    var bo = StageBackoff()
    assert_false(Bool(bo.blocks("2.0.0", instant_at(0))))
    bo.record_failure("2.0.0", "disk full", instant_at(1000))
    assert_equal(bo.failures, 1)
    assert_true(opt_int_is(bo.retry_at_opt(), instant_at(1000) + BACKOFF_FIRST))
    assert_true(opt_str_is(bo.blocks("2.0.0", instant_at(1000 + 3599)), "disk full"))
    assert_false(Bool(bo.blocks("2.0.0", instant_at(1000 + 3600))))
    assert_false(Bool(bo.blocks("2.0.1", instant_at(1000 + 10))))  # version isolation

    bo.record_failure("2.0.0", "sha mismatch", instant_at(5000))
    assert_equal(bo.failures, 2)
    assert_true(opt_int_is(bo.retry_at_opt(), instant_at(5000) + BACKOFF_SECOND))
    assert_true(opt_str_is(bo.blocks("2.0.0", instant_at(5000 + 4 * 3600 - 1)), "sha mismatch"))
    assert_false(Bool(bo.blocks("2.0.0", instant_at(5000 + 4 * 3600))))

    bo.record_failure("2.0.0", "perm", instant_at(20000))
    assert_equal(bo.failures, 3)
    assert_false(Bool(bo.retry_at_opt()))
    # Saturated indefinitely, even 30 days later.
    assert_true(opt_str_is(bo.blocks("2.0.0", instant_at(20000 + 30 * 86400)), "perm"))

    # A newer version resets the ladder to 1.
    bo.record_failure("2.0.1", "net", instant_at(30000))
    assert_equal(bo.failures, 1)
    assert_true(opt_str_is(bo.failed_version(), "2.0.1"))
    assert_false(Bool(bo.blocks("2.0.0", instant_at(30001))))
    assert_true(opt_str_is(bo.blocks("2.0.1", instant_at(30001)), "net"))

    # Manual reset clears immediately.
    bo.reset()
    assert_equal(bo.failures, 0)
    assert_false(Bool(bo.blocks("2.0.1", instant_at(30002))))


def test_schedule_1000_seeded_30_day_virtual_clock_storms() raises:
    comptime SEED: UInt64 = 0x5255_4E45_0002_B102
    comptime ITERS = 1000
    comptime THIRTY_DAYS_SECS = 30 * 24 * 60 * 60
    var rng = SplitMix64(SEED)

    for _ in range(ITERS):
        var channel = rng.next_usize(4)
        var is_dev = channel == 0
        var ready_refresh = ready_refresh_interval(is_dev)
        var ready_refresh_secs = ready_refresh // 1_000_000_000
        var st = AutoCheckState()
        var bo = StageBackoff()
        var elapsed: Int = 0

        # Shadow reference state, checked at every transition.
        var shadow_focused = True
        var shadow_unfocused = False
        var shadow_unfocused_since: Int = 0
        var shadow_ready = False
        var shadow_ready_at: Int = 0
        var shadow_deferred = False

        while elapsed < THIRTY_DAYS_SECS:
            var pick = rng.next_usize(5)
            var step: Int
            if pick == 0:
                step = 1 + Int(rng.next_u64() % 60)
            elif pick == 1:
                step = 60 + Int(rng.next_u64() % 1800)
            elif pick == 2:
                step = 1800
            elif pick == 3:
                step = 3600
            else:
                step = 60 + Int(rng.next_u64() % (3 * 3600))
            elapsed = elapsed + step
            var now = instant_at(elapsed)

            # needs_focus_update soundness: when it returns False, a FocusChanged must not
            # change the state or emit CheckNow.
            for probe_index in range(2):
                var probe_focus = probe_index == 1
                if not st.needs_focus_update(probe_focus):
                    var copy = st
                    var eff = copy.step(focus_event(probe_focus, now))
                    assert_true(copy.same(st))
                    assert_equal(eff, EFFECT_NONE)

            var action = rng.next_usize(6)
            if action <= 2:
                # Tick
                var eff = st.step(tick_event(now, ready_refresh))
                var inactive = False
                if not shadow_focused and shadow_unfocused:
                    inactive = elapsed - shadow_unfocused_since >= 1800
                var expected: Int
                if shadow_deferred:
                    expected = EFFECT_NONE
                elif shadow_ready:
                    if elapsed - shadow_ready_at < ready_refresh_secs:
                        expected = EFFECT_NONE
                    elif inactive:
                        shadow_deferred = True
                        shadow_ready = False
                        expected = EFFECT_NONE
                    else:
                        shadow_ready_at = elapsed
                        expected = EFFECT_CHECK_NOW
                elif inactive:
                    shadow_deferred = True
                    expected = EFFECT_NONE
                else:
                    expected = EFFECT_CHECK_NOW
                assert_equal(eff, expected)
            elif action == 3:
                # FocusChanged
                var focused = rng.next_bool()
                var eff = st.step(focus_event(focused, now))
                var expected: Int
                if shadow_deferred and focused:
                    shadow_deferred = False
                    shadow_focused = True
                    shadow_unfocused = False
                    expected = EFFECT_CHECK_NOW
                else:
                    if focused:
                        shadow_focused = True
                        shadow_unfocused = False
                    elif shadow_focused:
                        shadow_focused = False
                        shadow_unfocused = True
                        shadow_unfocused_since = elapsed
                    expected = EFFECT_NONE
                assert_equal(eff, expected)
            elif action == 4:
                # EnteredReady
                var eff = st.step(entered_ready_event(now))
                assert_equal(eff, EFFECT_NONE)
                if shadow_deferred:
                    shadow_deferred = False
                    shadow_focused = False
                    shadow_unfocused = True
                    shadow_unfocused_since = elapsed
                shadow_ready = True
                shadow_ready_at = elapsed
            else:
                # LeftReady, plus StageBackoff exercise.
                var eff = st.step(left_ready_event())
                assert_equal(eff, EFFECT_NONE)
                shadow_ready = False

                var ver = "2.1.0" if rng.next_bool() else "2.2.0"
                var op = rng.next_usize(4)
                if op == 0:
                    bo.record_failure(ver, "fail", now)
                elif op == 1:
                    bo.reset()
                else:
                    var blocked = Bool(bo.blocks(ver, now))
                    if not opt_str_is(bo.failed_version(), ver):
                        assert_false(blocked)  # cross-version leak
                    elif bo.failures >= 3:
                        assert_true(blocked)  # saturated backoff must keep blocking


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
