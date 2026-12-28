# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/hold.rs
# (re-exports crates/rune-el/src/window/hold.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-blocking frame redraw hold (`Tx::hold_frame`): the pure state machine and its facts.

Deviations from Rust:
- `Duration` and `Instant` are `Int` nanoseconds (rune_core.pacing_time), so `checked_add` is
  `pacing_time.checked_add` and `Duration::min` is `Int.min`.
- `Option<Duration>` is `Optional[Int]`.
- The `Tx`/`WindowHandle` callers live in rune_el and the window host, not here.
- The `#[cfg_attr(wasm32)]` split is dropped: the port targets native platforms only."""

from rune_core.machine import Effects
from rune_core.pacing_time import checked_add


# Upper safety bound on a single hold: 1 second, in nanoseconds.
comptime MAX_FRAME_HOLD_NS: Int = 1_000_000_000


def merge_hold_duration(current: Optional[Int], asked: Int) -> Optional[Int]:
    """Folds a requested hold into an optional pending hold for the same turn, keeping the
    shortest non-zero duration clamped to `MAX_FRAME_HOLD_NS`. Zero is a no-op."""
    if asked == 0:
        return current
    var clamped = min(asked, MAX_FRAME_HOLD_NS)
    if current:
        return Optional[Int](min(current.value(), clamped))
    return Optional[Int](clamped)


struct HoldFacts(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Host conditions determining whether an off-draw dispatch may defer its redraw."""

    # Host is shown, uncovered, and not minimized / fading / frameless.
    var drawable: Bool
    # Host is waiting on a missed-frame backoff, swap-chain slot, or async Wayland resize.
    var waiting: Bool
    # Display link is actively driving redraws (macOS).
    var paced: Bool
    # Runtime animations, compositor animations, or window frame moves are active.
    var animating: Bool
    # A `Tx::resize_window` frame request is pending.
    var window_frame_pending: Bool
    # The host settled idle on its last presented frame.
    var idle: Bool
    # A previous idle dispatch is already holding its redraw (not yet drawn).
    var already_holding: Bool

    def __init__(out self):
        self.drawable = False
        self.waiting = False
        self.paced = False
        self.animating = False
        self.window_frame_pending = False
        self.idle = False
        self.already_holding = False

    def can_hold(self) -> Bool:
        """Whether the host may honor a non-zero `Tx::hold_frame` request."""
        return (
            self.drawable
            and not self.waiting
            and not self.paced
            and not self.animating
            and not self.window_frame_pending
            and (self.idle or self.already_holding)
        )


struct FrameHoldState(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Lifecycle of a deferred redraw hold: `holding` false is `Idle`; otherwise the redraw is
    deferred until `until` (an `Instant`) unless released earlier."""

    var holding: Bool
    var until: Int

    def __init__(out self):
        self.holding = False
        self.until = 0

    def is_holding(self) -> Bool:
        """Whether a redraw is currently held back waiting for a reply or deadline."""
        return self.holding

    def deadline(self) -> Optional[Int]:
        """The host clock deadline when the active hold expires, for `wake_deadline`."""
        if self.holding:
            return Optional[Int](self.until)
        return None


enum FrameHoldEventKind(Copyable, ImplicitlyCopyable, Equatable):
    # Arm: an off-draw dispatch finished and wants to paint; `asked`, `can_hold` and `now` apply.
    # Release: a release trigger arrived; transitions Holding to Idle with a redraw.
    # Tick: the host clock reached `now`; releases the hold if it has expired.
    # Reset: a draw started, or the host closed, hid, minimized, became covered, or lost its GPU.

    case Arm
    case Release
    case Tick
    case Reset


struct FrameHoldEvent(Copyable, ImplicitlyCopyable):
    """One event for `step`. Only the fields of the event's kind are read."""

    var kind: FrameHoldEventKind
    var asked: Optional[Int]
    var can_hold: Bool
    var now: Int

    def __init__(out self, kind: FrameHoldEventKind, asked: Optional[Int] = None, can_hold: Bool = False, now: Int = 0):
        self.kind = kind
        self.asked = asked
        self.can_hold = can_hold
        self.now = now

    @staticmethod
    def arm(asked: Optional[Int], can_hold: Bool, now: Int) -> FrameHoldEvent:
        return FrameHoldEvent(FrameHoldEventKind.Arm, asked, can_hold, now)

    @staticmethod
    def release() -> FrameHoldEvent:
        return FrameHoldEvent(FrameHoldEventKind.Release)

    @staticmethod
    def tick(now: Int) -> FrameHoldEvent:
        return FrameHoldEvent(FrameHoldEventKind.Tick, None, False, now)

    @staticmethod
    def reset() -> FrameHoldEvent:
        return FrameHoldEvent(FrameHoldEventKind.Reset)


enum FrameHoldEffect(Copyable, ImplicitlyCopyable, Equatable):
    # Release the deferred draw and request a redraw now.
    case RequestRedraw


def step(mut state: FrameHoldState, event: FrameHoldEvent) -> Effects[FrameHoldEffect]:
    """Pure transition for `FrameHoldState`."""
    if event.kind == FrameHoldEventKind.Arm:
        if event.can_hold and event.asked and event.asked.value() != 0:
            var clamped = min(event.asked.value(), MAX_FRAME_HOLD_NS)
            var until = checked_add(event.now, clamped)
            if until:
                state.holding = True
                state.until = until.value()
                return Effects[FrameHoldEffect].none()
        state.holding = False
        state.until = 0
        return Effects[FrameHoldEffect].one(FrameHoldEffect.RequestRedraw)
    if event.kind == FrameHoldEventKind.Release:
        if state.holding:
            state.holding = False
            state.until = 0
            return Effects[FrameHoldEffect].one(FrameHoldEffect.RequestRedraw)
        return Effects[FrameHoldEffect].none()
    if event.kind == FrameHoldEventKind.Tick:
        if state.holding and event.now >= state.until:
            state.holding = False
            state.until = 0
            return Effects[FrameHoldEffect].one(FrameHoldEffect.RequestRedraw)
        return Effects[FrameHoldEffect].none()
    # Reset: clears any hold without emitting a redraw.
    state.holding = False
    state.until = 0
    return Effects[FrameHoldEffect].none()
