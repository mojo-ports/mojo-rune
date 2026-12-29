# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/math/cache.rs
# (inline test `lru_arena_touch_remove_pop_reuse_and_clear`). Copyright (c) 2026 Anomaly, MIT
# License. See /LICENSE.
"""Tests for part 140.7 (math/cache).

The one upstream test is `test_lru_arena_touch_remove_pop_reuse_and_clear`. The other cases check
the cache, finished and rows behaviour that the golden in golden/math_cache/ compares (diff 0).

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_kit_core/tests/test_math_cache.mojo
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_kit_core.math.cache import (
    Lru, Finished, MathCache, CacheEntry, Rows, MAX_CACHE_ENTRIES,
)
from rune_kit_core.math.shared_types_140_6 import (
    BorrowedMathKey, MathKey, MathSrcKey, MathStatus, RenderedMath, waiting_bytes,
)
from rune_image.pixels.mod import Pixels


def _rendered(byte_len: Int) -> RenderedMath:
    return RenderedMath(UInt64(1), Pixels(), Float32(1.0), Float32(1.0), Float32(0.0), Float32(0.0), byte_len)


def _key(src: String, display: Bool) -> MathKey:
    return MathKey(src, display, UInt32(0x4148_0000), 1, 2, 3, 4, UInt32(0x3F80_0000))


def test_lru_arena_touch_remove_pop_reuse_and_clear() raises:
    var lru = Lru[String]()
    assert_true(lru.is_empty())
    assert_false(Bool(lru.pop_lru()))

    # Singleton touch and removal.
    var a = lru.push("a")
    lru.touch(a)
    assert_equal(lru.keys()[0], "a")
    assert_equal(lru.remove(a).value(), "a")
    assert_true(lru.is_empty())
    assert_equal(len(lru.slots), 1)

    # Free-list reuse of slot `a`, plus head, middle, and tail touches.
    var x = lru.push("x")
    assert_equal(x, a)
    _ = lru.push("y")
    var z = lru.push("z")
    lru.touch(z)
    assert_equal(lru.keys(), ["x", "y", "z"])
    lru.touch(x)
    assert_equal(lru.keys(), ["y", "z", "x"])
    lru.touch(z)
    assert_equal(lru.keys(), ["y", "x", "z"])

    # Remove middle, then tail, then reuse both freed slots without growing `slots`.
    assert_equal(lru.remove(x).value(), "x")
    assert_equal(lru.keys(), ["y", "z"])
    assert_equal(lru.remove(z).value(), "z")
    assert_equal(lru.keys(), ["y"])
    var r1 = lru.push("r1")
    var r2 = lru.push("r2")
    assert_equal(r1, z)
    assert_equal(r2, x)
    assert_equal(len(lru.slots), 3)
    assert_equal(lru.count, 3)

    # Pop LRU removes head (`y`), and `clear` resets the arena.
    assert_equal(lru.pop_lru().value(), "y")
    assert_equal(lru.keys(), ["r1", "r2"])
    lru.clear()
    assert_true(lru.is_empty())
    assert_false(Bool(lru.pop_lru()))
    assert_equal(len(lru.keys()), 0)
    assert_equal(lru.push("fresh"), 0)


def test_cache_evicts_oldest_when_over_entry_cap() raises:
    var cache = MathCache()
    # Entries drawn or finished within KEEP_COMMITS of `commit` are never evicted.
    for i in range(MAX_CACHE_ENTRIES):
        _ = cache.insert_returning_evicted(_key("s" + String(i), False), CacheEntry(2, _rendered(10)))
    assert_equal(len(cache.entries), MAX_CACHE_ENTRIES)
    cache.commit = 100
    for i in range(MAX_CACHE_ENTRIES, MAX_CACHE_ENTRIES + 4):
        _ = cache.insert_returning_evicted(_key("s" + String(i), False), CacheEntry(2, _rendered(10)))
    assert_equal(len(cache.entries), MAX_CACHE_ENTRIES)
    assert_equal(cache.total_bytes, 10 * MAX_CACHE_ENTRIES)
    assert_false(cache.is_rendered_styled("s0", False))
    assert_true(cache.is_rendered_styled("s259", False))


def test_hit_borrowed_reports_status_and_promotes_ready() raises:
    var cache = MathCache()
    _ = cache.insert_returning_evicted(_key("a", False), CacheEntry(2, _rendered(5)))
    _ = cache.insert_returning_evicted(_key("b", False), CacheEntry(1, _rendered(0)))
    var la = BorrowedMathKey("a", False, UInt32(0x4148_0000), 1, 2, 3, 4, UInt32(0x3F80_0000))
    var lb = BorrowedMathKey("b", False, UInt32(0x4148_0000), 1, 2, 3, 4, UInt32(0x3F80_0000))
    var lc = BorrowedMathKey("c", False, UInt32(0x4148_0000), 1, 2, 3, 4, UInt32(0x3F80_0000))
    assert_equal(cache.hit_borrowed(la, cache.commit).value().kind, 0)
    assert_equal(cache.hit_borrowed(lb, cache.commit).value().kind, 2)
    assert_false(Bool(cache.hit_borrowed(lc, cache.commit)))
    assert_true(cache.is_rendered_styled("a", False))
    assert_false(cache.is_rendered_styled("a", True))


def test_take_bitmaps_keeps_pending_and_failed() raises:
    var cache = MathCache()
    _ = cache.insert_returning_evicted(_key("a", False), CacheEntry(2, _rendered(7)))
    _ = cache.insert_returning_evicted(_key("b", False), CacheEntry(0, _rendered(0)))
    _ = cache.insert_returning_evicted(_key("c", False), CacheEntry(1, _rendered(0)))
    var dropped = cache.take_bitmaps()
    assert_equal(len(dropped), 1)
    assert_equal(cache.total_bytes, 0)
    assert_equal(len(cache.entries), 2)
    assert_false(cache.is_rendered_styled("a", False))
    assert_true(cache.clear_failed())
    assert_equal(len(cache.entries), 1)


def test_finished_bounds_and_floor() raises:
    var f = Finished(2, 1024)
    f.record(MathSrcKey("a", False))
    f.record(MathSrcKey("b", False))
    f.record(MathSrcKey("c", False))
    assert_equal(f.len(), 2)
    assert_equal(f.get("a", False), 1)
    assert_equal(f.get("c", False), 3)


def test_rows_version_moves_when_waiting_source_finishes() raises:
    var f = Finished()
    var rows = Rows()
    var waiting = List[Tuple[MathSrcKey, UInt64]]()
    waiting.append((MathSrcKey("x", False), UInt64(0)))
    assert_equal(waiting_bytes(waiting), 1)
    rows.set_waiting_at(UInt64(1), "row", waiting^, UInt64(0))
    assert_equal(rows.waiting_len(UInt64(1), "row"), 1)
    assert_equal(rows.version_with_gen(UInt64(1), "row", UInt64(0), f), UInt64(0))
    f.record(MathSrcKey("x", False))
    assert_equal(rows.version_with_gen(UInt64(1), "row", UInt64(0), f), UInt64(1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
