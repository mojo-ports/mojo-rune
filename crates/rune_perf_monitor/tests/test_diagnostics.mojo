# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/diagnostics_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Diagnostics tests (step 149.16, partial): 1 of 8 diagnostics_tests.rs tests.

DEFERRED (one marker each):
- bug3_and_bug4: the `verify_reserve_clamp_preserves_order` call (a cfg(test) helper for the Rust
  `try_reserve` clamp, which the Mojo ring does not reproduce).
- bug1_interval_track_preserves_damage_across_transient_none_frames: needs WindowMonitor (149.15).
- bug5_post_frame_a11y_none_seq_does_not_mutate_stale_drawn_frame_after_unchanged: needs WindowMonitor.
- bug6_post_encoded_and_post_redraw_a11y_host_spans_are_accepted_instead_of_dropped: needs WindowMonitor.
- richer_held_peak_survives_spike_dedup_after_ring_eviction_and_dormant_gate_skips_persist: needs WindowMonitor.
- export_frame_size_new_cols_dictionaries_presented_backfill_and_fast_paths_json: needs WindowMonitor and export.
- stage_memory_and_net_alloc_b_separate_retained_stages_from_zero_net_churn: needs the Rust counting
  allocator (byte-exact heap accounting), not in the Mojo port.
- macos_footprint_json_omits_none_and_serializes_some: needs WindowMonitor and export.
"""
from std.testing import assert_equal, TestSuite
from rune_perf_monitor.chrome_trace.json import chrome_trace_to_json
from rune_perf_monitor.chrome_trace.mod import ChromeTraceRecorder
from rune_present.encoded_types import FrameOutcome
from rune_present.gpu import CompletedGpuTime, FrameGpuStats
from rune_present.scope_state import FrameObservation


comptime BASE_NS: Int = 1_000_000_000


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _sub(b: List[UInt8], lo: Int, hi: Int) -> String:
    var out = String()
    for i in range(lo, hi):
        out += chr(Int(b[i]))
    return out


def _skip_ws(b: List[UInt8], start: Int) -> Int:
    var j = start
    while j < len(b) and (b[j] == 32 or b[j] == 10 or b[j] == 13 or b[j] == 9):
        j += 1
    return j


def _value_end(b: List[UInt8], i: Int) -> Int:
    """End (exclusive) of the JSON value starting at `i`: string, object, array or scalar."""
    var n = len(b)
    if b[i] == 34:
        var j = i + 1
        while j < n and b[j] != 34:
            if b[j] == 92:
                j += 2
            else:
                j += 1
        return j + 1
    if b[i] == 123 or b[i] == 91:
        var depth = 0
        var j = i
        while j < n:
            if b[j] == 34:
                j = _value_end(b, j)
                continue
            if b[j] == 123 or b[j] == 91:
                depth += 1
            elif b[j] == 125 or b[j] == 93:
                depth -= 1
                if depth == 0:
                    return j + 1
            j += 1
        return n
    var j = i
    while j < n and b[j] != 44 and b[j] != 125 and b[j] != 93:
        j += 1
    return j


def _find(obj: String, key: String) -> String:
    """Raw text of member `key` of the object text `obj` ("" when absent)."""
    var b = _bytes(obj)
    var n = len(b)
    var i = _skip_ws(b, 1)
    while i < n and b[i] != 125:
        var ke = _value_end(b, i)
        var k = _sub(b, i + 1, ke - 1)
        i = _skip_ws(b, ke)
        i = _skip_ws(b, i + 1)
        var ve = _value_end(b, i)
        if k == key:
            return _sub(b, i, ve)
        i = _skip_ws(b, ve)
        if i < n and b[i] == 44:
            i = _skip_ws(b, i + 1)
    return ""


def _get(text: String, path: String) -> String:
    """Raw value at a dotted path (`metadata.gpu.backend`)."""
    var cur = text
    for part in path.split("."):
        cur = _find(cur, String(part))
    return cur


def _events(text: String) -> List[String]:
    """Raw text of each object in `traceEvents`."""
    var arr = _bytes(_get(text, "traceEvents"))
    var out = List[String]()
    var n = len(arr)
    var i = _skip_ws(arr, 1)
    while i < n and arr[i] != 93:
        var ve = _value_end(arr, i)
        out.append(_sub(arr, i, ve))
        i = _skip_ws(arr, ve)
        if i < n and arr[i] == 44:
            i = _skip_ws(arr, i + 1)
    return out^


def _str_of(raw: String) -> String:
    """Unquoted string value (`\"` and `\n` decoded)."""
    var b = _bytes(raw)
    if len(b) >= 2 and b[0] == 34:
        return _sub(b, 1, len(b) - 1).replace('\\"', '"').replace("\\n", "\n")
    return raw


def _s(text: String, path: String) -> String:
    return _str_of(_get(text, path))


def _f(text: String, path: String) raises -> Float64:
    return Float64(_get(text, path))


def _b(text: String, path: String) -> Bool:
    return _get(text, path) == "true"


def test_bug3_and_bug4_trace_ring_clamp_and_async_gpu_time_metadata() raises:
    var rec = ChromeTraceRecorder.new(64)
    rec.set_recording(True)
    rec.record_encoded_parts(
        BASE_NS + 2_000_000, 7, FrameOutcome.Drawn, None, Optional[Float64](1.0),
        Optional[Float64](0.5), Optional[Float64](120.0), None, None,
        Optional[FrameGpuStats](FrameGpuStats.new(None, 48, 3, 22, Optional[String]("layer"))),
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(7, 1_320)))

    var events = _events(chrome_trace_to_json(rec.snapshot()))
    var gpu_ev = String()
    for e in events:
        if _s(e, "name") == "gpu_frame":
            gpu_ev = e
    assert_equal(_f(gpu_ev, "args.seq"), 7.0)
    assert_equal(_f(gpu_ev, "args.gpu_us"), 1_320.0)
    assert_equal(_f(gpu_ev, "args.draw_calls"), 48.0)
    assert_equal(_f(gpu_ev, "args.render_passes"), 3.0)
    assert_equal(_f(gpu_ev, "args.damage_pct"), 22.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
