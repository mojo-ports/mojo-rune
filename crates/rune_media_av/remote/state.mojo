# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Transport state machine, exponential backoff reconnect policy and reconnect decisions for
remote HTTP `Range` media streams (step 154.14 scope).

Deviations:
- Rust `Duration` fields become whole milliseconds (`UInt64`). Every upstream default is a whole
  number of milliseconds, so nothing is lost for the default policy.
- Rust `TransportState` enum with payloads becomes one struct with a `kind` tag (`"Idle"`,
  `"Connected"`, `"Buffering"`, `"Reconnecting"`, `"Offline"`, `"Error"`) and the payload fields
  that the tag uses. Fields a variant does not use stay zero or empty.
- Rust `Option<u64>` outage start becomes `has_outage: Bool` plus `outage_started_ms`.
- Rust `Option<Duration>` `Retry-After` becomes `Optional[UInt64]` milliseconds.
- Rust `ReconnectDecision` enum becomes a struct with a `kind` tag (`"Retry"` / `"GiveUp"`).
- Rust `TransportMachine` `Clone` and `Debug` derives are not ported.
- `CancelSignal` uses `rune_thread` `Mutex` and `Condvar`. Its flag and wrapping epoch are
  `Atomic[Int]` cells, written under the mutex and read by waiters through atomic loads. Plain
  field reads through a borrowed `self` could be hoisted out of the wait loop. Upstream's
  `flag()` accessor is not ported. Callers share one signal by pointer.
- DEFERRED: `RemoteClock` (a trait object) and `SystemClock`, plus `sleep_with_cancel`, which
  dispatches on `RemoteClock`. The state machine takes `now_ms` as an argument, as the upstream
  `TransportMachine` does.
