# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked/slab.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.tracked.slab import (
    FreeHeap,
    SlabState,
    CellKey,
    maybe_shrink_free,
    FIRST_BUCKET_LEN,
    SLOT_META_BYTES,
    next_dead_generation,
    bucket_of,
)


def test_slot_pool_free_shrinks_with_hysteresis_and_reports_slab_bytes() raises:
    # Layout rule: Rust `with_capacity(8192)` and `capacity()` are modelled by `FreeHeap.cap`.
    var free = FreeHeap(8192)
    for i in range(8192):
        free.push(UInt32(i))
    var peak_cap = free.cap
    assert_true(peak_cap >= 8192)

    # Above 25% occupancy, capacity stays warm to avoid realloc churn.
    while free.len() > peak_cap // 4 + 1:
        _ = free.pop()
    maybe_shrink_free(free)
    assert_equal(free.cap, peak_cap)

    # Dropping to <= 25% occupancy shrinks to ~2x live len (floored at 2048).
    while free.len() > 256:
        _ = free.pop()
    maybe_shrink_free(free)
    assert_true(free.cap < peak_cap)
    assert_true(free.cap >= 4096 // 2)

    # Slab bytes on a fresh state: allocate, free, allocate, then shrink (no global statics).
    var st = SlabState()
    var keys = List[CellKey]()
    for _ in range(5000):
        keys.append(st.alloc_cell())
    for k in keys:
        _ = st.free_cell(k)
    var held = List[CellKey]()
    for _ in range(4500):
        held.append(st.alloc_cell())
    var before_bytes = st.tracked_slab_bytes()
    st.shrink_tracked_slab()
    var after_bytes = st.tracked_slab_bytes()
    assert_true(after_bytes <= before_bytes)
    assert_true(after_bytes >= FIRST_BUCKET_LEN * SLOT_META_BYTES)
    for k in held:
        _ = st.free_cell(k)
    st.shrink_tracked_slab()


def test_cell_key_pack_round_trip() raises:
    var k = CellKey(7, 9)
    assert_equal(k.pack(), (UInt64(7) << 32) | UInt64(9))
    var back = CellKey.unpack(k.pack())
    assert_true(back == k)


def test_generation_retires_at_limit() raises:
    var dn = next_dead_generation(3)
    assert_equal(dn[0], 4)
    assert_true(dn[1])
    var retired = next_dead_generation(0xFFFFFFFD)
    assert_equal(retired[0], 0xFFFFFFFE)
    assert_true(not retired[1])


def test_bucket_geometry() raises:
    var a = bucket_of(0)
    assert_equal(a[0], 0)
    assert_equal(a[1], 0)
    var b = bucket_of(256)
    assert_equal(b[0], 1)
    assert_equal(b[1], 0)
    var c = bucket_of(767)
    assert_equal(c[0], 1)
    assert_equal(c[1], 511)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
