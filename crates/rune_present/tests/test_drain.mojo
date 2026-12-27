# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/{drain_tests,drain_plateau_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.drain import *
from rune_present.display_link import *
from rune_present.drain_testutil import *

comptime PERIOD_240: Int = 1_000_000_000 // 240
comptime FAST_CPU: Int = 500_000
comptime FAST: Int = 1_000_000


def mon(c: Int, cl: Int, nc: Int) -> DrainPhase:
    return DrainPhase.Monitoring(c, cl, nc)


def assert_opt(x: Optional[Int], v: Int) raises:
    assert_true(Bool(x))
    assert_equal(x.value(), v)


def assert_none(x: Optional[Int]) raises:
    assert_false(Bool(x))


def assert_phase(a: DrainPhase, b: DrainPhase) raises:
    assert_true(a == b)


def sdr(mut d: PresentDrain, t0: Int, mut seq: Int, cpu: Int, lag: Int, interval: Optional[Int] = Optional[Int]()):
    step_drain(d, t0, seq, cpu, Optional[Int](lag), interval)


def sdr_none(mut d: PresentDrain, t0: Int, mut seq: Int, cpu: Int, interval: Optional[Int] = Optional[Int]()):
    step_drain(d, t0, seq, cpu, Optional[Int](), interval)


def push_60(mut drain: PresentDrain, t0: Int, mut seq: Int, lag: Int):
    var target = t0 + PERIOD_60 * seq
    drain.record_submitted(UInt64(seq), target, ms(1), PERIOD_60)
    drain.record_presented(UInt64(seq), Optional[Int](target + lag), PERIOD_60)
    seq += 1


def tick_60(mut drain: PresentDrain, t0: Int, seq: Int, interactive: Bool) -> TickDecision:
    var last = t0 + PERIOD_60 * (seq - 1)
    return drain.on_tick_opportunity_with_input(Optional[Int](last), last + PERIOD_60, PERIOD_60, False, False, interactive)


def push_120_with(mut drain: PresentDrain, t0: Int, mut seq: Int, cpu: Int, lag: Optional[Int], interval: Optional[Int]):
    step_drain(drain, t0, seq, cpu, lag, interval)


def push_120(mut drain: PresentDrain, t0: Int, mut seq: Int, lag: Int):
    step_drain(drain, t0, seq, ms(1), Optional[Int](lag), Optional[Int]())


def tick_120(mut drain: PresentDrain, t0: Int, seq: Int, interactive: Bool) -> TickDecision:
    var last = t0 + PERIOD_120 * (seq - 1)
    return drain.on_tick_opportunity_with_input(Optional[Int](last), last + PERIOD_120, PERIOD_120, False, False, interactive)


def setup_120_floor(mut drain: PresentDrain, t0: Int, mut seq: Int) raises:
    push_120(drain, t0, seq, PERIOD_120)
    push_120(drain, t0, seq, PERIOD_120)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    push_120(drain, t0, seq, PERIOD_120)
    assert_equal(drain.floor(), PERIOD_120)
    assert_opt(drain.min_seen_lag(), PERIOD_120)


struct HoldSetup(Copyable):
    var drain: PresentDrain
    var seq: Int
    var plateau: Int

    def __init__(out self, var drain: PresentDrain, seq: Int, plateau: Int):
        self.drain = drain^
        self.seq = seq
        self.plateau = plateau


def setup_120_probe_hold_after_deferred(t0: Int) raises -> HoldSetup:
    var plateau = PERIOD_120 * 2
    var drain = PresentDrain()
    var seq = 1
    setup_120_floor(drain, t0, seq)
    push_120(drain, t0, seq, plateau)
    push_120(drain, t0, seq, plateau)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    push_120(drain, t0, seq, plateau)
    while not is_pending(drain.phase()):
        push_120(drain, t0, seq, plateau)
    assert_true(tick_120(drain, t0, seq, False) == TickDecision.Draw)
    assert_true(drain.phase() == DrainPhase.Deferred(drain.phase().next_cooldown()))
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Draw)
    push_120(drain, t0, seq, plateau)
    push_120(drain, t0, seq, plateau)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    push_120(drain, t0, seq, PERIOD_120)
    assert_opt(drain.failed_plateau(), plateau)
    assert_equal(drain.diagnostics().drain_probes_improved, 0)
    return HoldSetup(drain^, seq, plateau)


def is_deferred(p: DrainPhase) -> Bool:
    match p:
        case DrainPhase.Deferred(_):
            return True
        case _:
            return False


def max_all(sim: SimFifo) -> Bool:
    return True


# ---- drain_tests.rs ----


def test_steady_state_60hz_and_120hz_never_skip_for_frame_latency_1_and_2() raises:
    var periods: List[Int] = [PERIOD_60, PERIOD_120]
    for pi in range(2):
        for latency in range(1, 3):
            var sim = SimFifo(periods[pi], 2, latency)
            for k in range(600):
                assert_true(sim.step_tick(k, 0, ms(1), 0))
            sim.flush(600)
            assert_equal(sim.skips, 0)
            assert_equal(sim.draws, 600)
            for i in range(len(sim.lag_val)):
                assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_near_budget_14ms_frames_at_60hz_preserve_full_refresh_rate() raises:
    var sim = SimFifo(PERIOD_60, 2, 2)
    for k in range(300):
        assert_true(sim.step_tick(k, 0, ms(14), 0))
    sim.flush(300)
    assert_equal(sim.skips, 0)
    assert_equal(sim.draws, 300)


