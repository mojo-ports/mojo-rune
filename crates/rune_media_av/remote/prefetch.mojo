# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/prefetch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Seek coalescing and bounded sequential lookahead planning for HTTP `Range` media streams
(step 154.14 scope).

Deviations:
- Rust `impl Fn(u64) -> bool` `is_cached` callback becomes `cached: List[UInt64]`, the chunk
  indices already resident (Mojo 1.3 has no closures). Membership is a linear scan.
- Rust `Option<u64> last_end` becomes `has_last: Bool` plus `last_end: UInt64`.
- `rune_core::sort::small_sort_unstable_by` becomes an insertion sort on `(start, end)` pairs
  (same ordering, the input is small).
- Rust `Result` returns from `ByteRange::new` that the Rust code drops with `if let Ok` are
  dropped with a bare `except`.
"""

from rune_media_av.remote.mod import RemoteError, invalid_config
from rune_media_av.remote.protocol import ByteRange

comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF
comptime MAX_COALESCE_CHUNKS_CAP: Int = 16


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    if a > U64_MAX - b:
        return U64_MAX
    return a + b


def _sat_mul(a: UInt64, b: UInt64) -> UInt64:
    if a != 0 and b > U64_MAX // a:
        return U64_MAX
    return a * b


def _is_cached(cached: List[UInt64], idx: UInt64) -> Bool:
    for i in range(len(cached)):
        if cached[i] == idx:
            return True
    return False


struct PrefetchConfig(Copyable, Movable, ImplicitlyCopyable):
    """Rust `PrefetchConfig`."""

    var lookahead_chunks: Int
    var max_coalesce_chunks: Int
    var max_coalesce_gap_bytes: UInt64

    def __init__(
        out self,
        lookahead_chunks: Int,
        max_coalesce_chunks: Int,
        max_coalesce_gap_bytes: UInt64,
    ):
        self.lookahead_chunks = lookahead_chunks
        self.max_coalesce_chunks = max_coalesce_chunks
        self.max_coalesce_gap_bytes = max_coalesce_gap_bytes

    @staticmethod
    def default() -> PrefetchConfig:
        return PrefetchConfig(2, 4, 64 * 1024)

    def validate(self) raises RemoteError:
        """Rust `PrefetchConfig::validate`: prefetch and coalescing bounds."""
        if self.lookahead_chunks > MAX_COALESCE_CHUNKS_CAP:
            raise invalid_config(
                "lookahead_chunks "
                + String(self.lookahead_chunks)
                + " exceeds ceiling "
                + String(MAX_COALESCE_CHUNKS_CAP)
            )
        if self.max_coalesce_chunks < 1 or self.max_coalesce_chunks > MAX_COALESCE_CHUNKS_CAP:
            raise invalid_config(
                "max_coalesce_chunks "
                + String(self.max_coalesce_chunks)
                + " must be within [1, "
                + String(MAX_COALESCE_CHUNKS_CAP)
                + "]"
            )


struct RangeSpan(Copyable, Movable, ImplicitlyCopyable):
    """Rust `RangeSpan`: an unaligned byte span `[offset, offset + len)`."""

    var offset: UInt64
    var len: UInt64

    def __init__(out self, offset: UInt64, len: UInt64):
        self.offset = offset
        self.len = len


struct PrefetchPlan(Copyable, Movable):
    """Rust `PrefetchPlan`. Discard the plan when `generation` differs from the coalescer's."""

    var generation: UInt64
    var is_seek: Bool
    var fetch_ranges: List[ByteRange]

    def __init__(out self, generation: UInt64, is_seek: Bool, var fetch_ranges: List[ByteRange]):
        self.generation = generation
        self.is_seek = is_seek
        self.fetch_ranges = fetch_ranges^


