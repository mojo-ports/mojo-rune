# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/{compositor_clock_tests,display_link/machine_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.machine import Effects
from rune_core.pacing_time import from_millis
from rune_present.frame_cap import *
from rune_present.link_machine import *
from rune_present.compositor_clock import *

comptime P60: Int = 1_000_000_000 // 60
comptime T0: Int = 1_000_000_000


def test_rested_wake_draws_immediately_then_enters_one_per_tick_active_pacing() raises:
    var t0 = T0
    var period = P60
    var pacer = CompositorPacer(Optional[Float64](60.0))
    assert_true(pacer.state() == CompositorPacerState.Idle)
    assert_true(pacer.defers_start(t0))
    var adm = pacer.claim(10, False, t0).admission.copy()
    assert_true(adm == CompositorAdmission.RestedNow())
    assert_true(adm.admitted())
    assert_true(pacer.state() == CompositorPacerState.Active)
    assert_true(pacer.evaluate_flip_guard(Optional[Int](10), t0) == FlipSequentialDecision.PRESERVING())
    pacer.note_presented(Optional[Int](10), t0 + from_millis(2))
    var dup = pacer.claim(10, False, t0 + from_millis(4)).admission.copy()
    assert_true(dup == CompositorAdmission.Wait(CompositorSkip.SameTick))
    assert_false(dup.admitted())
    var t1 = t0 + period
    var nxt = pacer.claim(11, True, t1).admission.copy()
    assert_true(nxt == CompositorAdmission.Tick(11))
    assert_true(pacer.evaluate_flip_guard(Optional[Int](11), t1) == FlipSequentialDecision.PRESERVING())
    pacer.note_presented(Optional[Int](11), t1 + from_millis(2))
    pacer.coast_immediate()
    assert_true(pacer.state() == CompositorPacerState.Idle)
    var t_rested = t1 + from_millis(50)
    var rested = pacer.claim(11, False, t_rested).admission.copy()
    assert_true(rested == CompositorAdmission.RestedNow())
    assert_true(pacer.evaluate_flip_guard(Optional[Int](11), t_rested) == FlipSequentialDecision.PRESERVING())


def test_urgent_mid_vblank_present_bypasses_wait_once_and_triggers_flip_sequential_guard() raises:
    var t0 = T0
    var period = P60
    var pacer = CompositorPacer(Optional[Float64](60.0))
    var first = pacer.claim(5, False, t0).admission.copy()
    assert_true(first == CompositorAdmission.RestedNow())
    pacer.note_presented(Optional[Int](5), t0 + from_millis(1))
    var blocked = pacer.claim(5, False, t0 + from_millis(4)).admission.copy()
    assert_true(blocked == CompositorAdmission.Wait(CompositorSkip.SameTick))
    pacer.admit_once()
    assert_true(pacer.is_urgent())
    var t_urgent = t0 + from_millis(5)
    var urgent = pacer.claim(5, False, t_urgent).admission.copy()
    assert_true(urgent == CompositorAdmission.UrgentNow())
    assert_true(urgent.urgent_admitted())
    assert_false(pacer.is_urgent())
    var decision = pacer.evaluate_flip_guard(Optional[Int](5), t_urgent)
    assert_true(decision == FlipSequentialDecision.FORCE_WHOLE())
    assert_true(decision.force_whole_present_and_reseed)
    assert_false(decision.allows_preserving_copy_ring())
    assert_false(decision.allows_present_rects())
    pacer.note_presented(Optional[Int](5), t_urgent + from_millis(1))
    assert_true(pacer.evaluate_flip_guard(Optional[Int](), t_urgent + from_millis(10)) == FlipSequentialDecision.FORCE_WHOLE())
    var t_next = t_urgent + period
    var paced = pacer.claim(6, True, t_next).admission.copy()
    assert_true(paced == CompositorAdmission.Tick(6))
    var next_decision = pacer.evaluate_flip_guard(Optional[Int](6), t_next)
    assert_true(next_decision == FlipSequentialDecision.PRESERVING())
    assert_true(next_decision.allows_preserving_copy_ring())
    assert_true(next_decision.allows_present_rects())


