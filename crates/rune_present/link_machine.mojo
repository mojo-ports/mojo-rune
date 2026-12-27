# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/display_link/machine.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Thermal/power frame-cap policy and pure state machines (`LinkState`, `UrgentAdmission`, `PromotionWatchdog`).

Instants/durations are `Int` nanoseconds (pacing_time.mojo). Deviations: the u8 counters
(`ticks_left`, `degraded_ticks`, `rebuilds_on_display`) are `Int` holding u8 values (the one place
Rust saturates, `degraded_ticks`, is capped at 255 explicitly); the u64 `*_ns` fields are `Int`
(values at or above 2^63 are unsupported); `PromotionWatchdogEvent::Tick { .. }` carries a
`WatchdogTick` struct; `screen_max_hz: Option<f64>` is `Optional[Float64]`; `Effects` is the
`core/machine.mojo` list.
"""
from rune_core.machine import Effects
from rune_core.pacing_time import from_millis, from_secs, saturating_duration_since, saturating_mul, saturating_add

comptime LOW_POWER_FRAME: Int = 1_000_000_000 // 60
comptime THERMAL_SERIOUS_AMBIENT_FRAME: Int = 1_000_000_000 // 30
comptime THERMAL_CRITICAL_STEERED_FRAME: Int = 1_000_000_000 // 30
comptime THERMAL_CRITICAL_AMBIENT_FRAME: Int = 1_000_000_000 // 20
comptime POWER_POLL_INTERVAL: Int = 1_000_000_000


enum ThermalState(Copyable, ImplicitlyCopyable, Equatable):
    case Nominal
    case Fair
    case Serious
    case Critical

    def level(self) -> Int:
        """Declaration order, for the derived `PartialOrd`."""
        match self:
            case ThermalState.Nominal:
                return 0
            case ThermalState.Fair:
                return 1
            case ThermalState.Serious:
                return 2
            case ThermalState.Critical:
                return 3

    def steered_period(self) -> Optional[Int]:
        match self:
            case ThermalState.Nominal | ThermalState.Fair:
                return Optional[Int]()
            case ThermalState.Serious:
                return Optional[Int](LOW_POWER_FRAME)
            case ThermalState.Critical:
                return Optional[Int](THERMAL_CRITICAL_STEERED_FRAME)

    def ambient_period(self) -> Optional[Int]:
        match self:
            case ThermalState.Nominal:
                return Optional[Int]()
            case ThermalState.Fair:
                return Optional[Int](LOW_POWER_FRAME)
            case ThermalState.Serious:
                return Optional[Int](THERMAL_SERIOUS_AMBIENT_FRAME)
            case ThermalState.Critical:
                return Optional[Int](THERMAL_CRITICAL_AMBIENT_FRAME)


def power_poll_due(last_check: Optional[Int], now: Int) -> Bool:
    if not last_check:
        return True
    return saturating_duration_since(now, last_check.value()) >= POWER_POLL_INTERVAL


comptime KEEP_ALIVE: Int = 150_000_000
comptime PRECISE_SCROLL_WINDOW: Int = 100_000_000
comptime UNPHASED_SCROLL_GRACE_MULTIPLIER: Int = 3
comptime UNPHASED_SCROLL_GRACE_MIN: Int = 24_000_000
comptime UNPHASED_SCROLL_GRACE_MAX: Int = 50_000_000


def unphased_scroll_grace(period: Int) -> Int:
    var base = LOW_POWER_FRAME if period == 0 else period
    var g = saturating_mul(base, UNPHASED_SCROLL_GRACE_MULTIPLIER)
    return min(max(g, UNPHASED_SCROLL_GRACE_MIN), UNPHASED_SCROLL_GRACE_MAX)


enum UnphasedScrollAction(Copyable, ImplicitlyCopyable, Equatable):
    case Hold
    case Clear
    case Ignore


def classify_unphased_scroll(
    is_pixel_delta: Bool,
    dx: Float64,
    dy: Float64,
    is_phase_boundary: Bool,
    wheel_gesture_active: Bool,
) -> UnphasedScrollAction:
    from std.math import isfinite

    if is_phase_boundary:
        return UnphasedScrollAction.Clear
    if is_pixel_delta and not wheel_gesture_active and isfinite(dx) and isfinite(dy) and (dx != 0.0 or dy != 0.0):
        return UnphasedScrollAction.Hold
    return UnphasedScrollAction.Ignore


comptime KEEP_ALIVE_MIN_TICKS: Int = 8
comptime KEEP_ALIVE_MAX_TICKS: Int = 30


def keep_alive_ticks(period: Int) -> Int:
    if period == 0:
        return KEEP_ALIVE_MAX_TICKS
    var ticks = (KEEP_ALIVE + period // 2) // period
    return min(max(ticks, KEEP_ALIVE_MIN_TICKS), KEEP_ALIVE_MAX_TICKS)


union LinkState(Copyable):
    case Stopped()
    case Active()
    case Coasting(Int)  # ticks_left

    def active(self) -> Bool:
        match self:
            case LinkState.Active():
                return True
            case _:
                return False

    def hardware_running(self) -> Bool:
        match self:
            case LinkState.Stopped():
                return False
            case _:
                return True

    def __eq__(self, o: LinkState) -> Bool:
        match self:
            case LinkState.Stopped():
                match o:
                    case LinkState.Stopped():
                        return True
                    case _:
                        return False
            case LinkState.Active():
                match o:
                    case LinkState.Active():
                        return True
                    case _:
                        return False
            case LinkState.Coasting(a):
                match o:
                    case LinkState.Coasting(b):
                        return a == b
                    case _:
                        return False

    def __ne__(self, o: LinkState) -> Bool:
        return not (self == o)


union LinkEvent(Copyable):
    case Start()
    case StartFailed()
    case Coast(Int)  # period
    case CoastImmediate()
    case CoastTick()
    case StopIfExpired()
    case Stop()


union LinkEffect(Copyable):
    case StartLink()
    case ResumeActive()
    case ArmCoast(Int)  # ticks_left
    case WakeToStop()
    case StopLink()

    def __eq__(self, o: LinkEffect) -> Bool:
        match self:
            case LinkEffect.StartLink():
                match o:
                    case LinkEffect.StartLink():
                        return True
                    case _:
                        return False
            case LinkEffect.ResumeActive():
                match o:
                    case LinkEffect.ResumeActive():
                        return True
                    case _:
                        return False
            case LinkEffect.ArmCoast(a):
                match o:
                    case LinkEffect.ArmCoast(b):
                        return a == b
                    case _:
                        return False
            case LinkEffect.WakeToStop():
                match o:
                    case LinkEffect.WakeToStop():
                        return True
                    case _:
                        return False
            case LinkEffect.StopLink():
                match o:
                    case LinkEffect.StopLink():
                        return True
                    case _:
                        return False


def step(mut state: LinkState, event: LinkEvent) -> Effects[LinkEffect]:
    """Pure transition for `LinkState`."""
    match event:
        case LinkEvent.Start():
            match state:
                case LinkState.Stopped():
                    state = LinkState.Active()
                    return Effects[LinkEffect].one(LinkEffect.StartLink())
                case LinkState.Coasting(_):
                    state = LinkState.Active()
                    return Effects[LinkEffect].one(LinkEffect.ResumeActive())
                case LinkState.Active():
                    return Effects[LinkEffect].none()
        case LinkEvent.StartFailed():
            match state:
                case LinkState.Active():
                    state = LinkState.Stopped()
                case _:
                    pass
            return Effects[LinkEffect].none()
        case LinkEvent.Coast(period):
            match state:
                case LinkState.Stopped():
                    return Effects[LinkEffect].none()
                case _:
                    var ticks_left = keep_alive_ticks(period)
                    state = LinkState.Coasting(ticks_left)
                    return Effects[LinkEffect].one(LinkEffect.ArmCoast(ticks_left))
        case LinkEvent.CoastTick():
            match state:
                case LinkState.Coasting(ticks_left):
                    if ticks_left > 1:
                        state = LinkState.Coasting(ticks_left - 1)
                    elif ticks_left == 1:
                        state = LinkState.Coasting(0)
                        return Effects[LinkEffect].one(LinkEffect.WakeToStop())
                case _:
                    pass
            return Effects[LinkEffect].none()
        case LinkEvent.StopIfExpired():
            match state:
                case LinkState.Coasting(ticks_left):
                    if ticks_left == 0:
                        state = LinkState.Stopped()
                        return Effects[LinkEffect].one(LinkEffect.StopLink())
                case _:
                    pass
            return Effects[LinkEffect].none()
        case LinkEvent.Stop() | LinkEvent.CoastImmediate():
            match state:
                case LinkState.Stopped():
                    return Effects[LinkEffect].none()
                case _:
                    state = LinkState.Stopped()
                    return Effects[LinkEffect].one(LinkEffect.StopLink())


enum UrgentAdmission(Copyable, ImplicitlyCopyable, Equatable):
    case Idle
    case Armed


enum UrgentEvent(Copyable, ImplicitlyCopyable, Equatable):
    case Request
    case Consume


enum UrgentEffect(Copyable, ImplicitlyCopyable, Equatable):
    case AdmitOnce


def step_urgent(mut state: UrgentAdmission, event: UrgentEvent) -> Effects[UrgentEffect]:
    """Pure transition for `UrgentAdmission`."""
    if event == UrgentEvent.Request:
        state = UrgentAdmission.Armed
        return Effects[UrgentEffect].none()
    if state == UrgentAdmission.Armed:
        state = UrgentAdmission.Idle
        return Effects[UrgentEffect].one(UrgentEffect.AdmitOnce)
    return Effects[UrgentEffect].none()


comptime PROMOTION_WATCHDOG_MIN_SCREEN_HZ: Float64 = 119.0
comptime PROMOTION_WATCHDOG_DEGRADED_PERIOD_NS: Int = 15_000_000
comptime PROMOTION_WATCHDOG_HEALTHY_PERIOD_NS: Int = 11_000_000
comptime PROMOTION_WATCHDOG_DEGRADED_TICKS: Int = 12
comptime PROMOTION_WATCHDOG_COOLDOWN_NS: Int = 5_000_000_000
comptime PROMOTION_WATCHDOG_MAX_REBUILDS: Int = 2


union PromotionWatchdog(Copyable):
    case Idle()
    case Observing(Int, Int)  # degraded_ticks, rebuilds_on_display
    case Cooldown(Int, Int)  # until_ns, rebuilds_on_display
    case Exhausted()

    def __eq__(self, o: PromotionWatchdog) -> Bool:
        match self:
            case PromotionWatchdog.Idle():
                match o:
                    case PromotionWatchdog.Idle():
                        return True
                    case _:
                        return False
            case PromotionWatchdog.Observing(a, b):
                match o:
                    case PromotionWatchdog.Observing(c, d):
                        return a == c and b == d
                    case _:
                        return False
            case PromotionWatchdog.Cooldown(a, b):
                match o:
                    case PromotionWatchdog.Cooldown(c, d):
                        return a == c and b == d
                    case _:
                        return False
            case PromotionWatchdog.Exhausted():
                match o:
                    case PromotionWatchdog.Exhausted():
                        return True
                    case _:
                        return False


@fieldwise_init
struct WatchdogTick(Copyable):
    var actual_period_ns: Int
    var now_ns: Int
    var link_state: LinkState
    var focused: Bool
    var capped: Bool
    var thermal: ThermalState
    var has_active_cap: Bool
    var screen_max_hz: Optional[Float64]


union PromotionWatchdogEvent(Copyable):
    case Tick(WatchdogTick)
    case Reset()


enum PromotionWatchdogEffect(Copyable, ImplicitlyCopyable, Equatable):
    case NoAction  # upstream `None`
    case RebuildLink


def step_promotion_watchdog(
    mut state: PromotionWatchdog, event: PromotionWatchdogEvent
) -> PromotionWatchdogEffect:
    """Pure transition for `PromotionWatchdog`."""
    from std.math import isfinite

    match event:
        case PromotionWatchdogEvent.Reset():
            state = PromotionWatchdog.Idle()
            return PromotionWatchdogEffect.NoAction
        case PromotionWatchdogEvent.Tick(t):
            if t.actual_period_ns == 0:
                return PromotionWatchdogEffect.NoAction
            var link_active = t.link_state.active()
            if link_active and t.actual_period_ns < PROMOTION_WATCHDOG_HEALTHY_PERIOD_NS:
                state = PromotionWatchdog.Idle()
                return PromotionWatchdogEffect.NoAction
            var hz_ok = False
            if t.screen_max_hz:
                var hz = t.screen_max_hz.value()
                hz_ok = isfinite(hz) and hz >= PROMOTION_WATCHDOG_MIN_SCREEN_HZ
            var eligible = (
                link_active
                and t.focused
                and not t.capped
                and t.thermal == ThermalState.Nominal
                and not t.has_active_cap
                and hz_ok
            )
            if (not eligible) or t.actual_period_ns < PROMOTION_WATCHDOG_DEGRADED_PERIOD_NS:
                match state:
                    case PromotionWatchdog.Observing(_, rebuilds_on_display):
                        if rebuilds_on_display == 0:
                            state = PromotionWatchdog.Idle()
                        else:
                            state = PromotionWatchdog.Observing(0, rebuilds_on_display)
                    case _:
                        pass
                return PromotionWatchdogEffect.NoAction
            match state:
                case PromotionWatchdog.Idle():
                    state = PromotionWatchdog.Observing(1, 0)
                    return PromotionWatchdogEffect.NoAction
                case PromotionWatchdog.Observing(degraded_ticks, rebuilds_on_display):
                    var next_ticks = min(degraded_ticks + 1, 255)
                    if next_ticks >= PROMOTION_WATCHDOG_DEGRADED_TICKS:
                        var next_rebuilds = min(rebuilds_on_display + 1, 255)
                        if next_rebuilds >= PROMOTION_WATCHDOG_MAX_REBUILDS:
                            state = PromotionWatchdog.Exhausted()
                        else:
                            state = PromotionWatchdog.Cooldown(
                                saturating_add(t.now_ns, PROMOTION_WATCHDOG_COOLDOWN_NS),
                                next_rebuilds,
                            )
                        return PromotionWatchdogEffect.RebuildLink
                    state = PromotionWatchdog.Observing(next_ticks, rebuilds_on_display)
                    return PromotionWatchdogEffect.NoAction
                case PromotionWatchdog.Cooldown(until_ns, rebuilds_on_display):
                    if t.now_ns >= until_ns:
                        state = PromotionWatchdog.Observing(1, rebuilds_on_display)
                    return PromotionWatchdogEffect.NoAction
                case PromotionWatchdog.Exhausted():
                    return PromotionWatchdogEffect.NoAction
