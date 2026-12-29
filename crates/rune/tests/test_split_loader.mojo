# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/tests.rs (11 loader, error and build-id tests)
# and crates/rune/src/split/sync_tests.rs (test 104). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 12 loader tests: 11 from split/tests.rs and sync test 104 (split_loader_marks_loaded_chunk...).

Dropped from the Rust versions: the `size_of` and `dyn Error::source` asserts (no such Mojo API), and the
`STALE_TEST_LOCK` guard. The stale latch is a per-loader value (`SplitLoader.stale`), so no global lock is needed.
Deadlines are Float64 seconds. Attempt tokens are built with `Attempt()` and a value write.
"""
from std.testing import assert_true, assert_false, TestSuite
from rune_core.machine import Attempt, Effects
from rune.split.error import SplitError
from rune.split.loader import (
    BuildIdCheck,
    CallerId,
    ChunkState,
    DEFAULT_SPLIT_DEADLINE,
    EFFECT_START_FETCH,
    SplitEffect,
    SplitLoader,
    is_valid_build_id,
    validate_chunk_build_id,
    BUILD_ID_LEN,
)


comptime MAIN_BUILD: String = "0123456789abcdef"
comptime OLD_BUILD: String = "fedcba9876543210"


def _some(s: String) -> Optional[String]:
    return Optional[String](s)


def _none_str() -> Optional[String]:
    return Optional[String]()


def _err(e: SplitError) -> Optional[SplitError]:
    return Optional[SplitError](e)


def _no_err() -> Optional[SplitError]:
    return Optional[SplitError]()


def _start_attempt(fx: Effects[SplitEffect]) raises -> Attempt:
    for i in range(len(fx.items)):
        if fx.items[i].kind == EFFECT_START_FETCH:
            return fx.items[i].attempt
    raise Error("expected StartFetch effect")


def _attempt(value: UInt32) -> Attempt:
    var a = Attempt()
    a.value = value
    return a


def _eq_result(a: Optional[SplitError], b: Optional[SplitError]) -> Bool:
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


def _eq_effect(a: SplitEffect, b: SplitEffect) -> Bool:
    return (
        a.kind == b.kind
        and a.chunk == b.chunk
        and a.attempt == b.attempt
        and a.deadline_at == b.deadline_at
        and a.caller == b.caller
        and _eq_result(a.result, b.result)
    )


def _assert_effects(fx: Effects[SplitEffect], expected: List[SplitEffect]) raises:
    if len(fx.items) != len(expected):
        raise Error("effect count: got " + String(len(fx.items)) + ", expected " + String(len(expected)))
    for i in range(len(expected)):
        if not _eq_effect(fx.items[i], expected[i]):
            raise Error("effect " + String(i) + " differs from expected")


def _assert_no_effects(fx: Effects[SplitEffect]) raises:
    if len(fx.items) != 0:
        raise Error("expected no effects, got " + String(len(fx.items)))


def _assert_stale(c: BuildIdCheck, expected: SplitError) raises:
    assert_false(c.ok)
    assert_true(c.error and c.error.value() == expected)


def test_split_error_display_and_retryable() raises:
    var net = SplitError.fetch(0)
    var http = SplitError.fetch(503)
    var compile = SplitError.compile()
    var stale = SplitError.stale(MAIN_BUILD, OLD_BUILD)
    var timeout = SplitError.timeout()

    assert_true("network error" in String(net))
    assert_true("HTTP 503" in String(http))
    assert_true("compile" in String(compile))
    assert_true(MAIN_BUILD in String(stale))
    assert_true(OLD_BUILD in String(stale))
    assert_true("timed out" in String(timeout))

    assert_true(net.is_retryable())
    assert_true(http.is_retryable())
    assert_true(compile.is_retryable())
    assert_true(timeout.is_retryable())
    assert_false(stale.is_retryable())

    assert_true(stale == SplitError.stale(MAIN_BUILD, OLD_BUILD))


def test_build_id_validation_enforces_16_lowercase_hex_and_fails_closed() raises:
    assert_true(BUILD_ID_LEN == 16)
    assert_true(is_valid_build_id(MAIN_BUILD))
    assert_true(is_valid_build_id("deadbeefcafebabe"))
    assert_true(is_valid_build_id("0000000000000000"))

    var bads = List[String]()
    bads.append("")
    bads.append("bad")
    bads.append("not-hex")
    bads.append("1234")
    bads.append("0123456789ABCDEF")
    bads.append("0123456789abcde")
    bads.append("0123456789abcdef0")
    bads.append("0123456789abcdeg")
    bads.append("0123456789abcd f")

    for i in range(len(bads)):
        var bad = bads[i].copy()
        assert_false(is_valid_build_id(bad))
        _assert_stale(validate_chunk_build_id(_some(MAIN_BUILD), _some(bad)), SplitError.stale(MAIN_BUILD, bad))
        _assert_stale(validate_chunk_build_id(_none_str(), _some(bad)), SplitError.stale("", bad))

        # The pure loader also enforces 16-lowercase-hex and rejects matching malformed IDs.
        var malformed = SplitLoader(String(bad))
        var c = malformed.next_caller()
        var start = malformed.request(c, "editor", 0.0)
        var attempt = _start_attempt(start)
        var res = malformed.complete("editor", attempt, String(bad))
        var expected = List[SplitEffect]()
        expected.append(SplitEffect.resolve(c, "editor", _err(SplitError.stale(bad, bad))))
        _assert_effects(res, expected)
        assert_true(malformed.state("editor") == ChunkState.unloaded())

    _assert_stale(validate_chunk_build_id(_some(MAIN_BUILD), _none_str()), SplitError.stale(MAIN_BUILD, ""))
    _assert_stale(validate_chunk_build_id(_none_str(), _none_str()), SplitError.stale("", ""))
    _assert_stale(validate_chunk_build_id(_some("not-hex"), _some(MAIN_BUILD)), SplitError.stale("not-hex", MAIN_BUILD))
    _assert_stale(validate_chunk_build_id(_some(MAIN_BUILD), _some(OLD_BUILD)), SplitError.stale(MAIN_BUILD, OLD_BUILD))

    var ok1 = validate_chunk_build_id(_some(MAIN_BUILD), _some(MAIN_BUILD))
    assert_true(ok1.ok and ok1.build_id == MAIN_BUILD)
    var ok2 = validate_chunk_build_id(_none_str(), _some(MAIN_BUILD))
    assert_true(ok2.ok and ok2.build_id == MAIN_BUILD)


def test_loader_default_and_configurable_deadline() raises:
    assert_true(DEFAULT_SPLIT_DEADLINE == 15.0)

    var loader = SplitLoader(MAIN_BUILD)
    assert_true(loader.get_build_id() == MAIN_BUILD)
    assert_true(loader.get_deadline() == 15.0)
    assert_true(loader.state("editor") == ChunkState.unloaded())

    loader.set_deadline(4.0)
    assert_true(loader.get_deadline() == 4.0)

    var custom = SplitLoader(MAIN_BUILD).with_deadline(2.5)
    assert_true(custom.get_deadline() == 2.5)
    assert_true(custom.get_build_id() == MAIN_BUILD)


def test_loader_deduplicates_concurrent_callers_onto_single_fetch() raises:
    var loader = SplitLoader(MAIN_BUILD)
    var callers = List[CallerId]()
    for _ in range(5):
        callers.append(loader.next_caller())

    var first = loader.request(callers[0], "editor", 10.0)
    assert_true(len(first) == 2)
    var attempt = _start_attempt(first)
    var expected_first = List[SplitEffect]()
    expected_first.append(SplitEffect.start_fetch("editor", attempt, 25.0))
    expected_first.append(SplitEffect.wake_at("editor", attempt, 25.0))
    _assert_effects(first, expected_first)

    for idx in range(1, 5):
        var deduped = loader.request(callers[idx], "editor", 10.5 + Float64(idx - 1))
        _assert_no_effects(deduped)

    assert_true(loader.state("editor") == ChunkState.loading(attempt, 5))
    assert_true(loader.in_flight_count() == 1)
    assert_true(loader.loaded_count() == 0)
    assert_true(loader.next_deadline().value() == 25.0)

    var resolved = loader.complete("editor", attempt, MAIN_BUILD)
    var expected = List[SplitEffect]()
    for i in range(5):
        expected.append(SplitEffect.resolve(callers[i], "editor", _no_err()))
    _assert_effects(resolved, expected)
    assert_true(loader.state("editor") == ChunkState.loaded())
    assert_true(loader.is_loaded("editor"))
    assert_true(loader.in_flight_count() == 0)
    assert_true(loader.loaded_count() == 1)
    assert_false(loader.next_deadline())


def test_loader_already_loaded_is_o1_cache_hit() raises:
    var loader = SplitLoader(MAIN_BUILD)
    var c1 = loader.next_caller()
    var start = loader.request(c1, "charts", 0.0)
    var attempt = _start_attempt(start)
    var completed = loader.complete("charts", attempt, MAIN_BUILD)
    assert_true(len(completed) == 1)

    var c2 = loader.next_caller()
    var hit = loader.request(c2, "charts", 99.0)
    var expected = List[SplitEffect]()
    expected.append(SplitEffect.resolve(c2, "charts", _no_err()))
    _assert_effects(hit, expected)
    assert_true(loader.in_flight_count() == 0)


def test_loader_deadline_expiry_times_out_and_resets_for_retry() raises:
    var loader = SplitLoader(MAIN_BUILD).with_deadline(5.0)
    var c1 = loader.next_caller()
    var c2 = loader.next_caller()

    var start = loader.request(c1, "charts", 10.0)
    var attempt1 = _start_attempt(start)
    _assert_no_effects(loader.request(c2, "charts", 12.0))

    _assert_no_effects(loader.tick(14.999))
    assert_true(loader.state("charts") == ChunkState.loading(attempt1, 2))

    var timed_out = loader.tick(15.0)
    var expected = List[SplitEffect]()
    expected.append(SplitEffect.resolve(c1, "charts", _err(SplitError.timeout())))
    expected.append(SplitEffect.resolve(c2, "charts", _err(SplitError.timeout())))
    _assert_effects(timed_out, expected)
    assert_true(loader.state("charts") == ChunkState.unloaded())

    # Late completion for the timed-out attempt must be ignored.
    _assert_no_effects(loader.complete("charts", attempt1, MAIN_BUILD))
    assert_true(loader.state("charts") == ChunkState.unloaded())

    # A subsequent call retries with a fresh attempt token and succeeds.
    var c3 = loader.next_caller()
    var retry = loader.request(c3, "charts", 20.0)
    var attempt2 = _start_attempt(retry)
    assert_true(attempt1 != attempt2)
    var ok = loader.complete("charts", attempt2, MAIN_BUILD)
    var expected_ok = List[SplitEffect]()
    expected_ok.append(SplitEffect.resolve(c3, "charts", _no_err()))
    _assert_effects(ok, expected_ok)
    assert_true(loader.is_loaded("charts"))


def test_loader_build_id_mismatch_returns_stale_and_resets() raises:
    var loader = SplitLoader(MAIN_BUILD)
    var c1 = loader.next_caller()
    var c2 = loader.next_caller()

    var start = loader.request(c1, "settings", 1.0)
    var attempt = _start_attempt(start)
    _assert_no_effects(loader.request(c2, "settings", 1.5))

    var stale = loader.complete("settings", attempt, OLD_BUILD)
    var expected_err = SplitError.stale(MAIN_BUILD, OLD_BUILD)
    var expected = List[SplitEffect]()
    expected.append(SplitEffect.resolve(c1, "settings", _err(expected_err)))
    expected.append(SplitEffect.resolve(c2, "settings", _err(expected_err)))
    _assert_effects(stale, expected)
    assert_true(loader.state("settings") == ChunkState.unloaded())
    assert_true(loader.stale_build())

    var c3 = loader.next_caller()
    var retry = loader.request(c3, "settings", 2.0)
    var attempt2 = _start_attempt(retry)
    var ok = loader.complete("settings", attempt2, MAIN_BUILD)
    var expected_ok = List[SplitEffect]()
    expected_ok.append(SplitEffect.resolve(c3, "settings", _no_err()))
    _assert_effects(ok, expected_ok)
    assert_true(loader.is_loaded("settings"))


def test_loader_retries_after_transient_fetch_and_compile_failures() raises:
    var loader = SplitLoader(MAIN_BUILD)

    var errs = List[SplitError]()
    errs.append(SplitError.fetch(502))
    errs.append(SplitError.compile())
    for i in range(len(errs)):
        var err = errs[i].copy()
        var caller = loader.next_caller()
        var start = loader.request(caller, "pdf", 0.0)
        var attempt = _start_attempt(start)
        var failed = loader.fail("pdf", attempt, err.copy())
        var expected = List[SplitEffect]()
        expected.append(SplitEffect.resolve(caller, "pdf", _err(err)))
        _assert_effects(failed, expected)
        assert_true(loader.state("pdf") == ChunkState.unloaded())

    var caller = loader.next_caller()
    var start = loader.request(caller, "pdf", 5.0)
    var attempt = _start_attempt(start)
    var ok = loader.complete("pdf", attempt, MAIN_BUILD)
    var expected_ok = List[SplitEffect]()
    expected_ok.append(SplitEffect.resolve(caller, "pdf", _no_err()))
    _assert_effects(ok, expected_ok)
    assert_true(loader.is_loaded("pdf"))


def test_loader_ignores_stale_attempt_tokens_and_orders_simultaneous_timeouts() raises:
    var loader = SplitLoader(MAIN_BUILD).with_deadline(3.0)
    var c_beta = loader.next_caller()
    var c_alpha = loader.next_caller()

    var s_beta = loader.request(c_beta, "beta", 2.0)
    var a_beta = _start_attempt(s_beta)
    var s_alpha = loader.request(c_alpha, "alpha", 2.0)
    assert_true(len(s_alpha) == 2)

    # A wrong attempt token must not disturb an in-flight chunk.
    var bogus = _attempt(999)
    _assert_no_effects(loader.fail("beta", bogus, SplitError.compile()))
    _assert_no_effects(loader.complete("beta", bogus, MAIN_BUILD))
    assert_true(loader.state("beta") == ChunkState.loading(a_beta, 1))

    # Simultaneous expiry resolves in deterministic alphabetical chunk order.
    var expired = loader.tick(5.0)
    var expected = List[SplitEffect]()
    expected.append(SplitEffect.resolve(c_alpha, "alpha", _err(SplitError.timeout())))
    expected.append(SplitEffect.resolve(c_beta, "beta", _err(SplitError.timeout())))
    _assert_effects(expired, expected)


def test_loader_prefetch_coalesces_foreground_requests_and_skips_empty_or_active_chunks() raises:
    var loader = SplitLoader(MAIN_BUILD).with_deadline(10.0)

    # An empty chunk name is a strict O(1) no-op.
    _assert_no_effects(loader.prefetch("", 1.0))
    assert_true(loader.in_flight_count() == 0)

    # The first prefetch starts one fenced fetch with zero waiters.
    var fx1 = loader.prefetch("inspector", 1.0)
    var attempt = _start_attempt(fx1)
    var expected_fx1 = List[SplitEffect]()
    expected_fx1.append(SplitEffect.start_fetch("inspector", attempt, 11.0))
    expected_fx1.append(SplitEffect.wake_at("inspector", attempt, 11.0))
    _assert_effects(fx1, expected_fx1)
    assert_true(loader.state("inspector") == ChunkState.loading(attempt, 0))

    # A duplicate prefetch while loading is a strict O(1) no-op.
    _assert_no_effects(loader.prefetch("inspector", 2.0))
    assert_true(loader.in_flight_count() == 1)

    # A foreground request coalesces onto the in-flight prefetch without starting a fetch.
    var c1 = loader.next_caller()
    _assert_no_effects(loader.request(c1, "inspector", 2.5))
    assert_true(loader.state("inspector") == ChunkState.loading(attempt, 1))

    # Completing the prefetched attempt resolves the coalesced caller and caches Loaded.
    var done = loader.complete("inspector", attempt, MAIN_BUILD)
    var expected_done = List[SplitEffect]()
    expected_done.append(SplitEffect.resolve(c1, "inspector", _no_err()))
    _assert_effects(done, expected_done)
    assert_true(loader.is_loaded("inspector"))

    # Prefetching an already-loaded chunk is a strict O(1) no-op.
    _assert_no_effects(loader.prefetch("inspector", 3.0))


def test_loader_prefetch_without_waiters_caches_on_success_and_resets_cleanly_on_failure_or_timeout() raises:
    var loader = SplitLoader(MAIN_BUILD).with_deadline(5.0)

    # A background prefetch completes before any foreground caller asks, so a later request is a cache hit.
    var fx_ok = loader.prefetch("charts", 0.0)
    var a_ok = _start_attempt(fx_ok)
    _assert_no_effects(loader.complete("charts", a_ok, MAIN_BUILD))
    assert_true(loader.is_loaded("charts"))
    var c1 = loader.next_caller()
    var hit = loader.request(c1, "charts", 1.0)
    var expected_hit = List[SplitEffect]()
    expected_hit.append(SplitEffect.resolve(c1, "charts", _no_err()))
    _assert_effects(hit, expected_hit)

    # A failed prefetch emits no Resolve effects and resets to Unloaded, so a later request retries.
    var fx_fail = loader.prefetch("settings", 2.0)
    var a_fail = _start_attempt(fx_fail)
    _assert_no_effects(loader.fail("settings", a_fail, SplitError.fetch(503)))
    assert_true(loader.state("settings") == ChunkState.unloaded())

    # A timed-out prefetch also emits no Resolve effects and resets to Unloaded.
    var fx_timeout = loader.prefetch("settings", 3.0)
    _ = _start_attempt(fx_timeout)
    _assert_no_effects(loader.tick(8.0))
    assert_true(loader.state("settings") == ChunkState.unloaded())


def test_split_loader_marks_loaded_chunk_for_fast_path_without_new_caller() raises:
    var loader = SplitLoader(MAIN_BUILD)
    assert_false(loader.is_loaded("chart"))
    var first = loader.next_caller()
    assert_true(first == CallerId(1))
    var attempt = _start_attempt(loader.request(first, "chart", 1.0))
    var resolved = loader.complete("chart", attempt, MAIN_BUILD)
    assert_true(len(resolved) == 1)
    assert_true(loader.is_loaded("chart"))
    assert_true(loader.state("chart") == ChunkState.loaded())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
