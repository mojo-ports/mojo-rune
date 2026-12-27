# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/pause.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""When a field marks the misspelled word its caret is in, as Chromium's idle spell checker does:
while the caret stands where typing left it, the word it's in waits; the full check that marks it
runs a second after the typing stops. Moving the caret without typing checks the word it leaves at
once.

`Option<Watch>` becomes a `Watch` with a `valid` flag. `observe`/`tick` read `super::arrivals()`
upstream; here the caller passes the arrivals count (`Spell.observe` / `Spell.tick` do).
"""

from rune_alloc.alloc_hash import FxHasher
from rune_core.machine import Attempt, Seq
from rune_spell.spell_util import hash_str

comptime PAUSE: Float64 = 1.0
"""From the last keystroke to the check that marks the word being typed."""


def _is_finite(x: Float64) -> Bool:
    return x - x == 0.0


@fieldwise_init
struct Pause(Copyable, ImplicitlyCopyable, Equatable):
    """`Typing { attempt, caret, until }` when `typing`, else `Settled`."""

    var typing: Bool
    var attempt: Attempt
    var caret: Int
    var until: Float64

    @staticmethod
    def settled() -> Pause:
        return Pause(False, Attempt(0), 0, 0.0)

    @staticmethod
    def typing_at(attempt: Attempt, caret: Int, until: Float64) -> Pause:
        return Pause(True, attempt, caret, until)

    def __eq__(self, o: Pause) -> Bool:
        if self.typing != o.typing:
            return False
        if not self.typing:
            return True
        return self.attempt == o.attempt and self.caret == o.caret and self.until == o.until

    def __ne__(self, o: Pause) -> Bool:
        return not (self == o)


@fieldwise_init
struct Event(Copyable, ImplicitlyCopyable):
    """`Typed { caret, now }`, `CaretMoved` or `Tick { attempt, now }`."""

    var kind: Int  # 0 Typed, 1 CaretMoved, 2 Tick
    var caret: Int
    var now: Float64
    var attempt: Attempt

    @staticmethod
    def typed(caret: Int, now: Float64) -> Event:
        return Event(0, caret, now, Attempt(0))

    @staticmethod
    def caret_moved() -> Event:
        return Event(1, 0, 0.0, Attempt(0))

    @staticmethod
    def tick(attempt: Attempt, now: Float64) -> Event:
        return Event(2, 0, now, attempt)


@fieldwise_init
struct Effect(Copyable, ImplicitlyCopyable, Equatable):
    """`Option<Effect>`: `kind` 0 = `None`, 1 = `WakeAt { attempt, at }`, 2 = `Redraw`."""

    var kind: Int
    var attempt: Attempt
    var at: Float64

    @staticmethod
    def none() -> Effect:
        return Effect(0, Attempt(0), 0.0)

    @staticmethod
    def wake_at(attempt: Attempt, at: Float64) -> Effect:
        return Effect(1, attempt, at)

    @staticmethod
    def redraw() -> Effect:
        return Effect(2, Attempt(0), 0.0)

    def __eq__(self, o: Effect) -> Bool:
        if self.kind != o.kind:
            return False
        if self.kind == 1:
            return self.attempt == o.attempt and self.at == o.at
        return True

    def __ne__(self, o: Effect) -> Bool:
        return not (self == o)


@fieldwise_init
struct StepResult(Copyable, ImplicitlyCopyable):
    var state: Pause
    var effect: Effect


def step(mut seq: Seq, state: Pause, event: Event) -> StepResult:
    if event.kind == 0:
        var until = event.now + PAUSE
        if not _is_finite(event.now) or not _is_finite(until):
            var eff = Effect.none()
            if state.typing:
                eff = Effect.redraw()
            return StepResult(Pause.settled(), eff)
        var attempt = seq.next()
        return StepResult(Pause.typing_at(attempt, event.caret, until), Effect.wake_at(attempt, until))
    if event.kind == 1 and state.typing:
        return StepResult(Pause.settled(), Effect.redraw())
    if event.kind == 2 and state.typing:
        if state.attempt == event.attempt and _is_finite(event.now) and event.now >= state.until:
            return StepResult(Pause.settled(), Effect.redraw())
    return StepResult(state, Effect.none())


def waiting(state: Pause) -> Optional[Int]:
    """The byte whose word waits unmarked: the caret, while typing has it."""
    if state.typing:
        return state.caret
    return None


struct Watch(Copyable):
    """What the runtime last saw of the focused spellchecked field: its path, text (hashed) and
    selection, the machine, and a wake the paint asked for, which the next frame schedules.
    `valid == False` is `None`."""

    var valid: Bool
    var path: String
    var text: UInt64
    var range_a: Int
    var range_b: Int
    var seq: Seq
    var pause: Pause
    var wake: Optional[Float64]
    var pending_has: Bool
    var pending_attempt: Attempt
    var pending_at: Float64
    var seen: UInt64

    def __init__(out self):
        self.valid = False
        self.path = String()
        self.text = 0
        self.range_a = 0
        self.range_b = 0
        self.seq = Seq()
        self.pause = Pause.settled()
        self.wake = None
        self.pending_has = False
        self.pending_attempt = Attempt(0)
        self.pending_at = 0.0
        self.seen = 0

    def focus(mut self, path: String, text: UInt64, ra: Int, rb: Int, arrivals: UInt64):
        """A field just focused: settled, as the selection change that focuses it checks it."""
        self.valid = True
        self.path = path
        self.text = text
        self.range_a = ra
        self.range_b = rb
        self.seq = Seq()
        self.pause = Pause.settled()
        self.wake = None
        self.pending_has = False
        self.seen = arrivals


def observe(
    mut watch: Watch, path: String, text: String, range_a: Int, range_b: Int, now: Float64, arrivals: UInt64
) -> Optional[Int]:
    """Steps the focused field `path`'s machine by what changed since the last paint, and returns the
    byte whose word waits unmarked."""
    var hash = hash_str(text)
    if not watch.valid or watch.path != path:
        watch.focus(path, hash, range_a, range_b, arrivals)
    var kind = -1
    if watch.text != hash:
        kind = 0
    elif watch.range_a != range_a or watch.range_b != range_b:
        kind = 1
    watch.text = hash
    watch.range_a = range_a
    watch.range_b = range_b
    if kind >= 0:
        var ev: Event
        if kind == 0:
            ev = Event.typed(range_b, now)
        else:
            ev = Event.caret_moved()
        var r = step(watch.seq, watch.pause, ev)
        watch.pause = r.state
        if r.effect.kind == 1:
            watch.pending_has = True
            watch.pending_attempt = r.effect.attempt
            watch.pending_at = r.effect.at
            watch.wake = r.effect.at
        elif r.effect.kind == 2:
            watch.pending_has = False
            watch.wake = None
    if range_a == range_b:
        return waiting(watch.pause)
    return None


@fieldwise_init
struct TickResult(Copyable, ImplicitlyCopyable):
    var wake: Optional[Float64]
    var redraw: Bool


def tick(mut watch: Watch, now: Float64, arrivals: UInt64) -> TickResult:
    """The frame's turn: hands over the wake the paint asked for, and ends a pause that's due.
    Returns whether the field must draw again: also when the checker brought words back."""
    if not watch.valid:
        return TickResult(None, False)
    var arrived = arrivals
    var fresh = watch.seen != arrived
    watch.seen = arrived
    if not _is_finite(now):
        return TickResult(None, fresh)
    var wake: Optional[Float64] = None
    var redraw = False
    if watch.pause.typing:
        var attempt = watch.pause.attempt
        var r = step(watch.seq, watch.pause, Event.tick(attempt, now))
        watch.pause = r.state
        if r.effect.kind == 2:
            watch.pending_has = False
            watch.wake = None
            redraw = True
        else:
            if watch.pending_has and watch.pending_attempt == attempt:
                wake = watch.pending_at
            watch.pending_has = False
            watch.wake = None
    else:
        watch.pending_has = False
        watch.wake = None
    return TickResult(wake, redraw or fresh)


def waiting_for(watch: Watch, path: String, range_a: Int, range_b: Int) -> Optional[Int]:
    """The caret byte waiting unmarked during an active typing pause on `path` with collapsed range,
    without mutating `watch`."""
    if range_a != range_b:
        return None
    if not watch.valid or watch.path != path:
        return None
    return waiting(watch.pause)


def state_sig(watch: Watch) -> UInt64:
    """Compact O(1) signature of any active typing pause in `watch` (`0` when settled or absent)."""
    if not watch.valid:
        return 0
    var caret = waiting(watch.pause)
    if not caret:
        return 0
    var h = FxHasher()
    h.write(watch.path.as_bytes())
    h.write_u8(0xFF)
    h.write_usize(caret.value())
    var v = h.finish()
    if v < 1:
        return 1
    return v
