# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/spans/merge.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Top-8 host sub-span ranking, summary finalization, and post-Redraw summary merging.

Deviations: `accum_ns` (`Box<[[u64; 16]; EXPORT_STAGE_COUNT]>`) is a flat `List[Int]` indexed
`slot * MAX_HOST_SPANS + span`, with `accum_present` standing for `Option::Some`. Rust `u64`
nanosecond sums are `Int`. `finalize_accum` takes the dirty-stage bit mask as `Int`.
"""
from std.collections import Optional
from rune_perf_monitor.stages import EXPORT_STAGE_COUNT, KNOWN_STAGES, stage_index
from rune_perf_monitor.spans.mod import (
    EXPORT_TOP_SPANS,
    MAX_HOST_SPANS,
    HostSpanEntry,
    HostSpanSummary,
    nanos_to_us_round,
    nanos_to_us_round_u64,
)
from rune_present.stage import FrameStage


def is_pacing_stage_idx(idx: Int) -> Bool:
    """DisplayLink (1), Acquire (2), Present (14)."""
    return idx == 1 or idx == 2 or idx == 14


def _better(cand: HostSpanEntry, prev: HostSpanEntry) -> Bool:
    if cand.us > prev.us:
        return True
    if cand.us == prev.us:
        if cand.stage_idx != prev.stage_idx:
            return cand.stage_idx < prev.stage_idx
        return cand.span_id < prev.span_id
    return False


def insert_top_entry(
    mut entries: List[HostSpanEntry],
    mut length: Int,
    mut omitted_us: Int,
    cand: HostSpanEntry,
):
    """Inserts `cand` into the descending top list (ties broken by stage, then span), or adds it
    to `omitted_us` when it does not fit."""
    var pos = length
    while pos > 0:
        if _better(cand, entries[pos - 1]):
            pos -= 1
        else:
            break
    if pos >= EXPORT_TOP_SPANS:
        omitted_us += cand.us
        return
    if length == EXPORT_TOP_SPANS:
        omitted_us += entries[EXPORT_TOP_SPANS - 1].us
    else:
        length += 1
    var i = length - 1
    while i > pos:
        entries[i] = entries[i - 1]
        i -= 1
    entries[pos] = cand


def finalize_accum(
    dirty_stages: Int,
    poll_count: Int,
    top_system: Optional[String],
    top_system_ns: Int,
    span_count: Int,
    mut accum_ns: List[Int],
    accum_present: Bool,
) -> HostSpanSummary:
    """Drains the dirty stage rows of `accum_ns` (zeroing the read cells, as `mem::take` does) into
    a summary with the top-8 entries and per-stage totals."""
    var out = HostSpanSummary()
    var entries = List[HostSpanEntry]()
    for _ in range(EXPORT_TOP_SPANS):
        entries.append(HostSpanEntry())
    var length = 0
    var omitted_us = 0
    var runtime_slot = stage_index(FrameStage.Runtime)
    var dirty = dirty_stages

    if accum_present:
        for slot in range(EXPORT_STAGE_COUNT):
            if (dirty >> slot) & 1 == 0:
                continue
            var stage_sum_ns = 0
            for span_idx in range(min(span_count, MAX_HOST_SPANS)):
                var cell = slot * MAX_HOST_SPANS + span_idx
                var ns = accum_ns[cell]
                accum_ns[cell] = 0
                if ns == 0:
                    continue
                stage_sum_ns += ns
                var us = nanos_to_us_round(ns)
                if us > 0:
                    var entry = HostSpanEntry(slot, span_idx, us)
                    insert_top_entry(entries, length, omitted_us, entry)
            if stage_sum_ns > 0:
                if slot < KNOWN_STAGES:
                    out.stage_attributed_us[slot] = nanos_to_us_round(stage_sum_ns)
                if runtime_slot and runtime_slot.value() == slot:
                    out.runtime_attributed_ns += stage_sum_ns
                if not is_pacing_stage_idx(slot):
                    out.non_pacing_attributed_ns += stage_sum_ns

    out.entries = entries^
    out.len = length
    out.omitted_us = omitted_us
    out.poll_count = poll_count
    out.top_system = top_system
    out.top_system_us = nanos_to_us_round(top_system_ns)
    return out^


def merge_summaries(base_in: HostSpanSummary, extra: HostSpanSummary) -> HostSpanSummary:
    """Merges a post-Redraw A11y summary into the frame summary (`merge_summaries`)."""
    var base = base_in.copy()
    var length = min(base.len, EXPORT_TOP_SPANS)
    var omitted_us = base.omitted_us + extra.omitted_us
    for entry in extra.entries_view():
        var merged_existing = False
        for k in range(length):
            if base.entries[k].stage_idx == entry.stage_idx and base.entries[k].span_id == entry.span_id:
                base.entries[k].us += entry.us
                merged_existing = True
                break
        if merged_existing:
            var i = length
            while i > 1:
                var swapped = False
                for j in range(1, i):
                    var a = base.entries[j - 1]
                    var b = base.entries[j]
                    if _better(b, a):
                        base.entries[j - 1] = b
                        base.entries[j] = a
                        swapped = True
                if not swapped:
                    break
                i -= 1
        else:
            insert_top_entry(base.entries, length, omitted_us, entry)
    base.len = length
    base.omitted_us = omitted_us
    for i in range(KNOWN_STAGES):
        base.stage_attributed_us[i] += extra.stage_attributed_us[i]
    base.runtime_attributed_ns += extra.runtime_attributed_ns
    base.non_pacing_attributed_ns += extra.non_pacing_attributed_ns
    base.poll_count += extra.poll_count
    if extra.top_system and (not base.top_system or extra.top_system_us > base.top_system_us):
        base.top_system = extra.top_system
        base.top_system_us = extra.top_system_us
    return base^
