# SLRU cutoff and cache eviction behavior from layout/cache_evict.rs.
from std.collections import List, Optional
from std.memory import ArcPointer
from std.testing import TestSuite, assert_equal, assert_true

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.layout.cache.mod import Cache, Entry
from rune_text.layout.cache.fast import ShapeIndex
from rune_text.layout.cache.prob_ring import ProbRing
from rune_text.layout.cache_evict import (
    Cutoff,
    SlruScratch,
    compute_cutoff,
    evict_to,
    evict_shared_slru,
    evict_shared_slru_core,
)


def reference_cutoff(
    items: List[Tuple[UInt32, UInt]], budget: UInt
) -> Tuple[Cutoff, UInt, Optional[UInt]]:
    if budget == 0:
        return (Cutoff(0, 0), 0, Optional[UInt](0) if len(items) == 0 else None)
    var sorted = List[Tuple[UInt32, UInt]]()
    for item in items:
        sorted.append(item)
    for i in range(1, len(sorted)):
        var j = i
        while j > 0 and sorted[j][0] < sorted[j - 1][0]:
            var prev = sorted[j - 1]
            sorted[j - 1] = sorted[j]
            sorted[j] = prev
            j -= 1
    var younger = UInt(0)
    var kept = UInt(0)
    var cutoff = UInt32.max
    for i in range(len(sorted)):
        if i > 0 and sorted[i - 1][0] != sorted[i][0]:
            younger = kept
        if UInt.max - kept < sorted[i][1]:
            kept = UInt.max
        else:
            kept += sorted[i][1]
        if kept > budget:
            cutoff = sorted[i][0]
            break
    if cutoff == UInt32.max:
        return (Cutoff(UInt32.max, 0), kept, Optional[UInt](kept))
    return (Cutoff(cutoff, budget - min(budget, younger)), younger, None)


def assert_matches_reference(
    items: List[Tuple[UInt32, UInt]], budget: UInt
 ) raises:
    var actual = compute_cutoff(items, budget)
    var expected = reference_cutoff(items, budget)
    assert_equal(actual[0].age, expected[0].age)
    assert_equal(actual[0].room, expected[0].room)
    assert_equal(actual[1], expected[1])
    assert_equal(Bool(actual[2]), Bool(expected[2]))
    if actual[2] and expected[2]:
        assert_equal(actual[2].value(), expected[2].value())


def next_random(mut state: UInt64) -> UInt64:
    state ^= state << 13
    state ^= state >> 7
    state ^= state << 17
    return state


def next_test_age(mut state: UInt64, step: Int) -> UInt32:
    if step % 4 == 0:
        return UInt32(next_random(state) % UInt64(4))
    if step % 4 == 1:
        return UInt32(240) + UInt32(next_random(state) % UInt64(40))
    if step % 4 == 2:
        var high = UInt32(next_random(state) % UInt64(4)) * UInt32(256)
        return high + UInt32(next_random(state) % UInt64(4))
    return UInt32(next_random(state) % UInt64(UInt32.max))


def broken_addr(owner: ArcPointer[BrokenParagraph]) -> Int:
    return Int(Pointer(to=owner[]))


