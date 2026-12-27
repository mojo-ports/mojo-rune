# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/machine/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.machine import Attempt, Seq, Effects


def test_a_drained_effect_list_is_empty() raises:
    var effects = Effects[Int].two(1, 2)
    effects.push(3)
    assert_equal(len(effects), 3)
    var d = effects.drain()
    assert_equal(len(d), 3)
    assert_equal(d[0], 1)
    assert_equal(d[2], 3)
    assert_true(effects.is_empty())
    effects.push(4)
    assert_true(not effects.is_empty())


def test_seq_issues_fresh_attempts() raises:
    var seq = Seq()
    var a = seq.next()
    var b = seq.next()
    assert_true(a != b)
    assert_true(a < b)
    assert_true(seq.current() == b)
    assert_true(Attempt() < a)


# The upstream doc example, as a state machine driven through Effects.
union State(Copyable):
    case Idle()
    case Waiting(Attempt, Float64)
    case Open()


union Event(Copyable):
    case Enter(Float64)
    case Leave()
    case Due(Attempt, Float64)


def step(mut seq: Seq, mut state: State, event: Event) -> Effects[Float64]:
    match state:
        case State.Idle():
            match event:
                case Event.Enter(now):
                    var attempt = seq.next()
                    var due = now + 0.4
                    state = State.Waiting(attempt, due)
                    return Effects[Float64].one(due)
                case Event.Leave():
                    state = State.Idle()
                    return Effects[Float64].none()
                case Event.Due(_, _):
                    return Effects[Float64].none()
        case State.Waiting(attempt, due):
            match event:
                case Event.Due(a, now):
                    if attempt == a and now >= due:
                        state = State.Open()
                    return Effects[Float64].none()
                case Event.Leave():
                    state = State.Idle()
                    return Effects[Float64].none()
                case Event.Enter(_):
                    return Effects[Float64].none()
        case State.Open():
            match event:
                case Event.Leave():
                    state = State.Idle()
                    return Effects[Float64].none()
                case Event.Enter(_):
                    return Effects[Float64].none()
                case Event.Due(_, _):
                    return Effects[Float64].none()


def name(s: State) -> String:
    match s:
        case State.Idle():
            return "idle"
        case State.Waiting(_, _):
            return "waiting"
        case State.Open():
            return "open"


def test_doc_example_state_machine() raises:
    var seq = Seq()
    var state = State.Idle()
    var fx = step(seq, state, Event.Enter(1.0))
    assert_equal(len(fx), 1)
    assert_equal(fx.items[0], 1.4)
    # A stale attempt changes nothing.
    _ = step(seq, state, Event.Due(Attempt(99), 2.0))
    assert_equal(name(state), "waiting")
    _ = step(seq, state, Event.Due(seq.current(), 1.2))
    assert_equal(name(state), "waiting")
    _ = step(seq, state, Event.Due(seq.current(), 1.5))
    assert_equal(name(state), "open")
    _ = step(seq, state, Event.Leave())
    assert_equal(name(state), "idle")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
