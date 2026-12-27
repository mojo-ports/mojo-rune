# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/display_link.rs and display_link/rules.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure, clock-injected state machine and pacing rules for macOS `DisplayLink` (`DisplayLinkCore`).

Instants/durations are `Int` nanoseconds (pacing_time.mojo). Deviations: `rules.rs` and the core
share this file; `Opportunity::target()` returns `OpportunityTarget` (drawn / aimed-at-no-tick /
target); `permits_paced_with_reason`'s `Result<(), PacingSkip>` is `Optional[PacingSkip]` (None =
Ok); `claim_with_skip` returns `ClaimSkip`; tuple options (`last_tick`, `vsync_anchor`) are
`OptPair`; `pacing_of` lives with `Pacing` in surface_stats.mojo. `set_ambient_period` /
`set_unfocused_period` take `Optional[Int]` and drop zero.
"""
from rune_core.machine import Effects
from rune_core.pacing_time import saturating_duration_since, saturating_add, saturating_sub, checked_add, abs_diff
from rune_present.frame_cap import Steering, SteeringEvent, step_steering, is_steered
from rune_present.link_machine import (
    LinkState,
    LinkEvent,
    LinkEffect,
    ThermalState,
    UrgentAdmission,
    UrgentEvent,
    step,
    step_urgent,
    LOW_POWER_FRAME,
    PRECISE_SCROLL_WINDOW,
    unphased_scroll_grace,
)
from rune_present.drain import PresentDrain, DrainPhase, TickDecision, DrainDiagnostics

comptime VSYNC_ANCHOR_MAX_AGE: Int = 10_000_000_000
comptime MAX_MIN_PRESENT_GAP: Int = 2_000_000


enum PacingSkip(Copyable, ImplicitlyCopyable, Equatable):
    case Stale
    case SubmitGap
    case TargetGap
    case Drain


union Opportunity(Copyable):
    case Tick(Int)
    case Now()
    case UrgentNow()
    case Wait()

    def urgent_admitted(self) -> Bool:
        match self:
            case Opportunity.UrgentNow():
                return True
            case _:
                return False

    def is_wait(self) -> Bool:
        match self:
            case Opportunity.Wait():
                return True
            case _:
                return False

    def __eq__(self, o: Opportunity) -> Bool:
        match self:
            case Opportunity.Tick(a):
                match o:
                    case Opportunity.Tick(b):
                        return a == b
                    case _:
                        return False
            case Opportunity.Now():
                match o:
                    case Opportunity.Now():
                        return True
                    case _:
                        return False
            case Opportunity.UrgentNow():
                match o:
                    case Opportunity.UrgentNow():
                        return True
                    case _:
                        return False
            case Opportunity.Wait():
                match o:
                    case Opportunity.Wait():
                        return True
                    case _:
                        return False

    def __ne__(self, o: Opportunity) -> Bool:
        return not (self == o)


@fieldwise_init
struct OpportunityTarget(Copyable, ImplicitlyCopyable):
    """`Opportunity::target()`: `draws == False` is `None` (waits); else `has_tick` says `Some(Some(t))`."""
    var draws: Bool
    var has_tick: Bool
    var tick: Int


def opportunity_target(o: Opportunity) -> OpportunityTarget:
    match o:
        case Opportunity.Tick(t):
            return OpportunityTarget(True, True, t)
        case Opportunity.Now() | Opportunity.UrgentNow():
            return OpportunityTarget(True, False, 0)
        case Opportunity.Wait():
            return OpportunityTarget(False, False, 0)


@fieldwise_init
struct OptPair(Copyable, ImplicitlyCopyable):
    var has: Bool
    var a: Int
    var b: Int

    def __init__(out self):
        self.has = False
        self.a = 0
        self.b = 0

    @staticmethod
    def some(a: Int, b: Int) -> OptPair:
        return OptPair(True, a, b)


def opportunity(tick: Optional[Int], last: Optional[Int], last_target: Optional[Int], now: Int, period: Int) -> Opportunity:
    if tick and permits(last, last_target, tick.value(), now, period):
        return Opportunity.Tick(tick.value())
    if rested(last, last_target, now, period):
        return Opportunity.Now()
    return Opportunity.Wait()


def permits(last: Optional[Int], last_target: Optional[Int], target: Int, now: Int, period: Int) -> Bool:
    return not permits_paced_with_reason(last, last_target, OptPair(), target, now, period, period)


def min_tick_lead(hw_period: Int) -> Int:
    return hw_period // 4


def tick_is_fresh(tick_age: Int, target_lead: Int, hw_period: Int, was_coasting: Bool) -> Bool:
    if hw_period == 0:
        return False
    var min_lead = min_tick_lead(hw_period)
    var max_age: Int
    if was_coasting:
        max_age = hw_period - hw_period // 4
    else:
        max_age = saturating_sub(hw_period, min(500_000, min_lead))
    return tick_age <= max_age and target_lead > min_lead


def tick_is_fresh_for_scroll(
    tick_age: Int, target_lead: Int, hw_period: Int, was_coasting: Bool, precise_scroll: Bool
) -> Bool:
    return tick_is_fresh(tick_age, target_lead, hw_period, was_coasting and not precise_scroll)


def permits_paced_with_reason(
    last: Optional[Int],
    last_target: Optional[Int],
    last_tick: OptPair,
    target: Int,
    now: Int,
    period: Int,
    hw_period: Int,
) -> Optional[PacingSkip]:
    """`None` is `Ok(())`."""
    var min_present_gap = min(period // 4, MAX_MIN_PRESENT_GAP)
    var min_gap: Int
    if period == hw_period:
        min_gap = period - period // 4
    else:
        min_gap = saturating_sub(period, min(hw_period, period) // 4)
    if now >= target:
        return Optional[PacingSkip](PacingSkip.Stale)
    var spacing: Optional[Int]
    if last_tick.has:
        spacing = Optional[Int](last_tick.b)
    else:
        spacing = last_target
    if spacing:
        var prev = spacing.value()
        if not (target >= prev and saturating_duration_since(target, prev) >= min_gap):
            return Optional[PacingSkip](PacingSkip.TargetGap)
    var tick_advancing = (
        last_tick.has
        and target >= last_tick.b
        and saturating_duration_since(target, last_tick.b) >= min_gap
        and saturating_duration_since(now, last_tick.a) >= min_gap
    )
    if last:
        var l = last.value()
        if not (saturating_duration_since(now, l) > min_present_gap or (tick_advancing and now > l)):
            return Optional[PacingSkip](PacingSkip.SubmitGap)
    return Optional[PacingSkip]()


def rested(last: Optional[Int], last_target: Optional[Int], now: Int, period: Int) -> Bool:
    var target_ok = (not last_target) or last_target.value() <= now
    var last_ok = (not last) or saturating_duration_since(now, last.value()) >= saturating_add(period, period // 2)
    return target_ok and last_ok


def defers_start(state: LinkState, last: Optional[Int], last_target: Optional[Int], now: Int, period: Int) -> Bool:
    return (not state.active()) and rested(last, last_target, now, period)


@fieldwise_init
struct ClaimRollback(Copyable):
    var last_target: Optional[Int]
    var last_tick: OptPair
    var vsync_anchor: OptPair
    var urgent: UrgentAdmission
    var drain_phase: DrainPhase


@fieldwise_init
struct ClaimSkip(Copyable):
    var opportunity: Opportunity
    var skip: Optional[PacingSkip]


@fieldwise_init
struct ClaimWithRollback(Copyable):
    var opportunity: Opportunity
    var rollback: ClaimRollback


struct DisplayLinkCore(Copyable):
    var _state: LinkState
    var last_present: Optional[Int]
    var last_target: Optional[Int]
    var last_tick: OptPair
    var vsync_anchor: OptPair
    var fixed_refresh: Bool
    var precise_scroll_until: Optional[Int]
    var unphased_scroll_hold_until: Optional[Int]
    var period: Int
    var _capped: Bool
    var _thermal: ThermalState
    var ambient_period: Optional[Int]
    var unfocused_period: Optional[Int]
    var _focused: Bool
    var _steering: Steering
    var urgent: UrgentAdmission
    var _drain: PresentDrain

    def __init__(out self, period: Int):
        self._state = LinkState.Stopped()
        self.last_present = Optional[Int]()
        self.last_target = Optional[Int]()
        self.last_tick = OptPair()
        self.vsync_anchor = OptPair()
        self.fixed_refresh = False
        self.precise_scroll_until = Optional[Int]()
        self.unphased_scroll_hold_until = Optional[Int]()
        self.period = LOW_POWER_FRAME if period == 0 else period
        self._capped = False
        self._thermal = ThermalState.Nominal
        self.ambient_period = Optional[Int]()
        self.unfocused_period = Optional[Int]()
        self._focused = True
        self._steering = Steering.Ambient()
        self.urgent = UrgentAdmission.Idle
        self._drain = PresentDrain()

    def state(self) -> LinkState:
        return self._state.copy()

    def paced(self) -> Bool:
        return self._state.active()

    def hardware_running(self) -> Bool:
        return self._state.hardware_running()

    def hw_period(self) -> Int:
        return self.period

    def _base_cap(self) -> Optional[Int]:
        var cap = Optional[Int]()
        if self._capped:
            cap = Optional[Int](LOW_POWER_FRAME)
        var thermal = self._thermal.steered_period()
        if thermal:
            if cap:
                cap = Optional[Int](max(cap.value(), thermal.value()))
            else:
                cap = thermal
        return cap

    def frame_period(self) -> Int:
        var cap = self._base_cap()
        if cap:
            return max(self.period, cap.value())
        return self.period

    def cap_period_at(self, now: Int) -> Optional[Int]:
        var cap = self._base_cap()
        if not is_steered(self._steering, now):
            var thermal = self._thermal.ambient_period()
            if thermal:
                cap = Optional[Int](max(cap.value(), thermal.value())) if cap else thermal
            if self.ambient_period:
                var a = self.ambient_period.value()
                cap = Optional[Int](max(cap.value(), a)) if cap else Optional[Int](a)
            if (not self._focused) and self.unfocused_period:
                var u = self.unfocused_period.value()
                cap = Optional[Int](max(cap.value(), u)) if cap else Optional[Int](u)
        return cap

    def frame_period_at(self, now: Int) -> Int:
        var cap = self.cap_period_at(now)
        if cap:
            return max(self.period, cap.value())
        return self.period

    def refresh_hz(self) -> Float64:
        return 1.0 / (Float64(self.frame_period()) / 1_000_000_000.0)

    def set_period(mut self, period: Int):
        if period != 0:
            if abs_diff(self.period, period) > 1_000_000:
                self._drain.reset_for_display()
                self.vsync_anchor = OptPair()
            self.period = period

    def set_fixed_refresh(mut self, fixed: Bool):
        self.fixed_refresh = fixed
        if (not fixed) and not self._state.hardware_running():
            self.vsync_anchor = OptPair()

    def set_capped(mut self, capped: Bool):
        self._capped = capped

    def capped(self) -> Bool:
        return self._capped

    def set_thermal(mut self, thermal: ThermalState):
        self._thermal = thermal

    def thermal(self) -> ThermalState:
        return self._thermal

    def set_ambient_period(mut self, period: Optional[Int]):
        if period and period.value() == 0:
            self.ambient_period = Optional[Int]()
        else:
            self.ambient_period = period

    def set_unfocused_period(mut self, period: Optional[Int]):
        if period and period.value() == 0:
            self.unfocused_period = Optional[Int]()
        else:
            self.unfocused_period = period

    def set_focused(mut self, focused: Bool):
        self._focused = focused
        if not focused:
            step_steering(self._steering, SteeringEvent.FocusLost())

    def focused(self) -> Bool:
        return self._focused

    def note_input(mut self, at: Int):
        step_steering(self._steering, SteeringEvent.Input(at))

    def note_precise_scroll(mut self, at: Int, active: Bool):
        if active:
            self.precise_scroll_until = checked_add(at, PRECISE_SCROLL_WINDOW)
        else:
            self.precise_scroll_until = Optional[Int]()
            self.unphased_scroll_hold_until = Optional[Int]()

    def note_unphased_precise_scroll(mut self, at: Int):
        self.unphased_scroll_hold_until = checked_add(at, unphased_scroll_grace(self.period))

    def clear_unphased_precise_scroll(mut self):
        self.unphased_scroll_hold_until = Optional[Int]()

    def unphased_scroll_hold_deadline(self, now: Int) -> Optional[Int]:
        if self.unphased_scroll_hold_until and now < self.unphased_scroll_hold_until.value():
            return self.unphased_scroll_hold_until
        return Optional[Int]()

    def has_unphased_precise_scroll_hold(self, now: Int) -> Bool:
        return Bool(self.unphased_scroll_hold_deadline(now))

    def is_precise_scrolling(self, now: Int) -> Bool:
        return Bool(self.precise_scroll_until) and now <= self.precise_scroll_until.value()

    def _is_interactive(self, now: Int) -> Bool:
        return is_steered(self._steering, now) or self.is_precise_scrolling(now)

    def steering(self) -> Steering:
        return self._steering.copy()

    def start(mut self) -> Effects[LinkEffect]:
        return step(self._state, LinkEvent.Start())

    def start_failed(mut self):
        _ = step(self._state, LinkEvent.StartFailed())

    def coast(mut self) -> Effects[LinkEffect]:
        return step(self._state, LinkEvent.Coast(self.period))

    def coast_immediate(mut self) -> Effects[LinkEffect]:
        if not self.fixed_refresh:
            self.vsync_anchor = OptPair()
        return step(self._state, LinkEvent.CoastImmediate())

    def coast_tick(mut self) -> Effects[LinkEffect]:
        return step(self._state, LinkEvent.CoastTick())

    def stop_if_expired(mut self, callback_expired: Bool) -> Effects[LinkEffect]:
        if callback_expired:
            match self._state:
                case LinkState.Coasting(_):
                    self._state = LinkState.Coasting(0)
                case _:
                    pass
        var effects = step(self._state, LinkEvent.StopIfExpired())
        if (not self.fixed_refresh) and not effects.is_empty():
            self.vsync_anchor = OptPair()
        return effects^

    def admit_once(mut self):
        _ = step_urgent(self.urgent, UrgentEvent.Request)

    def take_urgent(mut self) -> Bool:
        return not step_urgent(self.urgent, UrgentEvent.Consume).is_empty()

    def is_urgent(self) -> Bool:
        return self.urgent == UrgentAdmission.Armed

    def stop(mut self) -> Effects[LinkEffect]:
        _ = self.take_urgent()
        self.last_tick = OptPair()
        if not self.fixed_refresh:
            self.vsync_anchor = OptPair()
        self.precise_scroll_until = Optional[Int]()
        self.unphased_scroll_hold_until = Optional[Int]()
        self._drain.reset_queue()
        return step(self._state, LinkEvent.Stop())

    def note_submitted(mut self, drawable_seq: UInt64, target: Int, cpu_work: Int):
        self._drain.record_submitted(drawable_seq, target, cpu_work, self.period)

    def note_submitted_with_interval(
        mut self, drawable_seq: UInt64, target: Int, cpu_work: Int, tick_interval: Optional[Int]
    ):
        self._drain.record_submitted_with_interval(drawable_seq, target, cpu_work, self.period, tick_interval)

    def note_presented_drawable(mut self, drawable_seq: UInt64, presented_at: Optional[Int]):
        """Rust `note_presented(drawable_seq, presented_at)` (renamed: `presented(at)` is a different method)."""
        self._drain.record_presented(drawable_seq, presented_at, self.period)

    def note_transactional_frame(mut self):
        self._drain.cancel_pending_skip()

    def reset_drain(mut self):
        self._drain.reset_queue()

    def reset_display_drain(mut self):
        self._drain.reset_for_display()
        self.vsync_anchor = OptPair()

    def drain_diagnostics(self) -> DrainDiagnostics:
        return self._drain.diagnostics()

    def drain(self) -> PresentDrain:
        return self._drain.copy()

    def rollback_snapshot(self) -> ClaimRollback:
        return ClaimRollback(self.last_target, self.last_tick, self.vsync_anchor, self.urgent, self._drain.phase())

    def claim_with_rollback(mut self, tick: Optional[Int], now: Int) -> ClaimWithRollback:
        var rollback = self.rollback_snapshot()
        var opp = self.claim(tick, now)
        return ClaimWithRollback(opp^, rollback^)

    def unclaim(mut self, rollback: ClaimRollback):
        self.last_target = rollback.last_target
        self.last_tick = rollback.last_tick
        self.vsync_anchor = rollback.vsync_anchor
        self.urgent = rollback.urgent
        self._drain.restore_phase(rollback.drain_phase)

    def _near_vsync(self, now: Int) -> Bool:
        if not self.vsync_anchor.has:
            return False
        var anchor = self.vsync_anchor.a
        var seen_now = self.vsync_anchor.b
        var period_ns = self.period
        if period_ns == 0 or saturating_duration_since(now, seen_now) > VSYNC_ANCHOR_MAX_AGE:
            return False
        var until_ns: Int
        if anchor >= now:
            var rem = (anchor - now) % period_ns
            until_ns = period_ns if rem == 0 else rem
        else:
            until_ns = period_ns - (saturating_duration_since(now, anchor) % period_ns)
        return until_ns < period_ns // 4

    def claim(mut self, tick: Optional[Int], now: Int) -> Opportunity:
        return self.claim_with_skip(tick, False, now).opportunity.copy()

    def claim_with_skip(mut self, tick: Optional[Int], stale_tick: Bool, now: Int) -> ClaimSkip:
        if tick:
            self.vsync_anchor = OptPair.some(tick.value(), now)
        var period = self.frame_period_at(now)
        var urgent = self.take_urgent()
        var candidate: Opportunity
        var rejected_reason = Optional[PacingSkip]()
        if tick:
            var target = tick.value()
            var reason = permits_paced_with_reason(
                self.last_present, self.last_target, self.last_tick, target, now, period, self.period
            )
            if not reason:
                candidate = Opportunity.Tick(target)
            elif rested(self.last_present, self.last_target, now, period):
                if (not urgent) and self._near_vsync(now):
                    candidate = Opportunity.Wait()
                else:
                    candidate = Opportunity.Now()
                rejected_reason = reason
            else:
                candidate = Opportunity.Wait()
                rejected_reason = reason
        elif rested(self.last_present, self.last_target, now, period):
            if (not urgent) and self._near_vsync(now):
                candidate = Opportunity.Wait()
            else:
                candidate = Opportunity.Now()
        else:
            candidate = Opportunity.Wait()
            if stale_tick:
                rejected_reason = Optional[PacingSkip](PacingSkip.Stale)

        var next: Opportunity
        var skip = Optional[PacingSkip]()
        match candidate:
            case Opportunity.Tick(target):
                var was_rested = rested(self.last_present, self.last_target, now, self.period)
                var interactive = self._is_interactive(now)
                var dec = self._drain.on_tick_opportunity_with_input(
                    self.last_target, target, self.period, was_rested, urgent, interactive
                )
                if dec == TickDecision.Draw:
                    next = Opportunity.Tick(target)
                else:
                    self.last_target = Optional[Int](target)
                    self.last_tick = OptPair()
                    return ClaimSkip(Opportunity.Wait(), Optional[PacingSkip](PacingSkip.Drain))
            case Opportunity.Now():
                self._drain.on_gap()
                next = Opportunity.Now()
            case Opportunity.Wait():
                if urgent:
                    next = Opportunity.UrgentNow()
                else:
                    next = Opportunity.Wait()
                    skip = rejected_reason
            case Opportunity.UrgentNow():
                next = Opportunity.UrgentNow()
        match next:
            case Opportunity.Tick(target):
                self.last_target = Optional[Int](target)
                self.last_tick = OptPair.some(now, target)
            case Opportunity.Now() | Opportunity.UrgentNow():
                self.last_target = Optional[Int](now)
                self.last_tick = OptPair()
            case Opportunity.Wait():
                pass
        return ClaimSkip(next^, skip)

    def claim_slot_retry(
        mut self,
        tick: Optional[Int],
        stale_tick: Bool,
        now: Int,
        retry_target: Optional[Int],
        retry_urgent: Bool,
    ) -> ClaimSkip:
        if tick:
            var r = self.claim_with_skip(tick, stale_tick, now)
            if not r.opportunity.is_wait():
                return r^
        if retry_target:
            var orig_target = retry_target.value()
            if now < orig_target and Bool(self.last_target) and self.last_target.value() == orig_target:
                _ = self.take_urgent()
                return ClaimSkip(Opportunity.Tick(orig_target), Optional[PacingSkip]())
            if (not retry_urgent) and not self.is_urgent():
                var sk = Optional[PacingSkip]()
                if stale_tick:
                    sk = Optional[PacingSkip](PacingSkip.Stale)
                return ClaimSkip(Opportunity.Wait(), sk)
        if retry_urgent and not self.is_urgent():
            self.admit_once()
        return self.claim_with_skip(Optional[Int](), stale_tick, now)

    def defers_start(self, now: Int) -> Bool:
        return (not self.is_urgent()) and defers_start(
            self._state, self.last_present, self.last_target, now, self.frame_period_at(now)
        )

    def tick_after(self, now: Int) -> Int:
        var t = checked_add(now, self.frame_period_at(now))
        if t:
            return t.value()
        return now

    def presented(mut self, at: Int):
        var period = self.frame_period_at(at)
        if self.last_tick.has and saturating_duration_since(at, self.last_tick.a) >= period:
            self.last_tick = OptPair()
        self.last_present = Optional[Int](at)
        if self.last_target and at > self.last_target.value():
            self.last_target = Optional[Int](at)
        step_steering(self._steering, SteeringEvent.Presented(at))
