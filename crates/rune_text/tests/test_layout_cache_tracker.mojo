# Synthetic unit coverage for the single-threaded tracker port.
from std.collections import Dict, List
from std.memory import ArcPointer, Pointer
from std.sys import size_of
from std.testing import TestSuite, assert_equal, assert_true

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.layout.cache.tracker.mod import (
    LayoutTracker,
    LayoutTrackerHandle,
    apply_cost_delta,
    layout_heap_bytes,
    shaped_heap_bytes,
    stage2_heap_bytes,
)
from rune_text.layout.cache.pool import (
    clear as clear_pool,
    has_owned_caps,
    len_slots,
    push_rc_within_budget,
    push_rc_deferred,
    recycled_bytes,
    remember_owned_cap,
    take_broken_nearest,
    take_owned_cap,
)
from rune_text.layout.cache.mod import CachedElision, Cache, Entry
from rune_text.shared_types_47_1 import BrokenParagraphPool


def empty_pool(
    gauge: Pointer[UInt8, MutUntrackedOrigin]
) -> BrokenParagraphPool:
    var slots = List[
        Tuple[ArcPointer[BrokenParagraph], UInt]
    ]()
    var shaped_slots = List[
        Tuple[ArcPointer[ShapedParagraph], UInt]
    ]()
    return BrokenParagraphPool(
        slots^, shaped_slots^, UInt(0), gauge, Dict[UInt, UInt]()
    )


def test_cost_delta_saturates_and_reports_applied_magnitude() raises:
    var up = apply_cost_delta(UInt32(UInt32.max - 3), 20)
    assert_equal(up[0], UInt32.max)
    assert_equal(up[1], UInt64(3))
    assert_true(up[2])
    var down = apply_cost_delta(UInt32(5), -9)
    assert_equal(down[0], UInt32(0))
    assert_equal(down[1], UInt64(5))
    assert_equal(down[2], False)


def test_tracker_deduplicates_active_tokens_and_prunes_detached_tokens() raises:
    var tracker = LayoutTracker()
    tracker.acquire_ptr(UInt(7), UInt32(100))
    tracker.acquire_ptr(UInt(7), UInt32(80))
    assert_equal(tracker.active_refs(UInt(7)), UInt32(2))
    assert_equal(tracker.active_bytes, UInt64(100))
    tracker.release_ptr(UInt(7), False)
    assert_equal(tracker.active_refs(UInt(7)), UInt32(1))
    tracker.release_ptr(UInt(7), True)
    assert_equal(tracker.active_bytes, UInt64(0))
    assert_equal(tracker.detached_cost(UInt(7)).value(), UInt32(100))
    var live = List[UInt]([UInt(7)])
    tracker.prune_detached(live)
    assert_equal(tracker.detached_bytes, UInt64(100))
    live.clear()
    tracker.prune_detached(live)
    assert_equal(tracker.detached_bytes, UInt64(0))


def test_tracker_adjusts_active_and_detached_costs() raises:
    var tracker = LayoutTracker()
    tracker.acquire_ptr(UInt(9), UInt32(10))
    tracker.adjust_ptr(UInt(9), 5)
    assert_equal(tracker.active_bytes, UInt64(15))
    tracker.adjust_ptr(UInt(9), -6)
    assert_equal(tracker.active_bytes, UInt64(9))
    tracker.release_ptr(UInt(9), True)
    tracker.adjust_ptr(UInt(9), 4)
    assert_equal(tracker.detached_cost(UInt(9)).value(), UInt32(13))


def test_tracker_paragraph_retire_take_preserves_only_paragraph_entries() raises:
    var tracker = LayoutTracker()
    tracker.track_detached(UInt(20), UInt32(40))
    assert_equal(Bool(tracker.take_detached_paragraph(UInt(20))), False)
    assert_equal(tracker.detached_bytes, UInt64(40))

    tracker.acquire_ptr(UInt(21), UInt32(70), True)
    tracker.release_ptr(UInt(21), True)
    var detached = tracker.take_detached_paragraph(UInt(21))
    assert_true(Bool(detached))
    assert_equal(detached.value(), UInt32(70))
    assert_equal(tracker.detached_bytes, UInt64(40))
    tracker.restore_detached_paragraph(UInt(21), UInt32(55))
    assert_equal(tracker.detached_cost(UInt(21)).value(), UInt32(55))
    assert_equal(tracker.detached_bytes, UInt64(95))
    tracker.acquire_ptr(UInt(21), UInt32(60))
    tracker.release_ptr(UInt(21), True)
    assert_equal(tracker.take_detached_paragraph(UInt(21)).value(), UInt32(60))
    assert_equal(tracker.detached_bytes, UInt64(40))


