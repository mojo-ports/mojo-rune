# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as src/main.rs, through rune.split.error and rune.split.loader."""
from rune.split.error import SplitError
from rune.split.loader import (
    EFFECT_START_FETCH,
    EFFECT_WAKE_AT,
    ChunkState,
    SplitEffect,
    SplitLoader,
    is_valid_build_id,
    validate_chunk_build_id,
)
from rune_core.lazy.mod import Waker
from rune_core.machine import Attempt, Effects


comptime MAIN: String = "0123456789abcdef"
comptime BAD: String = "fedcba9876543210"


def _b(v: Bool) -> String:
    return "true" if v else "false"


def main():
    var cases = List[SplitError]()
    cases.append(SplitError.fetch(0))
    cases.append(SplitError.fetch(404))
    cases.append(SplitError.fetch(500))
    cases.append(SplitError.compile())
    cases.append(SplitError.stale("build-1", "build-2"))
    cases.append(SplitError.stale("", "x"))
    cases.append(SplitError.timeout())
    for c in cases:
        var d = c.debug_text()
        print("display " + d + " = " + String(c))
        print("debug " + d)
        print("retryable " + d + " = " + _b(c.is_retryable()))
    print("eq stale same = " + _b(SplitError.stale("a", "b") == SplitError.stale("a", "b")))
    print("eq stale diff = " + _b(SplitError.stale("a", "b") == SplitError.stale("a", "c")))
    print("eq fetch diff = " + _b(SplitError.fetch(1) == SplitError.fetch(2)))
    print("eq compile diff = " + _b(SplitError.compile() == SplitError.timeout()))
    print("error source = " + String(SplitError.timeout()))
    _trace_loader()


def _state_text(s: ChunkState) -> String:
    if s.is_unloaded():
        return "unloaded"
    if s.is_loaded():
        return "loaded"
    return "loading attempt=" + String(s.attempt.value) + " waiters=" + String(s.waiters)


def _deadline_text(d: Optional[Float64]) -> String:
    if d:
        return "Some(" + String(Int(d.value())) + ")"
    return "None"


def _emit(var effects: Effects[SplitEffect]):
    for i in range(len(effects.items)):
        var e = effects.items[i].copy()
        if e.kind == EFFECT_START_FETCH:
            print("start " + e.chunk + " attempt=" + String(e.attempt.value) + " deadline=" + String(Int(e.deadline_at)))
        elif e.kind == EFFECT_WAKE_AT:
            print("wake " + e.chunk + " attempt=" + String(e.attempt.value) + " at=" + String(Int(e.deadline_at)))
        else:
            var head = "resolve caller=" + String(e.caller.value) + " chunk=" + e.chunk
            if e.result:
                print(head + " err " + e.result.value().debug_text())
            else:
                print(head + " ok")


def _trace_loader():
    var l = SplitLoader(MAIN)
    print("deadline " + String(Int(l.get_deadline())))
    print("valid main " + _b(is_valid_build_id(MAIN)))
    print("valid upper " + _b(is_valid_build_id("0123456789ABCDEF")))
    print("valid short " + _b(is_valid_build_id("0123")))
    print("state alpha " + _state_text(l.state("alpha")))

    var c1 = l.next_caller()
    _emit(l.request(c1, "alpha", 10.0))
    var c2 = l.next_caller()
    _emit(l.request(c2, "alpha", 11.0))
    print("state alpha " + _state_text(l.state("alpha")))
    _emit(l.complete("alpha", Attempt(1), MAIN))
    print("state alpha " + _state_text(l.state("alpha")))
    print("is_loaded alpha " + _b(l.is_loaded("alpha")))

    var c3 = l.next_caller()
    _emit(l.request(c3, "beta", 20.0))
    _emit(l.fail("beta", Attempt(2), SplitError.fetch(404)))
    print("state beta " + _state_text(l.state("beta")))

    var c4 = l.next_caller()
    _emit(l.request(c4, "beta", 30.0))
    print("next_deadline " + _deadline_text(l.next_deadline()))
    _emit(l.tick(44.0))
    _emit(l.tick(45.0))

    _emit(l.prefetch("gamma", 50.0))
    print("in_flight " + String(l.in_flight_count()))
    _emit(l.complete("gamma", Attempt(4), BAD))
    print("stale " + _b(l.stale_build()))

    var w = Waker()
    l.set_stale_build_waker(w)
    print("waker fires " + String(w.fires()))

    var c5 = l.next_caller()
    _emit(l.request(c5, "delta", 60.0))
    _emit(l.complete("delta", Attempt(5), "0123"))
    print("waker fires " + String(w.fires()))

    var expected = List[Optional[String]]()
    var found = List[Optional[String]]()
    expected.append(Optional[String](MAIN))
    found.append(Optional[String](MAIN))
    expected.append(Optional[String](MAIN))
    found.append(Optional[String](BAD))
    expected.append(Optional[String]())
    found.append(Optional[String](MAIN))
    expected.append(Optional[String]())
    found.append(Optional[String]("bad"))
    for i in range(len(expected)):
        var r = validate_chunk_build_id(expected[i].copy(), found[i].copy())
        if r.ok:
            print("validate ok " + r.build_id)
        else:
            print("validate err " + r.error.value().debug_text())

    print("loaded_count " + String(l.loaded_count()))
    print("in_flight " + String(l.in_flight_count()))
    print("next_deadline " + _deadline_text(l.next_deadline()))
    print("state gamma " + _state_text(l.state("gamma")))
    print("state delta " + _state_text(l.state("delta")))
