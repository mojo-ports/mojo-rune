# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/compute_module.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bytes-in, bytes-out compute module: sequential, with a virtual clock (step 129.1, decision D3).

Deviations (Mojo 1.3 has no threads, closures, trait objects or unwinding here):
- The worker thread becomes a FIFO queue that the caller drains with `pump(now_ms)`. Callers observe only
  replies, status and wakes, as before. Times are virtual milliseconds (UInt64).
- A job runs only inside `pump`, on the caller's thread. A job whose deadline
  (`submitted_ms + request_deadline_ms`) is at or before `now_ms` when it is popped settles as
  `RequestTimedOut` and its handler is not run. `now_ms` does not move while a handler runs, so the check
  "when its handler returns" in Rust is the same comparison and is not repeated.
- There is no wedged worker to retire, so the retire and worker-internal tests are not ported.
- `catch_unwind` becomes a raising handler: a raise settles the call as `WorkerCrashed`. A handler that
  returns `ok == False` settles as `GuestFailed`.
- The oldest queued job plays Rust's `active` job. `queue_full` counts the queue without that job, so the
  admission limit and the pending counts match upstream.
- Replies live in this module (`is_pending`, `take`, `forget`), so this does not wait for rune_core's
  Reply (57.20).
- The native handler takes its input as a `List[UInt8]` (a borrowed copy), not a `Span`: a function type
  cannot take a generic origin.
- `call` and `build` raise the typed `ModuleError`. `try_call`, `check` and `CallOutcome` give the same
  outcome without raising, for callers that need the error kind.
- `ModuleConfig`, `ModuleError`, `ModuleExports`, `ModuleStatus` and `WireError` are the shared types from
  `rune.platform.web_math.wasm_worker`, imported under the Rust names.
