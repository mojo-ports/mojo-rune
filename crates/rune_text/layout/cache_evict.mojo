# Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-text/src/layout/cache_evict.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Budgeted two-segment SLRU eviction for single-threaded layout caches."""

from std.collections import List, Optional
from std.bit import count_leading_zeros
from std.memory import ArcPointer

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.layout.cache.fast import ShapeIndex
from rune_text.layout.cache.mod import Cache, Entry
from rune_text.layout.cache.prob_ring import PROB_MAX_AGE_COMMITS


comptime PROB_STALE_BYTES: UInt = UInt(2) << UInt(20)
comptime SLRU_PROTECTED_NUM: UInt = 4
comptime SLRU_PROTECTED_DEN: UInt = 5


@fieldwise_init
struct Cutoff(Copyable, ImplicitlyCopyable):
    var age: UInt32
    var room: UInt

    def admit(mut self, age: UInt32, cost: UInt) -> Bool:
        if age < self.age:
            return True
        if age == self.age and cost <= self.room:
            self.room -= cost
            return True
        return False


def _sat_add(a: UInt, b: UInt) -> UInt:
    if UInt.max - a < b:
        return UInt.max
    return a + b


def _sat_mul(a: UInt, b: UInt) -> UInt:
    if b != 0 and a > UInt.max / b:
        return UInt.max
    return a * b


def _generation_delta(newer: UInt32, older: UInt32) -> UInt32:
    if newer >= older:
        return newer - older
    return UInt32(UInt64(newer) + UInt64(0x100000000) - UInt64(older))


def compute_cutoff(
    items: List[Tuple[UInt32, UInt]], budget: UInt
) -> Tuple[Cutoff, UInt, Optional[UInt]]:
    """Find a newest-first age cutoff in linear time using 8-bit radix narrowing."""
    if budget == 0:
        return (Cutoff(0, 0), 0, Optional[UInt](0) if len(items) == 0 else None)
    if len(items) == 0:
        return (Cutoff(UInt32.max, 0), 0, Optional[UInt](0))
    var min_age = items[0][0]
    var max_age = items[0][0]
    var total = items[0][1]
    for i in range(1, len(items)):
        min_age = min(min_age, items[i][0])
        max_age = max(max_age, items[i][0])
        total = _sat_add(total, items[i][1])
    if total <= budget:
        return (Cutoff(UInt32.max, 0), total, Optional[UInt](total))

    var prefix = UInt32(0)
    var mask = UInt32(0)
    var younger = UInt(0)
    var span = max_age - min_age
    if span > 0:
        var shift = ((UInt32(31) - UInt32(count_leading_zeros(span))) / UInt32(8)) * UInt32(8)
        var buckets = List[UInt](length=256, fill=0)
        while True:
            for item in items:
                var delta = item[0] - min_age
                if (delta & mask) == prefix:
                    var index = Int((delta >> shift) & UInt32(0xFF))
                    buckets[index] = _sat_add(buckets[index], item[1])
            var end = UInt((span >> shift) if mask == 0 else UInt32(255))
            for index in range(Int(end + UInt(1))):
                var next = _sat_add(younger, buckets[index])
                if next > budget:
                    prefix |= UInt32(index) << shift
                    mask |= UInt32(0xFF) << shift
                    break
                younger = next
            if shift == 0:
                break
            shift -= UInt32(8)
            for index in range(256):
                buckets[index] = 0

    var cutoff = min_age + prefix
    if cutoff == UInt32.max:
        return (Cutoff(UInt32.max, 0), total, Optional[UInt](total))
    return (Cutoff(cutoff, budget - min(budget, younger)), younger, None)