def test_single_40ms_slow_frame_drains_back_to_zero_lag_for_frame_latency_1_and_2() raises:
    for latency in range(1, 3):
        var sim = SimFifo(PERIOD_60, 2, latency)
        var total_ticks = 720
        for k in range(total_ticks):
            if k == 120:
                assert_true(sim.step_tick(k, 0, ms(40), latency))
                assert_equal(sim.current_queue_depth(k), latency)
            elif k == 121 or k == 122:
                sim.retire_up_to(k)
                if k == 122:
                    sim.last_claimed_vsync = (123 + sim.lead_refreshes) + latency - 1
            else:
                _ = sim.step_tick(k, 0, ms(1), 0)
        sim.flush(total_ticks)
        assert_equal(sim.skips, latency)
        for i in range(1, len(sim.skip_ticks)):
            assert_true(sim.skip_ticks[i] - sim.skip_ticks[i - 1] > 1)
        assert_equal(sim.current_queue_depth(total_ticks - 1), 0)
        var n = len(sim.lag_val)
        for b in range(n // 100):
            var vals = List[Int]()
            for j in range(100):
                vals.append(sim.lag_val[b * 100 + j])
            sort(vals)
            assert_true(Float64(vals[50]) / 1e6 < 0.5)
        for i in range(n - 500, n):
            assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_blocking_next_drawable_wait_does_not_mask_queued_lag_as_cpu_overrun() raises:
    for latency in range(1, 3):
        var sim = SimFifo(PERIOD_60, 2, latency)
        var blocked_frames = 0
        for k in range(200):
            if k == 40:
                assert_true(sim.step_tick(k, 0, ms(40), latency))
            elif k == 41 or k == 42:
                sim.retire_up_to(k)
                if k == 42:
                    sim.last_claimed_vsync = (43 + sim.lead_refreshes) + latency - 1
            else:
                var pre_draw_queued = sim.last_claimed_vsync >= k + sim.lead_refreshes
                var acquire_wait = ms(12) if pre_draw_queued else 0
                if sim.step_tick(k, acquire_wait, ms(1), 0) and pre_draw_queued:
                    blocked_frames += 1
        sim.flush(200)
        assert_true(blocked_frames >= 2)
        assert_equal(sim.skips, latency)
        for i in range(len(sim.skip_ticks)):
            assert_true(sim.skip_ticks[i] > 42)
        assert_equal(sim.current_queue_depth(199), 0)
        var n = len(sim.lag_val)
        for i in range(n - 100, n):
            assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_gpu_only_stall_drains_without_any_cpu_overrun() raises:
    for latency in range(1, 3):
        var sim = SimFifo(PERIOD_60, 2, latency)
        for k in range(200):
            var extra = latency if k == 30 else 0
            _ = sim.step_tick(k, 0, ms(1), extra)
        sim.flush(200)
        assert_equal(sim.skips, latency)
        assert_equal(sim.current_queue_depth(199), 0)
        var n = len(sim.lag_val)
        for i in range(n - 100, n):
            assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_self_healing_single_slow_frame_triggers_zero_extra_skips() raises:
    var drain = PresentDrain()
    var t0 = T0
    drain.record_submitted(1, t0 + PERIOD_60, ms(1), PERIOD_60)
    drain.record_presented(1, Optional[Int](t0 + PERIOD_60 + STEADY_JITTER), PERIOD_60)
    drain.record_submitted(2, t0 + PERIOD_60 * 2, ms(40), PERIOD_60)
    drain.record_presented(2, Optional[Int](t0 + PERIOD_60 * 4), PERIOD_60)
    drain.record_submitted(3, t0 + PERIOD_60 * 5, ms(1), PERIOD_60)
    drain.record_presented(3, Optional[Int](t0 + PERIOD_60 * 5 + STEADY_JITTER), PERIOD_60)
    assert_phase(drain.phase(), drain_phase_default())
    assert_true(
        drain.on_tick_opportunity(Optional[Int](t0 + PERIOD_60 * 5), t0 + PERIOD_60 * 6, PERIOD_60, False, False)
        == TickDecision.Draw
    )


def test_sparse_50fps_native_surface_on_60hz_never_skips_or_overwrites() raises:
    var sim = SimFifo(PERIOD_60, 2, 2)
    var push_interval = ms(20)
    var next_push_id = 1
    var pending = False
    var overwritten = 0
    var drawn = 0
    for k in range(300):
        var tick_at = sim.vsync_time(k)
        while sim.t0 + push_interval * (next_push_id - 1) <= tick_at and next_push_id <= 250:
            if pending:
                overwritten += 1
            pending = True
            next_push_id += 1
        if pending:
            if sim.step_tick(k, 0, ms(1), 0):
                pending = False
                drawn += 1
        else:
            sim.retire_up_to(k)
            _ = sim.core.coast()
            _ = sim.core.start()
    sim.flush(300)
    assert_equal(overwritten, 0)
    assert_equal(drawn, 250)
    assert_equal(sim.skips, 0)
    for i in range(len(sim.lag_val)):
        assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_fifty_fps_video_plus_100ms_timer_filling_free_refresh_recovers_after_hiccup() raises:
    var sim = SimFifo(PERIOD_60, 2, 2)
    for k in range(360):
        if k == 60:
            assert_true(sim.step_tick(k, 0, ms(40), 2))
        elif k == 61 or k == 62:
            sim.retire_up_to(k)
            if k == 62:
                sim.last_claimed_vsync = (63 + sim.lead_refreshes) + 1
        else:
            _ = sim.step_tick(k, 0, ms(1), 0)
    sim.flush(360)
    assert_equal(sim.skips, 2)
    for i in range(len(sim.skip_ticks)):
        assert_true(sim.skip_ticks[i] > 62)
    assert_equal(sim.current_queue_depth(359), 0)
    var n = len(sim.lag_val)
    for i in range(n - 250, n):
        assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_natural_gap_and_rested_credit_pending_skip_without_extra_drop() raises:
    var t0 = T0
    var drain = PresentDrain()
    for seq in range(1, 3):
        var target = t0 + PERIOD_60 * seq
        drain.record_submitted(UInt64(seq), target, ms(1), PERIOD_60)
        drain.record_presented(UInt64(seq), Optional[Int](target + PERIOD_60), PERIOD_60)
    assert_true(is_pending(drain.phase()))
    var last_target = t0 + PERIOD_60 * 2
    var after_gap = last_target + PERIOD_60 * 2
    assert_true(
        drain.on_tick_opportunity(Optional[Int](last_target), after_gap, PERIOD_60, False, False) == TickDecision.Draw
    )
    assert_equal(probe_after_seq(drain.phase()), 2)
    drain.record_submitted(3, after_gap, ms(1), PERIOD_60)
    drain.record_presented(3, Optional[Int](after_gap + STEADY_JITTER), PERIOD_60)
    assert_phase(drain.phase(), drain_phase_default())
    for seq in range(4, 6):
        var target = after_gap + PERIOD_60 * (seq - 3)
        drain.record_submitted(UInt64(seq), target, ms(1), PERIOD_60)
        drain.record_presented(UInt64(seq), Optional[Int](target + PERIOD_60), PERIOD_60)
    assert_true(is_pending(drain.phase()))
    drain.on_gap()
    assert_equal(probe_after_seq(drain.phase()), 5)


def test_skipped_tick_reserves_last_target_blocking_mid_refresh_rested_now() raises:
    var t0 = T0
    var core = DisplayLinkCore(PERIOD_60)
    _ = core.start()
    var target0 = t0 + PERIOD_60
    assert_true(core.claim(Optional[Int](target0), t0) == Opportunity.Tick(target0))
    core.presented(t0 + ms(1))
    core.note_submitted(1, target0, ms(1))
    var t1 = t0 + PERIOD_60
    var target1 = t1 + PERIOD_60
    assert_true(core.claim(Optional[Int](target1), t1) == Opportunity.Tick(target1))
    core.presented(t1 + ms(1))
    core.note_submitted(2, target1, ms(1))
    core.note_presented_drawable(1, Optional[Int](target0 + PERIOD_60))
    core.note_presented_drawable(2, Optional[Int](target1 + PERIOD_60))
    assert_true(is_pending(core.drain().phase()))
    var t2 = t0 + PERIOD_60 * 2
    var target2 = t2 + PERIOD_60
    assert_true(core.claim(Optional[Int](target2), t2) == Opportunity.Wait())
    var mid_skip = t2 + ms(10)
    assert_true(core.claim(Optional[Int](), mid_skip) == Opportunity.Wait())
    var t3 = t0 + PERIOD_60 * 3
    var target3 = t3 + PERIOD_60
    assert_true(core.claim(Optional[Int](target3), t3) == Opportunity.Tick(target3))


def test_urgent_admission_bypasses_pending_skip_and_keeps_skip_armed_for_next_tick() raises:
    var t0 = T0
    var core = DisplayLinkCore(PERIOD_60)
    _ = core.start()
    var target1 = t0 + PERIOD_60
    assert_true(core.claim(Optional[Int](target1), t0) == Opportunity.Tick(target1))
    core.presented(t0 + ms(1))
    core.note_submitted(1, target1, ms(1))
    var t1 = t0 + PERIOD_60
    var target2 = t1 + PERIOD_60
    assert_true(core.claim(Optional[Int](target2), t1) == Opportunity.Tick(target2))
    core.presented(t1 + ms(1))
    core.note_submitted(2, target2, ms(1))
    core.note_presented_drawable(1, Optional[Int](target1 + PERIOD_60))
    core.note_presented_drawable(2, Optional[Int](target2 + PERIOD_60))
    assert_true(is_pending(core.drain().phase()))
    core.admit_once()
    var t2 = t0 + PERIOD_60 * 2
    var target3 = t2 + PERIOD_60
    assert_true(core.claim(Optional[Int](target3), t2) == Opportunity.Tick(target3))
    core.presented(t2 + ms(1))
    assert_true(is_pending(core.drain().phase()))
    var t3 = t0 + PERIOD_60 * 3
    var target4 = t3 + PERIOD_60
    assert_true(core.claim(Optional[Int](target4), t3) == Opportunity.Wait())


def test_static_display_offset_probes_once_latches_floor_and_still_drains_extra_lag() raises:
    var sim = SimFifo(PERIOD_60, 2, 2)
    sim.static_offset = PERIOD_60
    for k in range(200):
        var extra = 1 if k == 80 else 0
        _ = sim.step_tick(k, 0, ms(1), extra)
    sim.flush(200)
    assert_equal(sim.skips, 2)
    assert_equal(sim.core.drain().floor(), PERIOD_60 + STEADY_JITTER)
    assert_equal(sim.current_queue_depth(199), 0)
    sim.static_offset = 0
    for k in range(200, 220):
        _ = sim.step_tick(k, 0, ms(1), 0)
    sim.flush(220)
    assert_equal(sim.core.drain().floor(), STEADY_JITTER)
    assert_equal(sim.skips, 2)


def test_non_drainable_lag_after_healthy_baseline_backs_off_exponentially() raises:
    var t0 = T0
    var drain = PresentDrain()
    var seq = 1
    for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
        push_60(drain, t0, seq, STEADY_JITTER)
    assert_opt(drain.min_seen_lag(), STEADY_JITTER)
    var observed = List[Int]()
    for _ in range(5):
        while not is_pending(drain.phase()):
            push_60(drain, t0, seq, PERIOD_60)
        var last = t0 + PERIOD_60 * (seq - 1)
        assert_true(
            drain.on_tick_opportunity(Optional[Int](last), last + PERIOD_60, PERIOD_60, False, False) == TickDecision.Skip
        )
        push_60(drain, t0, seq, PERIOD_60)
        assert_equal(drain.floor(), 0)
        var cl = mon_cooldown_left(drain.phase())
        assert_true(cl >= 0)
        observed.append(cl)
    var want: List[Int] = [4, 8, 16, 32, 60]
    for i in range(5):
        assert_equal(observed[i], want[i])
    for _ in range(PLATEAU_CLEAR_CONFIRM_FRAMES):
        push_60(drain, t0, seq, STEADY_JITTER)
    assert_phase(drain.phase(), drain_phase_default())


def test_discarded_untracked_transactional_stop_and_period_change_behave_cleanly() raises:
    var t0 = T0
    var core = DisplayLinkCore(PERIOD_60)
    _ = core.start()
    core.note_submitted(1, t0 + PERIOD_60, ms(1))
    core.note_presented_drawable(99, Optional[Int]())
    core.note_submitted(100, t0 + PERIOD_60 * 2, ms(1))
    core.note_submitted(102, t0 + PERIOD_60 * 3, ms(1))
    core.note_presented_drawable(100, Optional[Int](t0 + PERIOD_60 * 3))
    core.note_presented_drawable(101, Optional[Int]())
    core.note_presented_drawable(102, Optional[Int](t0 + PERIOD_60 * 4))
    assert_true(is_pending(core.drain().phase()))
    core.note_transactional_frame()
    assert_true(is_monitoring_late0(core.drain().phase()))
    core.note_submitted(103, t0 + PERIOD_60 * 4, ms(1))
    core.note_submitted(104, t0 + PERIOD_60 * 5, ms(1))
    core.note_submitted(105, t0 + PERIOD_60 * 6, ms(1))
    core.note_presented_drawable(103, Optional[Int](t0 + PERIOD_60 * 5))
    core.note_presented_drawable(104, Optional[Int](t0 + PERIOD_60 * 6))
    assert_true(is_pending(core.drain().phase()))
    core.note_presented_drawable(105, Optional[Int]())
    assert_true(is_monitoring_late0(core.drain().phase()))
    for seq in range(106, 106 + FLOOR_LOWER_CONFIRM_FRAMES):
        var target = t0 + PERIOD_60 * (seq - 96)
        core.note_submitted(UInt64(seq), target, ms(1))
        core.note_presented_drawable(UInt64(seq), Optional[Int](target - ms(1)))
    assert_opt(core.drain().min_seen_lag(), 0)
    _ = core.stop()
    assert_phase(core.drain().phase(), drain_phase_default())
    assert_opt(core.drain().min_seen_lag(), 0)
    core.reset_drain()
    assert_opt(core.drain().min_seen_lag(), 0)
    core.set_period(16_683_333)
    assert_opt(core.drain().min_seen_lag(), 0)
    core.set_period(PERIOD_120)
    assert_none(core.drain().min_seen_lag())
    assert_equal(core.drain().floor(), 0)
    for seq in range(109, 109 + FLOOR_LOWER_CONFIRM_FRAMES):
        var target = t0 + PERIOD_120 * (seq - 108)
        core.note_submitted(UInt64(seq), target, ms(1))
        core.note_presented_drawable(UInt64(seq), Optional[Int](target))
    assert_opt(core.drain().min_seen_lag(), 0)
    core.reset_display_drain()
    assert_none(core.drain().min_seen_lag())


def test_cpu_overrun_advances_last_target_preventing_immediate_burst_without_layer_hook() raises:
    var t0 = T0
    var core = DisplayLinkCore(PERIOD_60)
    _ = core.start()
    assert_true(core.claim(Optional[Int](t0 + PERIOD_60), t0) == Opportunity.Tick(t0 + PERIOD_60))
    core.presented(t0 + 40_500_000)
    var stale_target = t0 + PERIOD_60 * 3
    assert_true(core.claim(Optional[Int](stale_target), t0 + ms(43)) == Opportunity.Wait())
    var next_target = t0 + PERIOD_60 * 4
    assert_true(core.claim(Optional[Int](next_target), t0 + PERIOD_60 * 3) == Opportunity.Tick(next_target))


def test_promotion_120hz_steady_offset_ignores_transitional_ramp_ticks_across_pauses() raises:
    var t0 = T0
    var p80 = 12_500_000
    var offset = PERIOD_120 * 2
    var drain = PresentDrain()
    var seq = 1
    var skips = 0
    sdr(drain, t0, seq, FAST, PERIOD_120, Optional[Int](PERIOD_60))
    sdr(drain, t0, seq, FAST, PERIOD_120, Optional[Int](p80))
    assert_none(drain.min_seen_lag())
    assert_equal(drain.floor(), 0)
    assert_phase(drain.phase(), drain_phase_default())
    sdr(drain, t0, seq, FAST, offset, Optional[Int](PERIOD_120))
    sdr(drain, t0, seq, FAST, offset, Optional[Int](PERIOD_120))
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    skips += 1
    sdr(drain, t0, seq, FAST, PERIOD_120, Optional[Int](p80))
    assert_true(is_probe(drain.phase()))
    assert_none(drain.min_seen_lag())
    sdr(drain, t0, seq, FAST, offset, Optional[Int](PERIOD_120))
    assert_equal(drain.floor(), offset)
    assert_equal(drain.diagnostics().drain_floor_latches, 1)
    for cycle in range(5):
        drain.on_gap()
        if cycle == 2:
            drain.reset_queue()
        sdr(drain, t0, seq, FAST, PERIOD_120, Optional[Int](PERIOD_60))
        sdr(drain, t0, seq, FAST, STEADY_JITTER, Optional[Int](p80))
        for _ in range(10):
            assert_true(drain_tick(drain, t0, seq) == TickDecision.Draw)
            sdr(drain, t0, seq, FAST, offset, Optional[Int](PERIOD_120))
        assert_equal(drain.floor(), offset)
        assert_opt(drain.min_seen_lag(), offset)
    assert_equal(skips, 1)


def test_floor_lowering_hysteresis_requires_three_steady_lower_frames() raises:
    var t0 = T0
    var offset = PERIOD_120 * 2
    var drain = PresentDrain()
    var seq = 1
    var iv = Optional[Int](PERIOD_120)
    sdr(drain, t0, seq, FAST, offset, iv)
    sdr(drain, t0, seq, FAST, offset, iv)
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    sdr(drain, t0, seq, FAST, offset, iv)
    assert_equal(drain.floor(), offset)
    for run in range(2):
        sdr(drain, t0, seq, FAST, PERIOD_120, iv)
        assert_equal(drain.floor(), offset)
        if run == 1:
            sdr(drain, t0, seq, FAST, ms(4), iv)
            assert_equal(drain.floor(), offset)
        sdr(drain, t0, seq, FAST, offset, iv)
        assert_equal(drain.floor(), offset)
    for c in range(3):
        sdr(drain, t0, seq, FAST, ms(4), iv)
        sdr(drain, t0, seq, FAST, ms(5), iv)
        if c == 0:
            sdr(drain, t0, seq, FAST, ms(4), Optional[Int](PERIOD_60))
        elif c == 1:
            sdr_none(drain, t0, seq, FAST, iv)
        else:
            sdr(drain, t0, seq, PERIOD_120, ms(4), iv)
        sdr(drain, t0, seq, FAST, ms(4), iv)
        assert_equal(drain.floor(), offset)
        sdr(drain, t0, seq, FAST, offset, iv)
    assert_equal(FLOOR_LOWER_CONFIRM_FRAMES, 3)
    sdr(drain, t0, seq, FAST, ms(4), iv)
    sdr(drain, t0, seq, FAST, ms(7), iv)
    assert_equal(drain.floor(), offset)
    sdr(drain, t0, seq, FAST, ms(5), iv)
    assert_equal(drain.floor(), ms(7))


def test_on_time_completion_disarms_pending_skip_and_clears_plateau() raises:
    var t0 = T0
    var plateau = PERIOD_120 * 2
    var spike = PERIOD_120 * 3
    var drain = PresentDrain()
    var seq = 1
    for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
        sdr(drain, t0, seq, FAST, PERIOD_120)
    drain.cancel_pending_skip()
    drain.on_gap()
    for _ in range(2):
        sdr(drain, t0, seq, FAST, plateau)
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    sdr(drain, t0, seq, FAST, plateau)
    assert_opt(drain.failed_plateau(), plateau)
    for _ in range(2):
        sdr(drain, t0, seq, FAST, spike)
    assert_true(is_pending(drain.phase()))
    assert_equal(pending_next_cooldown(drain.phase()), 8)
    sdr(drain, t0, seq, FAST, STEADY_JITTER)
    assert_opt(drain.failed_plateau(), plateau)
    assert_phase(drain.phase(), monitoring(8, 8))
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Draw)
    for _ in range(1, PLATEAU_CLEAR_CONFIRM_FRAMES):
        sdr(drain, t0, seq, FAST, STEADY_JITTER)
    assert_none(drain.failed_plateau())
    assert_phase(drain.phase(), drain_phase_default())