- `CallResult.error` is an `Optional`, since Mojo has no `Result` here.
- The web backend (`web_wasm_url`, `web_wasm_bytes`) is stored and ignored, as on native in Rust.
"""

from rune_core.lazy.mod import Waker
from rune.platform.web_math.wasm_worker import (
    WasmWorkerConfig as ModuleConfig,
    WasmWorkerError as ModuleError,
    WasmWorkerExports as ModuleExports,
    WasmWorkerStatus as ModuleStatus,
    WireError,
    STATUS_IDLE,
    STATUS_READY,
    STATUS_BUSY,
    STATUS_DISPOSED,
)


comptime MAX_MODULE_NAME_LEN: Int = 128
comptime NAME_ERROR_MSG: String = "module name must be non-empty, <= 128 bytes, and contain no NUL"


struct HandlerOutcome(Movable):
    """Result of a native handler (Rust `Result<Vec<u8>, Vec<u8>>`): `ok` selects success or a guest error."""

    var ok: Bool
    var bytes: List[UInt8]

    def __init__(out self, ok: Bool, var bytes: List[UInt8]):
        self.ok = ok
        self.bytes = bytes^

    @staticmethod
    def success(var bytes: List[UInt8]) -> HandlerOutcome:
        return HandlerOutcome(True, bytes^)

    @staticmethod
    def failure(var bytes: List[UInt8]) -> HandlerOutcome:
        return HandlerOutcome(False, bytes^)


comptime NativeHandler = def(List[UInt8]) thin raises -> HandlerOutcome


struct ReplyId(Copyable, ImplicitlyCopyable, Equatable):
    """Handle of one submitted call (Rust `Reply` identity)."""

    var id: UInt64

    def __init__(out self, id: UInt64):
        self.id = id

    def __eq__(self, o: ReplyId) -> Bool:
        return self.id == o.id


struct CallResult(Copyable):
    """Settled outcome of one call: bytes on success, else `error`."""

    var ok: Bool
    var bytes: List[UInt8]
    var error: Optional[ModuleError]

    def __init__(out self, ok: Bool, var bytes: List[UInt8], var error: Optional[ModuleError]):
        self.ok = ok
        self.bytes = bytes^
        self.error = error^

    @staticmethod
    def success(var bytes: List[UInt8]) -> CallResult:
        return CallResult(True, bytes^, Optional[ModuleError]())

    @staticmethod
    def failure(var err: ModuleError) -> CallResult:
        return CallResult(False, List[UInt8](), Optional[ModuleError](err^))


struct CallOutcome(Movable):
    """Admission result of `try_call`: `ok` with the reply id, or the rejection in `error`."""

    var ok: Bool
    var id: ReplyId
    var error: Optional[ModuleError]

    def __init__(out self, ok: Bool, id: ReplyId, var error: Optional[ModuleError]):
        self.ok = ok
        self.id = id
        self.error = error^


struct Job(Copyable, Movable):
    """A submitted call that has not settled yet."""

    var id: UInt64
    var input: List[UInt8]
    var submitted_ms: UInt64
    var wake: Optional[Waker]
    var forgotten: Bool

    def __init__(
        out self,
        id: UInt64,
        var input: List[UInt8],
        submitted_ms: UInt64,
        var wake: Optional[Waker],
    ):
        self.id = id
        self.input = input^
        self.submitted_ms = submitted_ms
        self.wake = wake^
        self.forgotten = False


struct Settled(Copyable, Movable):
    """A settled call whose result has not been taken yet."""

    var id: UInt64
    var result: CallResult

    def __init__(out self, id: UInt64, var result: CallResult):
        self.id = id
        self.result = result^


def _name_error(name: String) -> Optional[ModuleError]:
    var n = name.byte_length()
    var has_nul = False
    for b in name.as_bytes():
        if Int(b) == 0:
            has_nul = True
    if n == 0 or n > MAX_MODULE_NAME_LEN or has_nul:
        return Optional[ModuleError](ModuleError.invalid_config(NAME_ERROR_MSG))
    return Optional[ModuleError]()


def _config_error(config: ModuleConfig) -> Optional[ModuleError]:
    if config.max_input_bytes <= 0:
        return Optional[ModuleError](ModuleError.invalid_config("max_input_bytes must be non-zero"))
    if config.max_output_bytes <= 0:
        return Optional[ModuleError](ModuleError.invalid_config("max_output_bytes must be non-zero"))
    if config.max_queued <= 0:
        return Optional[ModuleError](ModuleError.invalid_config("max_queued must be non-zero"))
    if config.request_deadline_ms <= 0:
        return Optional[ModuleError](ModuleError.invalid_config("request_deadline_ms must be non-zero"))
    return Optional[ModuleError]()


struct ComputeModuleSpec(Movable):
    """Builder for a ComputeModule (Rust `ComputeModuleSpec`)."""

    var module_name: String
    var cfg: ModuleConfig
    var native_handler: Optional[NativeHandler]
    var web_url: String
    var web_bytes: List[UInt8]

    def __init__(out self, var name: String):
        self.module_name = name^
        self.cfg = ModuleConfig.default()
        self.native_handler = Optional[NativeHandler]()
        self.web_url = String("")
        self.web_bytes = List[UInt8]()

    @staticmethod
    def new(var name: String) -> ComputeModuleSpec:
        return ComputeModuleSpec(name^)

    def config(var self, var config: ModuleConfig) -> ComputeModuleSpec:
        self.cfg = config^
        return self^

    def native(var self, h: NativeHandler) -> ComputeModuleSpec:
        self.native_handler = Optional[NativeHandler](h)
        return self^

    def web_wasm_url(var self, var url: String) -> ComputeModuleSpec:
        """Stored and ignored on native (Rust ignores it off wasm32 as well)."""
        self.web_url = url^
        return self^

    def web_wasm_bytes(var self, var bytes: List[UInt8]) -> ComputeModuleSpec:
        """Stored and ignored on native (Rust ignores it off wasm32 as well)."""
        self.web_bytes = bytes^
        return self^

    def check(self) -> Optional[ModuleError]:
        """Rust `ComputeModule::new` checks without building: name, then config, then the backend."""
        var err = _name_error(self.module_name)
        if err:
            return err^
        err = _config_error(self.cfg)
        if err:
            return err^
        if not self.native_handler:
            return Optional[ModuleError](ModuleError.unsupported())
        return Optional[ModuleError]()

    def build(var self) raises ModuleError -> ComputeModule:
        return ComputeModule.from_spec(self^)


struct ComputeModule(Movable):
    """Bytes-in/bytes-out compute module (Rust `ComputeModule`, native backend, sequential)."""

    var module_name: String
    var config: ModuleConfig
    var handler: Optional[NativeHandler]
    var disposed: Bool
    var has_worker: Bool
    var next_id: UInt64
    var queue: List[Job]
    var results: List[Settled]
    var module_waker: Optional[Waker]

    def __init__(
        out self,
        var name: String,
        var config: ModuleConfig,
        handler: Optional[NativeHandler],
    ):
        self.module_name = name^
        self.config = config^
        self.handler = handler
        self.disposed = False
        self.has_worker = False
        self.next_id = 1
        self.queue = List[Job]()
        self.results = List[Settled]()
        self.module_waker = Optional[Waker]()

    @staticmethod
    def from_spec(var spec: ComputeModuleSpec) raises ModuleError -> ComputeModule:
        """Rust `ComputeModule::new`: name, then config, then the backend."""
        var err = spec.check()
        if err:
            raise err.value().copy()
        return ComputeModule(spec.module_name.copy(), spec.cfg.copy(), spec.native_handler.copy())

    def __deinit__(deinit self):
        """Drop: `terminate`, failing pending calls with `Disposed` and waking each once."""
        self.terminate()

    def name(self) -> String:
        return self.module_name.copy()

    def set_waker(mut self, w: Waker):
        """Module-wide waker, fired on every settle. Ignored once disposed."""
        if not self.disposed:
            self.module_waker = Optional[Waker](w)

    def status(self) -> ModuleStatus:
        if self.disposed:
            return ModuleStatus(STATUS_DISPOSED)
        if len(self.queue) > 0:
            return ModuleStatus(STATUS_BUSY)
        if self.has_worker:
            return ModuleStatus(STATUS_READY)
        return ModuleStatus(STATUS_IDLE)

    def pending_count(self) -> Int:
        return len(self.queue)

    def _queued_excluding_active(self) -> Int:
        """Rust's queue length: the oldest queued job is the active one."""
        var n = len(self.queue)
        if n == 0:
            return 0
        return n - 1

    def try_call(
        mut self,
        var input: List[UInt8],
        var wake: Optional[Waker],
        now_ms: UInt64,
    ) -> CallOutcome:
        """Admits `input`. A rejection returns its error and does not fire `wake`."""
        if self.disposed:
            return CallOutcome(False, ReplyId(0), Optional[ModuleError](ModuleError.disposed()))
        if len(input) > self.config.max_input_bytes:
            var e = ModuleError.input_too_large(len(input), self.config.max_input_bytes)
            return CallOutcome(False, ReplyId(0), Optional[ModuleError](e^))
        if self._queued_excluding_active() >= self.config.max_queued:
            var e = ModuleError.queue_full(self.config.max_queued)
            return CallOutcome(False, ReplyId(0), Optional[ModuleError](e^))
        var id = self.next_id
        self.next_id += 1
        self.queue.append(Job(id, input^, now_ms, wake^))
        self.has_worker = True
        return CallOutcome(True, ReplyId(id), Optional[ModuleError]())

    def call(
        mut self,
        var input: List[UInt8],
        var wake: Optional[Waker],
        now_ms: UInt64,
    ) raises ModuleError -> ReplyId:
        """Admits `input`, raising the rejection as a `ModuleError`."""
        var outcome = self.try_call(input^, wake^, now_ms)
        if not outcome.ok:
            raise outcome.error.value().copy()
        return outcome.id

    def _settle(
        mut self,
        id: UInt64,
        wake: Optional[Waker],
        forgotten: Bool,
        var result: CallResult,
    ):
        """Stores the result and fires the call's wake and the module waker once. A forgotten reply
        keeps nothing and wakes nothing."""
        if forgotten:
            return
        self.results.append(Settled(id, result^))
        if wake:
            wake.value().fire()
        if self.module_waker:
            self.module_waker.value().fire()

    def pump(mut self, now_ms: UInt64):
        """Runs every queued job in order on the caller's thread, and settles each one once."""
        var timeout = UInt64(self.config.request_deadline_ms)
        while len(self.queue) > 0:
            var job = self.queue.pop(0)
            var deadline = job.submitted_ms + timeout
            var result: CallResult
            if deadline <= now_ms:
                result = CallResult.failure(ModuleError.request_timed_out())
            else:
                result = self._run(job.input)
            self._settle(job.id, job.wake, job.forgotten, result^)

    def _run(self, input: List[UInt8]) -> CallResult:
        var h = self.handler.value()
        var max_out = self.config.max_output_bytes
        try:
            var outcome = h(input.copy())
            if not outcome.ok:
                return CallResult.failure(ModuleError.guest_failed())
            var n = len(outcome.bytes)
            if n > max_out:
                return CallResult.failure(ModuleError.output_too_large(n, max_out))
            return CallResult.success(outcome.bytes.copy())
        except:
            return CallResult.failure(ModuleError.worker_crashed())

    def is_pending(self, id: ReplyId) -> Bool:
        for i in range(len(self.queue)):
            if self.queue[i].id == id.id:
                return True
        return False

    def take(mut self, id: ReplyId) -> Optional[CallResult]:
        """Removes and returns the settled result of `id`, if it has settled and not been taken."""
        for i in range(len(self.results)):
            if self.results[i].id == id.id:
                var s = self.results.pop(i)
                return Optional[CallResult](s.result.copy())
        return Optional[CallResult]()

    def forget(mut self, id: ReplyId):
        """Drop of a Reply: no wake, and the result is dropped. The job still runs in order."""
        for i in range(len(self.results)):
            if self.results[i].id == id.id:
                _ = self.results.pop(i)
                return
        for i in range(len(self.queue)):
            if self.queue[i].id == id.id:
                self.queue[i].forgotten = True
                return

    def terminate(mut self):
        """Idempotent. Settles every pending call as `Disposed`, waking each once, then clears the waker."""
        if self.disposed:
            return
        self.disposed = True
        while len(self.queue) > 0:
            var job = self.queue.pop(0)
            self._settle(
                job.id,
                job.wake,
                job.forgotten,
                CallResult.failure(ModuleError.disposed()),
            )
        self.module_waker = Optional[Waker]()
