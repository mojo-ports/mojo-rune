# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked.rs (epoch and hold items)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.tracked.mod import (
    TrackedState,
    Tracked,
    key_holds,
    all_hold_generational,
    key_slot,
    key_version,
)


def test_bump_epoch_moves_local_epoch_and_skips_zero() raises:
    var st = TrackedState()
    var before = st.current_epoch()
    st.bump_epoch()
    assert_equal(st.current_epoch()[0], before[0] + 1)
    assert_equal(st.current_epoch()[1], before[1])
    # Upstream wraps with `wrapping_add(1).max(1)`: 0 is never a live epoch.
    st.write_epoch = 0xFFFFFFFFFFFFFFFF
    st.bump_epoch()
    assert_equal(st.current_epoch()[0], 1)


def test_nested_scopes_record_into_their_own_frames() raises:
    var st = TrackedState()
    var a = Tracked[UInt32](1, st)
    var b = Tracked[UInt32](2, st)
    st.begin()
    st.begin()
    _ = a.get(st)
    var inner = st.end_generational()
    _ = b.get(st)
    var outer = st.end_generational()
    assert_equal(len(inner), 1)
    assert_equal(len(outer), 1)
    # Each scope recorded only the cell read while it was the innermost open frame: two distinct cells.
    assert_true(key_slot(inner[0][0]) != key_slot(outer[0][0]))
    a^.release(st)
    b^.release(st)


def test_hold_helpers_track_writes_and_drops() raises:
    var st = TrackedState()
    var cell = Tracked[UInt32](5, st)

    st.begin()
    _ = cell.get(st)
    var reads = st.end_generational()
    assert_equal(len(reads), 1)
    assert_true(key_holds(st, reads[0][0], reads[0][1]))
    assert_true(all_hold_generational(st, reads))
    assert_true(all_hold_generational(st, List[Tuple[UInt64, UInt64]]()))
    assert_equal(key_version(reads[0][1]), reads[0][1])

    # A write bumps the version, so the earlier snapshot no longer holds.
    _ = cell.set(6, st)
    assert_false(all_hold_generational(st, reads))

    st.begin()
    _ = cell.get(st)
    var fresh = st.end_generational()
    assert_true(all_hold_generational(st, fresh))

    # Dropping the cell retires its generation, so the snapshot stops holding.
    cell^.release(st)
    assert_false(all_hold_generational(st, fresh))
    # The dead flag is masked off a snapshot by key_version.
    assert_equal(key_version(0x8000000000000007), 7)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
