# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/present_wait_trace_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Present-wait Chrome trace tests (step 149.16, partial): 1 of 2 present_wait_trace_tests.rs tests.

DEFERRED: acquire_and_present_worker_export_on_separate_tracks_and_omit_missing_spans. Its recorder
checks are ported in `test_acquire_and_present_worker_export_recorder`; its last block (WindowMonitor
forwarding to its opt-in recorder, `mon.set_trace_recording` / `capture_chrome_trace`) needs
WindowMonitor (149.15).
"""
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_perf_monitor.chrome_trace.json import chrome_trace_to_json
from rune_perf_monitor.chrome_trace.mod import ChromeTraceRecorder
from rune_present.build import FrameAcquireTiming, ObservationSpan, PresentWorkerTiming
from rune_present.scope_state import FrameObservation
from rune_present.stage import FrameStage, StageBoundary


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


def _has_worker_meta(events: List[String]) raises -> Bool:
    for e in events:
        if _s(e, "ph") == "M" and _s(e, "name") == "thread_name" and _f(e, "tid") == 4.0:
            return True
    return False


def _span(at_ns: Int, dur_ns: Int) -> Optional[ObservationSpan]:
    return Optional[ObservationSpan](ObservationSpan(at_ns, dur_ns))


def test_acquire_and_present_worker_export_recorder() raises:
    var rec = ChromeTraceRecorder.new(64)
    rec.set_recording(True)
    var b = BASE_NS
    rec.record_stage_parts(b + 0, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](2))
    rec.record_stage_parts(b + 4_000_000, FrameStage.Acquire, StageBoundary.Begin, Optional[Int](2))
    rec.record_stage_parts(b + 9_000_000, FrameStage.Acquire, StageBoundary.End, Optional[Int](2))
    rec.record_stage_parts(b + 12_000_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](2))

    rec.observe(
        FrameObservation.Acquire(
            FrameAcquireTiming(2, Optional[Int](1), _span(b + 7_000_000, 3_000_000), _span(b + 9_000_000, 2_000_000))
        )
    )
    rec.observe(
        FrameObservation.PresentWorker(
            PresentWorkerTiming(1, _span(b + 3_000_000, 2_000_000), _span(b + 7_000_000, 4_000_000))
        )
    )
    rec.observe(FrameObservation.Acquire(FrameAcquireTiming(3, None, None, _span(b + 14_000_000, 1_000_000))))
    rec.observe(FrameObservation.Acquire(FrameAcquireTiming(4, None, _span(b + 16_000_000, 1_000_000), None)))
    rec.observe(FrameObservation.PresentWorker(PresentWorkerTiming(5, _span(b + 18_000_000, 500_000), None)))

    var json = chrome_trace_to_json(rec.snapshot())
    var events = _events(json)
    assert_true(_has_worker_meta(events))
    for e in events:
        if _s(e, "ph") == "M" and _s(e, "name") == "thread_name" and _f(e, "tid") == 4.0:
            assert_equal(_s(e, "args.name"), "PresentWorker")

    var acq = List[String]()
    for e in events:
        if _s(e, "ph") == "X" and _s(e, "cat") == "frame.acquire":
            acq.append(e)
    assert_equal(len(acq), 4)

    var f2_worker = String()
    var f2_image = String()
    var f4_worker = String()
    var f4_image = String()
    var f3_worker = String()
    for e in acq:
        var name = _s(e, "name")
        var seq = _f(e, "args.seq")
        if name == "acquire_worker_wait" and seq == 2.0:
            f2_worker = e
        if name == "acquire_image_wait" and seq == 2.0:
            f2_image = e
        if name == "acquire_worker_wait" and seq == 4.0:
            f4_worker = e
        if name == "acquire_image_wait" and seq == 4.0:
            f4_image = e
        if name == "acquire_worker_wait" and seq == 3.0:
            f3_worker = e
    assert_equal(_f(f2_worker, "tid"), 1.0)
    assert_equal(_f(f2_worker, "ts"), 4_000.0)
    assert_equal(_f(f2_worker, "dur"), 3_000.0)
    assert_equal(_f(f2_worker, "args.waited_on_seq"), 1.0)

    assert_equal(_f(f2_image, "tid"), 1.0)
    assert_equal(_f(f2_image, "ts"), 7_000.0)
    assert_equal(_f(f2_image, "dur"), 2_000.0)
    assert_equal(_get(f2_image, "args.waited_on_seq"), "")

    assert_equal(_get(f4_worker, "args.waited_on_seq"), "")
    assert_equal(f4_image, "")
    assert_equal(f3_worker, "")

    var worker_spans = List[String]()
    for e in events:
        if _s(e, "ph") == "X" and _s(e, "cat") == "gpu.present":
            worker_spans.append(e)
    assert_equal(len(worker_spans), 3)

    var f1_submit = String()
    var f1_present = String()
    var f5_present = String()
    for e in worker_spans:
        var name = _s(e, "name")
        var seq = _f(e, "args.seq")
        if name == "present_worker_submit" and seq == 1.0:
            f1_submit = e
        if name == "present_worker_present" and seq == 1.0:
            f1_present = e
        if name == "present_worker_present" and seq == 5.0:
            f5_present = e
    assert_equal(_f(f1_submit, "tid"), 4.0)
    assert_equal(_f(f1_submit, "ts"), 1_000.0)
    assert_equal(_f(f1_submit, "dur"), 2_000.0)
    assert_equal(_f(f1_present, "tid"), 4.0)
    assert_equal(_f(f1_present, "ts"), 3_000.0)
    assert_equal(_f(f1_present, "dur"), 4_000.0)
    assert_equal(f5_present, "")

    # UI-only acquire traces must NOT emit an empty PresentWorker track (tid 4).
    var ui_only = ChromeTraceRecorder.new(16)
    ui_only.set_recording(True)
    ui_only.observe(FrameObservation.Acquire(FrameAcquireTiming(0, None, None, _span(b + 2_000_000, 1_000_000))))
    assert_false(_has_worker_meta(_events(chrome_trace_to_json(ui_only.snapshot()))))


def test_unanchored_present_worker_spans_anchor_at_start_and_rebase_earlier_arrivals() raises:
    var b = BASE_NS
    var rec = ChromeTraceRecorder.new(16)
    rec.set_recording(True)
    # No prior stage event: submit [1ms, 3ms) and present [3ms, 7ms) must not both start at 0.
    rec.observe(
        FrameObservation.PresentWorker(
            PresentWorkerTiming(1, _span(b + 3_000_000, 2_000_000), _span(b + 7_000_000, 4_000_000))
        )
    )
    var spans = List[String]()
    for e in _events(chrome_trace_to_json(rec.snapshot())):
        if _s(e, "ph") == "X" and _s(e, "cat") == "gpu.present":
            spans.append(e)
    assert_equal(len(spans), 2)
    var submit = String()
    var present = String()
    for e in spans:
        if _s(e, "name") == "present_worker_submit":
            submit = e
        if _s(e, "name") == "present_worker_present":
            present = e
    assert_equal(_f(submit, "ts"), 0.0)
    assert_equal(_f(submit, "dur"), 2_000.0)
    assert_equal(_f(present, "ts"), 2_000.0)
    assert_equal(_f(present, "dur"), 4_000.0)

    # When a later stage anchors first, an earlier off-thread span pair rebases cleanly.
    var rebased = ChromeTraceRecorder.new(16)
    rebased.set_recording(True)
    rebased.record_stage_parts(b + 4_000_000, FrameStage.Acquire, StageBoundary.Begin, Optional[Int](2))
    rebased.observe(
        FrameObservation.PresentWorker(
            PresentWorkerTiming(1, _span(b + 3_000_000, 2_000_000), _span(b + 7_000_000, 4_000_000))
        )
    )
    rebased.record_stage_parts(b + 8_000_000, FrameStage.Acquire, StageBoundary.End, Optional[Int](2))
    var r_events = _events(chrome_trace_to_json(rebased.snapshot()))
    var r_submit = String()
    var r_present = String()
    var r_acq = String()
    for e in r_events:
        if _s(e, "name") == "present_worker_submit":
            r_submit = e
        if _s(e, "name") == "present_worker_present":
            r_present = e
        if _s(e, "ph") == "X" and _s(e, "cat") == "stage" and _s(e, "name") == "acquire":
            r_acq = e
    assert_equal(_f(r_submit, "ts"), 0.0)
    assert_equal(_f(r_submit, "dur"), 2_000.0)
    assert_equal(_f(r_present, "ts"), 2_000.0)
    assert_equal(_f(r_present, "dur"), 4_000.0)
    assert_equal(_f(r_acq, "ts"), 3_000.0)
    assert_equal(_f(r_acq, "dur"), 4_000.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