def test_poisoned_min_seen_lag_failed_plateau_backoff_and_excess_lag_recovery() raises:
    var t0 = T0
    var plateau = PERIOD_120 * 2
    var spike_1 = PERIOD_120 * 3
    var spike_2 = PERIOD_120 * 4
    var drain = PresentDrain()
    var seq = 1
    for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
        sdr(drain, t0, seq, FAST, PERIOD_120)
    drain.cancel_pending_skip()
    drain.on_gap()
    assert_opt(drain.min_seen_lag(), PERIOD_120)
    var observed = List[Int]()
    for step in range(8):
        if step == 4:
            drain.reset_queue()
            assert_opt(drain.failed_plateau(), plateau)
            assert_phase(drain.phase(), mon(0, 0, 60))
        while not is_pending(drain.phase()):
            sdr(drain, t0, seq, FAST, plateau)
        assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
        sdr(drain, t0, seq, FAST, plateau)
        assert_equal(drain.floor(), 0)
        assert_opt(drain.failed_plateau(), plateau)
        var cl = mon_cooldown_left(drain.phase())
        assert_true(cl >= 0)
        observed.append(cl)
    var want: List[Int] = [4, 8, 16, 32, 60, 120, 240, 480]
    for i in range(8):
        assert_equal(observed[i], want[i])
    sdr(drain, t0, seq, FAST, spike_1)
    sdr(drain, t0, seq, FAST, plateau)
    assert_phase(drain.phase(), mon(0, 479, 480))
    for _ in range(2):
        sdr(drain, t0, seq, FAST, spike_1)
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    sdr(drain, t0, seq, FAST, plateau)
    assert_phase(drain.phase(), mon(0, 480, 480))
    for _ in range(10):
        assert_true(drain_tick(drain, t0, seq) == TickDecision.Draw)
        sdr(drain, t0, seq, FAST, plateau)
    for _ in range(2):
        sdr(drain, t0, seq, FAST, spike_2)
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    sdr(drain, t0, seq, FAST, spike_1)
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    sdr(drain, t0, seq, FAST, plateau)
    assert_phase(drain.phase(), mon(0, 480, 480))
    for _ in range(5):
        assert_true(drain_tick(drain, t0, seq) == TickDecision.Draw)
        sdr(drain, t0, seq, FAST, plateau)
    for _ in range(PLATEAU_CLEAR_CONFIRM_FRAMES):
        sdr(drain, t0, seq, FAST, STEADY_JITTER)
    assert_none(drain.failed_plateau())
    assert_phase(drain.phase(), drain_phase_default())


