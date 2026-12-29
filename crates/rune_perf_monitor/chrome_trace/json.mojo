# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/chrome_trace/json.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-dependency Chrome Trace Event JSON writer (`{"traceEvents":[...]}`) for Perfetto and
`chrome://tracing` (step 149.18, partial).

Deviations: the `ScratchWriter` sink is a `String` here; `first` separators are a `mut Bool`.

`write_chrome_trace_json` (step 149.16 unblocked it: the recorder types are in `chrome_trace/mod.mojo`)
writes the whole document; the PipelineBuild / LayerTargetAlloc / PresentWait arms dispatch to
`build_events.mojo`. `chrome_trace_to_json` is the `to_json_string` of the Rust export.
"""
from rune_perf_monitor.chrome_trace.build_events import (
    write_layer_target_alloc_json,
    write_pipeline_build_json,
    write_present_wait_json,
)
from rune_perf_monitor.chrome_trace.mod import (
    KIND_ENCODED,
    KIND_GPU_FRAME,
    KIND_INTERRUPTED,
    KIND_LAYER_TARGET_ALLOC,
    KIND_PIPELINE_BUILD,
    KIND_PRESENT_WAIT,
    KIND_STAGE,
    ChromeTraceExport,
    TraceEvent,
)
from rune_perf_monitor.json_fmt.prim import write_f64, write_json_str, write_ns_as_us, write_u64
from rune_perf_monitor.stages import stage_name_by_index
from rune_present.gpu import GpuMeta


comptime PID: Int = 1
comptime TID_UI: Int = 1
comptime TID_GPU: Int = 2
comptime TID_EFFECT_WARM: Int = 3
comptime TID_PRESENT_WORKER: Int = 4


def write_sep(mut out: String, mut first: Bool):
    """Comma before every event after the first."""
    if first:
        first = False
    else:
        out += ","


def write_meta_name(mut out: String, mut first: Bool, meta_name: String, tid: Int, label: String):
    """`ph: "M"` metadata event naming a thread or process."""
    write_sep(out, first)
    out += '{"name":'
    write_json_str(out, meta_name)
    out += ',"ph":"M","pid":'
    write_u64(out, UInt64(PID))
    out += ',"tid":'
    write_u64(out, UInt64(tid))
    out += ',"args":{"name":'
    write_json_str(out, label)
    out += "}}"


def write_meta_sort_index(mut out: String, mut first: Bool, tid: Int, sort_index: Int):
    """`thread_sort_index` metadata event for one track."""
    write_sep(out, first)
    out += '{"name":"thread_sort_index","ph":"M","pid":'
    write_u64(out, UInt64(PID))
    out += ',"tid":'
    write_u64(out, UInt64(tid))
    out += ',"args":{"sort_index":'
    write_u64(out, UInt64(sort_index))
    out += "}}"


def write_gpu_meta(mut out: String, gpu: GpuMeta):
    """`gpu` object in the trace `metadata` block."""
    out += '{"adapterName":'
    write_json_str(out, gpu.adapter_name)
    out += ',"vendorId":'
    write_u64(out, UInt64(gpu.vendor_id))
    out += ',"deviceId":'
    write_u64(out, UInt64(gpu.device_id))
    out += ',"backend":'
    write_json_str(out, gpu.backend)
    out += ',"driver":'
    write_json_str(out, gpu.driver)
    out += ',"driverInfo":'
    write_json_str(out, gpu.driver_info)
    out += ',"surfaceFormat":'
    write_json_str(out, gpu.surface_format)
    out += ',"presentMode":'
    write_json_str(out, gpu.present_mode)
    out += ',"frameLatency":'
    write_u64(out, UInt64(gpu.frame_latency))
    out += ',"forcesWholeFrames":'
    out += "true" if gpu.forces_whole_frames else "false"
    out += "}"


comptime OUTCOME_DRAWN: Int = 0
comptime OUTCOME_UNCHANGED: Int = 1


def _outcome_name(code: Int) -> String:
    if code == 0:
        return "drawn"
    if code == OUTCOME_UNCHANGED:
        return "unchanged"
    return "skipped"


def _skip_name(code: Int) -> String:
    if code == 0:
        return "timeout"
    if code == 1:
        return "covered"
    return "surface"


def write_chrome_trace_json(export: ChromeTraceExport, mut out: String):
    """Strict RFC 8259 `{"traceEvents":[...]}` document (`write_chrome_trace_json`)."""
    var has_gpu_track = False
    var has_warm_track = False
    var has_worker_track = False
    for i in range(export.event_count()):
        var k = export._events[i].kind.tag
        if k == KIND_GPU_FRAME:
            has_gpu_track = True
        elif k == KIND_PIPELINE_BUILD and export._events[i].kind.pipeline.value().warm_thread:
            has_warm_track = True
        elif k == KIND_PRESENT_WAIT and export._events[i].kind.present.value().is_worker_track():
            has_worker_track = True

    out += '{"traceEvents":['
    var first = True
    write_meta_name(out, first, "process_name", TID_UI, export._process_name)
    write_meta_name(out, first, "thread_name", TID_UI, export._thread_name)
    write_meta_sort_index(out, first, TID_UI, 0)
    if has_gpu_track:
        write_meta_name(out, first, "thread_name", TID_GPU, "GPU")
        write_meta_sort_index(out, first, TID_GPU, 1)
    if has_warm_track:
        write_meta_name(out, first, "thread_name", TID_EFFECT_WARM, "EffectWarm")
        write_meta_sort_index(out, first, TID_EFFECT_WARM, 2)
    if has_worker_track:
        write_meta_name(out, first, "thread_name", TID_PRESENT_WORKER, "PresentWorker")
        write_meta_sort_index(out, first, TID_PRESENT_WORKER, 3)
    for i in range(export.event_count()):
        write_sep(out, first)
        write_event(out, export._events[i])

    out += '],"displayTimeUnit":"ms","metadata":{"droppedEvents":'
    write_u64(out, UInt64(export._dropped_events))
    out += ',"unmatchedGpuTimes":'
    write_u64(out, UInt64(export._unmatched_gpu_times))
    out += ',"capacity":'
    write_u64(out, UInt64(export._capacity))
    if export._gpu_meta:
        out += ',"gpu":'
        write_gpu_meta(out, export._gpu_meta.value().copy())
    out += "}}"


def chrome_trace_to_json(export: ChromeTraceExport) -> String:
    """`to_json_string`: the Chrome Trace document as an owned `String`."""
    var out = String()
    write_chrome_trace_json(export, out)
    return out^


def write_event(mut out: String, ev: TraceEvent):
    """One timeline event (`write_event`): the Stage, GpuFrame, Encoded and Interrupted arms here;
    the build-event arms in `build_events.mojo`."""
    var k = ev.kind.tag
    if k == KIND_STAGE:
        var s = ev.kind.stage.value()
        out += '{"name":'
        write_json_str(out, stage_name_by_index(s.stage_idx))
        out += ',"cat":"stage","ph":"X","pid":'
        write_u64(out, UInt64(PID))
        out += ',"tid":'
        write_u64(out, UInt64(TID_UI))
        out += ',"ts":'
        write_ns_as_us(out, UInt64(ev.ts_ns))
        out += ',"dur":'
        write_ns_as_us(out, UInt64(s.dur_ns))
        if s.seq:
            out += ',"args":{"seq":'
            write_u64(out, UInt64(s.seq.value()))
            out += "}}"
        else:
            out += "}"
    elif k == KIND_GPU_FRAME:
        var g = ev.kind.gpu.value()
        out += '{"name":"gpu_frame","cat":"gpu","ph":"X","pid":'
        write_u64(out, UInt64(PID))
        out += ',"tid":'
        write_u64(out, UInt64(TID_GPU))
        out += ',"ts":'
        write_ns_as_us(out, UInt64(ev.ts_ns))
        out += ',"dur":'
        write_u64(out, UInt64(g.gpu_us))
        out += ',"args":{"seq":'
        write_u64(out, UInt64(g.seq))
        out += ',"gpu_us":'
        write_u64(out, UInt64(g.gpu_us))
        if g.draw_calls:
            out += ',"draw_calls":'
            write_u64(out, UInt64(g.draw_calls.value()))
        if g.render_passes:
            out += ',"render_passes":'
            write_u64(out, UInt64(g.render_passes.value()))
        if g.damage_pct:
            out += ',"damage_pct":'
            write_u64(out, UInt64(g.damage_pct.value()))
        out += "}}"
    elif k == KIND_ENCODED:
        var e = ev.kind.encoded.value()
        out += '{"name":"frame_encoded","cat":"frame","ph":"i","s":"t","pid":'
        write_u64(out, UInt64(PID))
        out += ',"tid":'
        write_u64(out, UInt64(TID_UI))
        out += ',"ts":'
        write_ns_as_us(out, UInt64(ev.ts_ns))
        out += ',"args":{"seq":'
        write_u64(out, UInt64(e.seq))
        out += ',"outcome":'
        write_json_str(out, _outcome_name(e.outcome))
        if e.skip_reason:
            out += ',"skipped":'
            write_json_str(out, _skip_name(e.skip_reason.value()))
        if e.update_ms:
            out += ',"update_ms":'
            write_f64(out, e.update_ms.value())
        if e.encode_ms:
            out += ',"encode_ms":'
            write_f64(out, e.encode_ms.value())
        if e.refresh_hz:
            out += ',"refresh_hz":'
            write_f64(out, e.refresh_hz.value())
        if e.input_to_frame_us:
            out += ',"input_to_frame_us":'
            write_u64(out, UInt64(e.input_to_frame_us.value()))
        if e.cache:
            var c = e.cache.value()
            out += ',"cache":{"memo_hits":'
            write_u64(out, UInt64(c.memo_hits))
            out += ',"memo_misses":'
            write_u64(out, UInt64(c.memo_misses))
            out += ',"paint_hits":'
            write_u64(out, UInt64(c.paint_hits))
            out += ',"paint_misses":'
            write_u64(out, UInt64(c.paint_misses))
            out += "}"
        if e.gpu_stats:
            var gs = e.gpu_stats.value()
            out += ',"gpu":{"draw_calls":'
            write_u64(out, UInt64(gs.draw_calls))
            out += ',"render_passes":'
            write_u64(out, UInt64(gs.render_passes))
            out += ',"damage_pct":'
            write_u64(out, UInt64(gs.damage_pct))
            if gs.gpu_us:
                out += ',"gpu_us":'
                write_u64(out, UInt64(gs.gpu_us.value()))
            if gs.whole_why:
                out += ',"whole_why":'
                write_json_str(out, gs.whole_why.value())
            out += "}"
        out += "}}"
    elif k == KIND_PIPELINE_BUILD:
        write_pipeline_build_json(
            out, ev.ts_ns, ev.kind.pipeline.value(), PID, TID_UI, TID_EFFECT_WARM
        )
    elif k == KIND_LAYER_TARGET_ALLOC:
        write_layer_target_alloc_json(out, ev.ts_ns, ev.kind.layer.value(), PID, TID_UI)
    elif k == KIND_PRESENT_WAIT:
        write_present_wait_json(
            out, ev.ts_ns, ev.kind.present.value(), PID, TID_UI, TID_PRESENT_WORKER
        )
    elif k == KIND_INTERRUPTED:
        out += '{"name":"interrupted","cat":"stage","ph":"i","s":"t","pid":'
        write_u64(out, UInt64(PID))
        out += ',"tid":'
        write_u64(out, UInt64(TID_UI))
        out += ',"ts":'
        write_ns_as_us(out, UInt64(ev.ts_ns))
        out += "}"
