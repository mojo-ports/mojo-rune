# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/oversized_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_equal
from rune_staging.oversized import (
    State, Event, Effect, Disposition, step, alloc_size, fits_reusable,
    OVERSIZED_ALIGN, OVERSIZED_IDLE_FLUSHES,
)


def same_state(a: State, b: State) -> Bool:
    match a:
        case State.Cold():
            return b.is_active() == False
        case State.SeenOnce(x):
            match b:
                case State.SeenOnce(y):
                    return x == y
                case _:
                    return False
        case State.Pooled():
            match b:
                case State.Pooled():
                    return True
                case _:
                    return False
        case State.IdleCounting(x):
            match b:
                case State.IdleCounting(y):
                    return x == y
                case _:
                    return False


def same_effect(a: Optional[Effect], b: Optional[Effect]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    var x = a.value()
    var y = b.value()
    match x:
        case Effect.Chunk(dx):
            match y:
                case Effect.Chunk(dy):
                    return dx == dy
                case _:
                    return False
        case Effect.Evict():
            match y:
                case Effect.Evict():
                    return True
                case _:
                    return False


def check(
    start: State, event: Event, want_state: State, want_effect: Optional[Effect], label: String
) raises:
    var st = start
    var got = step(st, event)
    assert_true(same_state(st, want_state), label + ": state")
    assert_true(same_effect(got, want_effect), label + ": effect")


def test_oversized_state_machine_transition_table() raises:
    var last = OVERSIZED_IDLE_FLUSHES - 1
    var mid = OVERSIZED_IDLE_FLUSHES // 2
    # Cold
    check(State.Cold(), Event.OversizedWrite(True), State.SeenOnce(0), Effect.Chunk(Disposition.OneShot), "cold poolable")
    check(State.Cold(), Event.OversizedWrite(False), State.Cold(), Effect.Chunk(Disposition.OneShot), "cold one-shot")
    check(State.Cold(), Event.Flush(False), State.Cold(), None, "cold flush")
    check(State.Cold(), Event.Flush(True), State.Cold(), None, "cold flush oversized")
    check(State.Cold(), Event.Trim(), State.Cold(), None, "cold trim")
    # SeenOnce
    check(State.SeenOnce(0), Event.OversizedWrite(True), State.Pooled(), Effect.Chunk(Disposition.Recycle), "seen recycle")
    check(State.SeenOnce(last), Event.OversizedWrite(True), State.Pooled(), Effect.Chunk(Disposition.Recycle), "seen last recycle")
    check(State.SeenOnce(mid), Event.OversizedWrite(False), State.SeenOnce(mid), Effect.Chunk(Disposition.OneShot), "seen one-shot")
    check(State.SeenOnce(mid), Event.Flush(True), State.SeenOnce(0), None, "seen flush oversized")
    check(State.SeenOnce(0), Event.Flush(False), State.SeenOnce(1), None, "seen idle 1")
    check(State.SeenOnce(last), Event.Flush(False), State.Cold(), None, "seen idle expire")
    check(State.SeenOnce(mid), Event.Trim(), State.Cold(), Effect.Evict(), "seen trim")
    # Pooled
    check(State.Pooled(), Event.OversizedWrite(True), State.Pooled(), Effect.Chunk(Disposition.Recycle), "pooled recycle")
    check(State.Pooled(), Event.OversizedWrite(False), State.Pooled(), Effect.Chunk(Disposition.OneShot), "pooled one-shot")
    check(State.Pooled(), Event.Flush(True), State.Pooled(), None, "pooled flush oversized")
    check(State.Pooled(), Event.Flush(False), State.IdleCounting(1), None, "pooled idle 1")
    check(State.Pooled(), Event.Trim(), State.Cold(), Effect.Evict(), "pooled trim")
    # IdleCounting
    check(State.IdleCounting(mid), Event.OversizedWrite(True), State.Pooled(), Effect.Chunk(Disposition.Recycle), "idle recycle")
    check(State.IdleCounting(mid), Event.OversizedWrite(False), State.IdleCounting(mid), Effect.Chunk(Disposition.OneShot), "idle one-shot")
    check(State.IdleCounting(mid), Event.Flush(True), State.Pooled(), None, "idle flush oversized")
    check(State.IdleCounting(mid), Event.Flush(False), State.IdleCounting(mid + 1), None, "idle counts")
    check(State.IdleCounting(last), Event.Flush(False), State.Cold(), Effect.Evict(), "idle expire")
    check(State.IdleCounting(mid), Event.Trim(), State.Cold(), Effect.Evict(), "idle trim")


def test_exact_64kib_alignment_and_2x_reuse_window() raises:
    # 1080x2400 RGBA8 padded to 256-byte rows: 4352 * 2400 = 10,444,800 B -> 10.0 MiB (not 16 MiB).
    assert_equal(alloc_size(UInt64(4352 * 2400)), UInt64(10 << 20))
    assert_equal(alloc_size(UInt64((4 << 20) + 4)), UInt64((4 << 20) + OVERSIZED_ALIGN))
    assert_equal(alloc_size(UInt64(8 << 20)), UInt64(8 << 20))

    # Fits when chunk_size in [write_size, 2 * write_size].
    assert_true(fits_reusable(UInt64(10 << 20), UInt64(10 << 20)))
    assert_true(fits_reusable(UInt64(10 << 20), UInt64(5 << 20)))
    assert_true(not fits_reusable(UInt64(10 << 20), UInt64((5 << 20) - 1)))
    assert_true(not fits_reusable(UInt64((10 << 20) - 1), UInt64(10 << 20)))
    assert_true(not fits_reusable(UInt64(24 << 20), UInt64(8 << 20)))


def test_state_predicates_match_lifecycle() raises:
    assert_true(not State.Cold().is_active())
    assert_true(not State.Cold().accepts_returns())
    assert_true(State.SeenOnce(0).is_active())
    assert_true(not State.SeenOnce(0).accepts_returns())
    assert_true(State.Pooled().is_active())
    assert_true(State.Pooled().accepts_returns())
    assert_true(State.IdleCounting(1).is_active())
    assert_true(State.IdleCounting(1).accepts_returns())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
