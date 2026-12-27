# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/{display_link_tests,display_link_urgent_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: `ios_target_pacer_guards_invalid_and_large_targets` (iOS module is out of scope for Mojo 1.3).
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.machine import Effects
from rune_core.pacing_time import DURATION_MAX
from rune_present.drain import *
from rune_present.display_link import *
from rune_present.link_machine import *

comptime P60: Int = 1_000_000_000 // 60
comptime P120: Int = 1_000_000_000 // 120
comptime ORIGIN: Int = 1_000_000_000_000


def ms(n: Int) -> Int:
    return n * 1_000_000


def seeded_core(period: Int, fixed_refresh: Bool, seen: Int, target: Int, stop: Bool) raises -> DisplayLinkCore:
    var core = DisplayLinkCore(period)
    core.set_fixed_refresh(fixed_refresh)
    _ = core.start()
    assert_true(core.claim(Optional[Int](target), seen) == Opportunity.Tick(target))
    core.presented(seen + ms(1))
    if stop:
        _ = core.stop()
        _ = core.start()
    return core^


def assert_cs(r: ClaimSkip, o: Opportunity, skip: Optional[PacingSkip]) raises:
    assert_true(r.opportunity == o)
    assert_equal(Bool(r.skip), Bool(skip))
    if skip:
        assert_true(r.skip.value() == skip.value())


def no_skip() -> Optional[PacingSkip]:
    return Optional[PacingSkip]()


def test_fixed_refresh_defers_rested_wake_near_anchored_vsync_after_stop() raises:
    var seen = ORIGIN + ms(10)
    var t0 = seen + ms(13)
    var core = seeded_core(P60, True, seen, t0, True)
    var vsync = t0 + P60 * 78
    var wake = vsync - 1_450_000
    assert_cs(core.claim_with_skip(Optional[Int](), False, wake), Opportunity.Wait(), no_skip())
    var next_target = vsync + P60
    assert_true(core.claim(Optional[Int](next_target), vsync + ms(3)) == Opportunity.Tick(next_target))
    var stale_core = seeded_core(P60, True, seen, t0, True)
    var stale_target = vsync - P60
    assert_cs(
        stale_core.claim_with_skip(Optional[Int](stale_target), True, wake),
        Opportunity.Wait(),
        Optional[PacingSkip](PacingSkip.Stale),
    )


def test_fixed_refresh_defers_when_anchor_is_ahead_of_now_and_preserves_reason() raises:
    var origin = ORIGIN
    var core = DisplayLinkCore(P60)
    core.set_fixed_refresh(True)
    _ = core.start()
    assert_cs(core.claim_with_skip(Optional[Int](), False, origin), Opportunity.Now(), no_skip())
    var wake = origin + ms(5)
    var near_target = wake + ms(2)
    assert_cs(
        core.claim_with_skip(Optional[Int](near_target), False, wake),
        Opportunity.Wait(),
        Optional[PacingSkip](PacingSkip.TargetGap),
    )
    var wake_far = origin + ms(6)
    var far_target = wake_far + ms(5)
    assert_cs(core.claim_with_skip(Optional[Int](far_target), False, wake_far), Opportunity.Now(), no_skip())
    core.vsync_anchor = OptPair.some(wake + P60 + ms(2), wake)
    assert_true(core._near_vsync(wake))
    core.vsync_anchor = OptPair.some(wake + P60, wake)
    assert_false(core._near_vsync(wake))
    core.vsync_anchor = OptPair.some(wake, wake)
    assert_false(core._near_vsync(wake))


