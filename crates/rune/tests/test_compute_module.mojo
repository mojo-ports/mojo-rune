# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/compute_module_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 10 portable compute_module tests (of 13). Clock values are virtual ms; a Rust blocking gate becomes
"call, assert pending, then pump". Error kinds are read through `check` and `try_call`, which return the
error instead of raising it.

Not ported (no thread in Mojo 1.3; sequential by decision D3):
- runs_off_thread_reports_true_on_native: there is no thread to report.
- blocked_request_timeout_retires_worker_and_runs_queued_on_fresh_worker: a wedged handler needs a
  concurrent worker, and worker retirement does not exist.
- retired_worker_skips_queue_and_deadline_schedule_failure_settles_reply: it tests worker internals.
"""
from std.os import abort
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.lazy.mod import Waker
from rune.compute_module import (
    CallResult,
    ComputeModule,
    ComputeModuleSpec,
    HandlerOutcome,
    ModuleConfig,
    ModuleError,
    ModuleExports,
    ModuleStatus,
    ReplyId,
    WireError,
)
from rune.platform.web_math.wasm_worker import (
    WASM_ERR_DISPOSED,
    WASM_ERR_GUEST_FAILED,
    WASM_ERR_INPUT_TOO_LARGE,
    WASM_ERR_INVALID_CONFIG,
    WASM_ERR_OUTPUT_TOO_LARGE,
    WASM_ERR_QUEUE_FULL,
    WASM_ERR_REQUEST_TIMED_OUT,
    WASM_ERR_UNSUPPORTED,
    WASM_ERR_WORKER_CRASHED,
    STATUS_BUSY,
    STATUS_DISPOSED,
    STATUS_IDLE,
    STATUS_READY,
)


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _text(b: List[UInt8]) -> String:
    var out = String("")
    for x in b:
        out += chr(Int(x))
    return out


def _repeat(ch: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += ch
    return out


def echo_reversed(input: List[UInt8]) raises -> HandlerOutcome:
    var out = List[UInt8]()
    var i = len(input)
    while i > 0:
        i -= 1
        out.append(input[i])
    return HandlerOutcome.success(out^)


def echo(input: List[UInt8]) raises -> HandlerOutcome:
    return HandlerOutcome.success(input.copy())


def fail_or_big_or_panic(input: List[UInt8]) raises -> HandlerOutcome:
    var s = _text(input)
    if s == "fail":
        return HandlerOutcome.failure(_bytes("guest error"))
    if s == "big":
        var big = List[UInt8]()
        for _ in range(9):
            big.append(1)
        return HandlerOutcome.success(big^)
    if s == "panic":
        raise Error("intentional test panic")
    return HandlerOutcome.success(input.copy())


def _build(var spec: ComputeModuleSpec) -> ComputeModule:
    """Builds a spec that the test knows is valid. A failure aborts the test run."""
    try:
        return spec^.build()
    except:
        abort("expected a valid compute module spec")


def _kind_of(var spec: ComputeModuleSpec) -> Int:
    """Kind of the spec's check error, or -1 when the spec is valid."""
    var err = spec.check()
    if err:
        return err.value().kind
    return -1


def _settled(mut module: ComputeModule, id: ReplyId) raises -> CallResult:
    var r = module.take(id)
    assert_true(Bool(r))
    return r.value().copy()


def _run_one(mut module: ComputeModule, payload: String, now_ms: UInt64) raises -> CallResult:
    var w = Waker()
    var outcome = module.try_call(_bytes(payload), Optional[Waker](w), now_ms)
    assert_true(outcome.ok)
    module.pump(now_ms)
    assert_equal(w.fires(), 1)
    return _settled(module, outcome.id)


def _drop_module(var m: ComputeModule):
    """Consumes `m`, so its destructor (terminate) runs when this call returns."""
    pass