def test_compute_cutoff_matches_sorted_reference_across_edges() raises:
    var cases = List[List[Tuple[UInt32, UInt]]]()
    var budgets = List[UInt]()
    cases.append(List[Tuple[UInt32, UInt]]())
    budgets.append(0)
    cases.append(List[Tuple[UInt32, UInt]]())
    budgets.append(10)
    cases.append(List[Tuple[UInt32, UInt]]())
    budgets.append(UInt.max)
    var zero_cost = List[Tuple[UInt32, UInt]]()
    zero_cost.append((UInt32(0), UInt(0)))
    cases.append(zero_cost^)
    budgets.append(0)
    var zero = List[Tuple[UInt32, UInt]]()
    zero.append((UInt32(5), UInt(10)))
    cases.append(zero^)
    budgets.append(0)
    var exact = List[Tuple[UInt32, UInt]]()
    exact.append((UInt32(3), UInt(4)))
    exact.append((UInt32(1), UInt(6)))
    cases.append(exact^)
    budgets.append(10)
    var slack = List[Tuple[UInt32, UInt]]()
    slack.append((UInt32(3), UInt(4)))
    slack.append((UInt32(1), UInt(6)))
    cases.append(slack^)
    budgets.append(25)
    var tie = List[Tuple[UInt32, UInt]]()
    tie.append((UInt32(7), UInt(4)))
    tie.append((UInt32(7), UInt(4)))
    tie.append((UInt32(7), UInt(4)))
    cases.append(tie^)
    budgets.append(10)
    var middle = List[Tuple[UInt32, UInt]]()
    middle.append((UInt32(1), UInt(10)))
    middle.append((UInt32(2), UInt(0)))
    middle.append((UInt32(3), UInt(1)))
    cases.append(middle^)
    budgets.append(10)
    var split_exact = List[Tuple[UInt32, UInt]]()
    split_exact.append((UInt32(256), UInt(30)))
    split_exact.append((UInt32(250), UInt(10)))
    split_exact.append((UInt32(260), UInt(40)))
    split_exact.append((UInt32(255), UInt(20)))
    cases.append(split_exact^)
    budgets.append(30)
    var boundary = List[Tuple[UInt32, UInt]]()
    boundary.append((UInt32(256), UInt(30)))
    boundary.append((UInt32(250), UInt(10)))
    boundary.append((UInt32(260), UInt(40)))
    boundary.append((UInt32(255), UInt(20)))
    cases.append(boundary^)
    budgets.append(29)
    var span_255 = List[Tuple[UInt32, UInt]]()
    span_255.append((UInt32(255), UInt(10)))
    span_255.append((UInt32(0), UInt(5)))
    cases.append(span_255^)
    budgets.append(5)
    var span_256 = List[Tuple[UInt32, UInt]]()
    span_256.append((UInt32(256), UInt(10)))
    span_256.append((UInt32(0), UInt(5)))
    span_256.append((UInt32(255), UInt(7)))
    cases.append(span_256^)
    budgets.append(12)
    var span_256_first = List[Tuple[UInt32, UInt]]()
    span_256_first.append((UInt32(256), UInt(10)))
    span_256_first.append((UInt32(0), UInt(5)))
    span_256_first.append((UInt32(255), UInt(7)))
    cases.append(span_256_first^)
    budgets.append(5)
    var span_100k = List[Tuple[UInt32, UInt]]()
    span_100k.append((UInt32(100000), UInt(9)))
    span_100k.append((UInt32(50000), UInt(6)))
    span_100k.append((UInt32(0), UInt(4)))
    span_100k.append((UInt32(50000), UInt(5)))
    cases.append(span_100k^)
    budgets.append(14)
    var max_minus_one = List[Tuple[UInt32, UInt]]()
    max_minus_one.append((UInt32.max - UInt32(1), UInt(100)))
    max_minus_one.append((UInt32(0), UInt(10)))
    max_minus_one.append((UInt32(500), UInt(20)))
    cases.append(max_minus_one^)
    budgets.append(25)
    var max_all_fit = List[Tuple[UInt32, UInt]]()
    max_all_fit.append((UInt32.max, UInt(10)))
    max_all_fit.append((UInt32(1), UInt(5)))
    cases.append(max_all_fit^)
    budgets.append(20)
    var max_single_overflow = List[Tuple[UInt32, UInt]]()
    max_single_overflow.append((UInt32.max, UInt(100)))
    cases.append(max_single_overflow^)
    budgets.append(50)
    var max_present_before_cutoff = List[Tuple[UInt32, UInt]]()
    max_present_before_cutoff.append((UInt32.max, UInt(40)))
    max_present_before_cutoff.append((UInt32(1), UInt(60)))
    cases.append(max_present_before_cutoff^)
    budgets.append(50)
    var wrap = List[Tuple[UInt32, UInt]]()
    wrap.append((UInt32(0), UInt(10)))
    wrap.append((UInt32.max, UInt(100)))
    cases.append(wrap^)
    budgets.append(50)
    var sat = List[Tuple[UInt32, UInt]]()
    sat.append((UInt32(1), UInt(UInt.max - 1)))
    sat.append((UInt32(2), UInt(100)))
    cases.append(sat^)
    budgets.append(UInt.max - 2)
    var all_fit_max_budget = List[Tuple[UInt32, UInt]]()
    all_fit_max_budget.append((UInt32(1), UInt.max - 1))
    all_fit_max_budget.append((UInt32(2), UInt(100)))
    cases.append(all_fit_max_budget^)
    budgets.append(UInt.max)
    var sat_tie = List[Tuple[UInt32, UInt]]()
    sat_tie.append((UInt32(1), UInt.max - 1))
    sat_tie.append((UInt32(2), UInt(100)))
    cases.append(sat_tie^)
    budgets.append(UInt.max - 1)
    var sat_split = List[Tuple[UInt32, UInt]]()
    sat_split.append((UInt32(1), UInt.max - 1))
    sat_split.append((UInt32(2), UInt(100)))
    cases.append(sat_split^)
    budgets.append(UInt.max - 2)
    var bucket_sat_low = List[Tuple[UInt32, UInt]]()
    bucket_sat_low.append((UInt32(0), UInt(10)))
    bucket_sat_low.append((UInt32(256), UInt.max - 5))
    bucket_sat_low.append((UInt32(257), UInt(20)))
    bucket_sat_low.append((UInt32(512), UInt(1)))
    cases.append(bucket_sat_low^)
    budgets.append(10)
    var bucket_sat_high = List[Tuple[UInt32, UInt]]()
    bucket_sat_high.append((UInt32(0), UInt(10)))
    bucket_sat_high.append((UInt32(256), UInt.max - 5))
    bucket_sat_high.append((UInt32(257), UInt(20)))
    bucket_sat_high.append((UInt32(512), UInt(1)))
    cases.append(bucket_sat_high^)
    budgets.append(UInt.max - 1)
    for i in range(len(cases)):
        assert_matches_reference(cases[i], budgets[i])

    var duplicate_max = List[Tuple[UInt32, UInt]]()
    duplicate_max.append((UInt32.max, UInt(40)))
    duplicate_max.append((UInt32.max, UInt(40)))
    duplicate_max.append((UInt32.max, UInt(40)))
    var duplicate_result = compute_cutoff(duplicate_max, UInt(50))
    assert_equal(duplicate_result[0].age, UInt32.max)
    assert_equal(duplicate_result[0].room, UInt(0))
    assert_equal(duplicate_result[1], UInt(120))
    assert_true(Bool(duplicate_result[2]))
    assert_equal(duplicate_result[2].value(), UInt(120))

    # Upstream's fixed-seed xorshift sweep over narrow and full-u32 age spans.
    var state = UInt64(0x9E3779B97F4A7C15)
    for step in range(256):
        var count = Int(next_random(state) % UInt64(32))
        var items = List[Tuple[UInt32, UInt]]()
        for _ in range(count):
            var age = next_test_age(state, step)
            var cost = UInt(next_random(state) % UInt64(128))
            items.append((age, cost))
        var budget = UInt(0)
        if step % 9 != 0:
            budget = UInt(next_random(state) % UInt64(2048))
        assert_matches_reference(items, budget)