def test_tracker_shrink_and_retire_release_cost_once() raises:
    var tracker = LayoutTracker()
    tracker.acquire_ptr(UInt(30), UInt32(100), True)
    tracker.shrink_active_paragraph(UInt(30), UInt32(80), UInt32(40), True)
    assert_equal(tracker.active_bytes, UInt64(60))
    assert_equal(tracker.release_active_for_retire(UInt(30)), UInt32(60))
    assert_equal(tracker.active_bytes, UInt64(0))

    tracker.acquire_ptr(UInt(31), UInt32(50))
    tracker.acquire_ptr(UInt(31), UInt32(50))
    assert_equal(tracker.release_active_for_retire(UInt(31)), UInt32(0))
    assert_equal(tracker.active_refs(UInt(31)), UInt32(1))
    assert_equal(tracker.release_active_for_retire(UInt(31)), UInt32(50))
    assert_equal(tracker.active_bytes, UInt64(0))


def test_stage_heap_bytes_include_two_vector_headers() raises:
    var layout = BrokenParagraph.empty()
    var shaped = ShapedParagraph.empty()
    assert_equal(
        stage2_heap_bytes(layout),
        UInt(layout.heap_bytes()) + UInt(2 * size_of[UInt]()),
    )
    assert_equal(
        shaped_heap_bytes(shaped),
        UInt(shaped.heap_bytes()) + UInt(2 * size_of[UInt]()),
    )
    assert_equal(layout_heap_bytes(layout), stage2_heap_bytes(layout))
    layout.shaped.text_len = 1
    assert_equal(
        layout_heap_bytes(layout),
        stage2_heap_bytes(layout) + shaped_heap_bytes(layout.shaped),
    )


def test_pool_budget_push_take_and_owned_capacity_roundtrip() raises:
    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var layout_ptr = Pointer(to=owner[]).unsafe_origin_cast[MutUntrackedOrigin]()
    var gauge = Pointer[UInt8, MutUntrackedOrigin](
        unsafe_from_address=Int(layout_ptr)
    )
    var pool = empty_pool(gauge)
    var estimate = stage2_heap_bytes(owner[]) + shaped_heap_bytes(
        owner[].shaped
    )
    assert_equal(push_rc_within_budget(pool, owner^, estimate), estimate)
    assert_equal(len_slots(pool), 1)
    assert_equal(recycled_bytes(pool), estimate)
    var reused = take_broken_nearest(pool, estimate)
    assert_equal(Int(Pointer(to=reused[])), Int(layout_ptr))
    assert_equal(recycled_bytes(pool), UInt(0))

    remember_owned_cap(pool, reused, UInt(40), estimate + UInt(100))
    assert_equal(take_owned_cap(pool, reused), estimate + UInt(100))
    assert_equal(take_owned_cap(pool, reused), UInt(0))


def test_pool_rejects_over_budget_and_clear_drops_all_accounting() raises:
    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var layout_ptr = Pointer(to=owner[]).unsafe_origin_cast[MutUntrackedOrigin]()
    var gauge = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=Int(layout_ptr))
    var pool = empty_pool(gauge)
    assert_equal(push_rc_within_budget(pool, owner^, UInt(1)), UInt(0))
    var retained_owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    remember_owned_cap(pool, retained_owner, UInt(40), UInt(10000))
    assert_true(has_owned_caps(pool))
    clear_pool(pool)
    assert_equal(len_slots(pool), 0)
    assert_equal(recycled_bytes(pool), UInt(0))
    assert_equal(has_owned_caps(pool), False)