struct SeekCoalescer(Movable):
    """Rust `SeekCoalescer`: read locality, seek detection, generation bumps, and bounded
    `Range` coalescing."""

    var config: PrefetchConfig
    var generation: UInt64
    var has_last: Bool
    var last_end: UInt64
    var sequential_reads: UInt32

    def __init__(out self, config: PrefetchConfig):
        self.config = config
        self.generation = 1
        self.has_last = False
        self.last_end = 0
        self.sequential_reads = 0

    def active_config(self) -> PrefetchConfig:
        return self.config

    def notify_seek(mut self, target_offset: UInt64) -> UInt64:
        """Rust `notify_seek`: advances the generation so stale lookahead can be cancelled."""
        self.generation = self.generation + 1
        self.has_last = True
        self.last_end = target_offset
        self.sequential_reads = 0
        return self.generation

    def _is_sequential(self, offset: UInt64, chunk_u64: UInt64) -> Bool:
        if not self.has_last:
            return False
        var prev_end = self.last_end
        if offset < prev_end:
            return False
        return offset - prev_end <= chunk_u64

    def record_cache_hit(mut self, offset: UInt64, len: Int, chunk_size: Int):
        """Rust `record_cache_hit`: updates sequential locality for a read served entirely from
        cache. A non-sequential hit bumps the generation so stale lookahead is cancelled."""
        if len == 0 or chunk_size == 0:
            return
        var chunk_u64 = UInt64(chunk_size)
        var read_end = _sat_add(offset, UInt64(len))
        if self._is_sequential(offset, chunk_u64):
            if self.sequential_reads < 0xFFFF_FFFF:
                self.sequential_reads = self.sequential_reads + 1
        elif self.has_last:
            self.generation = self.generation + 1
            self.sequential_reads = 0
        self.has_last = True
        self.last_end = read_end

    def plan_read(
        mut self,
        offset: UInt64,
        len: Int,
        total_len: UInt64,
        chunk_size: Int,
        max_single_fetch_bytes: Int,
        cached: List[UInt64],
    ) raises -> PrefetchPlan:
        """Rust `plan_read`. `cached` lists the chunk indices already resident."""
        if len == 0 or offset >= total_len or chunk_size == 0:
            return PrefetchPlan(self.generation, False, List[ByteRange]())

        var chunk_u64 = UInt64(chunk_size)
        var read_end = _sat_add(offset, UInt64(len))
        if read_end > total_len:
            read_end = total_len
        var is_sequential = self._is_sequential(offset, chunk_u64)
        var is_seek = self.has_last and not is_sequential

        if is_seek:
            self.generation = self.generation + 1
            self.sequential_reads = 0
        elif is_sequential:
            self.sequential_reads = self.sequential_reads + 1
        self.has_last = True
        self.last_end = read_end

        var first_chunk = offset // chunk_u64
        var last_required_chunk = (read_end - 1) // chunk_u64
        var max_chunk_index = (total_len - 1) // chunk_u64

        var extra_lookahead: UInt64 = 0
        if not is_seek and self.sequential_reads > 0:
            extra_lookahead = UInt64(self.config.lookahead_chunks)
        var last_plan_chunk = _sat_add(last_required_chunk, extra_lookahead)
        if last_plan_chunk > max_chunk_index:
            last_plan_chunk = max_chunk_index

        var max_chunks_by_bytes = max(max_single_fetch_bytes // chunk_size, 1)
        var max_run_chunks = UInt64(self.config.max_coalesce_chunks)
        if UInt64(max_chunks_by_bytes) < max_run_chunks:
            max_run_chunks = UInt64(max_chunks_by_bytes)
        if max_run_chunks < 1:
            max_run_chunks = 1

        var fetch_ranges = List[ByteRange]()
        var cursor = first_chunk
        while cursor <= last_plan_chunk:
            if _is_cached(cached, cursor):
                cursor += 1
                continue
            var run_start = cursor
            var run_end = cursor
            while (
                run_end < last_plan_chunk
                and (run_end - run_start + 1) < max_run_chunks
                and not _is_cached(cached, run_end + 1)
            ):
                run_end += 1

            var byte_start = _sat_mul(run_start, chunk_u64)
            var byte_end_excl = _sat_mul(run_end + 1, chunk_u64)
            if byte_end_excl > total_len:
                byte_end_excl = total_len
            var byte_end = byte_end_excl - 1 if byte_end_excl > 0 else UInt64(0)
            try:
                fetch_ranges.append(ByteRange.new(byte_start, byte_end))
            except:
                pass
            cursor = run_end + 1

        return PrefetchPlan(self.generation, is_seek, fetch_ranges^)


struct _Seg(Copyable, Movable, ImplicitlyCopyable):
    var start: UInt64
    var end: UInt64

    def __init__(out self, start: UInt64, end: UInt64):
        self.start = start
        self.end = end


def _seg_less(a: _Seg, b: _Seg) -> Bool:
    if a.start != b.start:
        return a.start < b.start
    return a.end < b.end


def coalesce_spans(
    spans: List[RangeSpan],
    max_gap_bytes: UInt64,
    max_span_bytes: UInt64,
    total_len: UInt64,
) -> List[ByteRange]:
    """Rust `coalesce_spans`: sorted, merged, and split `ByteRange`s clamped to `total_len`.

    Spans separated by at most `max_gap_bytes` merge when the combined length stays within
    `max_span_bytes`. An oversized merged run splits at `max_span_bytes`.
    """
    var out = List[ByteRange]()
    if len(spans) == 0 or total_len == 0 or max_span_bytes == 0:
        return out^

    var normalized = List[_Seg]()
    for i in range(len(spans)):
        var span = spans[i]
        if span.len == 0 or span.offset >= total_len:
            continue
        var end_excl = _sat_add(span.offset, span.len)
        if end_excl > total_len:
            end_excl = total_len
        if end_excl <= span.offset:
            continue
        normalized.append(_Seg(span.offset, end_excl - 1))

    if len(normalized) == 0:
        return out^

    # Insertion sort by (start, end).
    for i in range(1, len(normalized)):
        var cur = normalized[i]
        var j = i
        while j > 0 and _seg_less(cur, normalized[j - 1]):
            normalized[j] = normalized[j - 1]
            j -= 1
        normalized[j] = cur

    var merged = List[_Seg]()
    for i in range(len(normalized)):
        var seg = normalized[i]
        var n = len(merged)
        if n > 0:
            var last = merged[n - 1]
            var gap = UInt64(0)
            var next_start = _sat_add(last.end, 1)
            if seg.start > next_start:
                gap = seg.start - next_start
            var combined_end = seg.end if seg.end > last.end else last.end
            var combined_len = combined_end - last.start + 1
            if gap <= max_gap_bytes and combined_len <= max_span_bytes:
                merged[n - 1] = _Seg(last.start, combined_end)
                continue
        merged.append(seg)

    for i in range(len(merged)):
        var cur = merged[i].start
        var end = merged[i].end
        while cur <= end:
            var seg_end = _sat_add(cur, max_span_bytes - 1)
            if seg_end > end:
                seg_end = end
            try:
                out.append(ByteRange.new(cur, seg_end))
            except:
                pass
            if seg_end == U64_MAX:
                break
            cur = seg_end + 1
    return out^