def test_mixed_refresh_120hz_dwm_throttles_60hz_window_to_60hz_via_target_gap() raises:
    var t0 = T0
    var dwm = 1_000_000_000 // 120
    var pacer = CompositorPacer(Optional[Float64](60.0))
    var first = pacer.claim(1, False, t0).admission.copy()
    assert_true(first == CompositorAdmission.RestedNow())
    pacer.note_presented(Optional[Int](1), t0 + from_millis(2))
    var admitted = List[Int]()
    var skipped = 0
    for step in range(1, 11):
        var now = t0 + dwm * step
        var tick_seq = 1 + step
        var adm = pacer.claim(tick_seq, True, now).admission.copy()
        match adm:
            case CompositorAdmission.Tick(ts):
                assert_true(pacer.evaluate_flip_guard(Optional[Int](ts), now) == FlipSequentialDecision.PRESERVING())
                pacer.note_presented(Optional[Int](ts), now + from_millis(1))
                admitted.append(ts)
            case CompositorAdmission.Wait(s):
                assert_true(s == CompositorSkip.TargetGap)
                skipped += 1
            case _:
                assert_true(False)
    assert_equal(len(admitted), 5)
    var want: List[Int] = [3, 5, 7, 9, 11]
    for i in range(5):
        assert_equal(admitted[i], want[i])
    assert_equal(skipped, 5)


def test_mixed_refresh_144hz_dwm_throttles_60hz_window_without_overshoot() raises:
    var t0 = T0
    var dwm = 1_000_000_000 // 144
    var pacer = CompositorPacer(Optional[Float64](60.0))
    var first = pacer.claim(1, False, t0).admission.copy()
    assert_true(first == CompositorAdmission.RestedNow())
    pacer.note_presented(Optional[Int](1), t0 + from_millis(1))
    var admitted = 0
    var skipped = 0
    for step in range(1, 145):
        var now = t0 + dwm * step
        var adm = pacer.claim(1 + step, True, now).admission.copy()
        match adm:
            case CompositorAdmission.Tick(ts):
                assert_true(pacer.evaluate_flip_guard(Optional[Int](ts), now) == FlipSequentialDecision.PRESERVING())
                pacer.note_presented(Optional[Int](ts), now + from_millis(1))
                admitted += 1
            case CompositorAdmission.Wait(s):
                assert_true(s == CompositorSkip.TargetGap)
                skipped += 1
            case _:
                assert_true(False)
    assert_true(admitted <= 60)
    assert_equal(admitted, 60)
    assert_equal(skipped, 84)


def test_quiet_unchanged_display_tick_unclaims_and_stops_immediately_without_coasting() raises:
    var t0 = T0
    var pacer = CompositorPacer(Optional[Float64](60.0))
    var first = pacer.claim(20, False, t0).admission.copy()
    assert_true(first == CompositorAdmission.RestedNow())
    pacer.note_presented(Optional[Int](20), t0 + from_millis(1))
    var t1 = t0 + P60
    var res = pacer.claim(21, True, t1)
    assert_true(res.admission == CompositorAdmission.Tick(21))
    pacer.unclaim(res.rollback)
    pacer.coast_immediate()
    assert_true(pacer.state() == CompositorPacerState.Idle)
    var t_input = t1 + from_millis(2)
    var input_adm = pacer.claim(21, False, t_input).admission.copy()
    assert_true(input_adm == CompositorAdmission.Tick(21))
    assert_true(pacer.state() == CompositorPacerState.Active)