def test_prob_ring_expiry_and_generation_collision() raises:
    var ring = ProbRing()
    assert_true(ring.push(UInt64(7), UInt32(10)))
    assert_equal(ring.push(UInt64(8), UInt32(14)), False)
    assert_true(ring.has_expired(UInt32(12)))
    var expired = ring.take_expired(UInt32(12))
    assert_equal(len(expired), 1)
    assert_equal(expired[0][0], UInt64(7))
    assert_equal(expired[0][1], UInt32(10))
    assert_equal(ring.len(), 0)


def test_prob_ring_releases_spike_capacity_after_drain() raises:
    var ring = ProbRing()
    for key in range(600):
        assert_true(ring.push(UInt64(key), UInt32(4)))
    var before = ring.heap_bytes()
    var expired = ring.take_expired(UInt32(6))
    assert_equal(len(expired), 600)
    assert_equal(ring.len(), 0)
    assert_true(ring.heap_bytes() < before)


def test_evict_to_handles_generation_wrap() raises:
    var cache = Cache[Int]()
    cache.insert(
        UInt64(1),
        Entry[Int](1, UInt32.max, UInt32(20), UInt64(0)),
    )
    var scratch = SlruScratch()
    evict_to(cache, UInt32(0), UInt(20), scratch)
    assert_true(cache.contains_key(UInt64(1)))
    evict_to(cache, UInt32(1), UInt(20), scratch)
    assert_equal(cache.contains_key(UInt64(1)), False)


def test_evict_to_preserves_current_and_pinned_entries() raises:
    var cache = Cache[Int]()
    cache.insert(UInt64(1), Entry[Int](1, UInt32(10), UInt32(100), UInt64(0)))
    cache.insert(UInt64(2), Entry[Int](2, UInt32(9), UInt32(80), UInt64(0)).with_promoted(True))
    cache.insert(UInt64(3), Entry[Int](3, UInt32(9), UInt32(80), UInt64(0)))
    cache.insert(UInt64(4), Entry[Int](4, UInt32(8), UInt32(80), UInt64(0)).with_pinned(True))
    var scratch = SlruScratch()
    evict_to(cache, UInt32(10), UInt(150), scratch)
    assert_true(cache.contains_key(UInt64(1)))
    assert_true(cache.contains_key(UInt64(2)))
    assert_true(cache.contains_key(UInt64(4)))
    assert_equal(cache.contains_key(UInt64(3)), False)


