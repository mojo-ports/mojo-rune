# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp4/tables.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ISO BMFF sample tables (`stts`, `stsc`, `stsz`/`stz2`, `stco`/`co64`) with count caps and a byte
budget that mirrors Rust's `size_of` accounting (SttsEntry 8, StscEntry 8, u32 4, u64 8).

Deviations from upstream `mp4/tables.rs`:
- Heap reservation cannot fail in Mojo, so `OutOfMemory` is never raised.
- The budget error is raised as `err_memory(needed, max)` (`MemoryLimitExceeded`), the same text
  as Rust's `AudioError::MemoryLimitExceeded`; `needed` is `None` (-1) on arithmetic overflow.
"""

from rune_audio.error import err_memory
from rune_audio.mp4.boxes import (
    MAX_SAMPLES,
    MAX_TABLE_ENTRIES,
    rd_u16,
    rd_u32,
    rd_u64,
    require_full_box_v0,
)


struct TableBudget(Copyable):
    var used: Int
    var max: Int

    def __init__(out self, max: Int):
        self.used = 0
        self.max = max

    def reserve(mut self, additional: Int, elem_size: Int) raises:
        """Charges `additional * elem_size` bytes against the budget."""
        if additional == 0:
            return
        var bytes = additional * elem_size
        var nxt = self.used + bytes
        if nxt > self.max:
            raise err_memory(nxt, self.max)
        self.used = nxt


@fieldwise_init
struct SampleTables(Copyable):
    """Parsed sample tables. `sizes` is used when `sizes_fixed` is 0, else `sizes_fixed` applies."""

    var sample_count: Int
    var stts_count: List[Int]
    var stts_delta: List[Int]
    var stsc_first: List[Int]
    var stsc_spc: List[Int]
    var sizes_fixed: Int
    var sizes: List[Int]
    var chunk_offsets: List[Int]

    def size_at(self, index: Int) -> Optional[Int]:
        """`SampleSizes::get`: the size of sample `index`, or `None` past the table end."""
        if self.sizes_fixed != 0:
            return Optional[Int](self.sizes_fixed)
        if index < 0 or index >= len(self.sizes):
            return None
        return Optional[Int](self.sizes[index])


def checked_limit(raw_count: Int, max: Int) raises -> Int:
    if raw_count > max:
        raise Error("LimitExceeded")
    return raw_count


def check_table_bytes(count: Int, stride: Int, available: Int) raises:
    var needed = count * stride
    if needed > available:
        raise Error("UnexpectedEof")


def read_sample_count(
    d: List[UInt8], lo: Int, hi: Int, is_stz2: Bool
) raises -> Int:
    """Probe-only check of the `stsz`/`stz2` table (`read_sample_count`); returns the raw count."""
    var body = require_full_box_v0(d, lo, hi)
    if not is_stz2:
        var fixed = rd_u32(d, body, hi)
        var raw_count = rd_u32(d, body + 4, hi)
        var count = checked_limit(raw_count, MAX_SAMPLES)
        if fixed == 0:
            var entries = body + 8
            if entries > hi:
                raise Error("UnexpectedEof")
            check_table_bytes(count, 4, hi - entries)
        return raw_count
    if hi - body < 8:
        raise Error("UnexpectedEof")
    var field_size = Int(d[body + 3])
    var raw_count2 = rd_u32(d, body + 4, hi)
    var count2 = checked_limit(raw_count2, MAX_SAMPLES)
    var entries2 = body + 8
    if entries2 > hi:
        raise Error("UnexpectedEof")
    var avail = hi - entries2
    if field_size == 4:
        var needed = (count2 + 1) // 2
        if needed > avail:
            raise Error("UnexpectedEof")
    elif field_size == 8:
        check_table_bytes(count2, 1, avail)
    elif field_size == 16:
        check_table_bytes(count2, 2, avail)
    else:
        raise Error("InvalidBox")
    return raw_count2


def parse_stts(
    d: List[UInt8], lo: Int, hi: Int, mut budget: TableBudget
) raises -> Tuple[List[Int], List[Int], Int]:
    """Returns (sample_counts, sample_deltas, total_samples) with zero-count runs dropped."""
    var body = require_full_box_v0(d, lo, hi)
    var raw_count = rd_u32(d, body, hi)
    var count = checked_limit(raw_count, MAX_TABLE_ENTRIES)
    var entries = body + 4
    check_table_bytes(count, 8, hi - entries)
    budget.reserve(count, 8)
    var counts = List[Int]()
    var deltas = List[Int]()
    var total_samples = 0
    var total_duration = 0
    for i in range(count):
        var c = entries + i * 8
        var sample_count = rd_u32(d, c, hi)
        var sample_delta = rd_u32(d, c + 4, hi)
        if sample_count == 0:
            continue
        total_samples += sample_count
        var run_dur = sample_count * sample_delta
        total_duration += run_dur
        if total_duration < 0:
            raise Error("InvalidBox")
        counts.append(sample_count)
        deltas.append(sample_delta)
    return (counts^, deltas^, total_samples)


def read_stsc_desc_index(d: List[UInt8], lo: Int, hi: Int) raises -> Int:
    """Returns the single sample-description index used by `stsc`, or 0 when the table is empty."""
    var body = require_full_box_v0(d, lo, hi)
    var raw_count = rd_u32(d, body, hi)
    var count = checked_limit(raw_count, MAX_TABLE_ENTRIES)
    var entries = body + 4
    check_table_bytes(count, 12, hi - entries)
    var selected = 0
    for i in range(count):
        var desc_index = rd_u32(d, entries + i * 12 + 8, hi)
        if desc_index == 0:
            raise Error("InvalidBox")
        if selected == 0:
            selected = desc_index
        elif selected != desc_index:
            raise Error("Unsupported")
    return selected


def parse_stsc(
    d: List[UInt8], lo: Int, hi: Int, mut budget: TableBudget
) raises -> Tuple[List[Int], List[Int]]:
    var body = require_full_box_v0(d, lo, hi)
    var raw_count = rd_u32(d, body, hi)
    var count = checked_limit(raw_count, MAX_TABLE_ENTRIES)
    var entries = body + 4
    check_table_bytes(count, 12, hi - entries)
    budget.reserve(count, 8)
    var firsts = List[Int]()
    var spcs = List[Int]()
    var prev_first = 0
    var selected_desc = 0
    for i in range(count):
        var c = entries + i * 12
        var first_chunk = rd_u32(d, c, hi)
        var spc = rd_u32(d, c + 4, hi)
        var desc_index = rd_u32(d, c + 8, hi)
        if first_chunk == 0 or first_chunk <= prev_first or spc == 0 or desc_index == 0:
            raise Error("InvalidBox")
        if selected_desc == 0:
            selected_desc = desc_index
        elif selected_desc != desc_index:
            raise Error("Unsupported")
        prev_first = first_chunk
        firsts.append(first_chunk)
        spcs.append(spc)
    return (firsts^, spcs^)


def parse_stsz(
    d: List[UInt8], lo: Int, hi: Int, mut budget: TableBudget
) raises -> Tuple[Int, Int, List[Int]]:
    """Returns (raw_count, fixed_size, variable_sizes)."""
    var body = require_full_box_v0(d, lo, hi)
    var fixed_size = rd_u32(d, body, hi)
    var raw_count = rd_u32(d, body + 4, hi)
    var count = checked_limit(raw_count, MAX_SAMPLES)
    if fixed_size != 0:
        return (raw_count, fixed_size, List[Int]())
    var entries = body + 8
    if entries > hi:
        raise Error("UnexpectedEof")
    check_table_bytes(count, 4, hi - entries)
    budget.reserve(count, 4)
    var sizes = List[Int]()
    for i in range(count):
        sizes.append(rd_u32(d, entries + i * 4, hi))
    return (raw_count, 0, sizes^)


def parse_stz2(
    d: List[UInt8], lo: Int, hi: Int, mut budget: TableBudget
) raises -> Tuple[Int, List[Int]]:
    var body = require_full_box_v0(d, lo, hi)
    if hi - body < 8:
        raise Error("UnexpectedEof")
    var field_size = Int(d[body + 3])
    var raw_count = rd_u32(d, body + 4, hi)
    var count = checked_limit(raw_count, MAX_SAMPLES)
    var entries = body + 8
    if entries > hi:
        raise Error("UnexpectedEof")
    var avail = hi - entries
    var sizes = List[Int]()
    if field_size == 4:
        var needed = (count + 1) // 2
        if needed > avail:
            raise Error("UnexpectedEof")
        budget.reserve(count, 4)
        for i in range(needed):
            var byte = Int(d[entries + i])
            sizes.append(byte >> 4)
            if len(sizes) < count:
                sizes.append(byte & 0x0F)
    elif field_size == 8:
        check_table_bytes(count, 1, avail)
        budget.reserve(count, 4)
        for i in range(count):
            sizes.append(Int(d[entries + i]))
    elif field_size == 16:
        check_table_bytes(count, 2, avail)
        budget.reserve(count, 4)
        for i in range(count):
            sizes.append(rd_u16(d, entries + i * 2, hi))
    else:
        raise Error("InvalidBox")
    return (raw_count, sizes^)


def parse_stco(d: List[UInt8], lo: Int, hi: Int, mut budget: TableBudget) raises -> List[Int]:
    var body = require_full_box_v0(d, lo, hi)
    var raw_count = rd_u32(d, body, hi)
    var count = checked_limit(raw_count, MAX_TABLE_ENTRIES)
    var entries = body + 4
    check_table_bytes(count, 4, hi - entries)
    budget.reserve(count, 8)
    var out = List[Int]()
    for i in range(count):
        out.append(rd_u32(d, entries + i * 4, hi))
    return out^


def parse_co64(d: List[UInt8], lo: Int, hi: Int, mut budget: TableBudget) raises -> List[Int]:
    var body = require_full_box_v0(d, lo, hi)
    var raw_count = rd_u32(d, body, hi)
    var count = checked_limit(raw_count, MAX_TABLE_ENTRIES)
    var entries = body + 4
    check_table_bytes(count, 8, hi - entries)
    budget.reserve(count, 8)
    var out = List[Int]()
    for i in range(count):
        out.append(rd_u64(d, entries + i * 8, hi))
    return out^


def stsc_covered_samples(firsts: List[Int], spcs: List[Int], chunk_count: Int) -> Int:
    """Samples covered by the `stsc` runs over `chunk_count` chunks; -1 on overflow."""
    var covered = 0
    for i in range(len(firsts)):
        var start = firsts[i]
        var end: Int
        if i + 1 < len(firsts):
            end = firsts[i + 1]
        else:
            end = chunk_count + 1
        var chunks = end - start
        if chunks < 0:
            return -1
        covered += chunks * spcs[i]
    return covered


def parse_sample_tables_with_limit(
    d: List[UInt8],
    stts_lo: Int,
    stts_hi: Int,
    stsc_lo: Int,
    stsc_hi: Int,
    sizes_is_stz2: Bool,
    sizes_lo: Int,
    sizes_hi: Int,
    chunks_is_co64: Bool,
    chunks_lo: Int,
    chunks_hi: Int,
    max_bytes: Int,
) raises -> Tuple[SampleTables, Int]:
    """Parses every table under one byte budget; returns the tables and the reserved byte count."""
    var budget = TableBudget(max_bytes)
    var sample_count: Int
    var sizes_fixed = 0
    var sizes: List[Int]
    if not sizes_is_stz2:
        var r = parse_stsz(d, sizes_lo, sizes_hi, budget)
        sample_count = r[0]
        sizes_fixed = r[1]
        sizes = r[2].copy()
    else:
        var r2 = parse_stz2(d, sizes_lo, sizes_hi, budget)
        sample_count = r2[0]
        sizes = r2[1].copy()
    var stts_parsed = parse_stts(d, stts_lo, stts_hi, budget)
    var stts_count = stts_parsed[0].copy()
    var stts_delta = stts_parsed[1].copy()
    var stts_total = stts_parsed[2]
    var stsc = parse_stsc(d, stsc_lo, stsc_hi, budget)
    var stsc_first = stsc[0].copy()
    var stsc_spc = stsc[1].copy()
    var chunk_offsets: List[Int]
    if chunks_is_co64:
        chunk_offsets = parse_co64(d, chunks_lo, chunks_hi, budget)
    else:
        chunk_offsets = parse_stco(d, chunks_lo, chunks_hi, budget)

    if stts_total != sample_count:
        raise Error("InvalidBox")
    if sample_count == 0:
        if len(stsc_first) != 0 or len(chunk_offsets) != 0:
            raise Error("InvalidBox")
    else:
        if len(stts_count) == 0 or len(chunk_offsets) == 0:
            raise Error("InvalidBox")
        if len(stsc_first) == 0:
            raise Error("InvalidBox")
        if stsc_first[0] != 1:
            raise Error("InvalidBox")
        var chunk_count = len(chunk_offsets)
        if stsc_first[len(stsc_first) - 1] > chunk_count:
            raise Error("InvalidBox")
        if stsc_covered_samples(stsc_first, stsc_spc, chunk_count) != sample_count:
            raise Error("InvalidBox")

    var tables = SampleTables(
        sample_count,
        stts_count^,
        stts_delta^,
        stsc_first^,
        stsc_spc^,
        sizes_fixed,
        sizes^,
        chunk_offsets^,
    )
    return (tables^, budget.used)