struct SlruPlan(Movable):
    var protected: Cutoff
    var probationary: Cutoff

    def __init__(out self, protected: Cutoff, probationary: Cutoff):
        self.protected = protected
        self.probationary = probationary

    @staticmethod
    def build(
        protected_items: List[Tuple[UInt32, UInt]],
        mut probationary_items: List[Tuple[UInt32, UInt]],
        entry_budget: UInt,
        probationary_cap: Optional[UInt],
    ) -> SlruPlan:
        var protected_cap = _sat_mul(entry_budget, SLRU_PROTECTED_NUM) / SLRU_PROTECTED_DEN
        if probationary_cap:
            var max_reserve = min(
                entry_budget / SLRU_PROTECTED_DEN, probationary_cap.value()
            )
            var reserve = compute_cutoff(probationary_items, max_reserve)
            var admitted_prob = reserve[1]
            if not reserve[2]:
                var sim = reserve[0]
                admitted_prob = 0
                for item in probationary_items:
                    if sim.admit(item[0], item[1]):
                        admitted_prob = _sat_add(admitted_prob, item[1])
            protected_cap = entry_budget - min(entry_budget, admitted_prob)

        var prot = compute_cutoff(protected_items, protected_cap)
        var prot_cutoff = prot[0]
        var prot_used = prot[1]
        if not prot[2]:
            var sim = prot_cutoff
            prot_used = 0
            for item in protected_items:
                if sim.admit(item[0], item[1]):
                    prot_used = _sat_add(prot_used, item[1])
                else:
                    probationary_items.append(item)
            prot_cutoff.room = min(
                prot_cutoff.room, prot_used - min(prot_used, prot[1])
            )
        var remaining = entry_budget - min(entry_budget, prot_used)
        var prob_budget = remaining
        if probationary_cap:
            prob_budget = min(prob_budget, probationary_cap.value())
        var prob = compute_cutoff(probationary_items, prob_budget)
        return SlruPlan(prot_cutoff, prob[0])

    def keep(mut self, age: UInt32, cost: UInt, is_promoted: Bool) -> Tuple[Bool, Bool]:
        if is_promoted and self.protected.admit(age, cost):
            return (True, True)
        return (self.probationary.admit(age, cost), False)


struct SlruScratch(Movable):
    var protected: List[Tuple[UInt32, UInt]]
    var probationary: List[Tuple[UInt32, UInt]]

    def __init__(out self):
        self.protected = List[Tuple[UInt32, UInt]]()
        self.probationary = List[Tuple[UInt32, UInt]]()

    def clear(mut self):
        self.protected.clear()
        self.probationary.clear()


def _is_over_age[T: ImplicitlyCopyable & Deinitable](
    entry: Entry[T], age: UInt32, max_age: Optional[UInt32]
) -> Bool:
    if max_age and age >= max_age.value():
        return True
    return not entry.is_promoted() and age > PROB_MAX_AGE_COMMITS


def evict_to[T: ImplicitlyCopyable & Deinitable](
    mut cache: Cache[T],
    generation: UInt32,
    budget: UInt,
    mut scratch: SlruScratch,
) raises:
    """Evicts stale unpinned entries to budget, preserving the newest 80% as protected."""
    var entry_budget = budget - min(budget, UInt(cache.map_bytes()))
    var expired = cache.take_expired_prob_ring(generation)
    var pinned_expired = False
    for item in expired:
        var current = cache.get(item[0])
        if not current:
            continue
        var entry = current.value()
        if entry.used != item[1] or entry.is_promoted():
            continue
        if entry.is_pinned():
            pinned_expired = True
        else:
            _ = cache.remove(item[0], False)
    if pinned_expired:
        cache.mark_prob_ring_overflow()

    var over_age = False
    var stale_bytes = UInt(0)
    for key in cache.keys():
        var current = cache.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, None):
            over_age = True
        else:
            stale_bytes = _sat_add(stale_bytes, UInt(entry.cost))
    if not over_age and stale_bytes <= entry_budget:
        cache.rebuild_prob_ring(generation)
        return

    scratch.clear()
    for key in cache.keys():
        var current = cache.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, None):
            continue
        var item = (age, UInt(entry.cost))
        if entry.is_promoted():
            scratch.protected.append(item)
        else:
            scratch.probationary.append(item)
    var plan = SlruPlan.build(
        scratch.protected, scratch.probationary, entry_budget, None
    )
    scratch.clear()

    for key in cache.keys():
        var current = cache.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, None):
            _ = cache.remove(key, False)
            continue
        var decision = plan.keep(age, UInt(entry.cost), entry.is_promoted())
        if not decision[0]:
            _ = cache.remove(key, False)
        elif decision[1] != entry.is_promoted():
            cache.replace_entry(key, entry.with_promoted(decision[1]))
    cache.rebuild_prob_ring(generation)


