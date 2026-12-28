# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/system_material/params_deque_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded mask cache tests of system_material/params.mojo (step 121.26).

Ported (2 of 2 upstream tests):
- `fifo_entry_eviction_and_hit_do_not_promote_across_wrap`
  as `test_fifo_entry_eviction_and_hit_do_not_promote_across_wrap`.
- `byte_cap_oversized_entry_and_failed_build_preserve_accounting`
  as `test_byte_cap_oversized_entry_and_failed_build_preserve_accounting`.

Deviations: the `build` closures become a `lookup` miss followed by `insert` (see params.mojo).
The "failed build" case is a miss that never calls `insert`. `FadeMaskKey` and the cap constants
are local stand-ins for rune-el items.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_shell.system_material.params import (
    BoundedMaskCache,
    FadeMaskKey,
    MAX_MASK_CACHE_BYTES,
    MAX_MASK_CACHE_ENTRIES,
)

comptime U16_MAX = 65535


def key(left: Int) -> FadeMaskKey:
    return FadeMaskKey(left, U16_MAX, U16_MAX, U16_MAX)


def test_fifo_entry_eviction_and_hit_do_not_promote_across_wrap() raises:
    var cache = BoundedMaskCache[Int]()
    var total = MAX_MASK_CACHE_ENTRIES * 3
    for i in range(total):
        assert_equal(cache.lookup(key(i)), -1)
        cache.insert(key(i), 4096, i)
        assert_equal(cache.values[cache.lookup(key(i))], i)
    var oldest = total - MAX_MASK_CACHE_ENTRIES
    assert_equal(cache.len(), MAX_MASK_CACHE_ENTRIES)
    assert_equal(cache.total_bytes, MAX_MASK_CACHE_ENTRIES * 4096)
    for i in range(oldest):
        assert_false(cache.contains(key(i)))
    for i in range(oldest, total):
        assert_true(cache.contains(key(i)))

    # Hitting the oldest entry returns it without rebuilding or refreshing its FIFO position.
    var hit = cache.lookup(key(oldest))
    assert_true(hit >= 0)
    assert_equal(cache.values[hit], oldest)

    var nxt = total
    assert_equal(cache.lookup(key(nxt)), -1)
    cache.insert(key(nxt), 4096, nxt)
    assert_equal(cache.values[cache.lookup(key(nxt))], nxt)
    assert_false(cache.contains(key(oldest)))
    assert_true(cache.contains(key(oldest + 1)))
    assert_true(cache.contains(key(nxt)))
    assert_equal(cache.len(), MAX_MASK_CACHE_ENTRIES)


def test_byte_cap_oversized_entry_and_failed_build_preserve_accounting() raises:
    var cache = BoundedMaskCache[Int]()
    for i in range(MAX_MASK_CACHE_ENTRIES):
        assert_equal(cache.lookup(key(i)), -1)
        cache.insert(key(i), 4096, i)
        assert_equal(cache.values[cache.lookup(key(i))], i)

    # A failed build is a miss that is never inserted: existing entries and totals stay intact.
    assert_equal(cache.lookup(key(999)), -1)
    assert_equal(cache.len(), MAX_MASK_CACHE_ENTRIES)
    assert_equal(cache.total_bytes, MAX_MASK_CACHE_ENTRIES * 4096)
    assert_true(cache.contains(key(0)))

    # An entry larger than the byte cap evicts all prior entries without looping.
    var oversized = MAX_MASK_CACHE_BYTES + 1
    cache.insert(key(1000), oversized, 77)
    assert_equal(cache.values[cache.lookup(key(1000))], 77)
    assert_equal(cache.len(), 1)
    assert_equal(cache.total_bytes, oversized)
    assert_false(cache.contains(key(MAX_MASK_CACHE_ENTRIES - 1)))
    assert_true(cache.contains(key(1000)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