def test_drain_diagnostics_tracks_gauges_and_monotonic_probe_counters() raises:
    var t0 = T0
    var offset = PERIOD_120 * 2
    var spike = PERIOD_120 * 3
    var drain = PresentDrain()
    var seq = 1
    assert_true(drain.diagnostics() == DrainDiagnostics())
    sdr(drain, t0, seq, FAST, offset)
    sdr(drain, t0, seq, FAST, offset)
    assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
    sdr(drain, t0, seq, FAST, offset)
    var d1 = drain.diagnostics()
    assert_equal(d1.drain_floor_us, offset // 1000)
    assert_equal(d1.drain_plateau_us, 0)
    assert_equal(d1.drain_last_pre_skip_lag_us, offset // 1000)
    assert_equal(d1.drain_last_post_skip_lag_us, offset // 1000)
    assert_equal(d1.drain_probes_improved, 0)
    assert_equal(d1.drain_probes_unchanged, 1)
    assert_equal(d1.drain_probes_inconclusive, 0)
    assert_equal(d1.drain_floor_latches, 1)
    drain.reset_for_display()
    var d2 = drain.diagnostics()
    assert_equal(d2.drain_floor_us, 0)
    assert_equal(d2.drain_last_pre_skip_lag_us, 0)
    assert_equal(d2.drain_probes_unchanged, 1)
    assert_equal(d2.drain_floor_latches, 1)
    for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
        sdr(drain, t0, seq, FAST, STEADY_JITTER)
    for i in range(2):
        sdr(drain, t0, seq, FAST, offset)
        sdr(drain, t0, seq, FAST, offset)
        assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
        if i == 0:
            sdr(drain, t0, seq, PERIOD_120, offset)
        else:
            sdr_none(drain, t0, seq, FAST)
    assert_equal(drain.diagnostics().drain_probes_inconclusive, 2)
    for i in range(2):
        var pre = offset if i == 0 else spike
        sdr(drain, t0, seq, FAST, pre)
        sdr(drain, t0, seq, FAST, pre)
        assert_true(drain_tick(drain, t0, seq) == TickDecision.Skip)
        sdr(drain, t0, seq, FAST, offset)
    var d4 = drain.diagnostics()
    assert_equal(d4.drain_plateau_us, offset // 1000)
    assert_equal(d4.drain_last_pre_skip_lag_us, spike // 1000)
    assert_equal(d4.drain_last_post_skip_lag_us, offset // 1000)
    assert_equal(d4.drain_probes_improved, 1)
    assert_equal(d4.drain_probes_unchanged, 2)
    assert_equal(d4.drain_probes_inconclusive, 2)
    assert_equal(d4.drain_floor_latches, 1)
    var combined = d1.saturating_add(d4)
    assert_equal(combined.drain_floor_us, d4.drain_floor_us)
    assert_equal(combined.drain_plateau_us, d4.drain_plateau_us)
    assert_equal(combined.drain_probes_improved, 1)
    assert_equal(combined.drain_probes_unchanged, 3)
    assert_equal(combined.drain_probes_inconclusive, 2)
    assert_equal(combined.drain_floor_latches, 2)


# ---- drain_plateau_tests.rs ----


def run_offset_shift(hz: Int, period: Int, lead: Int, latency: Int, early_on_time: Int, continuous_input: Bool) -> SimFifo:
    var sim = SimFifo(period, lead, latency)
    var offset_applied = False
    for k in range(40 * hz):
        if continuous_input:
            sim.core.note_input(sim.vsync_time(k))
        _ = sim.step_tick(k, 0, FAST_CPU, 0)
        if (not offset_applied) and len(sim.lag_val) >= early_on_time:
            sim.static_offset = period
            offset_applied = True
    sim.flush(40 * hz)
    return sim^


def test_brief_early_on_time_frames_do_not_prevent_floor_latch() raises:
    var hzs: List[Int] = [60, 120, 240]
    var pers: List[Int] = [PERIOD_60, PERIOD_120, PERIOD_240]
    for early in range(1, 3):
        for ci in range(2):
            for h in range(3):
                for lead in range(1, 3):
                    for latency in range(1, 3):
                        var sim = run_offset_shift(hzs[h], pers[h], lead, latency, early, ci == 1)
                        assert_equal(sim.skips, 1)
                        assert_equal(sim.core.drain().floor(), pers[h] + STEADY_JITTER)
                        assert_equal(sim.core.drain().diagnostics().drain_floor_latches, 1)


def test_gap_breaks_steady_window_so_split_low_lag_frames_do_not_pin_min_seen_lag() raises:
    var t0 = T0
    var drain = PresentDrain()
    var seq = 1
    push_60(drain, t0, seq, STEADY_JITTER)
    push_60(drain, t0, seq, STEADY_JITTER)
    drain.on_gap()
    push_60(drain, t0, seq, STEADY_JITTER)
    assert_none(drain.min_seen_lag())
    var offset = PERIOD_60 + STEADY_JITTER
    push_60(drain, t0, seq, offset)
    push_60(drain, t0, seq, offset)
    assert_true(tick_60(drain, t0, seq, False) == TickDecision.Skip)
    push_60(drain, t0, seq, offset)
    assert_equal(drain.floor(), offset)
    assert_equal(drain.diagnostics().drain_floor_latches, 1)


def test_unsteered_animation_defers_same_plateau_retries_and_resumes_on_input_or_spike() raises:
    var hzs: List[Int] = [60, 120, 240]
    var pers: List[Int] = [PERIOD_60, PERIOD_120, PERIOD_240]
    for h in range(3):
        var hz = hzs[h]
        var period = pers[h]
        for lead in range(1, 3):
            for latency in range(1, 3):
                var sim = SimFifo(period, lead, latency)
                var offset_applied = False
                var drew_at_input = False
                var swap_tick = 20 * hz
                var input_tick = 21 * hz
                for k in range(40 * hz):
                    if k == swap_tick + lead:
                        sim.static_offset = 0
                    if k == input_tick:
                        assert_equal(sim.skips, 1)
                        assert_equal(sim.core.drain().floor(), 0)
                        assert_true(is_deferred(sim.core.drain().phase()))
                        sim.core.note_input(sim.vsync_time(k))
                    var extra = 1 if k == swap_tick else 0
                    var drew = sim.step_tick(k, 0, FAST_CPU, extra)
                    if k == input_tick:
                        drew_at_input = drew
                    if (not offset_applied) and len(sim.lag_val) >= FLOOR_LOWER_CONFIRM_FRAMES:
                        sim.static_offset = period
                        offset_applied = True
                sim.flush(40 * hz)
                assert_true(drew_at_input)
                assert_equal(sim.skips, 2)
                assert_equal(sim.current_queue_depth(40 * hz - 1), 0)
                assert_none(sim.core.drain().failed_plateau())
    var sim = SimFifo(PERIOD_60, 2, 2)
    var offset_applied = False
    for k in range(600):
        var extra = 1 if k == 300 else 0
        _ = sim.step_tick(k, 0, FAST_CPU, extra)
        if (not offset_applied) and len(sim.lag_val) >= FLOOR_LOWER_CONFIRM_FRAMES:
            sim.static_offset = PERIOD_60
            offset_applied = True
    sim.flush(600)
    assert_equal(sim.skips, 2)
    assert_equal(sim.current_queue_depth(599), 0)
    assert_true(is_deferred(sim.core.drain().phase()))


def test_interactive_resume_on_persistent_plateau_caps_next_cooldown_and_ignores_stale_batch() raises:
    var t0 = T0
    var drain = PresentDrain()
    var seq = 1
    for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
        push_60(drain, t0, seq, STEADY_JITTER)
    push_60(drain, t0, seq, PERIOD_60)
    push_60(drain, t0, seq, PERIOD_60)
    assert_true(tick_60(drain, t0, seq, False) == TickDecision.Skip)
    push_60(drain, t0, seq, PERIOD_60)
    while not is_pending(drain.phase()):
        push_60(drain, t0, seq, PERIOD_60)
    assert_true(tick_60(drain, t0, seq, False) == TickDecision.Draw)
    assert_true(is_deferred(drain.phase()))
    push_60(drain, t0, seq, PERIOD_60)
    push_60(drain, t0, seq, PERIOD_60)
    assert_true(tick_60(drain, t0, seq, True) == TickDecision.Draw)
    assert_phase(drain.phase(), mon(0, 0, MAX_COOLDOWN))
    push_60(drain, t0, seq, PERIOD_60)
    push_60(drain, t0, seq, PERIOD_60)
    assert_true(tick_60(drain, t0, seq, True) == TickDecision.Skip)
    push_60(drain, t0, seq, PERIOD_60)
    assert_phase(drain.phase(), mon(0, MAX_COOLDOWN, MAX_COOLDOWN))


def test_delayed_pre_gap_completion_cannot_repopulate_steady_window() raises:
    var t0 = T0
    var drain = PresentDrain()
    var seq = 1
    push_60(drain, t0, seq, STEADY_JITTER)
    var delayed = seq
    var delayed_target = t0 + PERIOD_60 * delayed
    drain.record_submitted(UInt64(delayed), delayed_target, ms(1), PERIOD_60)
    seq += 1
    drain.on_gap()
    drain.record_presented(UInt64(delayed), Optional[Int](delayed_target + STEADY_JITTER), PERIOD_60)
    push_60(drain, t0, seq, STEADY_JITTER)
    push_60(drain, t0, seq, STEADY_JITTER)
    assert_none(drain.min_seen_lag())
    var delayed2 = seq
    var delayed2_target = t0 + PERIOD_60 * delayed2
    drain.record_submitted(UInt64(delayed2), delayed2_target, ms(1), PERIOD_60)
    seq += 1
    var last = t0 + PERIOD_60 * (seq - 1)
    assert_true(
        drain.on_tick_opportunity_with_input(Optional[Int](last), last + PERIOD_60, PERIOD_60, True, False, False)
        == TickDecision.Draw
    )
    drain.record_presented(UInt64(delayed2), Optional[Int](delayed2_target + STEADY_JITTER), PERIOD_60)
    push_60(drain, t0, seq, STEADY_JITTER)
    push_60(drain, t0, seq, STEADY_JITTER)
    assert_none(drain.min_seen_lag())
    push_60(drain, t0, seq, STEADY_JITTER)
    assert_opt(drain.min_seen_lag(), STEADY_JITTER)


def test_deferred_ignores_stale_above_plateau_completions_before_first_interactive_tick() raises:
    var t0 = T0
    var drain = PresentDrain()
    var seq = 1
    var spike = PERIOD_60 * 3
    for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
        push_60(drain, t0, seq, STEADY_JITTER)
    push_60(drain, t0, seq, PERIOD_60)
    push_60(drain, t0, seq, PERIOD_60)
    assert_true(tick_60(drain, t0, seq, False) == TickDecision.Skip)
    push_60(drain, t0, seq, PERIOD_60)
    while not is_pending(drain.phase()):
        push_60(drain, t0, seq, PERIOD_60)
    var pre1 = seq
    var pre1_target = t0 + PERIOD_60 * pre1
    drain.record_submitted(UInt64(pre1), pre1_target, ms(1), PERIOD_60)
    seq += 1
    var pre2 = seq
    var pre2_target = t0 + PERIOD_60 * pre2
    drain.record_submitted(UInt64(pre2), pre2_target, ms(1), PERIOD_60)
    seq += 1
    assert_true(tick_60(drain, t0, seq, False) == TickDecision.Draw)
    assert_true(is_deferred(drain.phase()))
    drain.record_presented(UInt64(pre1), Optional[Int](pre1_target + spike), PERIOD_60)
    drain.record_presented(UInt64(pre2), Optional[Int](pre2_target + spike), PERIOD_60)
    assert_true(is_deferred(drain.phase()))
    assert_true(tick_60(drain, t0, seq, False) == TickDecision.Draw)
    assert_true(is_deferred(drain.phase()))
    push_60(drain, t0, seq, spike)
    push_60(drain, t0, seq, spike)
    assert_true(is_deferred(drain.phase()))
    assert_true(tick_60(drain, t0, seq, True) == TickDecision.Draw)
    assert_phase(drain.phase(), mon(0, 0, MAX_COOLDOWN))


def test_ephemeral_skip_probe_rebound_counts_unchanged_and_preserves_backoff_and_plateau() raises:
    var t0 = T0
    var plateau = PERIOD_120 * 2
    var drain = PresentDrain()
    var seq = 1
    setup_120_floor(drain, t0, seq)
    var observed = List[Int]()
    for step in range(8):
        while not is_pending(drain.phase()):
            push_120(drain, t0, seq, plateau)
        assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
        for _ in range(15):
            push_120(drain, t0, seq, PERIOD_120)
        assert_equal(drain.diagnostics().drain_probes_improved, 0)
        push_120(drain, t0, seq, plateau)
        push_120(drain, t0, seq, plateau)
        if step + 1 >= PLATEAU_REBOUND_CONFIRM:
            assert_opt(drain.failed_plateau(), plateau)
        else:
            assert_none(drain.failed_plateau())
        assert_equal(drain.diagnostics().drain_probes_improved, 0)
        assert_equal(drain.diagnostics().drain_probes_unchanged, step + 2)
        var cl = mon_cooldown_left(drain.phase())
        assert_true(cl >= 0)
        observed.append(cl)
    var want: List[Int] = [4, 8, 16, 32, 60, 120, 240, 480]
    for i in range(8):
        assert_equal(observed[i], want[i])

    var unsteered = PresentDrain()
    var useq = 1
    setup_120_floor(unsteered, t0, useq)
    var cds: List[Int] = [INITIAL_COOLDOWN, INITIAL_COOLDOWN * 2]
    for i in range(2):
        var expected_cd = cds[i]
        while not is_pending(unsteered.phase()):
            push_120(unsteered, t0, useq, plateau)
        assert_true(tick_120(unsteered, t0, useq, False) == TickDecision.Skip)
        for _ in range(15):
            push_120(unsteered, t0, useq, PERIOD_120)
        push_120(unsteered, t0, useq, plateau)
        push_120(unsteered, t0, useq, plateau)
        assert_phase(unsteered.phase(), mon(0, expected_cd, expected_cd * 2))
    assert_opt(unsteered.failed_plateau(), plateau)
    while not is_pending(unsteered.phase()):
        push_120(unsteered, t0, useq, plateau)
    assert_true(tick_120(unsteered, t0, useq, False) == TickDecision.Draw)
    assert_true(is_deferred(unsteered.phase()))
    for _ in range(200):
        assert_true(tick_120(unsteered, t0, useq, False) == TickDecision.Draw)
        push_120(unsteered, t0, useq, plateau)

    var hs = setup_120_probe_hold_after_deferred(t0)
    for _ in range(1, 17):
        push_120(hs.drain, t0, hs.seq, PERIOD_120)
    assert_opt(hs.drain.failed_plateau(), plateau)
    assert_equal(hs.drain.diagnostics().drain_probes_improved, 0)
    push_120(hs.drain, t0, hs.seq, plateau)
    push_120(hs.drain, t0, hs.seq, plateau)
    assert_opt(hs.drain.failed_plateau(), plateau)
    assert_equal(hs.drain.diagnostics().drain_probes_improved, 0)
    assert_equal(hs.drain.diagnostics().drain_probes_unchanged, 3)
    assert_phase(hs.drain.phase(), mon(0, MAX_COOLDOWN, MAX_COOLDOWN))


def test_isolated_transient_stalls_at_ticks_30_and_50_recover_at_60_and_120_hz() raises:
    var pers: List[Int] = [PERIOD_60, PERIOD_120]
    for h in range(2):
        for lead in range(1, 3):
            for latency in range(1, 3):
                var extras: List[Int] = [1, latency]
                for ei in range(2):
                    var extra = extras[ei]
                    var sim = SimFifo(pers[h], lead, latency)
                    for k in range(300):
                        var stall = extra if (k == 30 or k == 50) else 0
                        _ = sim.step_tick(k, 0, ms(1), stall)
                    sim.flush(300)
                    assert_equal(sim.current_queue_depth(299), 0)
                    assert_none(sim.core.drain().failed_plateau())
                    assert_phase(sim.core.drain().phase(), drain_phase_default())
                    var n = len(sim.lag_val)
                    for i in range(n - 100, n):
                        assert_equal(sim.lag_val[i], STEADY_JITTER)


def test_repeating_fifteen_on_time_two_late_one_on_time_two_late_does_not_defeat_backoff() raises:
    var t0 = T0
    var plateau = PERIOD_120 * 2
    for ii in range(2):
        var interactive = ii == 1
        var drain = PresentDrain()
        var seq = 1
        setup_120_floor(drain, t0, seq)
        var skips = 0
        var cycles = 400 if interactive else 200
        for _ in range(cycles):
            if tick_120(drain, t0, seq, interactive) == TickDecision.Skip:
                skips += 1
                for _ in range(15):
                    push_120(drain, t0, seq, PERIOD_120)
                push_120(drain, t0, seq, plateau)
                push_120(drain, t0, seq, plateau)
            else:
                push_120(drain, t0, seq, PERIOD_120)
                push_120(drain, t0, seq, plateau)
                push_120(drain, t0, seq, plateau)
        assert_opt(drain.failed_plateau(), plateau)
        assert_equal(drain.diagnostics().drain_probes_improved, 0)
        if interactive:
            assert_true(skips <= 10)
            assert_equal(drain.phase().next_cooldown(), MAX_COOLDOWN)
            assert_true(mon_cooldown_left(drain.phase()) >= 0)
        else:
            assert_equal(skips, PLATEAU_REBOUND_CONFIRM)
            assert_true(is_deferred(drain.phase()))
    var flat = PresentDrain()
    var fseq = 1
    setup_120_floor(flat, t0, fseq)
    var flat_skips = 0
    for _ in range(60):
        for _ in range(15):
            if tick_120(flat, t0, fseq, False) == TickDecision.Skip:
                flat_skips += 1
            push_120(flat, t0, fseq, PERIOD_120)
        for _ in range(2):
            if tick_120(flat, t0, fseq, False) == TickDecision.Skip:
                flat_skips += 1
            push_120(flat, t0, fseq, plateau)
        if tick_120(flat, t0, fseq, False) == TickDecision.Skip:
            flat_skips += 1
        push_120(flat, t0, fseq, PERIOD_120)
        for _ in range(2):
            if tick_120(flat, t0, fseq, False) == TickDecision.Skip:
                flat_skips += 1
            push_120(flat, t0, fseq, plateau)
    assert_equal(flat_skips, PLATEAU_REBOUND_CONFIRM)
    assert_opt(flat.failed_plateau(), plateau)
    assert_true(is_deferred(flat.phase()))


def test_skip_probe_hold_confirms_improvement_only_after_consecutive_on_time_frames() raises:
    var t0 = T0
    var hs = setup_120_probe_hold_after_deferred(t0)
    var plateau = hs.plateau
    var unchanged_before = hs.drain.diagnostics().drain_probes_unchanged
    for _ in range(PROBE_HOLD_FRAMES - 2):
        push_120(hs.drain, t0, hs.seq, PERIOD_120)
    push_120_with(hs.drain, t0, hs.seq, ms(1), Optional[Int](PERIOD_120), Optional[Int](PERIOD_60))
    assert_equal(hs.drain.diagnostics().drain_probes_improved, 0)
    assert_opt(hs.drain.failed_plateau(), plateau)
    push_120(hs.drain, t0, hs.seq, plateau)
    assert_equal(hs.drain.diagnostics().drain_probes_unchanged, unchanged_before)
    assert_opt(hs.drain.failed_plateau(), plateau)
    for _ in range(PROBE_HOLD_FRAMES - 1):
        push_120(hs.drain, t0, hs.seq, PERIOD_120)
    assert_equal(hs.drain.diagnostics().drain_probes_improved, 0)
    assert_opt(hs.drain.failed_plateau(), plateau)
    push_120(hs.drain, t0, hs.seq, PERIOD_120)
    assert_equal(hs.drain.diagnostics().drain_probes_improved, 1)
    assert_equal(hs.drain.diagnostics().drain_probes_unchanged, unchanged_before)
    assert_none(hs.drain.failed_plateau())
    assert_phase(hs.drain.phase(), drain_phase_default())


def test_skip_probe_hold_cancels_as_inconclusive_on_overrun_discard_and_gap() raises:
    var t0 = T0
    var o = setup_120_probe_hold_after_deferred(t0)
    var plateau = o.plateau
    push_120_with(o.drain, t0, o.seq, PERIOD_120, Optional[Int](PERIOD_120), Optional[Int]())
    assert_equal(o.drain.diagnostics().drain_probes_inconclusive, 1)
    assert_equal(o.drain.diagnostics().drain_probes_improved, 0)
    assert_opt(o.drain.failed_plateau(), plateau)
    var d = setup_120_probe_hold_after_deferred(t0)
    push_120_with(d.drain, t0, d.seq, ms(1), Optional[Int](), Optional[Int]())
    assert_equal(d.drain.diagnostics().drain_probes_inconclusive, 1)
    assert_opt(d.drain.failed_plateau(), plateau)
    var g = setup_120_probe_hold_after_deferred(t0)
    var delayed = g.seq
    var delayed_target = t0 + PERIOD_120 * delayed
    g.drain.record_submitted(UInt64(delayed), delayed_target, ms(1), PERIOD_120)
    g.seq += 1
    g.drain.on_gap()
    assert_equal(g.drain.diagnostics().drain_probes_inconclusive, 1)
    assert_opt(g.drain.failed_plateau(), plateau)
    g.drain.record_presented(UInt64(delayed), Optional[Int](delayed_target + PERIOD_120), PERIOD_120)
    for _ in range(PLATEAU_CLEAR_CONFIRM_FRAMES - 1):
        push_120(g.drain, t0, g.seq, PERIOD_120)
    assert_opt(g.drain.failed_plateau(), plateau)
    push_120(g.drain, t0, g.seq, PERIOD_120)
    assert_none(g.drain.failed_plateau())
    assert_phase(g.drain.phase(), drain_phase_default())


def test_skip_probe_hold_spike_partial_rebound_and_unconfirmed_floor_behave_cleanly() raises:
    var t0 = T0
    var plateau = PERIOD_120 * 2
    var spike = PERIOD_120 * 3
    var drain = PresentDrain()
    var seq = 1
    setup_120_floor(drain, t0, seq)
    push_120(drain, t0, seq, plateau)
    push_120(drain, t0, seq, plateau)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    for _ in range(3):
        push_120(drain, t0, seq, PERIOD_120)
    push_120(drain, t0, seq, plateau)
    push_120(drain, t0, seq, plateau)
    assert_none(drain.failed_plateau())
    while not is_pending(drain.phase()):
        push_120(drain, t0, seq, plateau)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    for _ in range(3):
        push_120(drain, t0, seq, PERIOD_120)
    push_120(drain, t0, seq, spike)
    push_120(drain, t0, seq, spike)
    assert_opt(drain.failed_plateau(), plateau)
    assert_equal(drain.diagnostics().drain_probes_unchanged, 3)
    assert_phase(drain.phase(), mon(0, INITIAL_COOLDOWN * 2, INITIAL_COOLDOWN * 4))
    push_120(drain, t0, seq, spike)
    push_120(drain, t0, seq, spike)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    push_120(drain, t0, seq, plateau)
    assert_equal(drain.diagnostics().drain_probes_improved, 1)
    push_120(drain, t0, seq, spike)
    push_120(drain, t0, seq, spike)
    assert_true(tick_120(drain, t0, seq, True) == TickDecision.Skip)
    for _ in range(3):
        push_120(drain, t0, seq, PERIOD_120)
    push_120(drain, t0, seq, plateau)
    push_120(drain, t0, seq, plateau)
    assert_equal(drain.diagnostics().drain_probes_improved, 2)
    assert_opt(drain.failed_plateau(), plateau)
    assert_phase(drain.phase(), mon(0, INITIAL_COOLDOWN * 4, INITIAL_COOLDOWN * 4))
    var fresh = PresentDrain()
    var fseq = 1
    for attempt in range(2):
        while not is_pending(fresh.phase()):
            push_60(fresh, t0, fseq, PERIOD_60)
        assert_true(tick_60(fresh, t0, fseq, True) == TickDecision.Skip)
        push_60(fresh, t0, fseq, STEADY_JITTER)
        push_60(fresh, t0, fseq, STEADY_JITTER)
        push_60(fresh, t0, fseq, PERIOD_60)
        push_60(fresh, t0, fseq, PERIOD_60)
        if attempt == 0:
            assert_equal(fresh.floor(), 0)
            assert_equal(fresh.diagnostics().drain_floor_latches, 0)
    assert_equal(fresh.floor(), PERIOD_60)
    assert_equal(fresh.diagnostics().drain_floor_latches, 1)
    assert_none(fresh.failed_plateau())
    assert_phase(fresh.phase(), drain_phase_default())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
