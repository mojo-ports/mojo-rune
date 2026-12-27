# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/compositor_clock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure, clock-injected Win11 compositor-clock presentation pacer and `FlipSequentialGuard`.

Instants/durations are `Int` nanoseconds (pacing_time.mojo); `Option<u64>` ticks are `Optional[Int]`.
Deviations: `Duration::from_secs_f64` is rounded half-to-even on the float product (see
pacing_time.mojo); `CompositorPacer::claim` returns `ClaimResult` (admission + rollback).
"""
from rune_core.pacing_time import (
    saturating_duration_since,
    saturating_add,
    saturating_sub,
    saturating_mul,
    checked_add,
    from_secs_f64,
    DURATION_MAX,
)
from rune_present.link_machine import UrgentAdmission, UrgentEvent, step_urgent
from std.math import isfinite

comptime DEFAULT_FALLBACK_HZ: Float64 = 60.0
comptime DEFAULT_FALLBACK_PERIOD: Int = 1_000_000_000 // 60
comptime MIN_VALID_HZ: Float64 = 15.0
comptime MAX_VALID_HZ: Float64 = 1_000.0
comptime MAX_CONSECUTIVE_FAILURES: Int = 3


def period_from_hz(hz: Optional[Float64]) -> Int:
    if hz:
        var rate = hz.value()
        if isfinite(rate) and rate >= MIN_VALID_HZ and rate <= MAX_VALID_HZ:
            return from_secs_f64(1.0 / rate)
    return DEFAULT_FALLBACK_PERIOD


def tick_jitter_margin(period: Int) -> Int:
    return period // 10


def min_tick_gap(period: Int) -> Int:
    return max(saturating_sub(period, tick_jitter_margin(period)), 1_000_000)


enum CompositorPacerState(Copyable, ImplicitlyCopyable, Equatable):
    case Idle
    case Active
    case Fallback


enum CompositorSkip(Copyable, ImplicitlyCopyable, Equatable):
    case SameTick
    case TargetGap
    case Fallback


union CompositorAdmission(Copyable):
    case RestedNow()
    case Tick(Int)  # tick_seq
    case UrgentNow()
    case Wait(CompositorSkip)

    def admitted(self) -> Bool:
        match self:
            case CompositorAdmission.Wait(_):
                return False
            case _:
                return True

    def urgent_admitted(self) -> Bool:
        match self:
            case CompositorAdmission.UrgentNow():
                return True
            case _:
                return False

    def tick_seq(self) -> Optional[Int]:
        match self:
            case CompositorAdmission.Tick(t):
                return Optional[Int](t)
            case _:
                return Optional[Int]()

    def __eq__(self, o: CompositorAdmission) -> Bool:
        match self:
            case CompositorAdmission.RestedNow():
                match o:
                    case CompositorAdmission.RestedNow():
                        return True
                    case _:
                        return False
            case CompositorAdmission.Tick(a):
                match o:
                    case CompositorAdmission.Tick(b):
                        return a == b
                    case _:
                        return False
            case CompositorAdmission.UrgentNow():
                match o:
                    case CompositorAdmission.UrgentNow():
                        return True
                    case _:
                        return False
            case CompositorAdmission.Wait(a):
                match o:
                    case CompositorAdmission.Wait(b):
                        return a == b
                    case _:
                        return False


@fieldwise_init
struct FlipSequentialDecision(Copyable, ImplicitlyCopyable, Equatable):
    var force_whole_present_and_reseed: Bool

    def __init__(out self):
        self.force_whole_present_and_reseed = False

    @staticmethod
    def PRESERVING() -> FlipSequentialDecision:
        return FlipSequentialDecision(False)

    @staticmethod
    def FORCE_WHOLE() -> FlipSequentialDecision:
        return FlipSequentialDecision(True)

    def allows_preserving_copy_ring(self) -> Bool:
        return not self.force_whole_present_and_reseed

    def allows_present_rects(self) -> Bool:
        return not self.force_whole_present_and_reseed

    def __eq__(self, o: FlipSequentialDecision) -> Bool:
        return self.force_whole_present_and_reseed == o.force_whole_present_and_reseed


struct FlipSequentialGuard(Copyable, ImplicitlyCopyable):
    var _last_presented_tick: Optional[Int]
    var _last_presented_at: Optional[Int]

    def __init__(out self):
        self._last_presented_tick = Optional[Int]()
        self._last_presented_at = Optional[Int]()

    def reset(mut self):
        self._last_presented_tick = Optional[Int]()
        self._last_presented_at = Optional[Int]()

    def last_presented_tick(self) -> Optional[Int]:
        return self._last_presented_tick

    def last_presented_at(self) -> Optional[Int]:
        return self._last_presented_at

    def evaluate(self, current_tick: Optional[Int], now: Int, period: Int) -> FlipSequentialDecision:
        if not self._last_presented_at:
            return FlipSequentialDecision.PRESERVING()
        var elapsed = saturating_duration_since(now, self._last_presented_at.value())
        var rested_threshold = saturating_add(period, period // 2)
        if elapsed >= rested_threshold:
            return FlipSequentialDecision.PRESERVING()
        if current_tick and self._last_presented_tick:
            if current_tick.value() > self._last_presented_tick.value():
                return FlipSequentialDecision.PRESERVING()
        return FlipSequentialDecision.FORCE_WHOLE()

    def note_presented(mut self, tick_seq: Optional[Int], at: Int):
        self._last_presented_tick = tick_seq
        self._last_presented_at = Optional[Int](at)


@fieldwise_init
struct CompositorPacerRollback(Copyable, ImplicitlyCopyable):
    var state: CompositorPacerState
    var last_claimed_tick: Optional[Int]
    var last_claim_at: Optional[Int]
    var next_due: Optional[Int]
    var urgent: UrgentAdmission


@fieldwise_init
struct ClaimResult(Copyable):
    var admission: CompositorAdmission
    var rollback: CompositorPacerRollback


struct CompositorPacer(Copyable):
    var _state: CompositorPacerState
    var period: Int
    var last_claimed_tick: Optional[Int]
    var last_claim_at: Optional[Int]
    var next_due: Optional[Int]
    var last_presented_at: Optional[Int]
    var urgent: UrgentAdmission
    var _failure_streak: Int
    var _flip_guard: FlipSequentialGuard

    def __init__(out self, display_hz: Optional[Float64]):
        self._state = CompositorPacerState.Idle
        self.period = period_from_hz(display_hz)
        self.last_claimed_tick = Optional[Int]()
        self.last_claim_at = Optional[Int]()
        self.next_due = Optional[Int]()
        self.last_presented_at = Optional[Int]()
        self.urgent = UrgentAdmission.Idle
        self._failure_streak = 0
        self._flip_guard = FlipSequentialGuard()

    def state(self) -> CompositorPacerState:
        return self._state

    def is_active(self) -> Bool:
        return self._state == CompositorPacerState.Active

    def is_fallback(self) -> Bool:
        return self._state == CompositorPacerState.Fallback

    def is_usable(self) -> Bool:
        return self._state != CompositorPacerState.Fallback

    def refresh_hz(self) -> Float64:
        return 1.0 / (Float64(self.period) / 1_000_000_000.0)

    def failure_streak(self) -> Int:
        return self._failure_streak

    def flip_guard(self) -> FlipSequentialGuard:
        return self._flip_guard

    def set_display_hz(mut self, display_hz: Optional[Float64]):
        var next_period = period_from_hz(display_hz)
        if self.period != next_period:
            self.period = next_period
            self.next_due = Optional[Int]()

    def admit_once(mut self):
        _ = step_urgent(self.urgent, UrgentEvent.Request)

    def is_urgent(self) -> Bool:
        return self.urgent == UrgentAdmission.Armed

    def take_urgent(mut self) -> Bool:
        return not step_urgent(self.urgent, UrgentEvent.Consume).is_empty()

    def is_rested(self, now: Int) -> Bool:
        var claim_rested = (not self.last_claim_at) or saturating_duration_since(now, self.last_claim_at.value()) >= self.period
        var present_rested = (not self.last_presented_at) or saturating_duration_since(now, self.last_presented_at.value()) >= self.period
        return claim_rested and present_rested

    def defers_start(self, now: Int) -> Bool:
        return self._state == CompositorPacerState.Idle and not self.is_urgent() and self.is_rested(now)

    def rollback_snapshot(self) -> CompositorPacerRollback:
        return CompositorPacerRollback(
            self._state, self.last_claimed_tick, self.last_claim_at, self.next_due, self.urgent
        )

    def unclaim(mut self, rollback: CompositorPacerRollback):
        self._state = rollback.state
        self.last_claimed_tick = rollback.last_claimed_tick
        self.last_claim_at = rollback.last_claim_at
        self.next_due = rollback.next_due
        self.urgent = rollback.urgent

    def _advance_phase_due(mut self, now: Int):
        var next = Optional[Int]()
        if self.next_due:
            var c = checked_add(self.next_due.value(), self.period)
            if c and c.value() > now:
                next = c
        if not next:
            next = checked_add(now, self.period)
        self.next_due = next

    def claim(mut self, clock_tick_seq: Int, from_display_tick: Bool, now: Int) -> ClaimResult:
        var rollback = self.rollback_snapshot()
        if self._state == CompositorPacerState.Fallback:
            return ClaimResult(CompositorAdmission.Wait(CompositorSkip.Fallback), rollback)
        var jitter = tick_jitter_margin(self.period)
        var rested = self.is_rested(now)
        var tick_advanced = (not self.last_claimed_tick) or clock_tick_seq > self.last_claimed_tick.value()
        var gap_ok: Bool
        if self.next_due:
            gap_ok = saturating_duration_since(self.next_due.value(), now) <= jitter
        else:
            gap_ok = (not self.last_claim_at) or saturating_duration_since(now, self.last_claim_at.value()) >= min_tick_gap(self.period)
        var advanced_past_prev = Bool(self.last_claimed_tick) and clock_tick_seq > self.last_claimed_tick.value()
        if advanced_past_prev or (from_display_tick and tick_advanced):
            self._failure_streak = 0
        var urgent = self.take_urgent()

        if self._state == CompositorPacerState.Idle:
            var single_step_live_tick = (
                Bool(self.last_claimed_tick)
                and clock_tick_seq == saturating_add(self.last_claimed_tick.value(), 1)
                and Bool(self.last_claim_at)
                and saturating_duration_since(now, self.last_claim_at.value()) < saturating_mul(self.period, 2)
            )
            if tick_advanced and gap_ok and ((not rested) or single_step_live_tick):
                self._state = CompositorPacerState.Active
                self.last_claimed_tick = Optional[Int](clock_tick_seq)
                self.last_claim_at = Optional[Int](now)
                self._advance_phase_due(now)
                return ClaimResult(CompositorAdmission.Tick(clock_tick_seq), rollback)
            if rested:
                self._state = CompositorPacerState.Active
                self.last_claimed_tick = Optional[Int](clock_tick_seq)
                self.last_claim_at = Optional[Int](now)
                self.next_due = checked_add(now, self.period)
                return ClaimResult(CompositorAdmission.RestedNow(), rollback)
            if urgent:
                self._state = CompositorPacerState.Active
                self.last_claimed_tick = Optional[Int](clock_tick_seq)
                self.last_claim_at = Optional[Int](now)
                self.next_due = checked_add(now, self.period)
                return ClaimResult(CompositorAdmission.UrgentNow(), rollback)
            self._state = CompositorPacerState.Active
            var skip = CompositorSkip.SameTick if not tick_advanced else CompositorSkip.TargetGap
            return ClaimResult(CompositorAdmission.Wait(skip), rollback)

        # Active
        if tick_advanced and gap_ok:
            self.last_claimed_tick = Optional[Int](clock_tick_seq)
            self.last_claim_at = Optional[Int](now)
            self._advance_phase_due(now)
            return ClaimResult(CompositorAdmission.Tick(clock_tick_seq), rollback)
        elif (not from_display_tick) and rested:
            self.last_claimed_tick = Optional[Int](clock_tick_seq)
            self.last_claim_at = Optional[Int](now)
            self.next_due = checked_add(now, self.period)
            return ClaimResult(CompositorAdmission.RestedNow(), rollback)
        elif urgent:
            self.last_claimed_tick = Optional[Int](clock_tick_seq)
            self.last_claim_at = Optional[Int](now)
            self.next_due = checked_add(now, self.period)
            return ClaimResult(CompositorAdmission.UrgentNow(), rollback)
        var skip2 = CompositorSkip.SameTick if not tick_advanced else CompositorSkip.TargetGap
        return ClaimResult(CompositorAdmission.Wait(skip2), rollback)

    def evaluate_flip_guard(self, current_tick: Optional[Int], now: Int) -> FlipSequentialDecision:
        return self._flip_guard.evaluate(current_tick, now, self.period)

    def note_presented(mut self, tick_seq: Optional[Int], at: Int):
        self.last_presented_at = Optional[Int](at)
        if tick_seq:
            var actual = tick_seq.value()
            if self.last_claimed_tick:
                self.last_claimed_tick = Optional[Int](max(self.last_claimed_tick.value(), actual))
            else:
                self.last_claimed_tick = Optional[Int](actual)
        self._flip_guard.note_presented(tick_seq, at)

    def on_clock_tick(mut self):
        self._failure_streak = 0

    def on_clock_timeout(mut self) -> Bool:
        return self._record_clock_failure()

    def on_clock_error(mut self) -> Bool:
        return self._record_clock_failure()

    def _record_clock_failure(mut self) -> Bool:
        if self._state == CompositorPacerState.Fallback:
            return False
        self._failure_streak = min(self._failure_streak + 1, 255)
        if self._failure_streak >= MAX_CONSECUTIVE_FAILURES:
            self._state = CompositorPacerState.Fallback
            _ = self.take_urgent()
            return True
        return False

    def activate(mut self):
        if self._state == CompositorPacerState.Idle:
            self._state = CompositorPacerState.Active

    def coast_immediate(mut self):
        if self._state == CompositorPacerState.Active:
            self._state = CompositorPacerState.Idle

    def stop(mut self):
        _ = self.take_urgent()
        if self._state == CompositorPacerState.Active:
            self._state = CompositorPacerState.Idle

    def recover(mut self):
        self._failure_streak = 0
        if self._state == CompositorPacerState.Fallback:
            self._state = CompositorPacerState.Idle

    def reset_flip_guard(mut self):
        self._flip_guard.reset()

    def reset(mut self):
        self._state = CompositorPacerState.Idle
        self.last_claimed_tick = Optional[Int]()
        self.last_claim_at = Optional[Int]()
        self.next_due = Optional[Int]()
        self.last_presented_at = Optional[Int]()
        _ = self.take_urgent()
        self._failure_streak = 0
        self._flip_guard.reset()

    def tick_after(self, now: Int) -> Int:
        var t = checked_add(now, self.period)
        if t:
            return t.value()
        return now