def test_consecutive_clock_timeouts_and_errors_degrade_cleanly_to_fallback_and_recover_on_reset() raises:
    var t0 = T0
    var pacer = CompositorPacer(Optional[Float64](120.0))
    var first = pacer.claim(1, False, t0).admission.copy()
    assert_true(first == CompositorAdmission.RestedNow())
    assert_true(pacer.is_active())
    assert_true(pacer.is_usable())
    assert_false(pacer.on_clock_timeout())
    assert_false(pacer.on_clock_timeout())
    assert_equal(pacer.failure_streak(), 2)
    pacer.on_clock_tick()
    assert_equal(pacer.failure_streak(), 0)
    assert_true(pacer.is_active())
    assert_false(pacer.on_clock_timeout())
    assert_false(pacer.on_clock_error())
    assert_true(pacer.on_clock_timeout())
    assert_true(pacer.state() == CompositorPacerState.Fallback)
    assert_true(pacer.is_fallback())
    assert_false(pacer.is_usable())
    assert_false(pacer.is_active())
    var fb = pacer.claim(2, True, t0 + from_millis(200)).admission.copy()
    assert_true(fb == CompositorAdmission.Wait(CompositorSkip.Fallback))
    pacer.stop()
    assert_true(pacer.is_fallback())
    pacer.recover()
    assert_true(pacer.state() == CompositorPacerState.Idle)
    assert_true(pacer.is_usable())
    assert_equal(pacer.failure_streak(), 0)


def test_period_from_hz_validates_bounds_and_falls_back_to_60hz() raises:
    from std.math import nan, inf

    assert_equal(period_from_hz(Optional[Float64]()), DEFAULT_FALLBACK_PERIOD)
    assert_equal(period_from_hz(Optional[Float64](0.0)), DEFAULT_FALLBACK_PERIOD)
    assert_equal(period_from_hz(Optional[Float64](-60.0)), DEFAULT_FALLBACK_PERIOD)
    assert_equal(period_from_hz(Optional[Float64](nan[DType.float64]())), DEFAULT_FALLBACK_PERIOD)
    assert_equal(period_from_hz(Optional[Float64](inf[DType.float64]())), DEFAULT_FALLBACK_PERIOD)
    assert_equal(period_from_hz(Optional[Float64](10.0)), DEFAULT_FALLBACK_PERIOD)
    assert_equal(period_from_hz(Optional[Float64](5_000.0)), DEFAULT_FALLBACK_PERIOD)
    var p120 = period_from_hz(Optional[Float64](120.0))
    assert_true(abs(p120 - 8_333_333) < 10_000)
    var p240 = period_from_hz(Optional[Float64](240.0))
    assert_true(abs(p240 - 4_166_667) < 10_000)


def test_tick_after_falls_back_to_now_when_period_exceeds_instant_range() raises:
    var t0 = T0
    var pacer = CompositorPacer(Optional[Float64](60.0))
    assert_equal(pacer.tick_after(t0), t0 + pacer.period)
    pacer.period = Int.max
    assert_equal(pacer.tick_after(t0), t0)


