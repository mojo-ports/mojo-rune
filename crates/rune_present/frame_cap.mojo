# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/frame_cap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-platform user-steering tracker (`Steering`) and the Windows/Linux redraw rate limiter (`FrameCap`).

Instants and durations are `Int` nanoseconds (see pacing_time.mojo). `Option<Duration>` is
`Optional[Int]`. Deviations: `SteeredRun::None` is `SteeredRun.NoRun` (`None` is a Mojo keyword);
`step_steering` returns no effects (its effect enum is empty upstream) so it returns nothing.
`FrameCap::clamp_runtime_deadline`'s `poll` argument `Option<(Option<Instant>, Instant)>` is
`has_poll` + `polled: Optional[Int]` + `due`.
"""
from rune_core.pacing_time import (
    from_millis,
    from_secs,
    saturating_duration_since,
    checked_add,
    opt_min,
)

comptime STEERED_IDLE: Int = 600_000_000
comptime STEERED_RUN_GAP: Int = 100_000_000
comptime STEERED_RUN_MAX: Int = 2_000_000_000


union SteeredRun(Copyable):
    case NoRun()
    case Active(Int)  # last_present


union Steering(Copyable):
    case Ambient()
    case Steered(Int, SteeredRun)  # last_input, run


def steering_default() -> Steering:
    return Steering.Ambient()


def is_steered(s: Steering, now: Int) -> Bool:
    """`Steering::is_steered`."""
    match s:
        case Steering.Ambient():
            return False
        case Steering.Steered(last_input, run):
            var since_input = saturating_duration_since(now, last_input)
            if since_input <= STEERED_IDLE:
                return True
            if since_input > STEERED_RUN_MAX:
                return False
            match run:
                case SteeredRun.Active(last_present):
                    return saturating_duration_since(now, last_present) <= STEERED_RUN_GAP
                case _:
                    return False


union SteeringEvent(Copyable):
    case Input(Int)
    case Presented(Int)
    case FocusLost()


def advance_steering(mut state: Steering, event: SteeringEvent):
    match event:
        case SteeringEvent.FocusLost():
            state = Steering.Ambient()
        case SteeringEvent.Input(at):
            var run = SteeredRun.NoRun()
            match state:
                case Steering.Steered(_, SteeredRun.Active(last_present)):
                    if saturating_duration_since(at, last_present) <= STEERED_RUN_GAP:
                        run = SteeredRun.Active(last_present)
                case _:
                    pass
            state = Steering.Steered(at, run^)
        case SteeringEvent.Presented(at):
            match state:
                case Steering.Steered(last_input, run):
                    var next_run = SteeredRun.NoRun()
                    match run:
                        case SteeredRun.NoRun():
                            if saturating_duration_since(at, last_input) <= STEERED_RUN_GAP:
                                next_run = SteeredRun.Active(at)
                        case SteeredRun.Active(last_present):
                            if saturating_duration_since(at, last_present) <= STEERED_RUN_GAP:
                                next_run = SteeredRun.Active(at)
                    var candidate = Steering.Steered(last_input, next_run^)
                    if is_steered(candidate, at):
                        state = candidate^
                    else:
                        state = Steering.Ambient()
                case Steering.Ambient():
                    pass


def step_steering(mut state: Steering, event: SteeringEvent):
    """Pure transition for `Steering`."""
    advance_steering(state, event)


struct FrameCapDecision(Copyable, ImplicitlyCopyable):
    """`Allow` (`defer == False`) or `Defer { until }`."""
    var defer: Bool
    var until: Int

    def __init__(out self, defer: Bool, until: Int):
        self.defer = defer
        self.until = until

    @staticmethod
    def allow() -> FrameCapDecision:
        return FrameCapDecision(False, 0)

    @staticmethod
    def deferred(until: Int) -> FrameCapDecision:
        return FrameCapDecision(True, until)

    def __eq__(self, o: FrameCapDecision) -> Bool:
        return self.defer == o.defer and self.until == o.until


struct FrameCap(Copyable):
    var ambient_period: Optional[Int]
    var unfocused_period: Optional[Int]
    var _focused: Bool
    var _steering: Steering
    var last_frame: Optional[Int]
    var _deferred: Bool
    var urgent: Bool

    def __init__(out self):
        """`FrameCap::default()`: uncapped, focused."""
        self.ambient_period = Optional[Int]()
        self.unfocused_period = Optional[Int]()
        self._focused = True
        self._steering = Steering.Ambient()
        self.last_frame = Optional[Int]()
        self._deferred = False
        self.urgent = False

    def __init__(out self, ambient_period: Optional[Int], unfocused_period: Optional[Int], focused: Bool):
        """`FrameCap::new` (`None` or zero = uncapped)."""
        self.ambient_period = Self._nonzero(ambient_period)
        self.unfocused_period = Self._nonzero(unfocused_period)
        self._focused = focused
        self._steering = Steering.Ambient()
        self.last_frame = Optional[Int]()
        self._deferred = False
        self.urgent = False

    @staticmethod
    def new(ambient_period: Optional[Int], unfocused_period: Optional[Int], focused: Bool) -> FrameCap:
        return FrameCap(ambient_period, unfocused_period, focused)

    @staticmethod
    def _nonzero(p: Optional[Int]) -> Optional[Int]:
        if p and p.value() == 0:
            return Optional[Int]()
        return p

    def enabled(self) -> Bool:
        return Bool(self.ambient_period) or Bool(self.unfocused_period)

    def deferred(self) -> Bool:
        return self._deferred

    def focused(self) -> Bool:
        return self._focused

    def steering(self) -> Steering:
        return self._steering.copy()

    def cap_period_at(self, now: Int) -> Optional[Int]:
        if is_steered(self._steering, now):
            return Optional[Int]()
        var unfocused = Optional[Int]()
        if not self._focused:
            unfocused = self.unfocused_period
        if self.ambient_period and unfocused:
            return Optional[Int](max(self.ambient_period.value(), unfocused.value()))
        if self.ambient_period:
            return self.ambient_period
        return unfocused

    def next_allowed_at(self, now: Int) -> Optional[Int]:
        if self.urgent:
            return Optional[Int]()
        if not self.last_frame:
            return Optional[Int]()
        var period = self.cap_period_at(now)
        if not period:
            return Optional[Int]()
        var due = checked_add(self.last_frame.value(), period.value())
        if not due:
            return Optional[Int]()
        if due.value() > now:
            return due
        return Optional[Int]()

    def request_at(mut self, now: Int) -> FrameCapDecision:
        if self.urgent:
            self.urgent = False
            self._deferred = False
            return FrameCapDecision.allow()
        var n = self.next_allowed_at(now)
        if n:
            self._deferred = True
            return FrameCapDecision.deferred(n.value())
        self._deferred = False
        return FrameCapDecision.allow()

    def deadline(self, now: Int) -> Optional[Int]:
        if not self._deferred:
            return Optional[Int]()
        var n = self.next_allowed_at(now)
        if n:
            return n
        return Optional[Int](now)

    def take_due(mut self, now: Int) -> Bool:
        if not self._deferred or Bool(self.next_allowed_at(now)):
            return False
        self._deferred = False
        return True

    def note_input(mut self, at: Int) -> Bool:
        advance_steering(self._steering, SteeringEvent.Input(at))
        if self._deferred:
            self._deferred = False
            return True
        return False

    def set_focused(mut self, focused: Bool) -> Bool:
        var gained = (not self._focused) and focused
        self._focused = focused
        if not focused:
            self.urgent = False
            advance_steering(self._steering, SteeringEvent.FocusLost())
            return False
        if gained and self.enabled():
            self.urgent = True
            if self._deferred:
                self._deferred = False
                return True
        return False

    def admit_once(mut self) -> Bool:
        if not self.enabled():
            return False
        self.urgent = True
        if self._deferred:
            self._deferred = False
            return True
        return False

    def is_urgent(self) -> Bool:
        return self.urgent

    def arm_urgent(mut self):
        if self.enabled():
            self.urgent = True

    def _advance_anchor(mut self, frame_start: Int):
        self.urgent = False
        self._deferred = False
        var next_anchor = frame_start
        var period = self.cap_period_at(frame_start)
        if self.last_frame and period:
            var p = period.value()
            var target = checked_add(self.last_frame.value(), p)
            if target:
                var t = target.value()
                if frame_start >= t and saturating_duration_since(frame_start, t) <= p // 4:
                    next_anchor = t
        self.last_frame = Optional[Int](next_anchor)

    def note_presented(mut self, frame_start: Int, submitted: Int):
        if not self.enabled():
            return
        self._advance_anchor(frame_start)
        advance_steering(self._steering, SteeringEvent.Presented(submitted))

    def note_unchanged_active(mut self, frame_start: Int):
        if not self.enabled():
            return
        self._advance_anchor(frame_start)

    def clear_deferred(mut self):
        self._deferred = False

    def reset_timing(mut self):
        self.last_frame = Optional[Int]()
        self._deferred = False
        self.urgent = False

    def clamp_runtime_deadline(
        self,
        now: Int,
        has_poll: Bool,
        polled: Optional[Int],
        due: Int,
        poll_deadline: Optional[Int],
        motion_deadline: Optional[Int],
        sub_frame_threshold: Int,
    ) -> Optional[Int]:
        var allowed = self.next_allowed_at(now)
        var sub_frame = has_poll and Bool(polled) and saturating_duration_since(due, polled.value()) < sub_frame_threshold
        var clamped_poll = poll_deadline
        if poll_deadline and allowed and (self._deferred or sub_frame):
            clamped_poll = Optional[Int](max(poll_deadline.value(), allowed.value()))
        var clamped_motion = motion_deadline
        if motion_deadline and allowed:
            clamped_motion = Optional[Int](max(motion_deadline.value(), allowed.value()))
        return opt_min(clamped_poll, clamped_motion)
