# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/loader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure chunk-loader state machine for lazy code splitting (step 129.64).

[`SplitLoader`] deduplicates concurrent callers per logical chunk onto one fenced in-flight fetch,
enforces virtual-clock deadlines (`DEFAULT_SPLIT_DEADLINE`, 15 seconds, by default), validates the
loaded chunk's build identifier against the main module (`SplitError.stale` on mismatch), and resets
failed chunks so that later calls retry.

Deviations (Mojo 1.3 has no mutable globals, closures, threads or unwinding):
- Deadlines and clock values are Float64 seconds, not `Duration`.
- The process-wide stale-build latch and waker (`STALE_BUILD_LATCHED`, `STALE_BUILD_WAKER`) are the
  `StaleBuild` value held by each `SplitLoader`. Each loader has its own latch.
- The waker is a `Waker` value (rune_core.lazy.mod), not an `Arc<dyn Fn>`. A stale latch fires it once
  on the `false -> true` transition. Upstream's `catch_unwind` around the waker is dropped.
- `step` latches stale builds inline, where Rust latches after the step returns. The result is the same.
- `Result` values are `Optional[SplitError]` (None is `Ok(())`), and `validate_chunk_build_id` returns a
  `BuildIdCheck` value.
- `ensure_loaded`, `EnsureLoaded` and the `call` re-exports are not ported here. They need split/hook
  (a step 129 design decision).
