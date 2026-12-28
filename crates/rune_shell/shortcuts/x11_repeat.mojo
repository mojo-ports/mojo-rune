# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/shortcuts/x11_repeat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""X11 autorepeat filter for grabbed shortcuts (step 121.24, partial).

Without detectable autorepeat the server sends each repeat as a KeyRelease and a KeyPress with the
same timestamp; with it, as KeyPresses with no release between. Either way only the first press of
a hold fires, and the real release emits once after either a differing event arrives or the repeat
flush deadline expires with no matching repeat press.

Deviations: Rust's `Held` enum becomes a struct with a `HELD_*` tag (Mojo 1.3 has no enum payloads);
`std::mem::take` becomes an explicit copy of the key list before the state is reassigned.
`Effects<Effect>` is `rune_core.machine.Effects[Effect]`. The `#[cfg]` gates are not modelled: the
port has no X11 backend, so the filter is always compiled.
"""

from rune_core.machine import Effects


comptime HELD_UP: Int = 0
comptime HELD_DOWN: Int = 1
comptime HELD_AWAITING_REPEAT: Int = 2

comptime EVENT_PRESS: Int = 0
comptime EVENT_RELEASE: Int = 1
comptime EVENT_FLUSH: Int = 2

comptime EFFECT_PRESS: Int = 0
comptime EFFECT_RELEASE: Int = 1


def _copy_keys(src: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for k in src:
        out.append(k)
    return out^


def _contains(keys: List[UInt8], code: UInt8) -> Bool:
    for k in keys:
        if k == code:
            return True
    return False


struct Held(Copyable, Movable):
    """The keys a hold has down, and the release waiting to see whether a repeat follows it.

    `kind` is `HELD_UP`, `HELD_DOWN` (keys down, the first one started the grab) or
    `HELD_AWAITING_REPEAT` (`code` released at `time`, waiting on the next event or flush).
    """
    var kind: Int
    var keys: List[UInt8]
    var code: UInt8
    var time: UInt32

    def __init__(out self):
        self.kind = HELD_UP
        self.keys = List[UInt8]()
        self.code = 0
        self.time = 0

    def awaiting_repeat(self) -> Bool:
        """True while a KeyRelease is buffered waiting to rule out an immediate synthetic repeat."""
        return self.kind == HELD_AWAITING_REPEAT


@fieldwise_init
struct Event(Copyable, ImplicitlyCopyable):
    """A grabbed key the server reported, or the repeat-pair flush timeout firing."""
    var kind: Int
    var code: UInt8
    var time: UInt32


@fieldwise_init
struct Effect(Copyable, ImplicitlyCopyable, Equatable):
    """What a transition asks its caller to do: `Press(code)` starts a hold (fires `Pressed`),
    `Release(code)` is a genuine release (emit `Released`)."""
    var kind: Int
    var code: UInt8

    def __eq__(self, o: Effect) -> Bool:
        return self.kind == o.kind and self.code == o.code

    def __ne__(self, o: Effect) -> Bool:
        return not (self == o)


def press(code: UInt8, time: UInt32) -> Event:
    return Event(EVENT_PRESS, code, time)


def release(code: UInt8, time: UInt32) -> Event:
    return Event(EVENT_RELEASE, code, time)


def flush() -> Event:
    return Event(EVENT_FLUSH, 0, 0)


def _held(var keys: List[UInt8]) -> Held:
    """A hold with these keys down, or `Up` when there are none."""
    var h = Held()
    if len(keys) > 0:
        h.kind = HELD_DOWN
        h.keys = keys^
    return h^


def _forget(var keys: List[UInt8], released: UInt8) -> List[UInt8]:
    """The first key down started the grab, which ends with its release; keys pressed during the
    grab send their releases elsewhere, so they are forgotten with it."""
    if len(keys) > 0 and keys[0] == released:
        return List[UInt8]()
    var out = List[UInt8]()
    for k in keys:
        if k != released:
            out.append(k)
    return out^


def step(mut state: Held, event: Event) -> Effects[Effect]:
    """The hold after `event`, and the effects the caller carries out, in order."""
    var effects = Effects[Effect].none()
    if event.kind == EVENT_PRESS:
        var keys = List[UInt8]()
        if state.kind == HELD_DOWN:
            keys = _copy_keys(state.keys)
        elif state.kind == HELD_AWAITING_REPEAT:
            # A release with this press's own timestamp is the repeat itself: the key stayed
            # down, and the release is spent rather than emitted.
            if state.code == event.code and state.time == event.time:
                keys = _copy_keys(state.keys)
                state = _held(keys^)
                return Effects[Effect].none()
            keys = _copy_keys(state.keys)
            if _contains(keys, state.code):
                effects.push(Effect(EFFECT_RELEASE, state.code))
            keys = _forget(keys^, state.code)
        if _contains(keys, event.code):
            state = _held(keys^)
            return effects^
        keys.append(event.code)
        state = _held(keys^)
        state.kind = HELD_DOWN
        effects.push(Effect(EFFECT_PRESS, event.code))
        return effects^
    if event.kind == EVENT_RELEASE:
        var keys = List[UInt8]()
        if state.kind == HELD_DOWN:
            keys = _copy_keys(state.keys)
        elif state.kind == HELD_AWAITING_REPEAT:
            keys = _copy_keys(state.keys)
            if _contains(keys, state.code):
                effects.push(Effect(EFFECT_RELEASE, state.code))
            keys = _forget(keys^, state.code)
        state = Held()
        state.kind = HELD_AWAITING_REPEAT
        state.keys = keys^
        state.code = event.code
        state.time = event.time
        return effects^
    # EVENT_FLUSH: the buffered release is real when no matching repeat press arrived.
    if state.kind == HELD_AWAITING_REPEAT:
        var keys = _copy_keys(state.keys)
        if _contains(keys, state.code):
            effects.push(Effect(EFFECT_RELEASE, state.code))
        state = _held(_forget(keys^, state.code))
    return effects^