def test_ca_coast_immediate_pauses_without_coasting_while_cv_retains_keep_alive() raises:
    var p120 = 1_000_000_000 // 120
    var ca = LinkState.Stopped()
    assert_true(len(step(ca, LinkEvent.CoastImmediate())) == 0)
    assert_true(ca == LinkState.Stopped())
    var e = step(ca, LinkEvent.Start())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StartLink())
    assert_true(ca == LinkState.Active())
    assert_true(ca.active())
    assert_true(ca.hardware_running())
    e = step(ca, LinkEvent.CoastImmediate())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StopLink())
    assert_true(ca == LinkState.Stopped())
    assert_false(ca.active())
    assert_false(ca.hardware_running())
    assert_true(len(step(ca, LinkEvent.CoastImmediate())) == 0)
    e = step(ca, LinkEvent.Start())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StartLink())
    assert_true(ca.active())

    var cv = LinkState.Stopped()
    e = step(cv, LinkEvent.Start())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StartLink())
    var expected_ticks = keep_alive_ticks(p120)
    assert_equal(expected_ticks, 18)
    e = step(cv, LinkEvent.Coast(p120))
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.ArmCoast(expected_ticks))
    assert_true(cv == LinkState.Coasting(expected_ticks))
    assert_false(cv.active())
    assert_true(cv.hardware_running())
    e = step(cv, LinkEvent.Start())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.ResumeActive())
    assert_true(cv == LinkState.Active())
    assert_true(cv.active())
    e = step(cv, LinkEvent.Coast(p120))
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.ArmCoast(expected_ticks))
    for _ in range(expected_ticks - 1):
        assert_true(len(step(cv, LinkEvent.CoastTick())) == 0)
    e = step(cv, LinkEvent.CoastTick())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.WakeToStop())
    assert_true(cv == LinkState.Coasting(0))
    e = step(cv, LinkEvent.StopIfExpired())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StopLink())
    assert_true(cv == LinkState.Stopped())
    e = step(cv, LinkEvent.Start())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StartLink())
    e = step(cv, LinkEvent.Coast(p120))
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.ArmCoast(expected_ticks))
    e = step(cv, LinkEvent.CoastImmediate())
    assert_true(len(e) == 1 and e.items[0] == LinkEffect.StopLink())
    assert_true(cv == LinkState.Stopped())


def test_promotion_vote_eligibility_tracks_active_state_only() raises:
    assert_false(LinkState.Stopped().active())
    assert_false(LinkState.Coasting(18).active())
    assert_false(LinkState.Coasting(0).active())
    assert_true(LinkState.Active().active())


def watchdog_tick(actual_period_ns: Int, now_ns: Int) -> PromotionWatchdogEvent:
    return PromotionWatchdogEvent.Tick(
        WatchdogTick(
            actual_period_ns, now_ns, LinkState.Active(), True, False, ThermalState.Nominal, False, Optional[Float64](120.0)
        )
    )


comptime P60_NS: Int = 16_666_667
comptime P120_NS: Int = 8_333_333


def test_promotion_watchdog_rebuilds_after_12_degraded_ticks_caps_at_2_and_resets_on_healthy_or_reset() raises:
    var wd = PromotionWatchdog.Idle()
    assert_true(wd == PromotionWatchdog.Idle())
    var now = 1_000_000_000
    for i in range(1, PROMOTION_WATCHDOG_DEGRADED_TICKS):
        assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, now)) == PromotionWatchdogEffect.NoAction)
        assert_true(wd == PromotionWatchdog.Observing(i, 0))
        now += P60_NS
    var rebuild1_at = now
    assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, rebuild1_at)) == PromotionWatchdogEffect.RebuildLink)
    var cooldown_until = rebuild1_at + PROMOTION_WATCHDOG_COOLDOWN_NS
    assert_true(wd == PromotionWatchdog.Cooldown(cooldown_until, 1))
    for step_idx in range(1, 21):
        var t = rebuild1_at + step_idx * P60_NS
        assert_true(t < cooldown_until)
        assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, t)) == PromotionWatchdogEffect.NoAction)
    assert_true(wd == PromotionWatchdog.Cooldown(cooldown_until, 1))
    now = cooldown_until
    for i in range(1, PROMOTION_WATCHDOG_DEGRADED_TICKS):
        assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, now)) == PromotionWatchdogEffect.NoAction)
        assert_true(wd == PromotionWatchdog.Observing(i, 1))
        now += P60_NS
    assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, now)) == PromotionWatchdogEffect.RebuildLink)
    assert_true(wd == PromotionWatchdog.Exhausted())
    for _ in range(100):
        now += PROMOTION_WATCHDOG_COOLDOWN_NS
        assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, now)) == PromotionWatchdogEffect.NoAction)
        assert_true(wd == PromotionWatchdog.Exhausted())
    assert_true(step_promotion_watchdog(wd, watchdog_tick(P120_NS, now + P120_NS)) == PromotionWatchdogEffect.NoAction)
    assert_true(wd == PromotionWatchdog.Idle())
    for _ in range(11):
        now += P60_NS
        assert_true(step_promotion_watchdog(wd, watchdog_tick(P60_NS, now)) == PromotionWatchdogEffect.NoAction)
    assert_true(step_promotion_watchdog(wd, watchdog_tick(12_500_000, now + 12_500_000)) == PromotionWatchdogEffect.NoAction)
    assert_true(wd == PromotionWatchdog.Idle())
    wd = PromotionWatchdog.Exhausted()
    assert_true(step_promotion_watchdog(wd, PromotionWatchdogEvent.Reset()) == PromotionWatchdogEffect.NoAction)
    assert_true(wd == PromotionWatchdog.Idle())
    wd = PromotionWatchdog.Cooldown(now + PROMOTION_WATCHDOG_COOLDOWN_NS, 1)
    assert_true(step_promotion_watchdog(wd, watchdog_tick(P120_NS, now + P120_NS)) == PromotionWatchdogEffect.NoAction)
    assert_true(wd == PromotionWatchdog.Idle())