def evict_shared_slru_core[T: ImplicitlyCopyable & Deinitable, P: ImplicitlyCopyable & Deinitable](
    mut layouts: Cache[T],
    mut paragraphs: Cache[P],
    mut shapes: ShapeIndex,
    generation: UInt32,
    budget: UInt,
    max_age: Optional[UInt32],
    mut scratch: SlruScratch,
) raises:
    """Evicts stale unpinned entries from both caches under one byte budget."""
    scratch.clear()
    var stale_bytes = UInt(0)
    var prob_stale_bytes = UInt(0)
    var over_age = False

    for key in layouts.keys():
        var current = layouts.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, max_age):
            over_age = True
            continue
        var item = (age, UInt(entry.cost))
        stale_bytes = _sat_add(stale_bytes, item[1])
        if entry.is_promoted():
            scratch.protected.append(item)
        else:
            scratch.probationary.append(item)
            prob_stale_bytes = _sat_add(prob_stale_bytes, item[1])

    for key in paragraphs.keys():
        var current = paragraphs.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, max_age):
            over_age = True
            continue
        var item = (age, UInt(entry.cost))
        stale_bytes = _sat_add(stale_bytes, item[1])
        if entry.is_promoted():
            scratch.protected.append(item)
        else:
            scratch.probationary.append(item)
            prob_stale_bytes = _sat_add(prob_stale_bytes, item[1])

    var map_bytes = _sat_add(UInt(layouts.map_bytes()), UInt(paragraphs.map_bytes()))
    var entry_budget = budget - min(budget, map_bytes)
    var prob_cap = min(PROB_STALE_BYTES, entry_budget)
    if not over_age and stale_bytes <= entry_budget and prob_stale_bytes <= prob_cap:
        return

    var plan = SlruPlan.build(
        scratch.protected,
        scratch.probationary,
        entry_budget,
        Optional[UInt](prob_cap),
    )
    scratch.clear()

    for key in layouts.keys():
        var current = layouts.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, max_age):
            shapes.note_evicted(entry.shape, key)
            _ = layouts.remove(key, False)
            continue
        var decision = plan.keep(age, UInt(entry.cost), entry.is_promoted())
        if not decision[0]:
            shapes.note_evicted(entry.shape, key)
            _ = layouts.remove(key, False)
        elif decision[1] != entry.is_promoted():
            layouts.replace_entry(key, entry.with_promoted(decision[1]))

    for key in paragraphs.keys():
        var current = paragraphs.get(key)
        if not current:
            continue
        var entry = current.value()
        if entry.used == generation or entry.is_pinned():
            continue
        var age = _generation_delta(generation, entry.used)
        if _is_over_age(entry, age, max_age):
            _ = paragraphs.remove(key, False)
            continue
        var decision = plan.keep(age, UInt(entry.cost), entry.is_promoted())
        if not decision[0]:
            _ = paragraphs.remove(key, False)
        elif decision[1] != entry.is_promoted():
            paragraphs.replace_entry(key, entry.with_promoted(decision[1]))

    layouts.rebuild_prob_ring(generation)
    paragraphs.rebuild_prob_ring(generation)


def evict_shared_slru[P: ImplicitlyCopyable & Deinitable](
    mut layouts: Cache[ArcPointer[BrokenParagraph]],
    mut paragraphs: Cache[P],
    mut shapes: ShapeIndex,
    generation: UInt32,
    budget: UInt,
    max_age: Optional[UInt32],
    recycle: Bool,
    mut scratch: SlruScratch,
) raises:
    """Runs shared SLRU and transfers uniquely evicted `BrokenParagraph` owners to its pool."""
    var saved = List[
        Tuple[UInt64, Optional[ArcPointer[BrokenParagraph]]]
    ]()
    if recycle:
        for key in layouts.keys():
            var current = layouts.get(key)
            if current:
                saved.append((key, Optional[ArcPointer[BrokenParagraph]](current.value().value)))
    evict_shared_slru_core(
        layouts,
        paragraphs,
        shapes,
        generation,
        budget,
        max_age,
        scratch,
    )
    if recycle:
        for i in range(len(saved)):
            var key = saved[i][0]
            if layouts.contains_key(key):
                continue
            var owner = saved[i][1]
            saved[i] = (key, None)
            if owner:
                var layout = owner.value()
                layouts.recycle_owned_layout(layout^)
