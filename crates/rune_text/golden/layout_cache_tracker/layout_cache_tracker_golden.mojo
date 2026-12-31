# Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-text/src/layout/cache/tracker.rs and pool.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import Dict, List
from std.memory import ArcPointer, Pointer
from std.sys import size_of

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.layout.cache.pool import (
    len_slots,
    push_rc_within_budget,
    recycled_bytes,
    take_broken_nearest,
)
from rune_text.layout.cache.tracker.mod import (
    LayoutTracker,
    apply_cost_delta,
    layout_heap_bytes,
    shaped_heap_bytes,
    stage2_heap_bytes,
)
from rune_text.layout.cache.mod import Cache, Entry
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


def main() raises:
    var up = apply_cost_delta(UInt32.max - UInt32(3), Int64(20))
    var down = apply_cost_delta(UInt32(5), Int64(-9))
    print(
        String(
            "cost_delta|",
            up[0],
            "|",
            up[1],
            "|",
            Int(up[2]),
            "|",
            down[0],
            "|",
            down[1],
            "|",
            Int(down[2]),
        )
    )

    var tracker = LayoutTracker()
    tracker.acquire_ptr(UInt(7), UInt32(100))
    tracker.acquire_ptr(UInt(7), UInt32(80))
    var refs = tracker.active_refs(UInt(7))
    tracker.release_ptr(UInt(7), False)
    var refs_after = tracker.active_refs(UInt(7))
    tracker.release_ptr(UInt(7), True)
    var active_after = tracker.active_bytes
    var kept = List[UInt]([UInt(7)])
    tracker.prune_detached(kept)
    var detached_kept = tracker.detached_bytes
    kept.clear()
    tracker.prune_detached(kept)
    print(
        String(
            "tracker|",
            refs,
            "|100|",
            refs_after,
            "|",
            active_after,
            "|",
            detached_kept,
            "|",
            tracker.detached_bytes,
        )
    )

    var adjust = LayoutTracker()
    adjust.acquire_ptr(UInt(9), UInt32(10))
    adjust.adjust_ptr(UInt(9), Int64(5))
    adjust.adjust_ptr(UInt(9), Int64(-6))
    var active = adjust.active_bytes
    adjust.release_ptr(UInt(9), True)
    adjust.adjust_ptr(UInt(9), Int64(4))
    print(String("adjust|", active, "|", adjust.detached_bytes))

    var empty_layout = BrokenParagraph.empty()
    var empty_shaped = ShapedParagraph.empty()
    var stage2 = stage2_heap_bytes(empty_layout)
    var shaped = shaped_heap_bytes(empty_shaped)
    print(
        String(
            "heap|", stage2, "|", shaped, "|", stage2 + shaped, "|",
            layout_heap_bytes(empty_layout),
        )
    )

    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var layout_ptr = Pointer(to=owner[]).unsafe_origin_cast[
        MutUntrackedOrigin
    ]()
    var gauge = Pointer[UInt8, MutUntrackedOrigin](
        unsafe_from_address=Int(layout_ptr)
    )
    var pool = empty_pool(gauge)
    var estimate = stage2_heap_bytes(owner[]) + shaped_heap_bytes(
        owner[].shaped
    )
    var admitted = push_rc_within_budget(pool, owner^, estimate)
    var slots = len_slots(pool)
    var retained = recycled_bytes(pool)
    var reused = take_broken_nearest(pool, admitted)
    _ = reused
    print(
        String(
            "pool|",
            admitted,
            "|",
            slots,
            "|",
            retained,
            "|",
            recycled_bytes(pool),
        )
    )
    var reject_owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var rejected = push_rc_within_budget(pool, reject_owner^, UInt(1))
    print(String("pool_reject|", rejected, "|", recycled_bytes(pool)))

    var cache = Cache[Int]()
    var entry = Entry[Int](23, UInt32(1), UInt32(90), UInt64(12))
    entry = entry.with_tracker_token(UInt(12))
    cache.insert(UInt64(120), entry)
    var cache_active = cache.tracked_active_bytes()
    _ = cache.remove(UInt64(120))
    print(
        String(
            "cache_tracker|",
            cache_active,
            "|",
            cache.tracked_active_bytes(),
            "|",
            cache.tracker.detached_bytes(),
        )
    )