"""

from std.collections import Dict
from rune_core.machine import Attempt, Effects, Seq
from rune_core.lazy.mod import Waker
from rune.split.error import SplitError


comptime DEFAULT_SPLIT_DEADLINE: Float64 = 15.0
comptime BUILD_ID_LEN: Int = 16


def _is_finite(x: Float64) -> Bool:
    return x == x and x - x == 0.0


def is_valid_build_id(id: String) -> Bool:
    """True iff `id` is exactly 16 lowercase ASCII hexadecimal characters."""
    if id.byte_length() != BUILD_ID_LEN:
        return False
    for b in id.as_bytes():
        var c = Int(b)
        var digit = c >= 48 and c <= 57
        var lower_hex = c >= 97 and c <= 102
        if not (digit or lower_hex):
            return False
    return True


struct StaleBuild(Movable):
    """Rust `STALE_BUILD_LATCHED` and `STALE_BUILD_WAKER`, held by one loader."""

    var latched: Bool
    var waker: Optional[Waker]

    def __init__(out self):
        self.latched = False
        self.waker = Optional[Waker]()

    def latch(mut self):
        """Rust `note_stale_build`: latches once and fires the waker on the false-to-true transition."""
        if self.latched:
            return
        self.latched = True
        if self.waker:
            self.waker.value().fire()

    def set_waker(mut self, w: Waker):
        """Rust `set_stale_build_waker`: fires `w` at once if the latch is already set."""
        self.waker = Optional[Waker](w)
        if self.latched:
            w.fire()

    def reset(mut self):
        """Rust `reset_stale_build`: clears the latch and the waker."""
        self.latched = False
        self.waker = Optional[Waker]()


struct BuildIdCheck(Copyable, Movable):
    """Rust `Result<Box<str>, SplitError>` from `validate_chunk_build_id`."""

    var ok: Bool
    var build_id: String
    var error: Optional[SplitError]

    def __init__(out self, ok: Bool, var build_id: String, var error: Optional[SplitError]):
        self.ok = ok
        self.build_id = build_id^
        self.error = error^


def _or_empty(v: Optional[String]) -> String:
    if v:
        return v.value().copy()
    return String()


def validate_chunk_build_id(expected: Optional[String], found: Optional[String]) -> BuildIdCheck:
    """Validates a chunk's build identifier under the 16-char lowercase hex contract.

    Both `found` and any present `expected` must satisfy `is_valid_build_id` and match. Missing,
    malformed or mismatched IDs fail closed with `SplitError.stale`.
    """
    var found_str = _or_empty(found)
    var expected_str = _or_empty(expected)
    if not is_valid_build_id(found_str):
        return BuildIdCheck(False, String(), Optional[SplitError](SplitError.stale(expected_str, found_str)))
    if expected:
        var exp = expected.value().copy()
        if not is_valid_build_id(exp) or found_str != exp:
            return BuildIdCheck(False, String(), Optional[SplitError](SplitError.stale(exp, found_str)))
    return BuildIdCheck(True, found_str, Optional[SplitError]())


@fieldwise_init
struct CallerId(Copyable, ImplicitlyCopyable, Equatable):
    """Opaque caller handle used to correlate a request with its resolution."""

    var value: UInt64

    def __eq__(self, o: CallerId) -> Bool:
        return self.value == o.value


comptime CHUNK_UNLOADED: Int8 = 0
comptime CHUNK_LOADING: Int8 = 1
comptime CHUNK_LOADED: Int8 = 2


struct ChunkState(Copyable, ImplicitlyCopyable, Equatable):
    """Observable load status of a logical split chunk (Rust `ChunkState`)."""

    var kind: Int8
    var attempt: Attempt
    var waiters: Int

    def __init__(out self, kind: Int8, attempt: Attempt, waiters: Int):
        self.kind = kind
        self.attempt = attempt
        self.waiters = waiters

    @staticmethod
    def unloaded() -> ChunkState:
        return ChunkState(CHUNK_UNLOADED, Attempt(), 0)

    @staticmethod
    def loaded() -> ChunkState:
        return ChunkState(CHUNK_LOADED, Attempt(), 0)

    @staticmethod
    def loading(attempt: Attempt, waiters: Int) -> ChunkState:
        return ChunkState(CHUNK_LOADING, attempt, waiters)

    def is_unloaded(self) -> Bool:
        return self.kind == CHUNK_UNLOADED

    def is_loading(self) -> Bool:
        return self.kind == CHUNK_LOADING

    def is_loaded(self) -> Bool:
        return self.kind == CHUNK_LOADED

    def __eq__(self, o: ChunkState) -> Bool:
        return self.kind == o.kind and self.attempt == o.attempt and self.waiters == o.waiters


comptime EVENT_REQUEST: Int8 = 0
comptime EVENT_PREFETCH: Int8 = 1
comptime EVENT_FETCHED: Int8 = 2
comptime EVENT_FAILED: Int8 = 3
comptime EVENT_TICK: Int8 = 4


struct SplitEvent(Copyable, Movable):
    """Rust `SplitEvent`: a kind tag plus the fields that kind uses. Other fields hold defaults."""

    var kind: Int8
    var caller: CallerId
    var chunk: String
    var now: Float64
    var attempt: Attempt
    var build_id: String
    var error: SplitError

    def __init__(
        out self,
        kind: Int8,
        caller: CallerId,
        var chunk: String,
        now: Float64,
        attempt: Attempt,
        var build_id: String,
        var error: SplitError,
    ):
        self.kind = kind
        self.caller = caller
        self.chunk = chunk^
        self.now = now
        self.attempt = attempt
        self.build_id = build_id^
        self.error = error^

    @staticmethod
    def request(caller: CallerId, var chunk: String, now: Float64) -> SplitEvent:
        return SplitEvent(EVENT_REQUEST, caller, chunk^, now, Attempt(), String(), SplitError.timeout())

    @staticmethod
    def prefetch(var chunk: String, now: Float64) -> SplitEvent:
        return SplitEvent(EVENT_PREFETCH, CallerId(0), chunk^, now, Attempt(), String(), SplitError.timeout())

    @staticmethod
    def fetched(var chunk: String, attempt: Attempt, var build_id: String) -> SplitEvent:
        return SplitEvent(EVENT_FETCHED, CallerId(0), chunk^, 0.0, attempt, build_id^, SplitError.timeout())

    @staticmethod
    def failed(var chunk: String, attempt: Attempt, var error: SplitError) -> SplitEvent:
        return SplitEvent(EVENT_FAILED, CallerId(0), chunk^, 0.0, attempt, String(), error^)

    @staticmethod
    def tick(now: Float64) -> SplitEvent:
        return SplitEvent(EVENT_TICK, CallerId(0), String(), now, Attempt(), String(), SplitError.timeout())


comptime EFFECT_START_FETCH: Int8 = 0
comptime EFFECT_WAKE_AT: Int8 = 1
comptime EFFECT_RESOLVE: Int8 = 2


struct SplitEffect(Copyable, Movable):
    """Rust `SplitEffect`: a kind tag plus the fields that kind uses.

    `result` is only used by `Resolve`: None means `Ok(())`, and a value means `Err(error)`.
    """

    var kind: Int8
    var chunk: String
    var attempt: Attempt
    var deadline_at: Float64
    var caller: CallerId
    var result: Optional[SplitError]

    def __init__(
        out self,
        kind: Int8,
        var chunk: String,
        attempt: Attempt,
        deadline_at: Float64,
        caller: CallerId,
        var result: Optional[SplitError],
    ):
        self.kind = kind
        self.chunk = chunk^
        self.attempt = attempt
        self.deadline_at = deadline_at
        self.caller = caller
        self.result = result^

    @staticmethod
    def start_fetch(var chunk: String, attempt: Attempt, deadline_at: Float64) -> SplitEffect:
        return SplitEffect(EFFECT_START_FETCH, chunk^, attempt, deadline_at, CallerId(0), Optional[SplitError]())

    @staticmethod
    def wake_at(var chunk: String, attempt: Attempt, deadline_at: Float64) -> SplitEffect:
        return SplitEffect(EFFECT_WAKE_AT, chunk^, attempt, deadline_at, CallerId(0), Optional[SplitError]())

    @staticmethod
    def resolve(caller: CallerId, var chunk: String, var result: Optional[SplitError]) -> SplitEffect:
        return SplitEffect(EFFECT_RESOLVE, chunk^, Attempt(), 0.0, caller, result^)


struct ChunkPhase(Copyable, Movable):
    """One chunk in the loader table: `loading` with its fence and waiters, or loaded (`loading` False)."""

    var loading: Bool
    var attempt: Attempt
    var deadline_at: Float64
    var waiters: List[CallerId]

    def __init__(out self):
        self.loading = False
        self.attempt = Attempt()
        self.deadline_at = 0.0
        self.waiters = List[CallerId]()

    def __init__(out self, attempt: Attempt, deadline_at: Float64, var waiters: List[CallerId]):
        self.loading = True
        self.attempt = attempt
        self.deadline_at = deadline_at
        self.waiters = waiters^

    @staticmethod
    def loaded() -> ChunkPhase:
        return ChunkPhase()


def _resolve_all(var waiters: List[CallerId], chunk: String, result: Optional[SplitError]) -> Effects[SplitEffect]:
    var out = Effects[SplitEffect]()
    for caller in waiters:
        out.push(SplitEffect.resolve(caller, chunk, result.copy()))
    return out^


def _sort_names(mut names: List[String]):
    """Insertion sort, so multi-chunk expiry order is deterministic (Rust `small_sort_unstable_by`)."""
    for i in range(1, len(names)):
        var j = i
        while j > 0 and names[j] < names[j - 1]:
            names.swap_elements(j, j - 1)
            j -= 1


struct SplitLoader(Movable):
    """Pure chunk-loader state machine. Never reads a system clock: every deadline is caller-supplied."""

    var build_id: String
    var deadline: Float64
    var seq: Seq
    var next_caller_id: UInt64
    var chunks: Dict[String, ChunkPhase]
    var stale: StaleBuild

    def __init__(out self, var build_id: String):
        """A loader expecting chunks built with `build_id` and `DEFAULT_SPLIT_DEADLINE`."""
        self.build_id = build_id^
        self.deadline = DEFAULT_SPLIT_DEADLINE
        self.seq = Seq()
        self.next_caller_id = 0
        self.chunks = Dict[String, ChunkPhase]()
        self.stale = StaleBuild()

    def with_deadline(var self, deadline: Float64) -> SplitLoader:
        self.deadline = deadline
        return self^

    def set_deadline(mut self, deadline: Float64):
        self.deadline = deadline

    def get_deadline(self) -> Float64:
        return self.deadline

    def get_build_id(self) -> String:
        return self.build_id.copy()

    def set_build_id(mut self, var build_id: String):
        self.build_id = build_id^

    def next_caller(mut self) -> CallerId:
        """A fresh `CallerId` for a new chunk load request (wrapping, like Rust)."""
        self.next_caller_id = self.next_caller_id + 1
        return CallerId(self.next_caller_id)

    def _phase(self, chunk: String) -> ChunkPhase:
        """The phase of `chunk`, or the loaded default if absent (callers check membership first)."""
        return self.chunks.get(chunk, ChunkPhase())

    def state(self, chunk: String) -> ChunkState:
        if chunk not in self.chunks:
            return ChunkState.unloaded()
        var phase = self._phase(chunk)
        if not phase.loading:
            return ChunkState.loaded()
        return ChunkState.loading(phase.attempt, len(phase.waiters))

    def is_loaded(self, chunk: String) -> Bool:
        if chunk not in self.chunks:
            return False
        return not self._phase(chunk).loading

    def loaded_count(self) -> Int:
        var n = 0
        for key in self.chunks.keys():
            if not self._phase(key).loading:
                n += 1
        return n

    def in_flight_count(self) -> Int:
        var n = 0
        for key in self.chunks.keys():
            if self._phase(key).loading:
                n += 1
        return n

    def next_deadline(self) -> Optional[Float64]:
        """The earliest in-flight deadline in seconds, if any chunk is loading."""
        var best = Optional[Float64]()
        for key in self.chunks.keys():
            var phase = self._phase(key)
            if phase.loading:
                if not best or phase.deadline_at < best.value():
                    best = Optional[Float64](phase.deadline_at)
        return best^

    def stale_build(self) -> Bool:
        """True once a chunk has failed with a stale build (until `reset_stale_build`)."""
        return self.stale.latched

    def set_stale_build_waker(mut self, w: Waker):
        self.stale.set_waker(w)

    def reset_stale_build(mut self):
        self.stale.reset()

    def step(mut self, var event: SplitEvent) -> Effects[SplitEffect]:
        """Advances by one event and returns the effects, in order."""
        if event.kind == EVENT_REQUEST:
            return self.on_request(event.caller, event.chunk, event.now)
        if event.kind == EVENT_PREFETCH:
            return self.on_prefetch(event.chunk, event.now)
        if event.kind == EVENT_FETCHED:
            return self.on_fetched(event.chunk, event.attempt, event.build_id)
        if event.kind == EVENT_FAILED:
            return self.on_failed(event.chunk, event.attempt, event.error)
        return self.on_tick(event.now)

    def request(mut self, caller: CallerId, var chunk: String, now: Float64) -> Effects[SplitEffect]:
        return self.step(SplitEvent.request(caller, chunk^, now))

    def prefetch(mut self, var chunk: String, now: Float64) -> Effects[SplitEffect]:
        """Starts a background fetch with no foreground waiter. A no-op for an empty, loading or loaded chunk."""
        if chunk.byte_length() == 0 or chunk in self.chunks:
            return Effects[SplitEffect]()
        return self.step(SplitEvent.prefetch(chunk^, now))

    def complete(mut self, var chunk: String, attempt: Attempt, var build_id: String) -> Effects[SplitEffect]:
        return self.step(SplitEvent.fetched(chunk^, attempt, build_id^))

    def fail(mut self, var chunk: String, attempt: Attempt, var error: SplitError) -> Effects[SplitEffect]:
        return self.step(SplitEvent.failed(chunk^, attempt, error^))

    def tick(mut self, now: Float64) -> Effects[SplitEffect]:
        return self.step(SplitEvent.tick(now))

    def _begin(mut self, var chunk: String, now: Float64, var waiters: List[CallerId]) -> Effects[SplitEffect]:
        """Opens a fenced attempt for `chunk` and asks for its fetch and deadline wake."""
        var t = now if _is_finite(now) else 0.0
        var attempt = self.seq.next()
        var deadline_at = t + self.deadline
        self.chunks[chunk] = ChunkPhase(attempt, deadline_at, waiters^)
        return Effects[SplitEffect].two(
            SplitEffect.start_fetch(chunk, attempt, deadline_at),
            SplitEffect.wake_at(chunk^, attempt, deadline_at),
        )

    def on_request(mut self, caller: CallerId, var chunk: String, now: Float64) -> Effects[SplitEffect]:
        if chunk in self.chunks:
            var phase = self._phase(chunk)
            if not phase.loading:
                return Effects[SplitEffect].one(SplitEffect.resolve(caller, chunk^, Optional[SplitError]()))
            phase.waiters.append(caller)
            self.chunks[chunk] = phase^
            return Effects[SplitEffect]()
        var waiters = List[CallerId]()
        waiters.append(caller)
        return self._begin(chunk^, now, waiters^)

    def on_prefetch(mut self, var chunk: String, now: Float64) -> Effects[SplitEffect]:
        if chunk.byte_length() == 0 or chunk in self.chunks:
            return Effects[SplitEffect]()
        return self._begin(chunk^, now, List[CallerId]())

    def _is_active(self, chunk: String, attempt: Attempt) -> Bool:
        if chunk not in self.chunks:
            return False
        var phase = self._phase(chunk)
        return phase.loading and phase.attempt == attempt

    def on_fetched(mut self, var chunk: String, attempt: Attempt, var found: String) -> Effects[SplitEffect]:
        if not self._is_active(chunk, attempt):
            return Effects[SplitEffect]()
        var phase = self._phase(chunk)
        if is_valid_build_id(self.build_id) and is_valid_build_id(found) and found == self.build_id:
            self.chunks[chunk] = ChunkPhase.loaded()
            return _resolve_all(phase.waiters.copy(), chunk, Optional[SplitError]())
        _ = self.chunks.pop(chunk, ChunkPhase())
        var err = SplitError.stale(self.build_id.copy(), found^)
        self.stale.latch()
        return _resolve_all(phase.waiters.copy(), chunk, Optional[SplitError](err^))

    def on_failed(mut self, var chunk: String, attempt: Attempt, var error: SplitError) -> Effects[SplitEffect]:
        if not self._is_active(chunk, attempt):
            return Effects[SplitEffect]()
        var phase = self.chunks.pop(chunk, ChunkPhase())
        if error.is_stale():
            self.stale.latch()
        return _resolve_all(phase.waiters.copy(), chunk, Optional[SplitError](error^))

    def on_tick(mut self, now: Float64) -> Effects[SplitEffect]:
        if not _is_finite(now):
            return Effects[SplitEffect]()
        var expired = List[String]()
        for key in self.chunks.keys():
            var phase = self._phase(key)
            if phase.loading and now >= phase.deadline_at:
                expired.append(key)
        if len(expired) == 0:
            return Effects[SplitEffect]()
        _sort_names(expired)
        var effects = Effects[SplitEffect]()
        for chunk in expired:
            var phase = self.chunks.pop(chunk, ChunkPhase())
            for caller in phase.waiters:
                effects.push(SplitEffect.resolve(caller, chunk, Optional[SplitError](SplitError.timeout())))
        return effects^