"""

from std.atomic import Atomic
from std.time import perf_counter_ns
from rune_core.machine import Attempt, Seq
from rune_media_av.remote.mod import RemoteError, invalid_config
from rune_thread.sync import Condvar, Mutex


comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF
comptime U32_MAX: UInt32 = 0xFFFFFFFF
comptime KIND_IDLE: String = "Idle"
comptime KIND_CONNECTED: String = "Connected"
comptime KIND_BUFFERING: String = "Buffering"
comptime KIND_RECONNECTING: String = "Reconnecting"
comptime KIND_OFFLINE: String = "Offline"
comptime KIND_ERROR: String = "Error"


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    if a > U64_MAX - b:
        return U64_MAX
    return a + b


def _sat_sub(a: UInt64, b: UInt64) -> UInt64:
    if a < b:
        return 0
    return a - b


def _sat_mul(a: UInt64, b: UInt64) -> UInt64:
    if a != 0 and b > U64_MAX // a:
        return U64_MAX
    return a * b


def _sat_add32(a: UInt32, b: UInt32) -> UInt32:
    if a > U32_MAX - b:
        return U32_MAX
    return a + b


struct CancelSignal(Movable):
    """Rust `CancelSignal`: a cancel flag plus a wrapping epoch, guarded by a `Mutex`. `cancel`
    bumps the epoch and broadcasts on the `Condvar`, so a waiter cannot miss a cancel even if
    `reset` clears the flag before the waiter reacquires the lock. Durations are nanoseconds."""

    var gate: Mutex
    var cv: Condvar
    var cancelled: Atomic[Int]
    var epoch: Atomic[Int]

    def __init__(out self):
        self.gate = Mutex()
        self.cv = Condvar()
        self.cancelled = Atomic[Int](0)
        self.epoch = Atomic[Int](0)

    def __init__(out self, *, deinit move: Self):
        self.gate = move.gate^
        self.cv = move.cv^
        self.cancelled = Atomic[Int](move.cancelled.load())
        self.epoch = Atomic[Int](move.epoch.load())

    def cancel(mut self):
        """Rust `cancel`: set the flag, bump the epoch, wake every `wait_timeout` caller."""
        self.gate.lock()
        _ = self.epoch.fetch_add(1)
        self.cancelled.store(1)
        self.cv.notify_all()
        self.gate.unlock()

    def reset(mut self):
        """Rust `reset`: clear the flag so later waits proceed."""
        self.gate.lock()
        self.cancelled.store(0)
        self.gate.unlock()

    def is_cancelled(self) -> Bool:
        self.gate.lock()
        var v = self.cancelled.load() != 0
        self.gate.unlock()
        return v

    def wait_timeout(self, duration_ns: Int) -> Bool:
        """Rust `wait_timeout`: sleep up to `duration_ns` without polling. Returns `False` if
        cancelled before or during the wait (including a cancel followed by `reset`), and `True`
        once the duration elapses while uncancelled."""
        if self.is_cancelled():
            return False
        if duration_ns <= 0:
            return not self.is_cancelled()
        var deadline = Int(perf_counter_ns()) + duration_ns
        self.gate.lock()
        var start_epoch = self.epoch.load()
        while True:
            if self.cancelled.load() != 0 or self.epoch.load() != start_epoch:
                self.gate.unlock()
                return False
            var remaining = deadline - Int(perf_counter_ns())
            if remaining <= 0:
                self.gate.unlock()
                return True
            _ = self.cv.wait_timeout(self.gate, remaining)


struct TransportState(Copyable, Movable):
    """Rust `TransportState`. Read the payload fields only for the matching `kind`."""

    var kind: String
    var attempt: UInt32
    var backoff_ms: UInt64
    var offline_elapsed_ms: UInt64
    var consecutive_failures: UInt32
    var cached_reads_available: Bool
    var message: String

    def __init__(
        out self,
        kind: String,
        attempt: UInt32,
        backoff_ms: UInt64,
        offline_elapsed_ms: UInt64,
        consecutive_failures: UInt32,
        cached_reads_available: Bool,
        var message: String,
    ):
        self.kind = kind
        self.attempt = attempt
        self.backoff_ms = backoff_ms
        self.offline_elapsed_ms = offline_elapsed_ms
        self.consecutive_failures = consecutive_failures
        self.cached_reads_available = cached_reads_available
        self.message = message^

    @staticmethod
    def idle() -> TransportState:
        return TransportState(KIND_IDLE, 0, 0, 0, 0, False, String())

    @staticmethod
    def connected() -> TransportState:
        return TransportState(KIND_CONNECTED, 0, 0, 0, 0, False, String())

    @staticmethod
    def buffering() -> TransportState:
        return TransportState(KIND_BUFFERING, 0, 0, 0, 0, False, String())

    @staticmethod
    def reconnecting(attempt: UInt32, backoff_ms: UInt64, offline_elapsed_ms: UInt64) -> TransportState:
        return TransportState(KIND_RECONNECTING, attempt, backoff_ms, offline_elapsed_ms, 0, False, String())

    @staticmethod
    def offline(
        offline_elapsed_ms: UInt64, consecutive_failures: UInt32, cached_reads_available: Bool
    ) -> TransportState:
        return TransportState(
            KIND_OFFLINE, 0, 0, offline_elapsed_ms, consecutive_failures, cached_reads_available, String()
        )

    @staticmethod
    def error(var message: String) -> TransportState:
        return TransportState(KIND_ERROR, 0, 0, 0, 0, False, message^)

    def is_connected(self) -> Bool:
        return self.kind == KIND_CONNECTED

    def is_buffering(self) -> Bool:
        return self.kind == KIND_BUFFERING

    def is_reconnecting(self) -> Bool:
        return self.kind == KIND_RECONNECTING

    def is_offline(self) -> Bool:
        return self.kind == KIND_OFFLINE

    def is_error(self) -> Bool:
        return self.kind == KIND_ERROR

    def equals(self, o: TransportState) -> Bool:
        """Rust derived `PartialEq`: same variant and same payload."""
        return (
            self.kind == o.kind
            and self.attempt == o.attempt
            and self.backoff_ms == o.backoff_ms
            and self.offline_elapsed_ms == o.offline_elapsed_ms
            and self.consecutive_failures == o.consecutive_failures
            and self.cached_reads_available == o.cached_reads_available
            and self.message == o.message
        )

    def to_string(self) -> String:
        """Rust `Display for TransportState`."""
        if self.kind == KIND_IDLE:
            return "idle"
        if self.kind == KIND_CONNECTED:
            return "connected"
        if self.kind == KIND_BUFFERING:
            return "buffering"
        if self.kind == KIND_RECONNECTING:
            return (
                "reconnecting (attempt "
                + String(self.attempt)
                + ", backoff "
                + String(self.backoff_ms)
                + "ms, elapsed "
                + String(self.offline_elapsed_ms)
                + "ms)"
            )
        if self.kind == KIND_OFFLINE:
            return (
                "offline ("
                + String(self.consecutive_failures)
                + " failures, elapsed "
                + String(self.offline_elapsed_ms)
                + "ms)"
            )
        return "error: " + self.message

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.to_string())


struct TransportSnapshot(Copyable, Movable):
    """Rust `TransportSnapshot`."""

    var state: TransportState
    var attempt_token: Attempt
    var consecutive_failures: UInt32
    var total_reconnects: UInt64
    var total_bytes_fetched: UInt64
    var current_outage_ms: UInt64

    def __init__(
        out self,
        var state: TransportState,
        attempt_token: Attempt,
        consecutive_failures: UInt32,
        total_reconnects: UInt64,
        total_bytes_fetched: UInt64,
        current_outage_ms: UInt64,
    ):
        self.state = state^
        self.attempt_token = attempt_token
        self.consecutive_failures = consecutive_failures
        self.total_reconnects = total_reconnects
        self.total_bytes_fetched = total_bytes_fetched
        self.current_outage_ms = current_outage_ms


struct ReconnectPolicy(Copyable, Movable, ImplicitlyCopyable):
    """Rust `ReconnectPolicy`, with every `Duration` as whole milliseconds."""

    var initial_backoff_ms: UInt64
    var max_backoff_ms: UInt64
    var backoff_multiplier: UInt32
    var offline_threshold_ms: UInt64
    var max_retry_window_ms: UInt64
    var max_attempts_per_read: UInt32
    var max_retry_after_ms: UInt64

    def __init__(
        out self,
        initial_backoff_ms: UInt64,
        max_backoff_ms: UInt64,
        backoff_multiplier: UInt32,
        offline_threshold_ms: UInt64,
        max_retry_window_ms: UInt64,
        max_attempts_per_read: UInt32,
        max_retry_after_ms: UInt64,
    ):
        self.initial_backoff_ms = initial_backoff_ms
        self.max_backoff_ms = max_backoff_ms
        self.backoff_multiplier = backoff_multiplier
        self.offline_threshold_ms = offline_threshold_ms
        self.max_retry_window_ms = max_retry_window_ms
        self.max_attempts_per_read = max_attempts_per_read
        self.max_retry_after_ms = max_retry_after_ms

    @staticmethod
    def default() -> ReconnectPolicy:
        """Rust `ReconnectPolicy::default`."""
        return ReconnectPolicy(100, 4000, 2, 3000, 35000, 32, 15000)

    def validate(self) raises RemoteError:
        """Rust `ReconnectPolicy::validate`."""
        if self.backoff_multiplier == 0:
            raise invalid_config("backoff_multiplier must be at least 1")
        if self.max_backoff_ms < self.initial_backoff_ms:
            raise invalid_config("max_backoff must be >= initial_backoff")
        if self.max_attempts_per_read == 0:
            raise invalid_config("max_attempts_per_read must be at least 1")

    def backoff_for_attempt(self, attempt: UInt32, retry_after_ms: Optional[UInt64]) -> UInt64:
        """Rust `backoff_for_attempt`: bounded exponential backoff for a 1-based `attempt`, with
        an optional `Retry-After` delay clamped to `max_retry_after_ms`."""
        var initial_ms = self.initial_backoff_ms
        var max_ms = self.max_backoff_ms
        var mult = UInt64(self.backoff_multiplier)
        if mult < 1:
            mult = 1
        var exp: UInt32 = 0
        if attempt > 0:
            exp = attempt - 1
        if exp > 30:
            exp = 30
        var delay_ms = initial_ms
        for _ in range(Int(exp)):
            delay_ms = _sat_mul(delay_ms, mult)
            if delay_ms > max_ms:
                delay_ms = max_ms
            if delay_ms >= max_ms:
                break
        if delay_ms > max_ms:
            delay_ms = max_ms
        var delay = delay_ms
        if retry_after_ms:
            var clamped = retry_after_ms.value()
            if clamped > self.max_retry_after_ms:
                clamped = self.max_retry_after_ms
            if clamped > delay:
                delay = clamped
        return delay


struct ReconnectDecision(Copyable, Movable):
    """Rust `ReconnectDecision`. `kind` is `"Retry"` (wait `backoff_ms`, then retry with `token`)
    or `"GiveUp"` (surface an offline error; use `offline_elapsed_ms`)."""

    var kind: String
    var attempt: UInt32
    var backoff_ms: UInt64
    var token: Attempt
    var offline_elapsed_ms: UInt64

    def __init__(
        out self,
        kind: String,
        attempt: UInt32,
        backoff_ms: UInt64,
        token: Attempt,
        offline_elapsed_ms: UInt64,
    ):
        self.kind = kind
        self.attempt = attempt
        self.backoff_ms = backoff_ms
        self.token = token
        self.offline_elapsed_ms = offline_elapsed_ms


struct TransportMachine(Movable):
    """Rust `TransportMachine`: pure transport state and reconnect timing. Callers pass `now_ms`."""

    var policy: ReconnectPolicy
    var state: TransportState
    var seq: Seq
    var attempt_token: Attempt
    var has_outage: Bool
    var outage_started_ms: UInt64
    var consecutive_failures: UInt32
    var total_reconnects: UInt64
    var total_bytes_fetched: UInt64

    def __init__(out self, policy: ReconnectPolicy):
        var seq = Seq()
        var token = seq.next()
        self.policy = policy
        self.state = TransportState.idle()
        self.seq = seq
        self.attempt_token = token
        self.has_outage = False
        self.outage_started_ms = 0
        self.consecutive_failures = 0
        self.total_reconnects = 0
        self.total_bytes_fetched = 0

    def get_state(self) -> TransportState:
        return self.state.copy()

    def snapshot(self, now_ms: UInt64) -> TransportSnapshot:
        var current_outage_ms: UInt64 = 0
        if self.has_outage:
            current_outage_ms = _sat_sub(now_ms, self.outage_started_ms)
        return TransportSnapshot(
            self.state.copy(),
            self.attempt_token,
            self.consecutive_failures,
            self.total_reconnects,
            self.total_bytes_fetched,
            current_outage_ms,
        )

    def begin_fetch(mut self) -> Bool:
        """Rust `begin_fetch`. Returns `True` if the state changed."""
        if self.state.kind == KIND_IDLE or self.state.kind == KIND_CONNECTED:
            self.state = TransportState.buffering()
            return True
        return False

    def on_success(mut self, bytes: UInt64) -> Bool:
        """Rust `on_success`: back to `Connected`, counting a reconnect after an outage.
        Returns `True` if the state changed."""
        self.total_bytes_fetched = _sat_add(self.total_bytes_fetched, bytes)
        var was_outage = self.has_outage or self.consecutive_failures > 0
        self.has_outage = False
        self.outage_started_ms = 0
        self.consecutive_failures = 0
        if was_outage:
            self.total_reconnects = _sat_add(self.total_reconnects, 1)
        var changed = not self.state.is_connected()
        self.state = TransportState.connected()
        return changed

    def on_transient_failure(
        mut self,
        now_ms: UInt64,
        read_started_ms: UInt64,
        read_attempt: UInt32,
        retry_after_ms: Optional[UInt64],
        cached_reads_available: Bool,
    ) -> ReconnectDecision:
        """Rust `on_transient_failure`: updates `Reconnecting` or `Offline`, then returns `Retry`
        (wait `backoff_ms`, then retry) or `GiveUp` (window or attempt ceiling reached)."""
        if not self.has_outage:
            self.has_outage = True
            self.outage_started_ms = now_ms
        var outage_elapsed_ms = _sat_sub(now_ms, self.outage_started_ms)
        var read_elapsed_ms = _sat_sub(now_ms, read_started_ms)
        self.consecutive_failures = _sat_add32(self.consecutive_failures, 1)
        var token = self.seq.next()
        self.attempt_token = token

        var max_window_ms = self.policy.max_retry_window_ms
        var offline_thresh_ms = self.policy.offline_threshold_ms

        if read_attempt >= self.policy.max_attempts_per_read or read_elapsed_ms >= max_window_ms:
            self.state = TransportState.offline(
                outage_elapsed_ms, self.consecutive_failures, cached_reads_available
            )
            return ReconnectDecision("GiveUp", 0, 0, token, outage_elapsed_ms)

        var remaining_ms = _sat_sub(max_window_ms, read_elapsed_ms)
        var raw_backoff_ms = self.policy.backoff_for_attempt(read_attempt, retry_after_ms)
        var capped_backoff_ms = raw_backoff_ms
        if capped_backoff_ms > remaining_ms:
            capped_backoff_ms = remaining_ms

        if outage_elapsed_ms >= offline_thresh_ms:
            self.state = TransportState.offline(
                outage_elapsed_ms, self.consecutive_failures, cached_reads_available
            )
        else:
            self.state = TransportState.reconnecting(
                self.consecutive_failures, capped_backoff_ms, outage_elapsed_ms
            )

        return ReconnectDecision("Retry", read_attempt, capped_backoff_ms, token, 0)

    def on_fatal_error(mut self, message: String) -> Bool:
        """Rust `on_fatal_error`. Returns `True` if the state changed."""
        var next = TransportState.error(message)
        var changed = not self.state.equals(next)
        self.state = next^
        return changed

    def begin_reconnect_probe(mut self, now_ms: UInt64) -> Bool:
        """Rust `begin_reconnect_probe`: from `Offline`, start a fresh `Reconnecting` probe."""
        if self.state.is_offline():
            var elapsed_ms: UInt64 = 0
            if self.has_outage:
                elapsed_ms = _sat_sub(now_ms, self.outage_started_ms)
            self.state = TransportState.reconnecting(
                _sat_add32(self.consecutive_failures, 1), 0, elapsed_ms
            )
            return True
        return self.begin_fetch()