def wtick(ls: LinkState, focused: Bool, capped: Bool, th: ThermalState, cap: Bool, hz: Optional[Float64], period: Int = P60_NS) -> PromotionWatchdogEvent:
    return PromotionWatchdogEvent.Tick(WatchdogTick(period, 1_000_000_000, ls.copy(), focused, capped, th, cap, hz))


def test_promotion_watchdog_ignores_throttled_unfocused_capped_inactive_and_sub_119hz_displays() raises:
    var cases = List[PromotionWatchdogEvent]()
    var h120 = Optional[Float64](120.0)
    var nom = ThermalState.Nominal
    cases.append(wtick(LinkState.Stopped(), True, False, nom, False, h120))
    cases.append(wtick(LinkState.Coasting(5), True, False, nom, False, h120))
    cases.append(wtick(LinkState.Active(), False, False, nom, False, h120))
    cases.append(wtick(LinkState.Active(), True, True, nom, False, h120))
    cases.append(wtick(LinkState.Active(), True, False, ThermalState.Fair, False, h120))
    cases.append(wtick(LinkState.Active(), True, False, ThermalState.Serious, False, h120))
    cases.append(wtick(LinkState.Active(), True, False, ThermalState.Critical, False, h120))
    cases.append(wtick(LinkState.Active(), True, False, nom, True, h120))
    cases.append(wtick(LinkState.Active(), True, False, nom, False, Optional[Float64](60.0)))
    cases.append(wtick(LinkState.Active(), True, False, nom, False, Optional[Float64](118.9)))
    cases.append(wtick(LinkState.Active(), True, False, nom, False, Optional[Float64]()))
    cases.append(wtick(LinkState.Active(), True, False, nom, False, h120, 0))
    for idx in range(len(cases)):
        var wd = PromotionWatchdog.Idle()
        for _ in range(30):
            assert_true(step_promotion_watchdog(wd, cases[idx].copy()) == PromotionWatchdogEffect.NoAction)
        assert_true(wd == PromotionWatchdog.Idle())
    var wd = PromotionWatchdog.Observing(10, 1)
    var ev = wtick(LinkState.Active(), False, False, nom, False, h120)
    assert_true(step_promotion_watchdog(wd, ev) == PromotionWatchdogEffect.NoAction)
    assert_true(wd == PromotionWatchdog.Observing(0, 1))


