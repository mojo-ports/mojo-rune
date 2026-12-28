# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/heap_trim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Guarded heap trim after a window or overlay rests: the pure state machines and gates.

Deviations from Rust:
- `Instant` and `Duration` are `Int` nanoseconds (rune_core.pacing_time).
- `TrimState` is a struct (`running` plus `last_done`), not a payload enum.
- `PostCompileTrim` is an enum with mutating methods.
- `MacosCoordinatorState` holds the `TrimState` and `in_flight` flag; the Mutex/Condvar wrapper
  is not ported (no threads in this part).
- `env_allows_trim` takes `Optional[String]` for `RUNE_MALLOC_TRIM`.
- The process-wide `TRIM_ENABLED` / `TRIM_C_HEAP` atomics are the `TrimFlags` struct (owned by
  the caller). The `mod` declarations and re-exports stay implicit (Mojo imports by module path).
  The `maybe_trim_heap*` wrappers live in macos.mojo and glibc.mojo; `test_support` is deferred. The `cfg`
  gates on these pure items are dropped: they are always compiled, as the test build is."""

from rune_core.pacing_time import saturating_duration_since
from rune_host.window.state.rest import REST_AFTER_NS
from rune_core.machine import Effects


# Minimum cooldown between completed heap trims across all windows and overlays: 30 s.
comptime TRIM_MIN_GAP_NS: Int = 30_000_000_000
# Minimum process-wide quiet period before macOS pressure relief (aligned with REST_AFTER).
comptime MACOS_QUIET_MIN_GAP_NS: Int = REST_AFTER_NS


def quiet_window_elapsed(now: Int, last_active: Optional[Int], min_gap: Int) -> Bool:
    """Whether enough quiet time has elapsed since `last_active` (the most recent active frame on
    any window). No recorded frame counts as elapsed."""
    if not last_active:
        return True
    return saturating_duration_since(now, last_active.value()) >= min_gap


enum PostCompilePhase(Copyable, ImplicitlyCopyable, Equatable):
    # Pending: not started yet. Running: in flight. Done: finished.

    case Pending
    case Running
    case Done


struct PostCompileTrim(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """One-shot state machine for the startup post-compile background heap trim. Intentionally
    independent of `TrimState`'s `TRIM_MIN_GAP_NS` cooldown."""

    var phase: PostCompilePhase

    def __init__(out self):
        self.phase = PostCompilePhase.Pending

    def try_start(mut self) -> Bool:
        """`Pending -> Running`, returning True once; False when already running or completed."""
        if self.phase == PostCompilePhase.Pending:
            self.phase = PostCompilePhase.Running
            return True
        return False

    def finish(mut self, completed: Bool):
        """`Running -> Done` after execution, or back to `Pending` if spawning failed so a later
        compile may retry."""
        if self.phase == PostCompilePhase.Running:
            self.phase = PostCompilePhase.Done if completed else PostCompilePhase.Pending


struct TrimState(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Explicit state machine for the process-wide background heap trim. `running` False is
    `Idle { last_done }`, where `last_done` is when the most recent trim completed."""

    var running: Bool
    var last_done: Optional[Int]

    def __init__(out self):
        self.running = False
        self.last_done = None

    def __init__(out self, running: Bool, last_done: Optional[Int]):
        self.running = running
        self.last_done = last_done


enum TrimEventKind(Copyable, ImplicitlyCopyable, Equatable):
    # Rested: a window or overlay finished its rest releases at `now`.
    # Finished: the background trim task finished at `now`.

    case Rested
    case Finished


struct TrimEvent(Copyable, ImplicitlyCopyable):
    var kind: TrimEventKind
    var now: Int

    def __init__(out self, kind: TrimEventKind, now: Int):
        self.kind = kind
        self.now = now

    @staticmethod
    def rested(now: Int) -> TrimEvent:
        return TrimEvent(TrimEventKind.Rested, now)

    @staticmethod
    def finished(now: Int) -> TrimEvent:
        return TrimEvent(TrimEventKind.Finished, now)


enum TrimEffect(Copyable, ImplicitlyCopyable, Equatable):
    # Spawn one background heap-trim task on the shared task pool.
    case Trim


def step(mut state: TrimState, event: TrimEvent) -> Effects[TrimEffect]:
    """Pure transition for `TrimState`:
    - the first rest trims immediately;
    - concurrent rests while running coalesce into the in-flight trim;
    - rests within `TRIM_MIN_GAP_NS` of `last_done` skip;
    - once the gap has elapsed, the next rest trims once."""
    if event.kind == TrimEventKind.Rested:
        if state.running:
            return Effects[TrimEffect]()
        if not state.last_done:
            state.running = True
            return Effects[TrimEffect].one(TrimEffect.Trim)
        if saturating_duration_since(event.now, state.last_done.value()) >= TRIM_MIN_GAP_NS:
            state.running = True
            return Effects[TrimEffect].one(TrimEffect.Trim)
        return Effects[TrimEffect]()
    # Finished
    if state.running:
        state.running = False
        state.last_done = Optional[Int](event.now)
    return Effects[TrimEffect]()


struct MacosCoordinatorState(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Admission and in-flight state for macOS pressure relief: cooldown rejection never sets
    `in_flight`, post-compile relief shares `in_flight` without touching `TrimState`'s cooldown,
    and `finish` always clears `in_flight`."""

    var trim: TrimState
    var in_flight: Bool

    def __init__(out self):
        self.trim = TrimState()
        self.in_flight = False

    def try_admit(mut self, post_compile: Bool, now: Int) -> Bool:
        if self.in_flight:
            return False
        if not post_compile:
            var effects = step(self.trim, TrimEvent.rested(now))
            if len(effects) == 0:
                return False
        self.in_flight = True
        return True

    def finish(mut self, post_compile: Bool, now: Int):
        if not post_compile:
            _ = step(self.trim, TrimEvent.finished(now))
        self.in_flight = False

    def is_busy(self) -> Bool:
        return self.in_flight or self.trim.running


def env_allows_trim(value: Optional[String]) -> Bool:
    """Parses `RUNE_MALLOC_TRIM`: "0", "false", "off", or "no" (case-insensitive) disables
    trimming; unset, empty, or other values leave it allowed."""
    if not value:
        return True
    var trimmed = value.value().strip()
    if trimmed.byte_length() == 0:
        return True
    var lower = String(trimmed).lower()
    return not (lower == "0" or lower == "false" or lower == "off" or lower == "no")


def trim_enabled(flag: Bool, env_value: Optional[String]) -> Bool:
    """Whether trimming is allowed by both the builder flag and `RUNE_MALLOC_TRIM`. The flag is
    passed in: the process-wide atomic it reads from is deferred to 117.8."""
    return flag and env_allows_trim(env_value)


struct TrimFlags(Copyable, ImplicitlyCopyable, Defaultable):
    """Process-wide statics `TRIM_ENABLED` (default true, cleared by `trim_heap_at_rest(false)`)
    and `TRIM_C_HEAP` (default false, set by `trim_c_heap_at_rest(true)`). Owned by the caller."""

    var trim_enabled: Bool
    var trim_c_heap: Bool

    def __init__(out self):
        self.trim_enabled = True
        self.trim_c_heap = False
