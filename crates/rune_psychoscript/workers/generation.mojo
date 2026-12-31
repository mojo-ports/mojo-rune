# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-psychoscript/src/workers/generation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""VM generation lifecycle (Unbound, Starting, Active, Reloading, Closed) as a pure state machine.

`step_lifecycle` returns the retain policy so the caller can drop queued completions outside any
lock, as upstream does. The queue itself, the waker, the atomic fast-path hint and Completer are
not ported: they depend on rune::Data, rune::Waker and threads.
"""

comptime LC_UNBOUND = 0
comptime LC_STARTING = 1
comptime LC_ACTIVE = 2
comptime LC_RELOADING = 3
comptime LC_CLOSED = 4

comptime EV_BEGIN_STAGING = 0
comptime EV_COMMIT = 1
comptime EV_ABORT_STAGING = 2
comptime EV_CLOSE = 3

comptime RP_KEEP_ALL = 0
comptime RP_KEEP_ONLY = 1
comptime RP_DROP_ONLY = 2
comptime RP_CLEAR_ALL_AND_CLOSE = 3


struct Lifecycle(Copyable, ImplicitlyCopyable, Equatable):
    """`state` is one of LC_*. `live` is used by Active and Reloading; `staging` by Starting
    and Reloading."""

    var state: Int
    var live: UInt64
    var staging: UInt64

    def __init__(out self):
        self.state = LC_UNBOUND
        self.live = 0
        self.staging = 0

    def accepts(self, generation: UInt64) -> Bool:
        if self.state == LC_UNBOUND:
            return generation == 0
        if self.state == LC_STARTING:
            return generation == self.staging
        if self.state == LC_ACTIVE:
            return generation == self.live
        if self.state == LC_RELOADING:
            return generation == self.live or generation == self.staging
        return False

    def current_generation(self) -> UInt64:
        if self.state == LC_STARTING:
            return self.staging
        if self.state == LC_ACTIVE or self.state == LC_RELOADING:
            return self.live
        return 0


struct RetainPolicy(Copyable, ImplicitlyCopyable, Equatable):
    """`kind` is one of RP_*; `generation` is the kept or dropped generation where relevant."""

    var kind: Int
    var generation: UInt64

    def __init__(out self, kind: Int, generation: UInt64):
        self.kind = kind
        self.generation = generation


def step_lifecycle(mut state: Lifecycle, event: Int, generation: UInt64) -> RetainPolicy:
    """Applies one lifecycle event (EV_*) carrying `generation` (unused for EV_CLOSE)."""
    if state.state == LC_CLOSED or event == EV_CLOSE:
        state = Lifecycle()
        state.state = LC_CLOSED
        return RetainPolicy(RP_CLEAR_ALL_AND_CLOSE, 0)

    if event == EV_BEGIN_STAGING:
        if state.state == LC_UNBOUND:
            state = _starting(generation)
            return RetainPolicy(RP_KEEP_ONLY, generation)
        if state.state == LC_STARTING:
            var old = state.staging
            state = _starting(generation)
            if old == generation:
                return RetainPolicy(RP_KEEP_ALL, 0)
            return RetainPolicy(RP_DROP_ONLY, old)
        if state.state == LC_ACTIVE:
            state = _reloading(state.live, generation)
            return RetainPolicy(RP_KEEP_ALL, 0)
        if state.state == LC_RELOADING:
            var old = state.staging
            state = _reloading(state.live, generation)
            if old == generation:
                return RetainPolicy(RP_KEEP_ALL, 0)
            return RetainPolicy(RP_DROP_ONLY, old)

    if event == EV_COMMIT:
        state = _active(generation)
        return RetainPolicy(RP_KEEP_ONLY, generation)

    if event == EV_ABORT_STAGING:
        if state.state == LC_STARTING and state.staging == generation:
            state = Lifecycle()
            return RetainPolicy(RP_DROP_ONLY, generation)
        if state.state == LC_RELOADING and state.staging == generation:
            state = _active(state.live)
            return RetainPolicy(RP_DROP_ONLY, generation)

    return RetainPolicy(RP_KEEP_ALL, 0)


def _starting(staging: UInt64) -> Lifecycle:
    var s = Lifecycle()
    s.state = LC_STARTING
    s.staging = staging
    return s


def _active(live: UInt64) -> Lifecycle:
    var s = Lifecycle()
    s.state = LC_ACTIVE
    s.live = live
    return s


def _reloading(live: UInt64, staging: UInt64) -> Lifecycle:
    var s = Lifecycle()
    s.state = LC_RELOADING
    s.live = live
    s.staging = staging
    return s