def test_shared_slru_obeys_joint_budget_and_updates_shapes() raises:
    var layouts = Cache[Int]()
    var paragraphs = Cache[Int]()
    var shapes = ShapeIndex()
    layouts.insert(
        UInt64(1), Entry[Int](1, UInt32(10), UInt32(30), UInt64(101))
    )
    layouts.insert(
        UInt64(2),
        Entry[Int](2, UInt32(8), UInt32(150), UInt64(102)).with_promoted(True),
    )
    layouts.insert(UInt64(3), Entry[Int](3, UInt32(9), UInt32(20), UInt64(103)))
    layouts.insert(UInt64(4), Entry[Int](4, UInt32(9), UInt32(20), UInt64(104)))
    paragraphs.insert(
        UInt64(5), Entry[Int](5, UInt32(9), UInt32(20), UInt64(105))
    )
    paragraphs.insert(
        UInt64(6),
        Entry[Int](6, UInt32(8), UInt32(20), UInt64(106)).with_pinned(True),
    )
    for key in range(101, 105):
        _ = shapes.insert(UInt64(key), UInt64(key - 100))

    var scratch = SlruScratch()
    evict_shared_slru_core(
        layouts,
        paragraphs,
        shapes,
        UInt32(10),
        UInt(200),
        None,
        scratch,
    )

    assert_true(layouts.contains_key(UInt64(1)))
    assert_true(layouts.contains_key(UInt64(2)))
    assert_true(paragraphs.contains_key(UInt64(6)))
    var probationary_kept = 0
    probationary_kept += Int(layouts.contains_key(UInt64(3)))
    probationary_kept += Int(layouts.contains_key(UInt64(4)))
    probationary_kept += Int(paragraphs.contains_key(UInt64(5)))
    assert_equal(probationary_kept, 2)
    assert_true(layouts.total_bytes() + paragraphs.total_bytes() <= UInt64(240))
    assert_equal(Bool(shapes.get(UInt64(103))), layouts.contains_key(UInt64(3)))
    assert_equal(Bool(shapes.get(UInt64(104))), layouts.contains_key(UInt64(4)))
    assert_equal(
        shapes.len(),
        2 + Int(layouts.contains_key(UInt64(3)))
        + Int(layouts.contains_key(UInt64(4))),
    )


def test_shared_slru_recycles_unique_evicted_layout() raises:
    var layouts = Cache[ArcPointer[BrokenParagraph]]()
    var paragraphs = Cache[Int]()
    var shapes = ShapeIndex()
    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var owner_addr = broken_addr(owner)
    layouts.insert(
        UInt64(7),
        Entry[ArcPointer[BrokenParagraph]](
            owner, UInt32.max, UInt32(64), UInt64(77)
        ),
    )
    owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    assert_equal(owner.count(), 1)
    _ = shapes.insert(UInt64(77), UInt64(7))
    var scratch = SlruScratch()
    evict_shared_slru(
        layouts,
        paragraphs,
        shapes,
        UInt32(1),
        UInt(0),
        None,
        True,
        scratch,
    )
    assert_equal(layouts.len(), 0)
    assert_equal(shapes.len(), 0)
    assert_true(layouts.recycled_bytes() > UInt(0))
    var recycled = layouts.take_recycled_layout(UInt(0))
    assert_true(Bool(recycled))
    assert_equal(len(recycled.value()[].lines), 0)
    assert_equal(broken_addr(recycled.value()), owner_addr)


def test_shared_slru_does_not_recycle_externally_held_layout() raises:
    var layouts = Cache[ArcPointer[BrokenParagraph]]()
    var paragraphs = Cache[Int]()
    var shapes = ShapeIndex()
    var owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var held = owner
    layouts.insert(
        UInt64(8),
        Entry[ArcPointer[BrokenParagraph]](
            owner, UInt32.max, UInt32(64), UInt64(78)
        ),
    )
    owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    assert_equal(owner.count(), 1)
    assert_equal(held.count(), 2)
    _ = shapes.insert(UInt64(78), UInt64(8))
    var scratch = SlruScratch()
    evict_shared_slru(
        layouts,
        paragraphs,
        shapes,
        UInt32(1),
        UInt(0),
        None,
        True,
        scratch,
    )
    assert_equal(layouts.len(), 0)
    assert_equal(layouts.recycled_bytes(), UInt(0))
    assert_equal(held.count(), 1)
    assert_equal(len(held[].lines), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