def test_spec_validation_rejects_bad_name_config_and_missing_backend() raises:
    var empty_msg = ComputeModuleSpec.new("").native(echo_reversed).check()
    assert_true(Bool(empty_msg))
    assert_equal(empty_msg.value().kind, WASM_ERR_INVALID_CONFIG)
    assert_equal(empty_msg.value().msg, "module name must be non-empty, <= 128 bytes, and contain no NUL")

    assert_equal(_kind_of(ComputeModuleSpec.new("bad\x00name").native(echo_reversed)), WASM_ERR_INVALID_CONFIG)
    assert_equal(
        _kind_of(ComputeModuleSpec.new(_repeat("a", 129)).native(echo_reversed)), WASM_ERR_INVALID_CONFIG
    )
    assert_equal(_kind_of(ComputeModuleSpec.new(_repeat("a", 128)).native(echo_reversed)), -1)

    var bad_configs = List[ModuleConfig]()
    bad_configs.append(ModuleConfig.default().with_max_input_bytes(0))
    bad_configs.append(ModuleConfig.default().with_max_output_bytes(0))
    bad_configs.append(ModuleConfig.default().with_max_queued(0))
    bad_configs.append(ModuleConfig.default().with_request_deadline_ms(0))
    for i in range(len(bad_configs)):
        var spec = ComputeModuleSpec.new("cfg-bad").config(bad_configs[i].copy()).native(echo_reversed)
        assert_equal(_kind_of(spec^), WASM_ERR_INVALID_CONFIG)

    assert_equal(_kind_of(ComputeModuleSpec.new("no-backend")), WASM_ERR_UNSUPPORTED)
    assert_equal(_kind_of(ComputeModuleSpec.new("web-only").web_wasm_url("/mod.wasm")), WASM_ERR_UNSUPPORTED)

    # Dual-target specs build on native and ignore the web source.
    var mod_url = _build(ComputeModuleSpec.new("dual-url").native(echo_reversed).web_wasm_url("/mod.wasm"))
    assert_equal(mod_url.name(), "dual-url")

    var mod_bytes = _build(
        ComputeModuleSpec.new("dual-bytes")
        .native(echo_reversed)
        .web_wasm_bytes(_bytes("\x00asm\x01\x00\x00\x00"))
    )
    assert_true(mod_bytes.status().tag == STATUS_IDLE)


def test_lazy_spawn_round_trip_and_wakers() raises:
    var module = _build(
        ComputeModuleSpec.new("echo-mod")
        .config(ModuleConfig.default().with_max_input_bytes(8).with_request_deadline_ms(5_000))
        .native(echo_reversed)
    )
    assert_equal(module.name(), "echo-mod")
    assert_true(module.status().tag == STATUS_IDLE)
    assert_equal(module.pending_count(), 0)

    # Oversized input is rejected at admission without spawning or waking.
    var bad_waker = Waker()
    var rejected = module.try_call(_bytes("123456789"), Optional[Waker](bad_waker), 0)
    assert_false(rejected.ok)
    assert_equal(rejected.error.value().kind, WASM_ERR_INPUT_TOO_LARGE)
    assert_equal(rejected.error.value().a, 9)
    assert_equal(rejected.error.value().b, 8)
    assert_equal(bad_waker.fires(), 0)
    assert_true(module.status().tag == STATUS_IDLE)

    var waker = Waker()
    var admitted = module.try_call(_bytes("hello"), Optional[Waker](waker), 0)
    assert_true(admitted.ok)
    var id = admitted.id
    assert_true(module.is_pending(id))
    assert_true(module.status().tag == STATUS_BUSY)
    assert_equal(module.pending_count(), 1)
    assert_equal(waker.fires(), 0)
    assert_false(Bool(module.take(id)))

    module.pump(0)
    assert_equal(waker.fires(), 1)
    assert_false(module.is_pending(id))
    var reply = _settled(module, id)
    assert_true(reply.ok)
    assert_equal(_text(reply.bytes), "olleh")
    assert_false(Bool(module.take(id)))
    assert_equal(module.pending_count(), 0)
    assert_true(module.status().tag == STATUS_READY)

    # The module-wide waker fires when no per-call waker is passed.
    var mod_waker = Waker()
    module.set_waker(mod_waker)
    var id2 = module.try_call(_bytes("ab"), Optional[Waker](), 0).id
    module.pump(0)
    assert_equal(mod_waker.fires(), 1)
    assert_equal(_text(_settled(module, id2).bytes), "ba")


def test_concurrent_calls_preserve_request_reply_pairing() raises:
    var module = _build(
        ComputeModuleSpec.new("conc-mod")
        .config(ModuleConfig.default().with_request_deadline_ms(5_000))
        .native(echo_reversed)
    )
    # 8 callers times 4 sequences, all admitted before the single pump.
    var ids = List[ReplyId]()
    var wakers = List[Waker]()
    var expected = List[List[UInt8]]()
    for tid in range(8):
        for seq in range(4):
            var payload = List[UInt8]()
            payload.append(UInt8(tid))
            payload.append(UInt8(seq))
            payload.append(UInt8(tid ^ seq))
            payload.append(0xAA)
            var rev = List[UInt8]()
            rev.append(0xAA)
            rev.append(UInt8(tid ^ seq))
            rev.append(UInt8(seq))
            rev.append(UInt8(tid))
            var w = Waker()
            var outcome = module.try_call(payload^, Optional[Waker](w), 0)
            assert_true(outcome.ok)
            ids.append(outcome.id)
            wakers.append(w)
            expected.append(rev^)
    module.pump(0)
    for i in range(len(ids)):
        assert_equal(wakers[i].fires(), 1)
        var r = _settled(module, ids[i])
        assert_true(r.ok)
        assert_true(r.bytes == expected[i])
    assert_equal(module.pending_count(), 0)
    assert_true(module.status().tag == STATUS_READY)


