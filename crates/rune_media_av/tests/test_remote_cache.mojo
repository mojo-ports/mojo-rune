# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/cache_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 154.14 test port: 5 upstream tests, all 5 ported.
# Ported:
#   lru_cache_enforces_memory_byte_and_chunk_budgets
#   disk_spill_promotes_evicted_chunks_and_enforces_disk_budget (libc file calls, no threads)
#   disk_spill_rejects_tampered_size_and_non_regular_files (libc file calls, symlink, mode 0600)
#   seek_coalescer_plans_sequential_lookahead_and_invalidates_on_seek
#   coalesce_spans_merges_adjacent_and_splits_oversized
# Thread rule: none of the ported tests use threads, atomics or locks.
from std.ffi import external_call
from std.os import listdir, stat
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.time import perf_counter_ns

from rune_media_av.remote.cache import (
    ChunkCache,
    ChunkCacheConfig,
    INSERT_INSERTED,
    INSERT_REPLACED,
    INSERT_TOO_LARGE,
    _cstr,
    disk_remove_dir,
    disk_remove_file,
    disk_write_new_file,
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


def _unique_dir(tag: String) -> String:
    """A fresh path under /tmp for one test's disk spill (the cache creates it)."""
    var pid = Int(external_call["getpid", Int32]())
    var seq = Int(perf_counter_ns() % 1000000000)
    return "/tmp/rune_media_remote_cache_" + tag + "_" + String(pid) + "_" + String(seq)


def _find_file_ending(dir: String, suffix: String) raises -> String:
    for name in listdir(dir):
        var n = String(name)
        if n.endswith(suffix):
            return dir + "/" + n
    raise Error("no file ending with " + suffix + " in " + dir)


def test_disk_spill_promotes_evicted_chunks_and_enforces_disk_budget() raises:
    var dir = _unique_dir("spill")
    var config = ChunkCacheConfig(64, 128, 2, Optional[String](dir), UInt64(128), True)
    var cache = ChunkCache.new(config^, "https://cdn.example.com/clip.mp4")

    assert_equal(cache.insert(0, _filled(64, 10)), INSERT_INSERTED)
    assert_equal(cache.insert(1, _filled(64, 11)), INSERT_INSERTED)
    # Evicts chunk 0 -> spills chunk 0 to disk.
    assert_equal(cache.insert(2, _filled(64, 12)), INSERT_INSERTED)
    assert_false(cache.contains_in_memory(0))
    assert_true(cache.contains(0))
    assert_equal(cache.snapshot_stats().disk_chunks, 1)
    assert_equal(cache.snapshot_stats().disk_bytes, UInt64(64))

    # Reading chunk 0 promotes it from disk back into RAM (evicting chunk 1 to disk).
    var restored = cache.get(0)
    assert_true(Bool(restored))
    assert_equal(len(restored.value()), 64)
    assert_true(_all_equal(restored.value(), 10))
    assert_equal(cache.snapshot_stats().disk_hits, UInt64(1))
    assert_true(cache.contains_in_memory(0))

    # Inserting 3 more chunks exercises the disk eviction ceiling (disk_bytes never above 128).
    for idx in range(3, 6):
        _ = cache.insert(UInt64(idx), _filled(64, UInt8(idx)))
        assert_true(cache.snapshot_stats().disk_bytes <= 128)
    assert_true(cache.snapshot_stats().disk_evictions >= 1)

    cache.close()
    disk_remove_dir(dir)


def test_disk_spill_rejects_tampered_size_and_non_regular_files() raises:
    var dir = _unique_dir("tamper")
    var config = ChunkCacheConfig(64, 64, 1, Optional[String](dir), UInt64(256), True)
    var cache = ChunkCache.new(config^, "https://cdn.example.com/tamper.mp4")
    assert_equal(cache.insert(0, _filled(64, 7)), INSERT_INSERTED)
    assert_equal(cache.insert(1, _filled(64, 8)), INSERT_INSERTED)
    assert_equal(cache.snapshot_stats().disk_chunks, 1)

    var spilled = _find_file_ending(dir, ".bin")
    assert_equal(Int(stat(spilled).st_mode) & 0o777, 0o600)

    # Appending bytes beyond the recorded chunk length must be rejected by the bounded read.
    disk_remove_file(spilled)
    assert_true(disk_write_new_file(spilled, _filled(128, 7)))
    var first = cache.get(0)
    assert_false(Bool(first))
    assert_equal(cache.snapshot_stats().disk_chunks, 0)
    disk_remove_file(spilled)

    # Re-spill chunk 1, then replace it with a symlink and verify the symlink is rejected.
    assert_equal(cache.insert(2, _filled(64, 9)), INSERT_INSERTED)
    var target = dir + "/symlink_target.bin"
    assert_true(disk_write_new_file(target, _filled(64, 8)))
    var chunk1 = _find_file_ending(dir, "0000000000000001.bin")
    disk_remove_file(chunk1)
    var t_c = _cstr(target)
    var l_c = _cstr(chunk1)
    var s = external_call["symlink", Int32, Int, Int](Int(t_c.unsafe_ptr()), Int(l_c.unsafe_ptr()))
    _ = len(t_c) + len(l_c)
    assert_equal(Int(s), 0)
    var second = cache.get(1)
    assert_false(Bool(second))
    assert_equal(cache.snapshot_stats().disk_chunks, 0)

    disk_remove_file(chunk1)
    disk_remove_file(target)
    cache.close()
    disk_remove_dir(dir)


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
