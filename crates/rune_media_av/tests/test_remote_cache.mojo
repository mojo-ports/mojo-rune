# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/cache_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 154.14 test port: 5 upstream tests, 3 ported, 2 not ported.
# Ported (3):
#   lru_cache_enforces_memory_byte_and_chunk_budgets
#   seek_coalescer_plans_sequential_lookahead_and_invalidates_on_seek
#   coalesce_spans_merges_adjacent_and_splits_oversized
# Not ported (2), reason: both use the optional disk spill (`disk_cache_dir`), which is
#   deferred in remote/cache.mojo because Mojo 1.3 std.os has no rename/remove/unlink. They also
#   need temp directories, mode 0600 checks and symlinks (file-system and platform APIs):
#   disk_spill_promotes_evicted_chunks_and_enforces_disk_budget
#   disk_spill_rejects_tampered_size_and_non_regular_files
# Thread rule: none of the ported tests use threads, atomics or locks.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_media_av.remote.cache import (
    ChunkCache,
    ChunkCacheConfig,
    INSERT_INSERTED,
    INSERT_REPLACED,
    INSERT_TOO_LARGE,
)
from rune_media_av.remote.prefetch import (
    PrefetchConfig,
    RangeSpan,
    SeekCoalescer,
    coalesce_spans,
)
from rune_media_av.remote.protocol import ByteRange


def _filled(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(v)
    return out^


def _all_equal(data: List[UInt8], v: UInt8) -> Bool:
    for i in range(len(data)):
        if data[i] != v:
            return False
    return True


def test_lru_cache_enforces_memory_byte_and_chunk_budgets() raises:
    # max_memory_bytes 192 = at most 3 chunks of 64 B.
    var config = ChunkCacheConfig(64, 192, 10, None, 0, True)
    var cache = ChunkCache.new(config^, "test-lru")

    assert_equal(cache.insert(0, _filled(64, 1)), INSERT_INSERTED)
    assert_equal(cache.insert(1, _filled(64, 2)), INSERT_INSERTED)
    assert_equal(cache.insert(2, _filled(64, 3)), INSERT_INSERTED)

    # Touch chunk 0 so chunk 1 becomes the least recently used.
    var touched = cache.get(0)
    assert_true(Bool(touched))
    assert_true(_all_equal(touched.value(), 1))
    assert_equal(len(touched.value()), 64)

    # Inserting chunk 3 must evict chunk 1 (not chunk 0).
    assert_equal(cache.insert(3, _filled(64, 4)), INSERT_INSERTED)
    assert_true(cache.contains_in_memory(0))
    assert_false(cache.contains_in_memory(1))
    assert_true(cache.contains_in_memory(2))
    assert_true(cache.contains_in_memory(3))

    var stats = cache.snapshot_stats()
    assert_equal(stats.memory_bytes, 192)
    assert_equal(stats.memory_chunks, 3)
    assert_equal(stats.evictions, 1)
    assert_equal(stats.memory_hits, 1)

    # Oversized single chunk is rejected without disturbing existing entries.
    assert_equal(cache.insert(9, _filled(256, 9)), INSERT_TOO_LARGE)
    assert_equal(cache.snapshot_stats().memory_bytes, 192)

    # Replacing an existing entry updates bytes cleanly.
    assert_equal(cache.insert(2, _filled(32, 8)), INSERT_REPLACED)
    assert_equal(cache.snapshot_stats().memory_bytes, 160)

    cache.invalidate_all()
    assert_equal(cache.snapshot_stats().memory_bytes, 0)
    assert_equal(cache.snapshot_stats().memory_chunks, 0)
    assert_equal(cache.snapshot_stats().invalidations, 1)


def test_seek_coalescer_plans_sequential_lookahead_and_invalidates_on_seek() raises:
    var coalescer = SeekCoalescer(PrefetchConfig(2, 4, 128))
    var none = List[UInt64]()
    var cached_zero = List[UInt64]()
    cached_zero.append(0)
    var cached_low = List[UInt64]()
    for i in range(4):
        cached_low.append(UInt64(i))

    # First read at offset 0 (no prior read yet -> no lookahead yet).
    var p1 = coalescer.plan_read(0, 64, 1024, 64, 4096, none)
    assert_false(p1.is_seek)
    assert_equal(len(p1.fetch_ranges), 1)
    assert_equal(p1.fetch_ranges[0].start(), 0)
    assert_equal(p1.fetch_ranges[0].end(), 63)

    # Sequential read at offset 64 -> 2-chunk lookahead, coalesced into one Range.
    var p2 = coalescer.plan_read(64, 64, 1024, 64, 4096, cached_zero)
    assert_false(p2.is_seek)
    assert_equal(p2.generation, p1.generation)
    assert_equal(len(p2.fetch_ranges), 1)
    assert_equal(p2.fetch_ranges[0].start(), 64)
    assert_equal(p2.fetch_ranges[0].end(), 255)

    # Random seek to offset 768 -> bumps generation and fetches only the target chunk.
    var p3 = coalescer.plan_read(768, 64, 1024, 64, 4096, cached_low)
    assert_true(p3.is_seek)
    assert_true(p3.generation != p2.generation)
    assert_equal(len(p3.fetch_ranges), 1)
    assert_equal(p3.fetch_ranges[0].start(), 768)
    assert_equal(p3.fetch_ranges[0].end(), 831)

    var gen_after_notify = coalescer.notify_seek(512)
    assert_true(gen_after_notify != p3.generation)


def test_coalesce_spans_merges_adjacent_and_splits_oversized() raises:
    var spans = List[RangeSpan]()
    spans.append(RangeSpan(500, 100))
    spans.append(RangeSpan(0, 100))
    spans.append(RangeSpan(120, 80))  # gap of 20 <= 64 -> merged with [0..100)
    var merged = coalesce_spans(spans, 64, 256, 1000)
    assert_equal(len(merged), 2)
    assert_equal(merged[0].start(), 0)
    assert_equal(merged[0].end(), 199)
    assert_equal(merged[1].start(), 500)
    assert_equal(merged[1].end(), 599)

    # Oversized single span splits strictly at max_span_bytes.
    var one = List[RangeSpan]()
    one.append(RangeSpan(0, 600))
    var split = coalesce_spans(one, 0, 256, 1000)
    assert_equal(len(split), 3)
    assert_equal(split[0].start(), 0)
    assert_equal(split[0].end(), 255)
    assert_equal(split[1].start(), 256)
    assert_equal(split[1].end(), 511)
    assert_equal(split[2].start(), 512)
    assert_equal(split[2].end(), 599)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