def test_error_propagation_caps_panic_and_recovery() raises:
    var module = _build(
        ComputeModuleSpec.new("err-mod")
        .config(ModuleConfig.default().with_max_output_bytes(8).with_request_deadline_ms(5_000))
        .native(fail_or_big_or_panic)
    )
    var failed = _run_one(module, "fail", 0)
    assert_false(failed.ok)
    assert_equal(failed.error.value().kind, WASM_ERR_GUEST_FAILED)

    var big = _run_one(module, "big", 0)
    assert_false(big.ok)
    assert_equal(big.error.value().kind, WASM_ERR_OUTPUT_TOO_LARGE)
    assert_equal(big.error.value().a, 9)
    assert_equal(big.error.value().b, 8)

    var panicked = _run_one(module, "panic", 0)
    assert_false(panicked.ok)
    assert_equal(panicked.error.value().kind, WASM_ERR_WORKER_CRASHED)

    var ok = _run_one(module, "ok", 0)
    assert_true(ok.ok)
    assert_equal(_text(ok.bytes), "ok")
    assert_true(module.status().tag == STATUS_READY)


def test_queue_full_rejects_without_waking() raises:
    var module = _build(
        ComputeModuleSpec.new("queue-mod")
        .config(ModuleConfig.default().with_max_queued(2).with_request_deadline_ms(5_000))
        .native(echo)
    )
    var w1 = Waker()
    var w2 = Waker()
    var w3 = Waker()
    var r1 = module.try_call(_bytes("1"), Optional[Waker](w1), 0)
    var r2 = module.try_call(_bytes("2"), Optional[Waker](w2), 0)
    var r3 = module.try_call(_bytes("3"), Optional[Waker](w3), 0)
    assert_true(r1.ok and r2.ok and r3.ok)
    assert_equal(module.pending_count(), 3)

    var w4 = Waker()
    var rejected = module.try_call(_bytes("4"), Optional[Waker](w4), 0)
    assert_false(rejected.ok)
    assert_equal(rejected.error.value().kind, WASM_ERR_QUEUE_FULL)
    assert_equal(rejected.error.value().a, 2)
    assert_equal(w4.fires(), 0)

    module.pump(0)
    assert_equal(w1.fires(), 1)
    assert_equal(w2.fires(), 1)
    assert_equal(w3.fires(), 1)
    assert_equal(_text(_settled(module, r1.id).bytes), "1")
    assert_equal(_text(_settled(module, r2.id).bytes), "2")
    assert_equal(_text(_settled(module, r3.id).bytes), "3")


def test_request_timeout_delivers_once_and_drops_late_result() raises:
    var module = _build(
        ComputeModuleSpec.new("timeout-mod")
        .config(ModuleConfig.default().with_request_deadline_ms(120))
        .native(echo)
    )
    var w1 = Waker()
    var r1 = module.try_call(_bytes("slow"), Optional[Waker](w1), 0)
    # Pumped at 200 ms, past the 120 ms deadline: the call settles as a timeout and its handler is not run.
    module.pump(200)
    assert_equal(w1.fires(), 1)
    var timed = _settled(module, r1.id)
    assert_false(timed.ok)
    assert_equal(timed.error.value().kind, WASM_ERR_REQUEST_TIMED_OUT)
    assert_equal(module.pending_count(), 0)
    assert_true(module.status().tag == STATUS_READY)

    # A later pump does not wake the settled call again.
    module.pump(500)
    assert_equal(w1.fires(), 1)

    # A fast call afterwards succeeds.
    var w2 = Waker()
    var r2 = module.try_call(_bytes("fast"), Optional[Waker](w2), 500)
    module.pump(500)
    assert_equal(w2.fires(), 1)
    assert_equal(_text(_settled(module, r2.id).bytes), "fast")
    assert_equal(w1.fires(), 1)


