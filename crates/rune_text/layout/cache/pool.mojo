# Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-text/src/layout/cache/pool.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded, single-owner paragraph recycling helpers.

Slots own `ArcPointer` handles in the shared 47.1 pool record, so recycled buffers stay alive
until a take transfers ownership back to the caller or a budget eviction drops the slot.
"""

from std.collections import Dict, List
from std.memory import ArcPointer, Pointer

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.layout.cache.tracker.mod import (
    shaped_heap_bytes,
    stage2_heap_bytes,
)
from rune_text.shared_types_47_1 import (
    BrokenParagraphPool,
    ParagraphLayout,
)


comptime RECYCLE_POOL_MAX_SLOTS: Int = 256
comptime RECYCLE_POOL_MAX_BYTES: UInt = UInt(512) << UInt(10)
comptime RECYCLE_MIN_EST_BYTES: UInt = 5120
comptime OWNED_CAPS_MAX: Int = 512


def _sat_add(a: UInt, b: UInt) -> UInt:
    if UInt.max - a < b:
        return UInt.max
    return a + b


def _ptr_key[T: Deinitable](owner: ArcPointer[T]) -> UInt:
    return UInt(Int(Pointer(to=owner[])))


def len_slots(pool: BrokenParagraphPool) -> Int:
    return len(pool.slots) + len(pool.shaped_slots)


def recycled_bytes(pool: BrokenParagraphPool) -> UInt:
    return pool.bytes


def new_broken_paragraph_pool(
    gauge: Pointer[UInt8, MutUntrackedOrigin],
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


def has_owned_caps(pool: BrokenParagraphPool) -> Bool:
    return len(pool.owned_caps) != 0


def remember_owned_cap(
    mut pool: BrokenParagraphPool,
    layout: ArcPointer[BrokenParagraph],
    text_len: UInt,
    cap: UInt,
):
    # `text_len` is retained for source/API parity; the Rust pool compares this override to the
    # measured Stage-2 capacity only.
    _ = text_len
    var estimate = stage2_heap_bytes(layout[])
    if cap <= estimate:
        return
    if len(pool.owned_caps) >= OWNED_CAPS_MAX:
        pool.owned_caps.clear()
    pool.owned_caps[_ptr_key(layout)] = cap


def take_owned_cap(
    mut pool: BrokenParagraphPool,
    layout: ArcPointer[BrokenParagraph],
) raises -> UInt:
    var key = _ptr_key(layout)
    if key not in pool.owned_caps:
        return 0
    return pool.owned_caps.pop(key)


def _drop_broken_slot(mut pool: BrokenParagraphPool, index: Int):
    var removed = pool.slots[index]
    for i in range(index, len(pool.slots) - 1):
        pool.slots[i] = pool.slots[i + 1]
    _ = pool.slots.pop()
    pool.bytes -= min(pool.bytes, removed[1])


def _make_room(mut pool: BrokenParagraphPool, cost: UInt):
    while (
        len_slots(pool) >= RECYCLE_POOL_MAX_SLOTS
        or _sat_add(pool.bytes, cost) > RECYCLE_POOL_MAX_BYTES
    ):
        if len(pool.shaped_slots) > len(pool.slots):
            var removed = pool.shaped_slots[0]
            for i in range(len(pool.shaped_slots) - 1):
                pool.shaped_slots[i] = pool.shaped_slots[i + 1]
            _ = pool.shaped_slots.pop()
            pool.bytes -= min(pool.bytes, removed[1])
        elif len(pool.slots) != 0:
            _drop_broken_slot(pool, 0)
        elif len(pool.shaped_slots) != 0:
            var removed = pool.shaped_slots[0]
            for i in range(len(pool.shaped_slots) - 1):
                pool.shaped_slots[i] = pool.shaped_slots[i + 1]
            _ = pool.shaped_slots.pop()
            pool.bytes -= min(pool.bytes, removed[1])
        else:
            break


def _push_broken_deferred(
    mut pool: BrokenParagraphPool,
    var layout: ArcPointer[BrokenParagraph],
    cost: UInt,
) -> Bool:
    if cost == 0 or cost > RECYCLE_POOL_MAX_BYTES or layout.count() != 1:
        return False
    _make_room(pool, cost)
    pool.slots.append((layout^, cost))
    pool.bytes += cost
    return True


def _select_broken_slot(pool: BrokenParagraphPool, want: UInt) -> Int:
    if len(pool.slots) == 0:
        return -1
    var base = max(want, RECYCLE_MIN_EST_BYTES)
    var max_cap = (
        UInt.max if base > UInt.max / UInt(4) else base * UInt(4)
    )
    var best_ge_index = -1
    var best_ge_cost = UInt.max
    var best_lt_index = -1
    var best_lt_cost = UInt(0)
    for i in range(len(pool.slots)):
        var cost = pool.slots[i][1]
        if cost > max_cap:
            continue
        if cost >= want:
            if cost < best_ge_cost:
                best_ge_index = i
                best_ge_cost = cost
        elif best_lt_index < 0 or cost >= best_lt_cost:
            best_lt_index = i
            best_lt_cost = cost
    return best_ge_index if best_ge_index >= 0 else best_lt_index


def push_rc_deferred(
    mut pool: BrokenParagraphPool,
    var layout: ArcPointer[BrokenParagraph],
    retained_floor: UInt,
) -> Bool:
    if layout.count() != 1 or layout[].redacted:
        return False
    layout[].clear()
    var retained = max(
        stage2_heap_bytes(layout[]), retained_floor
    ) + shaped_heap_bytes(layout[].shaped)
    return _push_broken_deferred(pool, layout^, retained)


def push_rc_within_budget(
    mut pool: BrokenParagraphPool,
    var layout: ArcPointer[BrokenParagraph],
    max_bytes: UInt,
) -> UInt:
    if layout.count() != 1 or layout[].redacted:
        return 0
    layout[].clear()
    var stage2 = stage2_heap_bytes(layout[])
    var shaped = shaped_heap_bytes(layout[].shaped)
    var retained = stage2 + shaped
    if (
        retained == 0
        or retained > max_bytes
        or retained > RECYCLE_POOL_MAX_BYTES
    ):
        return 0
    if not _push_broken_deferred(pool, layout^, retained):
        return 0
    return retained


def _take_owned_layout(
    mut owners: List[ArcPointer[BrokenParagraph]],
    pointer: Pointer[BrokenParagraph, MutUntrackedOrigin],
) raises -> Optional[ArcPointer[BrokenParagraph]]:
    for i in range(len(owners)):
        var owner = owners[i]
        if Int(Pointer(to=owner[])) != Int(pointer):
            continue
        for j in range(i, len(owners) - 1):
            owners[j] = owners[j + 1]
        _ = owners.pop()
        return Optional[ArcPointer[BrokenParagraph]](owner)
    return None


def take_broken_nearest(
    mut pool: BrokenParagraphPool, want: UInt
) raises -> ArcPointer[BrokenParagraph]:
    var index = _select_broken_slot(pool, want)
    if index < 0:
        raise Error("no recycled paragraph fits the requested capacity")
    var selected = pool.slots[index]
    _drop_broken_slot(pool, index)
    return selected[0]


def push_paragraph_deferred(
    mut pool: BrokenParagraphPool,
    paragraph: Pointer[ParagraphLayout, MutUntrackedOrigin],
    mut owners: List[ArcPointer[BrokenParagraph]],
) raises:
    var budget = RECYCLE_POOL_MAX_BYTES
    var count = 0
    for i in range(len(paragraph[].paragraphs)):
        ref item = paragraph[].paragraphs[i]
        if not item.is_shaped():
            continue
        var owned = _take_owned_layout(owners, item.layout)
        if not owned:
            continue
        var layout = owned.value()
        var retained_override = take_owned_cap(pool, layout)
        var retained = max(stage2_heap_bytes(layout[]), retained_override)
        if count >= RECYCLE_POOL_MAX_SLOTS or retained > budget:
            continue
        if push_rc_deferred(pool, layout^, retained):
            budget -= retained
            count += 1


def clear(mut pool: BrokenParagraphPool):
    pool.slots.clear()
    pool.shaped_slots.clear()
    pool.owned_caps.clear()
    pool.bytes = 0
