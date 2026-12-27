# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/error_hub.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared device error scope stack, uncaptured error dispatch, and deferred-on-poll device-loss
state (see the Rust module docs).

Deviations (no closures, single thread): the uncaptured-error handler and the device-lost
callback are registered as `Int` tokens; delivering an error or a loss appends to
`uncaptured_log` / `lost_log` (drain with `take_uncaptured` / `take_lost`) instead of calling a
closure. The "thread" of a scope is the explicit `current_thread` field (a test sets it to model
another thread). `ErrorScopeGuard` RAII becomes explicit `pop_error_scope(id)` (strict LIFO,
raises `strict LIFO order` like the Rust `assert_eq!`) and `unwind_scopes(ids)` for the
Drop-while-panicking path. `Mutex` poisoning and atomics are dropped. The loss state enum is
named `HubLoss` because `LossState` is the fallback module's type.
"""

from rune_gpu.gpu_types import DeviceLostReason, ErrorFilter, GpuError


@fieldwise_init
struct ScopeEntry(Copyable):
    var id: UInt64
    var thread: Int
    var filter: ErrorFilter
    var captured: Optional[GpuError]


@fieldwise_init
struct LostEvent(Copyable):
    var token: Int
    var reason: DeviceLostReason
    var message: String


union HubLoss(Copyable):
    """`Alive`/`PendingDestroy`/`Lost`; the callback is an optional token."""
    case Alive(Optional[Int])
    case PendingDestroy(DeviceLostReason, String, Optional[Int])
    case Lost(DeviceLostReason, String)


def make_error_source(msg: String) -> String:
    return msg


struct ErrorHub(Copyable):
    var next_scope_id: UInt64
    var scopes: List[ScopeEntry]
    var uncaptured_token: Optional[Int]
    var uncaptured_log: List[GpuError]
    var loss: HubLoss
    var lost_flag: Bool
    var _error_gen: UInt64
    var lost_log: List[LostEvent]
    var current_thread: Int

    def __init__(out self):
        self.next_scope_id = 1
        self.scopes = List[ScopeEntry]()
        self.uncaptured_token = None
        self.uncaptured_log = List[GpuError]()
        self.loss = HubLoss.Alive(None)
        self.lost_flag = False
        self._error_gen = 0
        self.lost_log = List[LostEvent]()
        self.current_thread = 0

    def push_error_scope(mut self, filter: ErrorFilter) -> UInt64:
        """Returns the scope id (the `ErrorScopeGuard`)."""
        return self.push_scope_raw(filter)

    def push_scope_raw(mut self, filter: ErrorFilter) -> UInt64:
        var id = self.next_scope_id
        self.next_scope_id += 1
        self.scopes.append(ScopeEntry(id, self.current_thread, filter, None))
        return id

    def _rposition_thread(self) -> Int:
        var i = len(self.scopes) - 1
        while i >= 0:
            if self.scopes[i].thread == self.current_thread:
                return i
            i -= 1
        return -1

    def pop_latest_for_current_thread(mut self) -> Optional[GpuError]:
        var pos = self._rposition_thread()
        if pos < 0:
            return None
        var cap = self.scopes[pos].captured.copy()
        _ = self.scopes.pop(pos)
        return cap^

    def pop_scope_id(mut self, id: UInt64, strict_lifo: Bool) raises -> Optional[GpuError]:
        var top_pos = self._rposition_thread()
        if strict_lifo:
            if top_pos < 0:
                raise Error("pop_error_scope called with no active error scope on this thread")
            if self.scopes[top_pos].id != id:
                raise Error("error scopes must be popped in strict LIFO order")
            var cap = self.scopes[top_pos].captured.copy()
            _ = self.scopes.pop(top_pos)
            return cap^
        var i = len(self.scopes) - 1
        while i >= 0:
            if self.scopes[i].id == id:
                var cap2 = self.scopes[i].captured.copy()
                _ = self.scopes.pop(i)
                return cap2^
            i -= 1
        return None

    def pop_error_scope(mut self, id: UInt64) raises -> Optional[GpuError]:
        """`ErrorScopeGuard::pop`."""
        return self.pop_scope_id(id, True)

    def unwind_scopes(mut self, ids: List[UInt64]) raises:
        """The guards' `Drop` while unwinding: non-strict removal of every id."""
        for id in ids:
            _ = self.pop_scope_id(id, False)

    def on_uncaptured_error(mut self, token: Int):
        self.uncaptured_token = Optional[Int](token)

    def take_uncaptured(mut self) -> List[GpuError]:
        var out = self.uncaptured_log.copy()
        self.uncaptured_log = List[GpuError]()
        return out^

    def take_lost(mut self) -> List[LostEvent]:
        var out = self.lost_log.copy()
        self.lost_log = List[LostEvent]()
        return out^

    def _dispatch(mut self, var err: GpuError) -> Bool:
        """Capture in the innermost matching scope of this thread, else uncaptured log.
        Returns whether it was handled."""
        var filter = err.filter()
        var i = len(self.scopes) - 1
        while i >= 0:
            if self.scopes[i].thread == self.current_thread and self.scopes[i].filter == filter:
                if not self.scopes[i].captured:
                    self.scopes[i].captured = Optional[GpuError](err^)
                return True
            i -= 1
        if self.uncaptured_token:
            self.uncaptured_log.append(err^)
            return True
        return False

    def try_capture_or_dispatch(mut self, var err: GpuError) -> Bool:
        self._error_gen += 1
        return self._dispatch(err^)

    def report(mut self, var err: GpuError):
        self._error_gen += 1
        _ = self._dispatch(err^)

    def report_validation(mut self, description: String):
        self.report(GpuError.Validation(make_error_source(description), description))

    def report_oom(mut self, description: String):
        self.report(GpuError.OutOfMemory(make_error_source(description)))

    def report_internal(mut self, description: String):
        self.report(GpuError.Internal(make_error_source(description), description))

    def bump_error_gen(mut self):
        self._error_gen += 1

    def set_device_lost_callback(mut self, token: Int):
        """Registers (replacing any earlier) the callback; fires at once if already `Lost`."""
        var immediate = False
        var ir = DeviceLostReason.Unknown
        var im = String("")
        var cur = self.loss.copy()
        match cur:
            case HubLoss.Alive(_):
                self.loss = HubLoss.Alive(Optional[Int](token))
            case HubLoss.PendingDestroy(reason, message, _):
                self.loss = HubLoss.PendingDestroy(reason, message, Optional[Int](token))
            case HubLoss.Lost(reason, message):
                immediate = True
                ir = reason
                im = message
        if immediate:
            self.lost_log.append(LostEvent(token, ir, im))

    def destroy(mut self):
        var cur = self.loss.copy()
        match cur:
            case HubLoss.Alive(cb):
                self.loss = HubLoss.PendingDestroy(DeviceLostReason.Destroyed, String("Device was destroyed."), cb)
            case _:
                pass

    def mark_lost_now(mut self, reason: DeviceLostReason, message: String):
        var fire = False
        var tok = 0
        var cb_opt: Optional[Int] = None
        var cur = self.loss.copy()
        match cur:
            case HubLoss.Alive(cb):
                cb_opt = cb
            case HubLoss.PendingDestroy(_, _, cb):
                cb_opt = cb
            case HubLoss.Lost(_, _):
                return
        self.loss = HubLoss.Lost(reason, message)
        self.lost_flag = True
        self._error_gen += 1
        if cb_opt:
            fire = True
            tok = cb_opt.value()
        if fire:
            self.lost_log.append(LostEvent(tok, reason, message))

    def fire_pending_destroy_on_poll(mut self) -> Bool:
        var cur = self.loss.copy()
        match cur:
            case HubLoss.PendingDestroy(reason, message, cb):
                self.loss = HubLoss.Lost(reason, message)
                self.lost_flag = True
                self._error_gen += 1
                if cb:
                    self.lost_log.append(LostEvent(cb.value(), reason, message))
                return True
            case _:
                return False

    def is_lost(self) -> Bool:
        return self.lost_flag

    def is_destroyed_or_lost(self) -> Bool:
        if self.lost_flag:
            return True
        var cur = self.loss.copy()
        match cur:
            case HubLoss.Alive(_):
                return False
            case _:
                return True

    def error_gen(self) -> UInt64:
        return self._error_gen