def test_rested_wake_guard_boundary_at_quarter_period_for_60hz_and_120hz() raises:
    var periods: List[Int] = [P60, P120]
    for i in range(2):
        var period = periods[i]
        var seen = ORIGIN + ms(10)
        var t0 = seen + period - ms(3)
        var vsync = t0 + period * 78
        var at_boundary = seeded_core(period, True, seen, t0, True)
        assert_true(at_boundary.claim(Optional[Int](), vsync - period // 4) == Opportunity.Now())
        var inside = seeded_core(period, True, seen, t0, True)
        assert_true(inside.claim(Optional[Int](), vsync - period // 4 + 1000) == Opportunity.Wait())


def test_unanchored_core_and_urgent_rested_wake_claim_now() raises:
    var origin = ORIGIN
    var fresh = DisplayLinkCore(P60)
    fresh.set_fixed_refresh(True)
    _ = fresh.start()
    assert_true(fresh.claim(Optional[Int](), origin) == Opportunity.Now())
    var seen = origin + ms(10)
    var t0 = seen + ms(13)
    var vsync = t0 + P60 * 78
    var wake = vsync - 1_450_000
    var core = seeded_core(P60, True, seen, t0, True)
    core.admit_once()
    assert_true(core.is_urgent())
    assert_true(core.claim(Optional[Int](), wake) == Opportunity.Now())
    assert_false(core.is_urgent())


def test_variable_refresh_clears_anchor_on_stop_coast_immediate_and_expired_coast() raises:
    var origin = ORIGIN
    var seen = origin + ms(10)
    var t0 = seen + ms(13)
    var vsync = t0 + P60 * 78
    var wake = vsync - 1_450_000
    var after_stop = seeded_core(P60, False, seen, t0, True)
    assert_true(after_stop.claim(Optional[Int](), wake) == Opportunity.Now())
    var after_coast_imm = seeded_core(P60, False, seen, t0, False)
    _ = after_coast_imm.coast_immediate()
    _ = after_coast_imm.start()
    assert_true(after_coast_imm.claim(Optional[Int](), wake) == Opportunity.Now())
    var after_expired = seeded_core(P60, False, seen, t0, False)
    _ = after_expired.coast()
    _ = after_expired.stop_if_expired(True)
    assert_true(after_expired.state() == LinkState.Stopped())
    _ = after_expired.start()
    assert_true(after_expired.claim(Optional[Int](), wake) == Opportunity.Now())
    var fixed_coast_imm = seeded_core(P60, True, seen, t0, False)
    _ = fixed_coast_imm.coast_immediate()
    _ = fixed_coast_imm.start()
    assert_true(fixed_coast_imm.claim(Optional[Int](), wake) == Opportunity.Wait())
    var active_vrr = seeded_core(P60, False, seen, t0, False)
    assert_true(active_vrr.claim(Optional[Int](), wake) == Opportunity.Wait())
    var switched = seeded_core(P60, True, seen, t0, False)
    _ = switched.stop()
    switched.set_fixed_refresh(False)
    _ = switched.start()
    assert_true(switched.claim(Optional[Int](), wake) == Opportunity.Now())


def test_fixed_refresh_anchor_expires_strictly_past_ten_seconds() raises:
    var period = ms(20)
    var seen = ORIGIN + ms(10)
    var target = seen + ms(2)
    var at_limit = seeded_core(period, True, seen, target, True)
    assert_true(at_limit.claim(Optional[Int](), seen + 10_000_000_000) == Opportunity.Wait())
    var past_limit = seeded_core(period, True, seen, target, True)
    assert_true(past_limit.claim(Optional[Int](), seen + 10_000_000_000 + 1) == Opportunity.Now())


def test_anchor_clears_on_period_change_over_1ms_and_reset_display_drain() raises:
    var seen = ORIGIN + ms(10)
    var t0 = seen + ms(13)
    var vsync = t0 + P60 * 10
    var wake = vsync - 1_450_000
    var small_shift = seeded_core(P60, True, seen, t0, True)
    small_shift.set_period(16_683_333)
    assert_true(small_shift.vsync_anchor.has)
    var large_shift = seeded_core(P60, True, seen, t0, True)
    large_shift.set_period(P60 + 1_001_000)
    assert_false(large_shift.vsync_anchor.has)
    assert_true(large_shift.claim(Optional[Int](), wake) == Opportunity.Now())
    var reset = seeded_core(P60, True, seen, t0, True)
    reset.reset_display_drain()
    assert_false(reset.vsync_anchor.has)
    assert_true(reset.claim(Optional[Int](), wake) == Opportunity.Now())


def test_unclaim_restores_previous_vsync_anchor() raises:
    var seen = ORIGIN + ms(10)
    var t0 = seen + ms(13)
    var core = DisplayLinkCore(P60)
    core.set_fixed_refresh(True)
    _ = core.start()
    var cr = core.claim_with_rollback(Optional[Int](t0), seen)
    assert_true(cr.opportunity == Opportunity.Tick(t0))
    assert_true(core.vsync_anchor.has and core.vsync_anchor.a == t0 and core.vsync_anchor.b == seen)
    core.unclaim(cr.rollback)
    assert_false(core.vsync_anchor.has)
    var wake = t0 + P60 * 10 - 1_450_000
    assert_true(core.claim(Optional[Int](), wake) == Opportunity.Now())
    var shifted = seeded_core(P60, True, seen, t0, False)
    var seen2 = seen + P60 * 2
    var t1 = t0 + P60 * 2 + P60 // 2
    var cr2 = shifted.claim_with_rollback(Optional[Int](t1), seen2)
    assert_true(cr2.opportunity == Opportunity.Tick(t1))
    assert_true(shifted.vsync_anchor.has and shifted.vsync_anchor.a == t1 and shifted.vsync_anchor.b == seen2)
    shifted.unclaim(cr2.rollback)
    assert_true(shifted.vsync_anchor.has and shifted.vsync_anchor.a == t0 and shifted.vsync_anchor.b == seen)
    _ = shifted.stop()
    _ = shifted.start()
    assert_true(shifted.claim(Optional[Int](), wake) == Opportunity.Wait())


# ---- display_link_urgent_tests.rs ----


def test_urgent_state_machine_coalesces_requests_and_consumes_once() raises:
    var state = UrgentAdmission.Idle
    assert_true(len(step_urgent(state, UrgentEvent.Consume)) == 0)
    assert_true(state == UrgentAdmission.Idle)
    assert_true(len(step_urgent(state, UrgentEvent.Request)) == 0)
    assert_true(state == UrgentAdmission.Armed)
    assert_true(len(step_urgent(state, UrgentEvent.Request)) == 0)
    assert_true(state == UrgentAdmission.Armed)
    var e = step_urgent(state, UrgentEvent.Consume)
    assert_true(len(e) == 1 and e.items[0] == UrgentEffect.AdmitOnce)
    assert_true(state == UrgentAdmission.Idle)
    assert_true(len(step_urgent(state, UrgentEvent.Consume)) == 0)
    assert_true(state == UrgentAdmission.Idle)


def test_urgent_admission_bypasses_wait_once_advances_target_and_resumes_pacing() raises:
    var t0 = ORIGIN
    var period = ms(16)
    var core = DisplayLinkCore(period)
    _ = core.start()
    assert_true(core.claim(Optional[Int](t0 + ms(16)), t0) == Opportunity.Tick(t0 + ms(16)))
    core.presented(t0 + ms(1))
    assert_true(core.claim(Optional[Int](), t0 + ms(3)) == Opportunity.Wait())
    core.admit_once()
    core.admit_once()
    core.admit_once()
    assert_true(core.is_urgent())
    var opp = core.claim(Optional[Int](), t0 + ms(4))
    assert_true(opp == Opportunity.UrgentNow())
    var tgt = opportunity_target(opp)
    assert_true(tgt.draws and not tgt.has_tick)
    assert_true(opp.urgent_admitted())
    assert_false(core.is_urgent())
    core.presented(t0 + ms(5))
    assert_true(core.claim(Optional[Int](), t0 + ms(6)) == Opportunity.Wait())
    assert_true(core.claim(Optional[Int](t0 + ms(24)), t0 + ms(7)) == Opportunity.Wait())
    var nxt = core.claim(Optional[Int](t0 + ms(32)), t0 + ms(16))
    assert_true(nxt == Opportunity.Tick(t0 + ms(32)))
    assert_false(nxt.urgent_admitted())


def test_urgent_admission_bypasses_wait_while_coasting_without_rearming_on_failed_acquire() raises:
    var t0 = ORIGIN
    var core = DisplayLinkCore(P120)
    _ = core.start()
    assert_true(core.claim(Optional[Int](), t0) == Opportunity.Now())
    core.presented(t0 + ms(1))
    _ = core.coast()
    match core.state():
        case LinkState.Coasting(_):
            pass
        case _:
            assert_true(False)
    core.admit_once()
    assert_false(core.defers_start(t0 + ms(3)))
    _ = core.start()
    assert_true(core.claim(Optional[Int](), t0 + ms(3)) == Opportunity.UrgentNow())
    assert_false(core.is_urgent())
    assert_true(core.claim(Optional[Int](), t0 + ms(4)) == Opportunity.Wait())
    core.admit_once()
    assert_true(core.is_urgent())
    _ = core.stop()
    assert_false(core.is_urgent())


def test_fresh_tick_or_rested_surface_consumes_urgent_without_leaking_to_later_frame() raises:
    var t0 = ORIGIN
    var period = ms(16)
    var rested_core = DisplayLinkCore(period)
    _ = rested_core.start()
    rested_core.admit_once()
    var first = rested_core.claim(Optional[Int](), t0)
    assert_true(first == Opportunity.Now())
    assert_false(first.urgent_admitted())
    assert_false(rested_core.is_urgent())
    rested_core.presented(t0 + ms(1))
    assert_true(rested_core.claim(Optional[Int](), t0 + ms(3)) == Opportunity.Wait())
    var tick_core = DisplayLinkCore(period)
    _ = tick_core.start()
    assert_true(tick_core.claim(Optional[Int](t0 + ms(16)), t0) == Opportunity.Tick(t0 + ms(16)))
    tick_core.presented(t0 + ms(1))
    tick_core.admit_once()
    var on_tick = tick_core.claim(Optional[Int](t0 + ms(32)), t0 + ms(16))
    assert_true(on_tick == Opportunity.Tick(t0 + ms(32)))
    assert_false(on_tick.urgent_admitted())
    assert_false(tick_core.is_urgent())
    tick_core.presented(t0 + ms(17))
    assert_true(tick_core.claim(Optional[Int](), t0 + ms(19)) == Opportunity.Wait())


def test_urgent_admission_bypasses_ambient_and_low_power_caps_once_then_returns_to_cap() raises:
    var t0 = ORIGIN
    var core = DisplayLinkCore(P120)
    core.set_capped(True)
    core.set_ambient_period(Optional[Int](1_000_000_000 // 30))
    _ = core.start()
    assert_true(core.claim(Optional[Int](t0 + P120), t0) == Opportunity.Tick(t0 + P120))
    core.presented(t0 + ms(1))
    var t1 = t0 + P120
    assert_true(core.claim(Optional[Int](t1 + P120), t1) == Opportunity.Wait())
    var t_urgent = t0 + ms(10)
    core.admit_once()
    assert_true(core.claim(Optional[Int](), t_urgent) == Opportunity.UrgentNow())
    core.presented(t_urgent + ms(1))
    var t2 = t0 + P120 * 2
    assert_true(core.claim(Optional[Int](t2 + P120), t2) == Opportunity.Wait())


def test_display_link_normalizes_zero_and_handles_max_period() raises:
    var t0 = ORIGIN
    var zero = DisplayLinkCore(0)
    assert_equal(zero.hw_period(), LOW_POWER_FRAME)
    assert_equal(zero.frame_period(), LOW_POWER_FRAME)
    var hz = zero.refresh_hz()
    assert_true(hz == hz and hz < 1e30)
    var mx = DisplayLinkCore(DURATION_MAX)
    assert_equal(mx.tick_after(t0), t0)
    var t1 = t0 + ms(16)
    var t2 = t0 + ms(32)
    _ = mx.start()
    assert_true(mx.claim(Optional[Int](t1), t0) == Opportunity.Tick(t1))
    mx.presented(t0 + ms(1))
    assert_cs(
        mx.claim_with_skip(Optional[Int](t2), False, t1), Opportunity.Wait(), Optional[PacingSkip](PacingSkip.TargetGap)
    )
    assert_false(mx.defers_start(t1))
    assert_false(rested(Optional[Int](t0), Optional[Int](t0), t1, DURATION_MAX))
    assert_true(tick_is_fresh(ms(1), DURATION_MAX // 2, DURATION_MAX, True))
    assert_false(tick_is_fresh(DURATION_MAX, DURATION_MAX, DURATION_MAX, True))
    for seq in range(1, FLOOR_LOWER_CONFIRM_FRAMES + 1):
        mx.note_submitted(UInt64(seq), t1, ms(1))
        mx.note_presented_drawable(UInt64(seq), Optional[Int](t2))
    assert_true(mx.drain().phase() == drain_phase_default())
    assert_true(Bool(mx.drain().min_seen_lag()) and mx.drain().min_seen_lag().value() == ms(16))
    var drain = PresentDrain()
    assert_true(drain.on_tick_opportunity(Optional[Int](t0), t1, DURATION_MAX, False, False) == TickDecision.Draw)
    assert_true(drain.on_tick_opportunity(Optional[Int](t0), t1, DURATION_MAX // 6, False, False) == TickDecision.Draw)


def test_promotion_watchdog_triggers_on_degraded_actual_cadence_even_when_nominal_duration_is_120hz() raises:
    var nominal_120 = 1_000_000_000 // 120
    var core = DisplayLinkCore(nominal_120)
    _ = core.start()
    core.set_focused(True)
    var now_inst = ORIGIN
    assert_true(core.hw_period() < PROMOTION_WATCHDOG_HEALTHY_PERIOD_NS)
    var wd = PromotionWatchdog.Idle()
    var now_ns = 1_000_000_000
    var p60_ns = 16_666_667
    for _ in range(1, PROMOTION_WATCHDOG_DEGRADED_TICKS):
        var ev = PromotionWatchdogEvent.Tick(
            WatchdogTick(
                p60_ns, now_ns, core.state(), core.focused(), core.capped(), core.thermal(),
                Bool(core.cap_period_at(now_inst)), Optional[Float64](120.0),
            )
        )
        assert_true(step_promotion_watchdog(wd, ev) == PromotionWatchdogEffect.NoAction)
        now_ns += p60_ns
    var ev2 = PromotionWatchdogEvent.Tick(
        WatchdogTick(
            p60_ns, now_ns, core.state(), core.focused(), core.capped(), core.thermal(),
            Bool(core.cap_period_at(now_inst)), Optional[Float64](120.0),
        )
    )
    assert_true(step_promotion_watchdog(wd, ev2) == PromotionWatchdogEffect.RebuildLink)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
