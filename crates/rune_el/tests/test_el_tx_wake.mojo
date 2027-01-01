# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/wake_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ports all three upstream wake tests: the unrepresentable-deadline test, the `WakeKey` value test,
# and the keyed-wake test (coalescing in place, deadline normalization, immediate-wake detection).
# The keyed-wake test runs on the partial `TxCold` (keyed_wakes only); see el/tx/cold.mojo.
from std.math import inf, nan
from std.memory import bitcast
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune_el.el.tx import Tx, WAKE_CLAMP_SECS
from rune_el.el.tx.wake import KeyedWakeOp, WakeKey


def test_an_infinite_or_unrepresentable_deadline_never_panics() raises:
    # An infinite or NaN deadline can never fire.
    var tx = Tx()
    tx.wake_at(inf[DType.float64]())
    tx.wake_at(-inf[DType.float64]())
    tx.wake_at(nan[DType.float64]())
    assert_true(len(tx.wakes) == 0)

    # A finite deadline past the range waits a year instead of panicking.
    tx.wake_at(Float64(1.0e300))
    assert_equal(len(tx.wakes), 1)
    assert_equal(tx.wakes[0], WAKE_CLAMP_SECS)

    # A reachable deadline waits exactly as long as it asks.
    tx.wake_at(2.5)
    assert_equal(tx.wakes[1], 2.5)

    # A deadline already past wakes the next frame.
    tx.wake_at(-5.0)
    assert_equal(tx.wakes[2], 0.0)


def test_wake_key_is_copy_default_and_round_trips_raw() raises:
    var key = WakeKey(42)
    var copy = key
    assert_true(key == copy)
    assert_equal(key.raw(), 42)
    assert_equal(WakeKey().raw(), 0)


def _is_at(tx: Tx, index: Int, due: Float64) -> Bool:
    """Whether entry `index` of the keyed wakes is `At(due)`."""
    match tx.cold.value().keyed_wakes[index].op:
        case KeyedWakeOp.At(d):
            return d == due
        case _:
            return False


def _is_cancel(tx: Tx, index: Int) -> Bool:
    match tx.cold.value().keyed_wakes[index].op:
        case KeyedWakeOp.Cancel():
            return True
        case _:
            return False


def test_keyed_wake_coalesces_in_place_and_normalizes_deadlines() raises:
    var k1 = WakeKey(1)
    var k2 = WakeKey(2)

    var tx = Tx()
    tx.clock = 1.234567
    tx.wake_at_key(k1, 5.0)
    var cap_after_first = tx.cold.value().keyed_wakes.capacity()
    assert_equal(len(tx.cold.value().keyed_wakes), 1)
    assert_true(_is_at(tx, 0, 5.0))

    # Repeating or updating the same key reuses its slot with zero extra growth.
    for _ in range(32):
        tx.wake_at_key(k1, 5.0)
    tx.wake_at_key(k1, 9.0)
    tx.wake_after_key(k1, 0.25)
    tx.cancel_wake(k1)
    assert_equal(len(tx.cold.value().keyed_wakes), 1)
    assert_true(_is_cancel(tx, 0))
    assert_equal(tx.cold.value().keyed_wakes.capacity(), cap_after_first)
    assert_false(tx.has_arming_wakes())
    assert_false(tx.has_immediate_wake(tx.clock))

    # Re-arming after cancel wins inside the same Tx.
    tx.wake_at_key(k1, -0.0)
    assert_true(_is_at(tx, 0, 0.0))
    var zero_bits = bitcast[DType.uint64](Float64(0.0))
    match tx.cold.value().keyed_wakes[0].op:
        case KeyedWakeOp.At(d):
            assert_equal(bitcast[DType.uint64](d), zero_bits)
        case _:
            raise Error("expected At(0.0) after re-arming k1")
    assert_true(tx.has_arming_wakes())
    assert_true(tx.has_immediate_wake(0.0))

    # Negative finite deadlines normalize to 0.0; unreachable finite deadlines clamp to clock + 1y.
    tx.wake_at_key(k1, -12.0)
    assert_true(_is_at(tx, 0, 0.0))
    tx.wake_at_key(k2, Float64(1.0e300))
    assert_true(_is_at(tx, 1, 1.234567 + WAKE_CLAMP_SECS))

    # Non-finite deadlines turn into explicit cancels so an earlier armed wake is dropped.
    var bad_values = List[Float64]()
    bad_values.append(inf[DType.float64]())
    bad_values.append(-inf[DType.float64]())
    bad_values.append(nan[DType.float64]())
    for i in range(len(bad_values)):
        tx.wake_at_key(k1, 4.0)
        tx.wake_at_key(k1, bad_values[i])
        assert_true(_is_cancel(tx, 0))

    # Immediate wake detection respects coalesced last-write-wins order.
    var imm = Tx()
    imm.clock = 2.0
    imm.wake_after_key(k1, 0.0)
    assert_true(imm.has_immediate_wake(2.0))
    imm.cancel_wake(k1)
    assert_false(imm.has_immediate_wake(2.0))
    imm.wake_at_key(k1, 1.5)
    assert_true(imm.has_immediate_wake(2.0))
    imm.wake_at_key(k1, 2.5)
    assert_false(imm.has_immediate_wake(2.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