def test_unphased_scroll_grace_clamps_across_refresh_rates_and_classifies_events() raises:
    from std.math import nan, inf

    assert_equal(unphased_scroll_grace(1_000_000_000 // 240), UNPHASED_SCROLL_GRACE_MIN)
    var p120 = 1_000_000_000 // 120
    assert_equal(unphased_scroll_grace(p120), p120 * UNPHASED_SCROLL_GRACE_MULTIPLIER)
    var g90 = unphased_scroll_grace(1_000_000_000 // 90)
    assert_true(g90 >= 33_000_000 and g90 <= 34_000_000)
    var g60 = unphased_scroll_grace(1_000_000_000 // 60)
    assert_true(g60 >= 49_000_000 and g60 <= UNPHASED_SCROLL_GRACE_MAX)
    assert_equal(unphased_scroll_grace(1_000_000_000 // 30), UNPHASED_SCROLL_GRACE_MAX)
    var g0 = unphased_scroll_grace(0)
    assert_true(g0 >= 49_000_000 and g0 <= UNPHASED_SCROLL_GRACE_MAX)
    var n = nan[DType.float64]()
    var i = inf[DType.float64]()
    assert_true(classify_unphased_scroll(True, 0.0, -30.0, False, False) == UnphasedScrollAction.Hold)
    assert_true(classify_unphased_scroll(True, 4.0, 0.0, False, False) == UnphasedScrollAction.Hold)
    assert_true(classify_unphased_scroll(True, 0.0, 0.0, False, False) == UnphasedScrollAction.Ignore)
    assert_true(classify_unphased_scroll(True, n, -1.0, False, False) == UnphasedScrollAction.Ignore)
    assert_true(classify_unphased_scroll(True, i, 0.0, False, False) == UnphasedScrollAction.Ignore)
    assert_true(classify_unphased_scroll(False, 0.0, -1.0, False, False) == UnphasedScrollAction.Ignore)
    assert_true(classify_unphased_scroll(True, 0.0, -30.0, False, True) == UnphasedScrollAction.Ignore)
    assert_true(classify_unphased_scroll(True, 0.0, 0.0, True, False) == UnphasedScrollAction.Clear)
    assert_true(classify_unphased_scroll(True, 0.0, -5.0, True, True) == UnphasedScrollAction.Clear)
    assert_true(classify_unphased_scroll(False, 0.0, 0.0, True, False) == UnphasedScrollAction.Clear)


# FrameCap / Steering have no tests in rune-present; these cover the documented behaviour (and the golden trace covers the rest).
def test_steering_idle_and_run_windows() raises:
    var s = Steering.Ambient()
    assert_false(is_steered(s, T0))
    step_steering(s, SteeringEvent.Input(T0))
    assert_true(is_steered(s, T0 + STEERED_IDLE))
    assert_false(is_steered(s, T0 + STEERED_IDLE + 1))
    # An unbroken run of presents started within the run gap extends steering up to STEERED_RUN_MAX.
    var t = T0 + from_millis(50)
    while t <= T0 + 1_500_000_000:
        step_steering(s, SteeringEvent.Presented(t))
        t += from_millis(16)
    assert_true(is_steered(s, T0 + 1_500_000_000))
    step_steering(s, SteeringEvent.FocusLost())
    assert_false(is_steered(s, T0 + 1_500_000_000))


def test_frame_cap_defers_then_releases() raises:
    var cap = FrameCap.new(Optional[Int](33_333_333), Optional[Int](), True)
    assert_true(cap.enabled())
    assert_true(cap.request_at(T0) == FrameCapDecision.allow())
    cap.note_presented(T0, T0)
    var d = cap.request_at(T0 + from_millis(5))
    assert_true(d == FrameCapDecision.deferred(T0 + 33_333_333))
    assert_true(cap.deferred())
    assert_false(cap.take_due(T0 + from_millis(20)))
    assert_true(cap.take_due(T0 + 33_333_333))
    # live input lifts the cap immediately and releases a deferred redraw
    cap.note_presented(T0 + 33_333_333, T0 + 33_333_333)
    _ = cap.request_at(T0 + 40_000_000)
    assert_true(cap.note_input(T0 + 41_000_000))
    assert_true(cap.cap_period_at(T0 + 42_000_000) == Optional[Int]())
    # a disabled cap never defers
    var off = FrameCap()
    off.note_presented(T0, T0)
    assert_true(off.request_at(T0 + 1) == FrameCapDecision.allow())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