def test_pool_nearest_take_keeps_the_smallest_adequate_slot() raises:
    var gauge = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=1)
    var pool = empty_pool(gauge)
    var small = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var medium = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var large = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    assert_true(push_rc_deferred(pool, small^, UInt(84)))
    assert_true(push_rc_deferred(pool, medium^, UInt(184)))
    assert_true(push_rc_deferred(pool, large^, UInt(284)))
    assert_equal(recycled_bytes(pool), UInt(600))
    var reused = take_broken_nearest(pool, UInt(250))
    assert_equal(reused.count(), 1)
    assert_equal(recycled_bytes(pool), UInt(300))


def test_pool_rejects_shared_owner_without_clearing_it() raises:
    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    owner[].width = 17.0
    var external = owner.copy()
    var gauge = Pointer[UInt8, MutUntrackedOrigin](
        unsafe_from_address=Int(Pointer(to=external[]))
    )
    var pool = empty_pool(gauge)
    assert_equal(
        push_rc_within_budget(
            pool,
            owner^,
            stage2_heap_bytes(external[]) + shaped_heap_bytes(external[].shaped),
        ),
        UInt(0),
    )
    assert_equal(external.count(), 1)
    assert_equal(external[].width, 17.0)
    assert_equal(recycled_bytes(pool), UInt(0))


def test_cache_exposes_shared_tracker_and_recycle_pool_operations() raises:
    var cache = Cache[Int]()
    var entry = Entry[Int](23, UInt32(1), UInt32(90), UInt64(12))
    entry = entry.with_tracker_token(UInt(12))
    cache.insert(UInt64(120), entry)
    assert_equal(cache.tracked_active_bytes(), UInt64(90))
    cache.tracked_layout_adjust(UInt(12), Int64(10))
    assert_equal(cache.tracked_active_bytes(), UInt64(100))
    var removed = cache.remove(UInt64(120))
    assert_true(Bool(removed))
    assert_equal(cache.tracked_active_bytes(), UInt64(0))
    assert_equal(cache.tracker.detached_bytes(), UInt64(100))

    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var layout_ptr = Pointer(to=owner[]).unsafe_origin_cast[
        MutUntrackedOrigin
    ]()
    var estimate = stage2_heap_bytes(owner[]) + shaped_heap_bytes(
        owner[].shaped
    )
    cache.recycle_owned_layout(owner^)
    assert_equal(cache.recycled_bytes(), estimate)
    var reused = cache.take_recycled_layout(estimate)
    assert_true(Bool(reused))
    assert_equal(cache.recycled_bytes(), UInt(0))
    assert_equal(Int(Pointer(to=reused.value()[])), Int(layout_ptr))


def test_cache_handles_share_tracker_refcounts() raises:
    var shared = LayoutTrackerHandle.shared()
    var left = Cache[Int]()
    var right = Cache[Int]()
    left.use_tracker(shared)
    right.use_tracker(shared)
    var a = Entry[Int](1, UInt32(1), UInt32(100), UInt64(1))
    var b = Entry[Int](2, UInt32(1), UInt32(80), UInt64(2))
    left.insert(UInt64(101), a.with_tracker_token(UInt(77)))
    right.insert(UInt64(202), b.with_tracker_token(UInt(77)))
    assert_equal(left.tracked_active_bytes(), UInt64(100))
    assert_equal(right.tracked_active_bytes(), UInt64(100))
    _ = left.remove(UInt64(101))
    assert_equal(right.tracked_active_bytes(), UInt64(100))
    _ = right.remove(UInt64(202))
    assert_equal(left.tracked_active_bytes(), UInt64(0))
    assert_equal(left.tracker.detached_bytes(), UInt64(100))


def test_cached_elision_keeps_its_broken_layout_owner() raises:
    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var elision = CachedElision(owner, UInt(3), UInt(9))
    assert_equal(elision.head, UInt(3))
    assert_equal(elision.tail, UInt(9))
    assert_equal(elision.layout.count(), 1)
    assert_true(elision.layout_token() != 0)
    var cache = Cache[CachedElision]()
    cache.insert(
        UInt64(303),
        Entry[CachedElision](elision, UInt32(1), UInt32(48), UInt64(0))
            .with_tracker_token(elision.layout_token()),
    )
    assert_equal(cache.tracked_active_bytes(), UInt64(48))
    _ = cache.remove(UInt64(303))
    assert_equal(cache.tracker.detached_bytes(), UInt64(48))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
