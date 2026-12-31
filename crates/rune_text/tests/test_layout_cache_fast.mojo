# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cache/fast.rs behavior.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast cache map, L1 invalidation, and shape-index state tests."""
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from std.memory import bitcast

from rune_core.tok import TextStyle
from rune_text.layout.cache.mod import Cache, Entry, Keep, single_line_advance
from rune_text.layout.cache.fast import KeyMap, L1Cache, ShapeIndex
from rune_text.shared_types_47_1 import PlainHitL0
from rune_text.engine.breaker.mod import BrokenParagraph


def test_l1_hit_keys_generations_collisions_and_epoch_invalidation() raises:
    var l1 = L1Cache()
    assert_equal(l1.len(), 64)
    assert_false(l1.get(UInt64(7), UInt32(1)))
    l1.put(UInt64(7), UInt32(1), UInt64(700))
    assert_equal(l1.get(UInt64(7), UInt32(1)).value(), UInt64(700))
    assert_false(l1.get(UInt64(7), UInt32(2)))
    l1.put(UInt64(71), UInt32(1), UInt64(7100))
    assert_false(l1.get(UInt64(7), UInt32(1)))
    assert_equal(l1.get(UInt64(71), UInt32(1)).value(), UInt64(7100))
    l1.evict_slot(UInt64(71))
    assert_false(l1.get(UInt64(71), UInt32(1)))
    l1.put(UInt64(9), UInt32(3), UInt64(900))
    l1.invalidate_all()
    assert_false(l1.get(UInt64(9), UInt32(3)))


def test_key_map_shape_index_debt_and_kept_touch_state() raises:
    var map = KeyMap[UInt64]()
    map[UInt64(4)] = UInt64(40)
    map[UInt64(8)] = UInt64(80)
    assert_equal(map[UInt64(4)], UInt64(40))
    assert_equal(len(map), 2)

    var shapes = ShapeIndex()
    assert_false(shapes.get(UInt64(3)))
    assert_false(shapes.insert(UInt64(3), UInt64(30)))
    assert_equal(shapes.get(UInt64(3)).value(), UInt64(30))
    assert_true(shapes.is_exact(1))
    shapes.mark_kept_touch_fresh(UInt32(10))
    assert_true(shapes.try_defer_kept_touch(UInt32(12), UInt32(4)))
    assert_equal(shapes.pending_kept_touch_gen().value(), UInt32(12))
    assert_equal(
        shapes.take_pending_kept_touch().value(), (UInt32(10), UInt32(12))
    )
    assert_false(shapes.pending_kept_touch_gen())
    shapes.mark_untracked()
    assert_true(shapes.is_untracked())
    assert_false(shapes.is_exact(1))
    assert_equal(shapes.remove(UInt64(3)).value(), UInt64(30))
    assert_equal(shapes.evict_debt(), 1)
    shapes.insert_if_absent(UInt64(3), UInt64(31))
    shapes.note_evicted(UInt64(3), UInt64(99))
    assert_equal(shapes.get(UInt64(3)).value(), UInt64(31))
    assert_equal(shapes.evict_debt(), 2)
    shapes.note_evicted(UInt64(3), UInt64(31))
    assert_false(shapes.get(UInt64(3)))
    assert_equal(shapes.evict_debt(), 3)
    shapes.clear()
    assert_equal(shapes.evict_debt(), 0)
    assert_false(shapes.is_untracked())


def test_shared_keep_and_plain_hit_l0_types_are_available() raises:
    assert_true(Keep.Cached == Keep.Cached)
    var hit = PlainHitL0.from_keys(
        "abc", TextStyle(12.0, 400.0), 1.0, None, 3, 4, 5, 6
    )
    assert_equal(hit.text_len, UInt8(3))
    assert_true(hit.matches("abc", TextStyle(12.0, 400.0), 1.0, None, 3))
    assert_false(hit.matches("abcd", TextStyle(12.0, 400.0), 1.0, None, 3))


def test_core_entry_flags_and_cache_byte_accounting() raises:
    var entry = Entry[Int](17, UInt32(1), UInt32(24), UInt64(9))
    assert_false(entry.is_promoted())
    entry = entry.with_unconstrained(True)
    entry = entry.with_tracked_whole()
    entry.set_prepared_pass(UInt32(25))
    assert_true(entry.is_unconstrained())
    assert_true(entry.is_tracked_whole())
    assert_equal(entry.prepared_pass(), UInt32(25))
    entry.touch(UInt32(2))
    assert_true(entry.is_promoted())
    assert_equal(entry.used, UInt32(2))

    var cache = Cache[Int]()
    cache.insert(UInt64(100), entry)
    assert_equal(cache.len(), 1)
    assert_equal(cache.total_bytes(), UInt64(24))
    assert_equal(cache.used_gen_bytes_at(UInt32(2)), UInt64(24))
    assert_equal(cache.remove(UInt64(100)).value().cost, UInt32(24))
    assert_equal(cache.total_bytes(), UInt64(0))


def test_cache_promotes_and_tracks_probationary_generation_bytes() raises:
    var cache = Cache[Int]()
    cache.insert(UInt64(100), Entry[Int](17, UInt32(1), UInt32(24), UInt64(9)))
    assert_equal(cache.used_gen_bytes_at(UInt32(1)), UInt64(24))
    assert_true(cache.has_probationary())
    assert_equal(cache.prob_bytes(), UInt64(24))
    _ = cache.get_mut_touch(UInt64(100), UInt32(2))
    assert_equal(cache.used_gen_bytes_at(UInt32(2)), UInt64(24))
    assert_false(cache.has_probationary())
    cache.insert(UInt64(200), Entry[Int](23, UInt32(1), UInt32(8), UInt64(9)))
    assert_true(cache.has_probationary())
    assert_equal(cache.prob_bytes(), UInt64(8))
    assert_equal(cache.oldest_prob_gen_value(), UInt32(1))
    _ = cache.remove(UInt64(100))
    assert_equal(cache.total_bytes(), UInt64(8))
    assert_equal(cache.used_gen_bytes_at(UInt32(2)), UInt64(0))


def test_single_line_advance_rejects_missing_layout_lines() raises:
    var layout = BrokenParagraph.empty()
    assert_equal(
        bitcast[DType.uint32](single_line_advance(layout, "abc", True)),
        UInt32(0x7FC00000),
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
