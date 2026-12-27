# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/drain.rs and drain/plateau.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure, clock-injected presentation-queue drain tracker (`PresentDrain`) and its plateau tracker.

Instants/durations are `Int` nanoseconds (pacing_time.mojo). Deviations: `plateau.rs`'s `impl
PresentDrain` block lives in this same file; the u8/u16 counters are `Int` with explicit saturation
at 255 / 65535; u64 counters are `Int`; the in-flight ring's `Option<InFlightEntry>` slots are
entries with a `valid` flag; `PlateauTracker.pending_hold` is `has_hold` + `hold_lag_before` +
`hold_remaining`; `PacingRing` entries are two parallel lists (`seqs`, `ats`).
"""
from rune_core.pacing_time import saturating_add, saturating_sub, saturating_mul, saturating_duration_since, abs_diff

# plateau.rs constants
comptime PROBE_HOLD_FRAMES: Int = 30
comptime PLATEAU_CLEAR_CONFIRM_FRAMES: Int = 30
comptime PLATEAU_REBOUND_CONFIRM: Int = 2
comptime INITIAL_COOLDOWN: Int = 4
comptime MAX_COOLDOWN: Int = 480

comptime PACING_RING_CAP: Int = 8
comptime IN_FLIGHT_CAP: Int = 8
comptime LATE_CONFIRM_FRAMES: Int = 2
comptime FLOOR_LOWER_CONFIRM_FRAMES: Int = 3
comptime MAX_STATIC_FLOOR_PERIODS: Int = 4
comptime U16_MAX: Int = 65535


def _sat_u8(v: Int) -> Int:
    return min(v, 255)


def _sat_u16(v: Int) -> Int:
    return min(v, U16_MAX)


def next_backoff_cooldown(current: Int) -> Int:
    if current < 32:
        return _sat_u16(current * 2)
    if current < 60:
        return 60
    var doubled = _sat_u16(current * 2)
    if doubled > MAX_COOLDOWN:
        return MAX_COOLDOWN
    return doubled


def late_threshold(hw_period: Int) -> Int:
    if hw_period > Int.max // 3:
        return saturating_sub(hw_period, hw_period // 4)
    return hw_period * 3 // 4


def improve_margin(hw_period: Int) -> Int:
    return hw_period // 2


def natural_gap_threshold(hw_period: Int) -> Int:
    if hw_period > Int.max // 7:
        return saturating_add(hw_period, late_threshold(hw_period))
    return hw_period * 7 // 4


def is_transitional_interval(tick_interval: Optional[Int], hw_period: Int) -> Bool:
    if tick_interval:
        return abs_diff(tick_interval.value(), hw_period) > hw_period // 4
    return False


def duration_us_u32(d: Int) -> Int:
    var us = d // 1000
    if us > 4294967295:
        return 4294967295
    return us


struct PacingRing(Copyable):
    """Zero-allocation ring of recent `(drawable_seq, presentedTime)` completions."""
    var seqs: List[UInt64]
    var ats: List[Float64]
    var head: Int
    var len: Int

    def __init__(out self):
        self.seqs = List[UInt64]()
        self.ats = List[Float64]()
        for _ in range(PACING_RING_CAP):
            self.seqs.append(0)
            self.ats.append(0.0)
        self.head = 0
        self.len = 0

    def push(mut self, seq: UInt64, at: Float64):
        if self.len == PACING_RING_CAP:
            self.seqs[self.head] = seq
            self.ats[self.head] = at
            self.head = (self.head + 1) % PACING_RING_CAP
        else:
            var i = (self.head + self.len) % PACING_RING_CAP
            self.seqs[i] = seq
            self.ats[i] = at
            self.len += 1

    def drain_into(mut self, mut out_seqs: List[UInt64], mut out_ats: List[Float64]) -> Int:
        """Writes the entries in order into the first `count` slots of the (8-long) outputs."""
        var count = self.len
        for i in range(count):
            var j = (self.head + i) % PACING_RING_CAP
            out_seqs[i] = self.seqs[j]
            out_ats[i] = self.ats[j]
        self.head = 0
        self.len = 0
        return count

    def clear(mut self):
        self.head = 0
        self.len = 0


@fieldwise_init
struct DrainDiagnostics(Copyable, ImplicitlyCopyable, Equatable):
    var drain_floor_us: Int
    var drain_plateau_us: Int
    var drain_last_pre_skip_lag_us: Int
    var drain_last_post_skip_lag_us: Int
    var drain_probes_improved: Int
    var drain_probes_unchanged: Int
    var drain_probes_inconclusive: Int
    var drain_floor_latches: Int

    def __init__(out self):
        self.drain_floor_us = 0
        self.drain_plateau_us = 0
        self.drain_last_pre_skip_lag_us = 0
        self.drain_last_post_skip_lag_us = 0
        self.drain_probes_improved = 0
        self.drain_probes_unchanged = 0
        self.drain_probes_inconclusive = 0
        self.drain_floor_latches = 0

    def saturating_add(self, other: DrainDiagnostics) -> DrainDiagnostics:
        return DrainDiagnostics(
            other.drain_floor_us,
            other.drain_plateau_us,
            other.drain_last_pre_skip_lag_us,
            other.drain_last_post_skip_lag_us,
            saturating_add(self.drain_probes_improved, other.drain_probes_improved),
            saturating_add(self.drain_probes_unchanged, other.drain_probes_unchanged),
            saturating_add(self.drain_probes_inconclusive, other.drain_probes_inconclusive),
            saturating_add(self.drain_floor_latches, other.drain_floor_latches),
        )

    def __eq__(self, o: DrainDiagnostics) -> Bool:
        return (
            self.drain_floor_us == o.drain_floor_us
            and self.drain_plateau_us == o.drain_plateau_us
            and self.drain_last_pre_skip_lag_us == o.drain_last_pre_skip_lag_us
            and self.drain_last_post_skip_lag_us == o.drain_last_post_skip_lag_us
            and self.drain_probes_improved == o.drain_probes_improved
            and self.drain_probes_unchanged == o.drain_probes_unchanged
            and self.drain_probes_inconclusive == o.drain_probes_inconclusive
            and self.drain_floor_latches == o.drain_floor_latches
        )


enum TickDecision(Copyable, ImplicitlyCopyable, Equatable):
    case Draw
    case Skip


union DrainPhase(Copyable):
    case Monitoring(Int, Int, Int)  # consecutive_late, cooldown_left, next_cooldown
    case PendingSkip(Int, Int)  # lag_before, next_cooldown
    case AwaitingProbe(UInt64, Int, Int)  # after_seq, lag_before, next_cooldown
    case Deferred(Int)  # next_cooldown

    def next_cooldown(self) -> Int:
        match self:
            case DrainPhase.Monitoring(_, _, n):
                return n
            case DrainPhase.PendingSkip(_, n):
                return n
            case DrainPhase.AwaitingProbe(_, _, n):
                return n
            case DrainPhase.Deferred(n):
                return n

    def is_awaiting_probe(self) -> Bool:
        match self:
            case DrainPhase.AwaitingProbe(_, _, _):
                return True
            case _:
                return False

    def __eq__(self, o: DrainPhase) -> Bool:
        match self:
            case DrainPhase.Monitoring(a, b, c):
                match o:
                    case DrainPhase.Monitoring(d, e, f):
                        return a == d and b == e and c == f
                    case _:
                        return False
            case DrainPhase.PendingSkip(a, b):
                match o:
                    case DrainPhase.PendingSkip(d, e):
                        return a == d and b == e
                    case _:
                        return False
            case DrainPhase.AwaitingProbe(a, b, c):
                match o:
                    case DrainPhase.AwaitingProbe(d, e, f):
                        return a == d and b == e and c == f
                    case _:
                        return False
            case DrainPhase.Deferred(a):
                match o:
                    case DrainPhase.Deferred(d):
                        return a == d
                    case _:
                        return False


def monitoring(cooldown_left: Int, next_cooldown: Int) -> DrainPhase:
    return DrainPhase.Monitoring(0, cooldown_left, next_cooldown)


def drain_phase_default() -> DrainPhase:
    return monitoring(0, INITIAL_COOLDOWN)


@fieldwise_init
struct InFlightEntry(Copyable, ImplicitlyCopyable):
    var valid: Bool
    var seq: UInt64
    var target: Int
    var overran_cpu: Bool
    var transitional: Bool

    def __init__(out self):
        self.valid = False
        self.seq = 0
        self.target = 0
        self.overran_cpu = False
        self.transitional = False


struct PlateauTracker(Copyable):
    var awaiting_skip_probe: Bool
    var has_hold: Bool
    var hold_lag_before: Int
    var hold_remaining: Int
    var rebound_streak: Int
    var clear_streak: Int
    var has_plateau: Bool
    var plateau_value: Int

    def __init__(out self):
        self.awaiting_skip_probe = False
        self.has_hold = False
        self.hold_lag_before = 0
        self.hold_remaining = 0
        self.rebound_streak = 0
        self.clear_streak = 0
        self.has_plateau = False
        self.plateau_value = 0

    def failed_plateau(self) -> Optional[Int]:
        if self.has_plateau:
            return Optional[Int](self.plateau_value)
        return Optional[Int]()

    def has_active_backoff(self) -> Bool:
        return self.has_plateau or self.rebound_streak > 0

    def above_plateau(self, lag: Int, threshold: Int) -> Bool:
        return self.has_plateau and lag > saturating_add(self.plateau_value, threshold)

    def should_defer(self, lag_before: Int, threshold: Int) -> Bool:
        return self.has_plateau and not self.above_plateau(lag_before, threshold)

    def arm_probe(mut self, from_skip: Bool):
        self.awaiting_skip_probe = from_skip

    def clear_awaiting_skip(mut self):
        self.awaiting_skip_probe = False

    def reset_hold_remaining(mut self):
        if self.has_hold:
            self.hold_remaining = PROBE_HOLD_FRAMES

    def reset_clear_streak(mut self):
        self.clear_streak = 0

    def set_plateau(mut self, plateau: Optional[Int]):
        if plateau:
            self.has_plateau = True
            self.plateau_value = plateau.value()
        else:
            self.has_plateau = False
            self.plateau_value = 0
        self.rebound_streak = 0
        self.clear_streak = 0

    def note_on_time_clear(mut self) -> Bool:
        self.clear_streak = _sat_u16(self.clear_streak + 1)
        if self.clear_streak >= PLATEAU_CLEAR_CONFIRM_FRAMES:
            self.set_plateau(Optional[Int]())
            return True
        return False

    def take_hold(mut self) -> Bool:
        var had = self.has_hold
        self.has_hold = False
        return had

    def cancel_hold_inconclusive(mut self) -> Bool:
        self.clear_streak = 0
        var had = self.take_hold()
        if had:
            self.rebound_streak = 0
        return had

    def reset_after_gap(mut self) -> Bool:
        self.clear_streak = 0
        self.rebound_streak = 0
        return self.take_hold()

    def reset_queue(mut self):
        self.awaiting_skip_probe = False
        self.has_hold = False
        self.rebound_streak = 0
        self.clear_streak = 0

    def reset_for_display(mut self):
        self = PlateauTracker()


struct PresentDrain(Copyable):
    var in_flight: List[InFlightEntry]
    var head: Int
    var len: Int
    var last_submitted_seq: UInt64
    var _phase: DrainPhase
    var plateau: PlateauTracker
    var has_min_seen: Bool
    var _min_seen_lag: Int
    var _floor: Int
    var steady_lags: List[Int]
    var steady_lag_len: Int
    var confirm_after_seq: UInt64
    var deferred_after_seq: UInt64
    var deferred_spike: Bool
    var has_pre: Bool
    var last_pre_skip_lag: Int
    var has_post: Bool
    var last_post_skip_lag: Int
    var drain_probes_improved: Int
    var drain_probes_unchanged: Int
    var drain_probes_inconclusive: Int
    var drain_floor_latches: Int

    def __init__(out self):
        self.in_flight = List[InFlightEntry]()
        for _ in range(IN_FLIGHT_CAP):
            self.in_flight.append(InFlightEntry())
        self.head = 0
        self.len = 0
        self.last_submitted_seq = 0
        self._phase = DrainPhase.Monitoring(0, 0, INITIAL_COOLDOWN)
        self.plateau = PlateauTracker()
        self.has_min_seen = False
        self._min_seen_lag = 0
        self._floor = 0
        self.steady_lags = List[Int]()
        for _ in range(FLOOR_LOWER_CONFIRM_FRAMES):
            self.steady_lags.append(0)
        self.steady_lag_len = 0
        self.confirm_after_seq = 0
        self.deferred_after_seq = 0
        self.deferred_spike = False
        self.has_pre = False
        self.last_pre_skip_lag = 0
        self.has_post = False
        self.last_post_skip_lag = 0
        self.drain_probes_improved = 0
        self.drain_probes_unchanged = 0
        self.drain_probes_inconclusive = 0
        self.drain_floor_latches = 0

    def phase(self) -> DrainPhase:
        return self._phase.copy()

    def restore_phase(mut self, phase: DrainPhase):
        self._phase = phase.copy()
        self.deferred_spike = False
        if not phase.is_awaiting_probe():
            self.plateau.clear_awaiting_skip()

    def floor(self) -> Int:
        return self._floor

    def min_seen_lag(self) -> Optional[Int]:
        if self.has_min_seen:
            return Optional[Int](self._min_seen_lag)
        return Optional[Int]()

    def failed_plateau(self) -> Optional[Int]:
        return self.plateau.failed_plateau()

    def diagnostics(self) -> DrainDiagnostics:
        var plateau_us = 0
        var p = self.plateau.failed_plateau()
        if p:
            plateau_us = duration_us_u32(p.value())
        return DrainDiagnostics(
            duration_us_u32(self._floor),
            plateau_us,
            duration_us_u32(self.last_pre_skip_lag) if self.has_pre else 0,
            duration_us_u32(self.last_post_skip_lag) if self.has_post else 0,
            self.drain_probes_improved,
            self.drain_probes_unchanged,
            self.drain_probes_inconclusive,
            self.drain_floor_latches,
        )

    def _reset_steady_lag_window(mut self):
        self.steady_lag_len = 0

    def _reset_after_gap(mut self):
        self.steady_lag_len = 0
        if self.plateau.reset_after_gap():
            self.drain_probes_inconclusive = saturating_add(self.drain_probes_inconclusive, 1)
        self.confirm_after_seq = max(self.confirm_after_seq, self.last_submitted_seq)
        self.deferred_spike = False
        match self._phase:
            case DrainPhase.Deferred(_):
                self.deferred_after_seq = max(self.deferred_after_seq, self.last_submitted_seq)
            case _:
                pass

    def _push_steady_lag(mut self, lag: Int) -> Optional[Int]:
        var cnt = self.steady_lag_len
        var n = len(self.steady_lags)
        if cnt < n:
            self.steady_lags[cnt] = lag
            self.steady_lag_len += 1
            if self.steady_lag_len < n:
                return Optional[Int]()
        else:
            for i in range(1, n):
                self.steady_lags[i - 1] = self.steady_lags[i]
            self.steady_lags[cnt - 1] = lag
        var m = self.steady_lags[0]
        for i in range(1, n):
            m = max(m, self.steady_lags[i])
        return Optional[Int](m)

    def _clear_in_flight(mut self):
        for i in range(IN_FLIGHT_CAP):
            self.in_flight[i] = InFlightEntry()
        self.head = 0
        self.len = 0

    def reset_queue(mut self):
        self._clear_in_flight()
        var kept_cd = INITIAL_COOLDOWN
        if self.plateau.has_plateau:
            kept_cd = self._phase.next_cooldown()
        self.plateau.reset_queue()
        self._reset_steady_lag_window()
        self.confirm_after_seq = 0
        self.deferred_after_seq = 0
        self.deferred_spike = False
        self._phase = monitoring(0, kept_cd)

    def reset_for_display(mut self):
        self._clear_in_flight()
        self._phase = drain_phase_default()
        self.plateau.reset_for_display()
        self.has_min_seen = False
        self._min_seen_lag = 0
        self._floor = 0
        self._reset_steady_lag_window()
        self.confirm_after_seq = 0
        self.deferred_after_seq = 0
        self.deferred_spike = False
        self.has_pre = False
        self.has_post = False

    def cancel_pending_skip(mut self):
        match self._phase:
            case DrainPhase.PendingSkip(_, next_cooldown):
                self._phase = DrainPhase.Monitoring(0, 0, next_cooldown)
            case _:
                pass

    def record_submitted(mut self, drawable_seq: UInt64, target: Int, cpu_work: Int, hw_period: Int):
        self.record_submitted_with_interval(drawable_seq, target, cpu_work, hw_period, Optional[Int]())

    def record_submitted_with_interval(
        mut self,
        drawable_seq: UInt64,
        target: Int,
        cpu_work: Int,
        hw_period: Int,
        tick_interval: Optional[Int],
    ):
        if drawable_seq == 0 or hw_period == 0:
            return
        var entry = InFlightEntry(
            True, drawable_seq, target, cpu_work >= hw_period, is_transitional_interval(tick_interval, hw_period)
        )
        if self.len == IN_FLIGHT_CAP:
            self.in_flight[self.head] = entry
            self.head = (self.head + 1) % IN_FLIGHT_CAP
        else:
            var tail = (self.head + self.len) % IN_FLIGHT_CAP
            self.in_flight[tail] = entry
            self.len += 1
        self.last_submitted_seq = max(self.last_submitted_seq, drawable_seq)

    def _pop_matching(mut self, seq: UInt64) -> Optional[InFlightEntry]:
        while self.len > 0:
            var entry = self.in_flight[self.head]
            if not entry.valid:
                return Optional[InFlightEntry]()
            if entry.seq > seq:
                return Optional[InFlightEntry]()
            self.in_flight[self.head] = InFlightEntry()
            self.head = (self.head + 1) % IN_FLIGHT_CAP
            self.len -= 1
            if entry.seq == seq:
                return Optional[InFlightEntry](entry)
        return Optional[InFlightEntry]()

    def record_presented(mut self, drawable_seq: UInt64, presented_at: Optional[Int], hw_period: Int):
        if drawable_seq == 0 or hw_period == 0:
            return
        var popped = self._pop_matching(drawable_seq)
        if not popped:
            return
        var entry = popped.value()
        if entry.transitional:
            self._reset_steady_lag_window()
            return
        if not presented_at:
            self._reset_steady_lag_window()
            if self.plateau.cancel_hold_inconclusive():
                self.drain_probes_inconclusive = saturating_add(self.drain_probes_inconclusive, 1)
            var ph = self._phase.copy()
            match ph:
                case DrainPhase.Monitoring(_, cooldown_left, next_cooldown):
                    self._phase = monitoring(cooldown_left, next_cooldown)
                case DrainPhase.PendingSkip(_, next_cooldown):
                    self._phase = monitoring(0, next_cooldown)
                case DrainPhase.AwaitingProbe(after_seq, _, next_cooldown):
                    if entry.seq > after_seq:
                        self.plateau.clear_awaiting_skip()
                        self.drain_probes_inconclusive = saturating_add(self.drain_probes_inconclusive, 1)
                        self._phase = monitoring(0, next_cooldown)
                case DrainPhase.Deferred(_):
                    self.deferred_spike = False
            return
        var shown = presented_at.value()
        var lag = saturating_duration_since(shown, entry.target)
        var threshold = late_threshold(hw_period)
        var improve = improve_margin(hw_period)

        if entry.overran_cpu:
            self._reset_steady_lag_window()
            if self.plateau.cancel_hold_inconclusive():
                self.drain_probes_inconclusive = saturating_add(self.drain_probes_inconclusive, 1)
            self.deferred_spike = False
            var ph = self._phase.copy()
            match ph:
                case DrainPhase.AwaitingProbe(after_seq, _, next_cooldown):
                    if entry.seq > after_seq:
                        self.plateau.clear_awaiting_skip()
                        self.drain_probes_inconclusive = saturating_add(self.drain_probes_inconclusive, 1)
                        self._phase = monitoring(0, next_cooldown)
                case _:
                    pass
            return

        if entry.seq > self.confirm_after_seq:
            var confirmed = self._push_steady_lag(lag)
            if confirmed:
                var c = confirmed.value()
                if self.has_min_seen:
                    self._min_seen_lag = min(self._min_seen_lag, c)
                else:
                    self._min_seen_lag = c
                    self.has_min_seen = True
                self._floor = min(self._floor, c)

        var is_late = saturating_sub(lag, self._floor) > threshold
        if (not is_late) and not self._phase.is_awaiting_probe():
            self._on_on_time_non_probe(entry.seq)
            return

        var ph2 = self._phase.copy()
        match ph2:
            case DrainPhase.Monitoring(consecutive_late0, cooldown_left0, next_cooldown):
                var consecutive_late = consecutive_late0
                var cooldown_left = cooldown_left0
                self.plateau.reset_clear_streak()
                if cooldown_left > 0 and not self.plateau.above_plateau(lag, threshold):
                    cooldown_left -= 1
                    self._phase = monitoring(cooldown_left, next_cooldown)
                    return
                consecutive_late = _sat_u8(consecutive_late + 1)
                if consecutive_late >= LATE_CONFIRM_FRAMES:
                    self._on_confirmed_late(lag, next_cooldown, hw_period, threshold, improve)
                else:
                    self.plateau.reset_hold_remaining()
                    self._phase = DrainPhase.Monitoring(consecutive_late, cooldown_left, next_cooldown)
            case DrainPhase.PendingSkip(_, _):
                self.plateau.reset_clear_streak()
            case DrainPhase.Deferred(_):
                if entry.seq > self.deferred_after_seq:
                    self.plateau.reset_clear_streak()
                    self.deferred_spike = self.plateau.above_plateau(lag, threshold)
            case DrainPhase.AwaitingProbe(after_seq, lag_before, next_cooldown):
                if entry.seq > after_seq:
                    self._on_probe_presented(lag, lag_before, next_cooldown, hw_period, threshold, improve, is_late)

    def on_gap(mut self):
        self._reset_after_gap()
        var ph = self._phase.copy()
        match ph:
            case DrainPhase.PendingSkip(lag_before, next_cooldown):
                self.plateau.arm_probe(False)
                self._phase = DrainPhase.AwaitingProbe(self.last_submitted_seq, lag_before, next_cooldown)
            case DrainPhase.Monitoring(_, cooldown_left, next_cooldown):
                self._phase = monitoring(cooldown_left, next_cooldown)
            case _:
                pass

    def on_tick_opportunity(
        mut self, last_target: Optional[Int], target: Int, hw_period: Int, was_rested: Bool, urgent: Bool
    ) -> TickDecision:
        return self.on_tick_opportunity_with_input(last_target, target, hw_period, was_rested, urgent, True)

    def on_tick_opportunity_with_input(
        mut self,
        last_target: Optional[Int],
        target: Int,
        hw_period: Int,
        was_rested: Bool,
        urgent: Bool,
        interactive: Bool,
    ) -> TickDecision:
        if hw_period == 0:
            return TickDecision.Draw
        var natural_gap = was_rested
        if not natural_gap:
            if not last_target:
                natural_gap = True
            else:
                natural_gap = saturating_duration_since(target, last_target.value()) >= natural_gap_threshold(hw_period)
        if natural_gap:
            self._reset_after_gap()
        var ph = self._phase.copy()
        match ph:
            case DrainPhase.PendingSkip(lag_before, next_cooldown):
                if urgent and not natural_gap:
                    return TickDecision.Draw
                if (not natural_gap) and (not interactive) and self.plateau.should_defer(lag_before, late_threshold(hw_period)):
                    self.deferred_after_seq = self.last_submitted_seq
                    self.deferred_spike = False
                    self._phase = DrainPhase.Deferred(next_cooldown)
                    return TickDecision.Draw
                self.plateau.arm_probe(not natural_gap)
                self._phase = DrainPhase.AwaitingProbe(self.last_submitted_seq, lag_before, next_cooldown)
                if natural_gap:
                    return TickDecision.Draw
                return TickDecision.Skip
            case DrainPhase.Monitoring(_, cooldown_left, next_cooldown):
                if natural_gap:
                    self._phase = monitoring(cooldown_left, next_cooldown)
                return TickDecision.Draw
            case DrainPhase.Deferred(next_cooldown):
                var spike = self.deferred_spike
                self.deferred_spike = False
                if interactive:
                    self._phase = monitoring(0, MAX_COOLDOWN)
                elif spike:
                    self._phase = DrainPhase.Monitoring(1, 0, next_cooldown)
                return TickDecision.Draw
            case DrainPhase.AwaitingProbe(_, _, _):
                return TickDecision.Draw

    # --- plateau.rs `impl PresentDrain` ---

    def _record_partial_improvement(mut self, lag: Int, next_cd: Int, threshold: Int):
        self.drain_probes_improved = saturating_add(self.drain_probes_improved, 1)
        var below = self.plateau.should_defer(lag, threshold)
        if below:
            self._phase = monitoring(next_cd, next_cd)
        else:
            var chained = INITIAL_COOLDOWN
            if self.plateau.has_active_backoff():
                chained = next_cd
            self._phase = DrainPhase.PendingSkip(lag, chained)

    def _record_unchanged_probe(mut self, lag: Int, lag_before: Int, next_cd: Int, hw_period: Int, improve: Int):
        self.drain_probes_unchanged = saturating_add(self.drain_probes_unchanged, 1)
        var seen_lower = self.has_min_seen and saturating_add(self._min_seen_lag, improve) <= lag
        if (not seen_lower) and lag <= saturating_mul(hw_period, MAX_STATIC_FLOOR_PERIODS):
            self._floor = lag
            self._reset_steady_lag_window()
            self.plateau.set_plateau(Optional[Int]())
            self.drain_floor_latches = saturating_add(self.drain_floor_latches, 1)
            self._phase = drain_phase_default()
        else:
            self.plateau.set_plateau(Optional[Int](min(lag, lag_before)))
            self._phase = monitoring(next_cd, next_backoff_cooldown(next_cd))

    def _on_on_time_non_probe(mut self, seq: UInt64):
        self.deferred_spike = False
        if self.plateau.has_hold:
            if self.plateau.hold_remaining <= 1:
                self.plateau.has_hold = False
                self.plateau.set_plateau(Optional[Int]())
                self.drain_probes_improved = saturating_add(self.drain_probes_improved, 1)
                self._phase = drain_phase_default()
            else:
                self.plateau.hold_remaining -= 1
                self._phase = monitoring(0, self._phase.next_cooldown())
            return
        if (not self.plateau.has_active_backoff()) or (seq > self.confirm_after_seq and self.plateau.note_on_time_clear()):
            self._phase = drain_phase_default()
            return
        var ph = self._phase.copy()
        match ph:
            case DrainPhase.Monitoring(_, cooldown_left, next_cooldown):
                self._phase = monitoring(cooldown_left, next_cooldown)
            case DrainPhase.PendingSkip(_, next_cooldown):
                self._phase = monitoring(next_cooldown, next_cooldown)
            case _:
                pass

    def _on_confirmed_late(mut self, lag: Int, next_cd: Int, hw_period: Int, threshold: Int, improve: Int):
        if not self.plateau.has_hold:
            self._phase = DrainPhase.PendingSkip(lag, next_cd)
            return
        var hold_lag_before = self.plateau.hold_lag_before
        self.plateau.has_hold = False
        self.plateau.clear_streak = 0
        if saturating_add(lag, improve) <= hold_lag_before:
            self._record_partial_improvement(lag, next_cd, threshold)
        elif self.plateau.has_plateau or self.plateau.rebound_streak + 1 >= PLATEAU_REBOUND_CONFIRM:
            var rebound = min(lag, hold_lag_before)
            self._record_unchanged_probe(rebound, hold_lag_before, next_cd, hw_period, improve)
        else:
            self.plateau.rebound_streak = _sat_u8(self.plateau.rebound_streak + 1)
            self.drain_probes_unchanged = saturating_add(self.drain_probes_unchanged, 1)
            self._phase = monitoring(next_cd, next_backoff_cooldown(next_cd))

    def _on_probe_presented(
        mut self,
        lag: Int,
        lag_before: Int,
        next_cd: Int,
        hw_period: Int,
        threshold: Int,
        improve: Int,
        is_late: Bool,
    ):
        var from_skip = self.plateau.awaiting_skip_probe
        self.plateau.awaiting_skip_probe = False
        self.has_pre = True
        self.last_pre_skip_lag = lag_before
        self.has_post = True
        self.last_post_skip_lag = lag
        if not is_late:
            if from_skip:
                self.plateau.has_hold = True
                self.plateau.hold_lag_before = lag_before
                self.plateau.hold_remaining = PROBE_HOLD_FRAMES - 1
                self.plateau.clear_streak = 0
                self._phase = monitoring(0, next_cd)
            else:
                self.drain_probes_improved = saturating_add(self.drain_probes_improved, 1)
                var cleared = (not self.plateau.has_active_backoff()) or self.plateau.note_on_time_clear()
                if cleared:
                    self._phase = drain_phase_default()
                else:
                    self._phase = monitoring(next_cd, next_cd)
            return
        self.plateau.clear_streak = 0
        if saturating_add(lag, improve) <= lag_before:
            self._record_partial_improvement(lag, next_cd, threshold)
        else:
            self._record_unchanged_probe(lag, lag_before, next_cd, hw_period, improve)
