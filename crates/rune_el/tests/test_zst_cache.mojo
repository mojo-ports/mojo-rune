# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/zst_cache_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Generic-core checks for zst_cache (cap, MRU promotion, overflow, clear). The upstream tests that
# build real handlers are not ported yet; see the header of zst_cache.mojo.
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_el.zst_cache import ZstCache, MAX_CACHE_LEN, MRU_LEN


def test_insert_then_get_hits_same_value() raises:
    var c = ZstCache[Int](2)
    assert_true(c.insert(10, 0, 100))
    assert_equal(c.get(10).value(), 100)
    assert_equal(c.count(0), 1)


def test_duplicate_key_is_not_stored_twice() raises:
    var c = ZstCache[Int](1)
    assert_true(c.insert(1, 0, 5))
    assert_false(c.insert(1, 0, 6))
    assert_equal(c.count(0), 1)
    assert_equal(c.get(1).value(), 5)


def test_slot_cap_rejects_new_keys_without_evicting() raises:
    var c = ZstCache[Int](2)
    for k in range(MAX_CACHE_LEN):
        assert_true(c.insert(k, 0, k))
    assert_equal(c.count(0), MAX_CACHE_LEN)
    assert_false(c.insert(MAX_CACHE_LEN + 1, 0, -1))
    assert_equal(c.count(0), MAX_CACHE_LEN)
    # A different slot is not starved by the full one.
    assert_true(c.insert(MAX_CACHE_LEN + 2, 1, 7))
    assert_equal(c.count(1), 1)
    # Every original key still hits.
    for k in range(MAX_CACHE_LEN):
        assert_equal(c.get(k).value(), k)


def test_overflow_entries_are_promoted_on_get() raises:
    var c = ZstCache[Int](1)
    for k in range(MRU_LEN + 2):
        assert_true(c.insert(k, 0, k * 10))
    # Keys 0 and 1 were evicted to overflow; a get brings them back.
    assert_equal(c.get(0).value(), 0)
    assert_equal(c.get(1).value(), 10)
    for k in range(MRU_LEN + 2):
        assert_equal(c.get(k).value(), k * 10)


def test_miss_returns_none() raises:
    var c = ZstCache[Int](1)
    assert_false(Bool(c.get(42)))


def test_clear_drops_entries_and_counts() raises:
    var c = ZstCache[Int](1)
    for k in range(MRU_LEN + 3):
        assert_true(c.insert(k, 0, k))
    c.clear()
    assert_equal(c.count(0), 0)
    for k in range(MRU_LEN + 3):
        assert_false(Bool(c.get(k)))
    assert_true(c.insert(0, 0, 9))
    assert_equal(c.get(0).value(), 9)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