def test_overdue_completion_before_late_timer_settles_as_timeout() raises:
    var module = _build(
        ComputeModuleSpec.new("overdue-mod")
        .config(ModuleConfig.default().with_request_deadline_ms(60_000))
        .native(echo)
    )
    var w1 = Waker()
    var r1 = module.try_call(_bytes("slow"), Optional[Waker](w1), 0)
    # Pumped exactly at the deadline, before the job runs: it settles as a timeout.
    module.pump(60_000)
    assert_equal(w1.fires(), 1)
    var timed = _settled(module, r1.id)
    assert_false(timed.ok)
    assert_equal(timed.error.value().kind, WASM_ERR_REQUEST_TIMED_OUT)
    assert_equal(module.pending_count(), 0)
    assert_true(module.status().tag == STATUS_READY)

    var w2 = Waker()
    var r2 = module.try_call(_bytes("fast"), Optional[Waker](w2), 60_000)
    module.pump(60_000)
    assert_equal(w2.fires(), 1)
    assert_equal(_text(_settled(module, r2.id).bytes), "fast")
    assert_equal(w1.fires(), 1)


def test_terminate_and_drop_fail_pending_and_release_handler() raises:
    var module = _build(
        ComputeModuleSpec.new("term-mod")
        .config(ModuleConfig.default().with_request_deadline_ms(5_000))
        .native(echo)
    )
    var w1 = Waker()
    var w2 = Waker()
    var w3 = Waker()
    var r1 = module.try_call(_bytes("1"), Optional[Waker](w1), 0)
    var r2 = module.try_call(_bytes("2"), Optional[Waker](w2), 0)
    var r3 = module.try_call(_bytes("3"), Optional[Waker](w3), 0)

    module.terminate()
    assert_true(module.status().tag == STATUS_DISPOSED)
    assert_equal(module.pending_count(), 0)
    assert_equal(_settled(module, r1.id).error.value().kind, WASM_ERR_DISPOSED)
    assert_equal(_settled(module, r2.id).error.value().kind, WASM_ERR_DISPOSED)
    assert_equal(_settled(module, r3.id).error.value().kind, WASM_ERR_DISPOSED)
    assert_equal(w1.fires(), 1)
    assert_equal(w2.fires(), 1)
    assert_equal(w3.fires(), 1)

    # Idempotent second terminate, and a disposed admission rejection without a wake.
    module.terminate()
    assert_equal(w1.fires(), 1)

    var w4 = Waker()
    var rejected = module.try_call(_bytes("4"), Optional[Waker](w4), 0)
    assert_false(rejected.ok)
    assert_equal(rejected.error.value().kind, WASM_ERR_DISPOSED)
    assert_equal(w4.fires(), 0)

    # set_waker on a disposed module is ignored, so the module waker never fires.
    var late = Waker()
    module.set_waker(late)
    var none_id = module.try_call(_bytes("5"), Optional[Waker](), 0)
    assert_false(none_id.ok)
    assert_equal(late.fires(), 0)

    # Dropping a module that still has a pending call fails that call and wakes it once.
    var m2 = _build(
        ComputeModuleSpec.new("drop-mod")
        .config(ModuleConfig.default().with_request_deadline_ms(5_000))
        .native(echo)
    )
    var wd = Waker()
    var pending = m2.try_call(_bytes("x"), Optional[Waker](wd), 0)
    assert_true(pending.ok)
    _drop_module(m2^)
    assert_equal(wd.fires(), 1)


def test_dropped_reply_does_not_wake_or_stall_worker() raises:
    var module = _build(
        ComputeModuleSpec.new("cancel-mod")
        .config(ModuleConfig.default().with_request_deadline_ms(5_000))
        .native(echo)
    )
    var w1 = Waker()
    var r1 = module.try_call(_bytes("first"), Optional[Waker](w1), 0)
    module.forget(r1.id)

    var w2 = Waker()
    var r2 = module.try_call(_bytes("second"), Optional[Waker](w2), 0)
    module.pump(0)
    assert_equal(w2.fires(), 1)
    assert_equal(_text(_settled(module, r2.id).bytes), "second")
    assert_equal(w1.fires(), 0)
    assert_equal(module.pending_count(), 0)


def test_root_and_task_reexports_share_identical_types() raises:
    # Import check: the names re-exported from the shared wasm_worker types are the same types here.
    var cfg: ModuleConfig = ModuleConfig.default()
    assert_equal(cfg.max_input_bytes, 64 * 1024)
    var err: ModuleError = ModuleError.disposed()
    assert_equal(err.kind, WASM_ERR_DISPOSED)
    var status: ModuleStatus = ModuleStatus(STATUS_READY)
    assert_true(status.tag == STATUS_READY)
    var exports: ModuleExports = ModuleExports()
    assert_equal(exports.call, "run")
    var wire: WireError = WireError.bad_magic()
    assert_equal(wire.kind, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
