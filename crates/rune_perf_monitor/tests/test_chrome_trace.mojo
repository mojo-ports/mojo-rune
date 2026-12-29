# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/chrome_trace_tests.rs
# and src/chrome_trace/mod.rs (payload smoke checks)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chrome trace tests (step 149.16, partial): 10 of the 13 chrome_trace_tests.rs tests, plus payload smoke.

DEFERRED (one marker each, need WindowMonitor from 149.15 and its monitor wiring):
- window_monitor_opt_in_trace_recording_integrates_with_live_frame_observations
- hidden_window_monitor_engages_and_releases_producer_gate_for_trace_recording
- window_monitor_records_pipeline_and_layer_events_into_chrome_trace
"""
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_perf_monitor.chrome_trace.json import chrome_trace_to_json
from rune_perf_monitor.chrome_trace.mod import (
    DEFAULT_TRACE_CAPACITY,
    PRESENT_WAIT_ACQUIRE_IMAGE,
    PRESENT_WAIT_WORKER_PRESENT,
    PRESENT_WAIT_WORKER_SUBMIT,
    ChromeTraceRecorder,
    LayerTargetAllocTrace,
    PipelineBuildTrace,
    PresentWaitTrace,
)
from rune_present.build import LayerTargetAllocEvent, PipelineBuildEvent
from rune_present.encoded_types import FrameCacheCounts, FrameOutcome, FrameSkip
from rune_present.gpu import CompletedGpuTime, FrameGpuStats, GpuMeta
from rune_present.scope_state import FrameObservation
from rune_present.stage import FrameStage, StageBoundary


def test_pipeline_build_trace_eq() raises:
    var a = PipelineBuildTrace("k", 5, True, False, Optional[Int](3))
    var b = PipelineBuildTrace("k", 5, True, False, Optional[Int](3))
    assert_true(a == b)
    var c = PipelineBuildTrace("k", 5, True, False, Optional[Int]())
    assert_true(not (a == c))


def test_layer_target_alloc_trace_fields() raises:
    var t = LayerTargetAllocTrace(64, 32, "bgra8", 8192, True, Optional[Int]())
    assert_equal(t.width, 64)
    assert_equal(t.bytes, 8192)
    assert_true(t.reused_pool)
    assert_true(not t.seq)


def test_present_wait_worker_track() raises:
    var submit = PresentWaitTrace(PRESENT_WAIT_WORKER_SUBMIT, 7, Optional[Int](6), 100)
    var image = PresentWaitTrace(PRESENT_WAIT_ACQUIRE_IMAGE, 7, Optional[Int](), 100)
    assert_true(submit.is_worker_track())
    assert_true(PresentWaitTrace(PRESENT_WAIT_WORKER_PRESENT, 1, Optional[Int](), 1).is_worker_track())
    assert_true(not image.is_worker_track())

# ---------------------------------------------------------------------------------------------
# Recorder tests (chrome_trace_tests.rs). The JSON checks use a small raw-text navigator: the
# Rust `JsonParser` is not in the Mojo tree. `_get` walks dotted keys of an object's text.
# ---------------------------------------------------------------------------------------------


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


def _cache(mh: Int, mm: Int, ph: Int, pm: Int) -> FrameCacheCounts:
    var c = FrameCacheCounts()
    c.memo_hits = mh
    c.memo_misses = mm
    c.paint_hits = ph
    c.paint_misses = pm
    return c


def _has_meta_tid(events: List[String], tid: Int) raises -> Bool:
    for e in events:
        if _s(e, "ph") == "M" and _s(e, "name") == "thread_name" and _f(e, "tid") == Float64(tid):
            return True
    return False


comptime BASE_NS: Int = 1_000_000_000


def test_disabled_recorder_allocates_nothing_and_ignores_observations() raises:
    var rec = ChromeTraceRecorder.with_default_capacity()
    assert_false(rec.is_recording())
    assert_false(rec.is_allocated())
    assert_equal(rec.capacity(), DEFAULT_TRACE_CAPACITY)
    assert_equal(rec.len(), 0)
    assert_true(rec.is_empty())
    assert_equal(rec.retained_bytes(), 0)

    rec.record_stage_parts(BASE_NS, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(BASE_NS + 1_000_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](0))
    rec.record_encoded_parts(
        BASE_NS + 1_000_000, 0, FrameOutcome.Drawn, None, Optional[Float64](0.6),
        Optional[Float64](0.4), Optional[Float64](120.0), None, None, None,
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(0, 750)))

    assert_false(rec.is_allocated())
    assert_equal(rec.len(), 0)
    assert_equal(rec.dropped_events(), 0)

    var export = rec.snapshot()
    assert_equal(export.event_count(), 0)
    var json = chrome_trace_to_json(export)
    assert_equal(_s(json, "displayTimeUnit"), "ms")
    assert_equal(len(_events(json)), 3)


def test_nested_stages_gpu_time_and_encoded_export_valid_chrome_trace_json() raises:
    var rec = ChromeTraceRecorder.new(64)
    rec.set_recording(True)
    assert_true(rec.is_allocated())

    var meta = GpuMeta()
    meta.adapter_name = "Adreno \"750\"\nTest"
    meta.vendor_id = 0x5143
    meta.device_id = 0x0750
    meta.backend = "vulkan"
    meta.driver = "Qualcomm"
    meta.driver_info = "512.744"
    meta.surface_format = "Rgba8UnormSrgb"
    meta.present_mode = "Fifo"
    meta.frame_latency = 2
    meta.forces_whole_frames = False
    rec.observe(FrameObservation.GpuMeta(meta^))

    var b = BASE_NS
    rec.record_stage_parts(b + 0, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(b + 100_000, FrameStage.Runtime, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(b + 200_000, FrameStage.Layout, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(b + 250_500, FrameStage.Text, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(b + 400_500, FrameStage.Text, StageBoundary.End, Optional[Int](0))
    rec.record_stage_parts(b + 600_000, FrameStage.Layout, StageBoundary.End, Optional[Int](0))
    rec.record_stage_parts(b + 1_100_000, FrameStage.Runtime, StageBoundary.End, Optional[Int](0))
    rec.record_stage_parts(b + 1_200_000, FrameStage.Encode, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(b + 2_000_000, FrameStage.Encode, StageBoundary.End, Optional[Int](0))
    rec.record_stage_parts(b + 2_200_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](0))
    rec.record_encoded_parts(
        b + 2_100_000, 0, FrameOutcome.Drawn, None, Optional[Float64](1.0),
        Optional[Float64](0.8), Optional[Float64](120.0), Optional[Int](3_400_000),
        Optional[FrameCacheCounts](_cache(5, 1, 12, 3)),
        Optional[FrameGpuStats](FrameGpuStats.new(None, 18, 2, 100, Optional[String]("whole"))),
    )

    rec.record_encoded_parts(
        b + 10_000_000, 1, FrameOutcome.Skipped, Optional[FrameSkip](FrameSkip.Timeout),
        None, None, Optional[Float64](120.0), None, None, None,
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(0, 1_450)))
    rec.record_encoded_parts(
        b + 18_000_000, 2, FrameOutcome.Drawn, None, Optional[Float64](0.5),
        Optional[Float64](0.4), Optional[Float64](120.0), None, None,
        Optional[FrameGpuStats](FrameGpuStats.new(Optional[Int](640), 7, 1, 25, None)),
    )

    rec.set_recording(False)
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(99, 999)))

    var export = rec.snapshot().with_process_name("BooruApp").with_thread_name("MainUI")
    assert_equal(export.dropped_events(), 0)
    assert_equal(export.gpu_meta().value().vendor_id, 0x5143)

    var json = chrome_trace_to_json(export)
    assert_equal(_s(json, "displayTimeUnit"), "ms")
    assert_equal(_f(json, "metadata.droppedEvents"), 0.0)
    assert_equal(_f(json, "metadata.capacity"), 64.0)
    assert_equal(_s(json, "metadata.gpu.adapterName"), "Adreno \"750\"\nTest")
    assert_equal(_s(json, "metadata.gpu.backend"), "vulkan")

    var events = _events(json)
    # 5 metadata events + 5 stages + 3 encoded + 2 gpu_frame = 15.
    assert_equal(len(events), 15)
    assert_equal(_s(events[0], "ph"), "M")
    assert_equal(_s(events[0], "args.name"), "BooruApp")
    assert_equal(_s(events[1], "args.name"), "MainUI")
    assert_equal(_s(events[3], "args.name"), "GPU")
    assert_equal(_f(events[3], "tid"), 2.0)

    var stage_names = List[String]()
    for e in events:
        if _s(e, "ph") == "X" and _s(e, "cat") == "stage":
            stage_names.append(_s(e, "name"))
    assert_equal(len(stage_names), 5)
    assert_equal(stage_names[0], "redraw")
    assert_equal(stage_names[1], "runtime")
    assert_equal(stage_names[2], "layout")
    assert_equal(stage_names[3], "text")
    assert_equal(stage_names[4], "encode")

    var text_ev = String()
    for e in events:
        if _s(e, "name") == "text":
            text_ev = e
    assert_equal(_f(text_ev, "ts"), 250.5)
    assert_equal(_f(text_ev, "dur"), 150.0)
    assert_equal(_f(text_ev, "args.seq"), 0.0)

    var gpu_events = List[String]()
    for e in events:
        if _s(e, "ph") == "X" and _s(e, "cat") == "gpu":
            gpu_events.append(e)
    assert_equal(len(gpu_events), 2)
    assert_equal(_f(gpu_events[0], "tid"), 2.0)
    assert_equal(_f(gpu_events[0], "ts"), 2_100.0)
    assert_equal(_f(gpu_events[0], "dur"), 1_450.0)
    assert_equal(_f(gpu_events[0], "args.seq"), 0.0)
    assert_equal(_f(gpu_events[1], "ts"), 18_000.0)
    assert_equal(_f(gpu_events[1], "dur"), 640.0)
    assert_equal(_f(gpu_events[1], "args.draw_calls"), 7.0)
    assert_equal(_f(gpu_events[1], "args.render_passes"), 1.0)
    assert_equal(_f(gpu_events[1], "args.damage_pct"), 25.0)

    var skip_ev = String()
    for e in events:
        if _s(e, "name") == "frame_encoded" and _f(e, "args.seq") == 1.0:
            skip_ev = e
    assert_equal(_s(skip_ev, "args.outcome"), "skipped")
    assert_equal(_s(skip_ev, "args.skipped"), "timeout")

    rec.release()
    assert_false(rec.is_allocated())
    assert_equal(rec.retained_bytes(), 0)


def test_bounded_ring_evicts_oldest_events_without_unbalanced_slices() raises:
    var rec = ChromeTraceRecorder.new(4)
    rec.set_recording(True)
    for seq in range(10):
        var start = seq * 1_000_000
        rec.record_stage_parts(BASE_NS + start, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](seq))
        rec.record_stage_parts(
            BASE_NS + start + 500_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](seq)
        )
    assert_equal(rec.len(), 4)
    assert_equal(rec.dropped_events(), 6)

    var export = rec.snapshot()
    assert_equal(export.event_count(), 4)
    assert_equal(export.dropped_events(), 6)

    var json = chrome_trace_to_json(export)
    var seqs = List[Int]()
    for e in _events(json):
        if _s(e, "ph") == "X":
            seqs.append(Int(_f(e, "args.seq")))
    assert_equal(len(seqs), 4)
    assert_equal(seqs[0], 6)
    assert_equal(seqs[1], 7)
    assert_equal(seqs[2], 8)
    assert_equal(seqs[3], 9)


def test_interrupted_observation_unwinds_open_stages_and_emits_marker() raises:
    var rec = ChromeTraceRecorder.new(16)
    rec.set_recording(True)
    rec.record_stage_parts(BASE_NS, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(BASE_NS + 100_000, FrameStage.Runtime, StageBoundary.Begin, Optional[Int](0))
    rec.observe(FrameObservation.Interrupted())
    rec.record_stage_parts(BASE_NS + 500_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](0))

    var json = chrome_trace_to_json(rec.snapshot())
    var non_meta = List[String]()
    for e in _events(json):
        if _s(e, "ph") != "M":
            non_meta.append(e)
    assert_equal(len(non_meta), 1)
    assert_equal(_s(non_meta[0], "name"), "interrupted")
    assert_equal(_s(non_meta[0], "ph"), "i")


def test_unmatched_gpu_time_is_dropped_and_counted_never_fabricated() raises:
    var rec = ChromeTraceRecorder.new(32)
    rec.set_recording(True)
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(42, 1_200)))
    rec.record_encoded_parts(
        BASE_NS + 5_000_000, 0, FrameOutcome.Drawn, None, Optional[Float64](0.5),
        Optional[Float64](0.3), Optional[Float64](60.0), None, None, None,
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(99, 888)))

    assert_equal(rec.unmatched_gpu_times(), 2)
    assert_equal(rec.len(), 1)

    var export = rec.snapshot()
    assert_equal(export.unmatched_gpu_times(), 2)
    var json = chrome_trace_to_json(export)
    assert_equal(_f(json, "metadata.unmatchedGpuTimes"), 2.0)
    for e in _events(json):
        assert_false(_s(e, "cat") == "gpu" and _s(e, "ph") == "X")
        assert_false(_f(e, "tid") == 2.0 and _s(e, "ph") != "M")


def test_pipeline_build_events_export_on_ui_and_effect_warm_tracks() raises:
    var rec = ChromeTraceRecorder.new(64)
    rec.set_recording(True)
    rec.record_stage_parts(BASE_NS, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](0))
    rec.observe(
        FrameObservation.PipelineBuilt(
            PipelineBuildEvent("uber", BASE_NS + 5_000_000, 2_000_000, False, True, Optional[Int](0))
        )
    )
    rec.observe(
        FrameObservation.PipelineBuilt(
            PipelineBuildEvent("layer gaussian", BASE_NS + 8_000_000, 1_500_000, True, False, None)
        )
    )
    rec.record_stage_parts(BASE_NS + 10_000_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](0))

    var events = _events(chrome_trace_to_json(rec.snapshot()))
    assert_true(_has_meta_tid(events, 3))

    var pipes = List[String]()
    for e in events:
        if _s(e, "ph") == "X" and _s(e, "cat") == "gpu.pipeline":
            pipes.append(e)
    assert_equal(len(pipes), 2)

    var ui_pipe = String()
    var warm_pipe = String()
    for e in pipes:
        if _s(e, "name") == "uber":
            ui_pipe = e
        if _s(e, "name") == "layer gaussian":
            warm_pipe = e
    assert_equal(_f(ui_pipe, "tid"), 1.0)
    assert_equal(_f(ui_pipe, "ts"), 3_000.0)
    assert_equal(_f(ui_pipe, "dur"), 2_000.0)
    assert_equal(_s(ui_pipe, "args.key"), "uber")
    assert_false(_b(ui_pipe, "args.warm_thread"))
    assert_true(_b(ui_pipe, "args.precompiled"))
    assert_equal(_f(ui_pipe, "args.seq"), 0.0)

    assert_equal(_f(warm_pipe, "tid"), 3.0)
    assert_equal(_f(warm_pipe, "ts"), 6_500.0)
    assert_equal(_f(warm_pipe, "dur"), 1_500.0)
    assert_true(_b(warm_pipe, "args.warm_thread"))
    assert_false(_b(warm_pipe, "args.precompiled"))
    assert_equal(_get(warm_pipe, "args.seq"), "")

    # UI-only pipeline builds must NOT emit an EffectWarm track.
    var ui_only = ChromeTraceRecorder.new(16)
    ui_only.set_recording(True)
    ui_only.observe(
        FrameObservation.PipelineBuilt(
            PipelineBuildEvent("element shader", BASE_NS + 1_000_000, 500_000, False, False, Optional[Int](1))
        )
    )
    var ui_events = _events(chrome_trace_to_json(ui_only.snapshot()))
    assert_false(_has_meta_tid(ui_events, 3))
    for e in ui_events:
        assert_false(_f(e, "tid") == 3.0)


def test_delayed_warm_thread_delivery_preserves_original_completion_timestamp() raises:
    var rec = ChromeTraceRecorder.new(64)
    rec.set_recording(True)
    rec.record_stage_parts(BASE_NS + 0, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](0))
    rec.record_stage_parts(BASE_NS + 16_000_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](0))
    rec.record_stage_parts(BASE_NS + 50_000_000, FrameStage.Redraw, StageBoundary.Begin, Optional[Int](3))
    rec.record_stage_parts(BASE_NS + 66_000_000, FrameStage.Redraw, StageBoundary.End, Optional[Int](3))
    rec.observe(
        FrameObservation.PipelineBuilt(
            PipelineBuildEvent("backdrop blur", BASE_NS + 9_000_000, 3_000_000, True, False, None)
        )
    )

    var spans = List[String]()
    for e in _events(chrome_trace_to_json(rec.snapshot())):
        if _s(e, "ph") == "X":
            spans.append(e)
    assert_equal(len(spans), 3)
    assert_equal(_s(spans[0], "name"), "redraw")
    assert_equal(_f(spans[0], "ts"), 0.0)
    assert_equal(_s(spans[1], "name"), "backdrop blur")
    assert_equal(_s(spans[1], "cat"), "gpu.pipeline")
    assert_equal(_f(spans[1], "tid"), 3.0)
    assert_equal(_f(spans[1], "ts"), 6_000.0)
    assert_equal(_f(spans[1], "dur"), 3_000.0)
    assert_equal(_s(spans[2], "name"), "redraw")
    assert_equal(_f(spans[2], "ts"), 50_000.0)


def test_layer_target_alloc_events_export_pool_miss_and_reuse_metadata() raises:
    var rec = ChromeTraceRecorder.new(32)
    rec.set_recording(True)
    rec.record_layer_target_alloc_at(
        BASE_NS + 2_000_000,
        LayerTargetAllocEvent(512, 256, "Bgra8UnormSrgb", 512 * 256 * 4, False, Optional[Int](1)),
    )
    rec.record_layer_target_alloc_at(
        BASE_NS + 4_500_000,
        LayerTargetAllocEvent(256, 128, "Rgba16Float", 256 * 128 * 8, True, Optional[Int](2)),
    )

    var layer_evs = List[String]()
    for e in _events(chrome_trace_to_json(rec.snapshot())):
        if _s(e, "ph") == "i" and _s(e, "cat") == "gpu.layer":
            layer_evs.append(e)
    assert_equal(len(layer_evs), 2)

    assert_equal(_s(layer_evs[0], "name"), "layer_target_alloc")
    assert_equal(_s(layer_evs[0], "s"), "t")
    assert_equal(_f(layer_evs[0], "tid"), 1.0)
    assert_equal(_f(layer_evs[0], "ts"), 0.0)
    assert_equal(_f(layer_evs[0], "args.width"), 512.0)
    assert_equal(_f(layer_evs[0], "args.height"), 256.0)
    assert_equal(_s(layer_evs[0], "args.format"), "Bgra8UnormSrgb")
    assert_equal(_f(layer_evs[0], "args.bytes"), 524_288.0)
    assert_false(_b(layer_evs[0], "args.reused_pool"))
    assert_equal(_f(layer_evs[0], "args.seq"), 1.0)

    assert_equal(_s(layer_evs[1], "name"), "layer_target_reuse")
    assert_equal(_f(layer_evs[1], "ts"), 2_500.0)
    assert_equal(_s(layer_evs[1], "args.format"), "Rgba16Float")
    assert_equal(_f(layer_evs[1], "args.bytes"), 262_144.0)
    assert_true(_b(layer_evs[1], "args.reused_pool"))
    assert_equal(_f(layer_evs[1], "args.seq"), 2.0)


def test_disabled_recorder_skips_pipeline_and_layer_build_events_without_allocating() raises:
    var rec = ChromeTraceRecorder.with_default_capacity()
    rec.observe(
        FrameObservation.PipelineBuilt(
            PipelineBuildEvent("uber", BASE_NS, 1_000_000, False, True, Optional[Int](0))
        )
    )
    rec.observe(
        FrameObservation.LayerTargetAllocated(
            LayerTargetAllocEvent(128, 128, "Bgra8UnormSrgb", 65_536, False, Optional[Int](0))
        )
    )
    assert_false(rec.is_allocated())
    assert_true(rec.is_empty())
    assert_equal(rec.retained_bytes(), 0)


def test_inline_and_duplicate_gpu_times_do_not_emit_duplicate_spans_and_wrap_takes_newest() raises:
    var rec = ChromeTraceRecorder.new(64)
    rec.set_recording(True)

    # Drawn seq 1 already carries inline gpu_us, so no async anchor may be buffered.
    rec.record_encoded_parts(
        BASE_NS + 1_000_000, 1, FrameOutcome.Drawn, None, Optional[Float64](0.4),
        Optional[Float64](0.2), Optional[Float64](120.0), None, None,
        Optional[FrameGpuStats](FrameGpuStats.new(Optional[Int](640), 4, 1, 20, None)),
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(1, 900)))
    assert_equal(rec.unmatched_gpu_times(), 1)

    # Drawn seq 2 awaits async GpuTime: first consumes anchor, duplicate is counted unmatched.
    rec.record_encoded_parts(
        BASE_NS + 2_000_000, 2, FrameOutcome.Drawn, None, Optional[Float64](0.4),
        Optional[Float64](0.2), Optional[Float64](120.0), None, None,
        Optional[FrameGpuStats](FrameGpuStats.new(None, 8, 2, 50, None)),
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(2, 1_200)))
    assert_equal(rec.unmatched_gpu_times(), 1)
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(2, 1_500)))
    assert_equal(rec.unmatched_gpu_times(), 2)

    # Skipped seq 3 never buffers an async GPU anchor.
    rec.record_encoded_parts(
        BASE_NS + 3_000_000, 3, FrameOutcome.Skipped, Optional[FrameSkip](FrameSkip.Timeout),
        None, None, Optional[Float64](120.0), None, None, None,
    )
    rec.observe(FrameObservation.GpuTime(CompletedGpuTime(3, 500)))
    assert_equal(rec.unmatched_gpu_times(), 3)

    var gpu_seq = List[Float64]()
    var gpu_dur = List[Float64]()
    for e in _events(chrome_trace_to_json(rec.snapshot())):
        if _s(e, "ph") == "X" and _s(e, "cat") == "gpu":
            gpu_seq.append(_f(e, "args.seq"))
            gpu_dur.append(_f(e, "dur"))
    assert_equal(len(gpu_seq), 2)
    assert_equal(gpu_seq[0], 1.0)
    assert_equal(gpu_dur[0], 640.0)
    assert_equal(gpu_seq[1], 2.0)
    assert_equal(gpu_dur[1], 1_200.0)

    # Wrap the 64-slot encoded anchor ring so an older seq 7 is superseded by a newer seq 7.
    var wrap = ChromeTraceRecorder.new(256)
    wrap.set_recording(True)
    for i in range(10):
        wrap.record_encoded_parts(
            BASE_NS + i * 1_000_000, 1_000 + i, FrameOutcome.Drawn, None, None, None, None, None, None, None
        )
    wrap.record_encoded_parts(BASE_NS + 10_000_000, 7, FrameOutcome.Drawn, None, None, None, None, None, None, None)
    for i in range(55):
        wrap.record_encoded_parts(
            BASE_NS + (11 + i) * 1_000_000, 2_000 + i, FrameOutcome.Drawn, None, None, None, None, None, None, None
        )
    wrap.record_encoded_parts(BASE_NS + 90_000_000, 7, FrameOutcome.Drawn, None, None, None, None, None, None, None)
    wrap.observe(FrameObservation.GpuTime(CompletedGpuTime(7, 333)))
    assert_equal(wrap.unmatched_gpu_times(), 0)
    # A duplicate GpuTime must not match the superseded seq 7 slot.
    wrap.observe(FrameObservation.GpuTime(CompletedGpuTime(7, 444)))
    assert_equal(wrap.unmatched_gpu_times(), 1)

    var wgpu = List[String]()
    for e in _events(chrome_trace_to_json(wrap.snapshot())):
        if _s(e, "ph") == "X" and _s(e, "cat") == "gpu":
            wgpu.append(e)
    assert_equal(len(wgpu), 1)
    assert_equal(_f(wgpu[0], "ts"), 90_000.0)
    assert_equal(_f(wgpu[0], "dur"), 333.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
