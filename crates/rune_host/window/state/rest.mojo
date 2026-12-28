# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/rest.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A window's memory at rest: the pure transition table and its deadlines.

Deviations from Rust:
- `Instant` and `Duration` are `Int` nanoseconds (rune_core.pacing_time), so `Instant + Duration`
  is `saturating_add` and `Duration::min` is `Int.min`.
- `Rest`, `RestEvent` and `RestEffect` are structs and enums (no payload enums in Mojo 1.3).
  `step_with_delay` takes `mut state: Rest` and returns `Effects[RestEffect]`.
- The platform items (`low_memory`, the `heap_trim` re-exports, `should_poll_after_resource_drop`
  which needs `rune_gpu::Backend`) are not ported here; they are deferred to the window host
  parts that own their callers."""

from rune_core.machine import Effects
from rune_core.pacing_time import (
    from_secs,
    checked_add,
    saturating_add,
    saturating_duration_since,
)


# rest: 2 seconds (runtime_pods REST_AFTER_SECS), in nanoseconds.
comptime REST_AFTER_NS: Int = 2_000_000_000
# The same while the system says memory is low: 1 second.
comptime PRESSED_AFTER_NS: Int = 1_000_000_000
# How long continuous drawing may keep pushing REST_AFTER out before one periodic soft trim: 30 s.
comptime SUSTAINED_TRIM_AFTER_NS: Int = 30_000_000_000
# Upper-bound fallback when `now + rest_after` overflows: 365 days.
comptime MAX_FALLBACK_REST_AFTER_NS: Int = 365 * 24 * 60 * 60 * 1_000_000_000


enum RestState(Copyable, ImplicitlyCopyable, Equatable):
    # Rested: nothing drawn since the surface opened, or since it went out of sight.
    # Drawing: drew; gives back at `due`, or soft-trims at `soft_due` during sustained animation.
    # Idle: gave back; holds only what the screen on show draws into.

    case Rested
    case Drawing
    case Idle


struct Rest(Copyable, ImplicitlyCopyable, Defaultable):
    """What the renderer may hold that a rest gives back. `due` and `soft_due` are only read
    while `state == Drawing`."""

    var state: RestState
    var due: Int
    var soft_due: Int

    def __init__(out self):
        self.state = RestState.Rested
        self.due = 0
        self.soft_due = 0

    def __init__(out self, state: RestState, due: Int, soft_due: Int):
        self.state = state
        self.due = due
        self.soft_due = soft_due

    def deadline(self) -> Optional[Int]:
        """When the loop must wake to give back."""
        if self.state == RestState.Drawing:
            return Optional[Int](self.due)
        return None

    def wake_deadline(self, paced: Bool, idle: Bool, now: Int) -> Optional[Int]:
        """Event-loop wake deadline for idle rest, omitted while an external pacer is already
        waking the loop every frame. Settled idle returns the exact `due`; while unpaced and
        still drawing, the deadline rounds up to a whole-second grid anchored at `soft_due`."""
        if paced:
            return None
        if self.state != RestState.Drawing:
            return None
        if idle or saturating_duration_since(self.due, now) <= PRESSED_AFTER_NS:
            return Optional[Int](self.due)
        return Optional[Int](quantize_due(self.due, self.soft_due))


enum RestEventKind(Copyable, ImplicitlyCopyable, Equatable):
    # Drew: a frame reached the screen at `now`; `low` is the system saying memory is low.
    # AmbientDrew: an ambient-only frame; neither pushes an armed deadline nor exits Idle.
    # CheckSustainedTrim: checks only `soft_due` right after a draw, without going Idle.
    # Unseen: hidden, minimised, or covered whole.
    # Woke: the loop woke at `now`.

    case Drew
    case AmbientDrew
    case CheckSustainedTrim
    case Unseen
    case Woke


struct RestEvent(Copyable, ImplicitlyCopyable):
    """One event for the rest machine. `now` is read by every kind but `Unseen`; `low` by the
    two draw kinds."""

    var kind: RestEventKind
    var now: Int
    var low: Bool

    def __init__(out self, kind: RestEventKind, now: Int = 0, low: Bool = False):
        self.kind = kind
        self.now = now
        self.low = low

    @staticmethod
    def drew(now: Int, low: Bool) -> RestEvent:
        return RestEvent(RestEventKind.Drew, now, low)

    @staticmethod
    def ambient_drew(now: Int, low: Bool) -> RestEvent:
        return RestEvent(RestEventKind.AmbientDrew, now, low)

    @staticmethod
    def check_sustained_trim(now: Int) -> RestEvent:
        return RestEvent(RestEventKind.CheckSustainedTrim, now, False)

    @staticmethod
    def unseen() -> RestEvent:
        return RestEvent(RestEventKind.Unseen, 0, False)

    @staticmethod
    def woke(now: Int) -> RestEvent:
        return RestEvent(RestEventKind.Woke, now, False)


enum RestEffect(Copyable, ImplicitlyCopyable, Equatable):
    # TrimUnused: periodic soft trim during sustained active drawing; keeps warm caches.
    # GiveBackUnused: what the screen on show doesn't use.
    # GiveBackAll: everything the renderer keeps between frames.

    case TrimUnused
    case GiveBackUnused
    case GiveBackAll


def quantize_due(due: Int, anchor: Int) -> Int:
    """Rounds `due` upward to the next whole-second grid point anchored at `anchor`, keeping
    `due <= result < due + 1s`."""
    if due <= anchor:
        var d = saturating_duration_since(anchor, due)
        var floored = from_secs(d // 1_000_000_000)
        return anchor - floored
    var d = saturating_duration_since(due, anchor)
    var secs = saturating_add(d, 999_999_999) // 1_000_000_000
    var ceiled = from_secs(secs)
    var r = checked_add(anchor, ceiled)
    if r:
        return r.value()
    return due


def compute_rest_deadline(now: Int, delay: Int) -> Int:
    """A monotonic rest deadline without panicking or expiring early on extreme durations."""
    var r = checked_add(now, delay)
    if r:
        return r.value()
    var f = checked_add(now, MAX_FALLBACK_REST_AFTER_NS)
    if f:
        return f.value()
    return now


def step(mut state: Rest, event: RestEvent) -> Effects[RestEffect]:
    """The one transition, using the default REST_AFTER idle delay."""
    return step_with_delay(state, event, REST_AFTER_NS)


def after_draw_events(now: Int, low: Bool) -> List[RestEvent]:
    """Ordered post-draw events (`Drew`, then `CheckSustainedTrim`) for the end of an active frame."""
    var out = List[RestEvent]()
    out.append(RestEvent.drew(now, low))
    out.append(RestEvent.check_sustained_trim(now))
    return out^


def step_with_delay(mut state: Rest, event: RestEvent, rest_after: Int) -> Effects[RestEffect]:
    """The one transition with a per-surface `rest_after` idle delay. A drawn frame sets the idle
    deadline afresh and keeps the sustained trim deadline; an ambient-only draw arms the deadline
    from Rested, tightens an active deadline under low memory, and leaves Idle unchanged; the idle
    deadline passing gives back what the screen doesn't use and rests; the sustained deadline
    passing on a loop wake trims once and re-arms; going out of sight gives back everything."""
    var kind = event.kind
    var now = event.now
    if kind == RestEventKind.Drew:
        var delay = PRESSED_AFTER_NS if event.low else rest_after
        if delay > rest_after:
            delay = rest_after
        var due = compute_rest_deadline(now, delay)
        var soft_due = now + SUSTAINED_TRIM_AFTER_NS
        if state.state == RestState.Drawing:
            soft_due = state.soft_due
        state = Rest(RestState.Drawing, due, soft_due)
        return Effects[RestEffect].none()

    if kind == RestEventKind.AmbientDrew:
        if state.state == RestState.Rested:
            var delay = PRESSED_AFTER_NS if event.low else rest_after
            if delay > rest_after:
                delay = rest_after
            var due = compute_rest_deadline(now, delay)
            state = Rest(RestState.Drawing, due, now + SUSTAINED_TRIM_AFTER_NS)
            return Effects[RestEffect].none()
        if state.state == RestState.Drawing:
            if event.low:
                var pressed = PRESSED_AFTER_NS
                if pressed > rest_after:
                    pressed = rest_after
                var pressed_due = compute_rest_deadline(now, pressed)
                state.due = min(state.due, pressed_due)
            return Effects[RestEffect].none()
        return Effects[RestEffect].none()

    if state.state == RestState.Drawing and kind == RestEventKind.Woke and now >= state.due:
        state = Rest(RestState.Idle, state.due, state.soft_due)
        return Effects[RestEffect].one(RestEffect.GiveBackUnused)

    if state.state == RestState.Drawing and (
        kind == RestEventKind.Woke or kind == RestEventKind.CheckSustainedTrim
    ) and now >= state.soft_due:
        state.soft_due = now + SUSTAINED_TRIM_AFTER_NS
        return Effects[RestEffect].one(RestEffect.TrimUnused)

    if kind == RestEventKind.Unseen and (
        state.state == RestState.Drawing or state.state == RestState.Idle
    ):
        state = Rest(RestState.Rested, 0, 0)
        return Effects[RestEffect].one(RestEffect.GiveBackAll)

    return Effects[RestEffect].none()


def should_poll_on_idle_rest(is_macos: Bool, oversized_in_flight: Bool) -> Bool:
    """Whether `give_back(false)` should issue one non-blocking poll before trimming. Always on
    macOS; elsewhere only when recyclable oversized staging chunks are in flight."""
    return is_macos or oversized_in_flight
