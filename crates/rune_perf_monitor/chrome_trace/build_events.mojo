# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/chrome_trace/build_events.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pipeline compilation and offscreen layer-target allocation Chrome Trace recording and JSON
formatting helpers (step 149.18, partial).

The payload structs (`PipelineBuildTrace`, `LayerTargetAllocTrace`, `PresentWaitTrace`, `PRESENT_WAIT_*`
codes) live in `chrome_trace/mod.mojo` (149.16) so that `TraceEventKind` can hold them.

Deviations: the Rust `ScratchWriter<&mut dyn Write>` sink is a `String` here, so the writers return
nothing (no `io::Result`). `PresentWaitKind` is a `PRESENT_WAIT_*` Int code.

The `ChromeTraceRecorder` record methods (`record_pipeline_build(_at)`, `record_layer_target_alloc(_at)`,
`anchor_epoch`, `record_present_span`, `record_frame_acquire`, `record_present_worker`) live in
`chrome_trace/mod.mojo` (149.16). Direct writer checks: tests/test_chrome_trace_build_events.mojo.
"""
from rune_perf_monitor.chrome_trace.mod import (
    LayerTargetAllocTrace,
    PRESENT_WAIT_ACQUIRE_IMAGE,
    PRESENT_WAIT_ACQUIRE_WORKER,
    PRESENT_WAIT_WORKER_PRESENT,
    PRESENT_WAIT_WORKER_SUBMIT,
    PipelineBuildTrace,
    PresentWaitTrace,
)
from rune_perf_monitor.json_fmt.prim import write_json_str, write_ns_as_us, write_u64


# DEFERRED (149.16 ChromeTraceRecorder): record_pipeline_build / record_pipeline_build_at
# DEFERRED (149.16 ChromeTraceRecorder): record_layer_target_alloc / record_layer_target_alloc_at
# DEFERRED (149.16 ChromeTraceRecorder): anchor_epoch, record_present_span
# DEFERRED (149.16 ChromeTraceRecorder): record_frame_acquire, record_present_worker


def write_pipeline_build_json(
    mut out: String,
    ts_ns: Int,
    ev: PipelineBuildTrace,
    pid: Int,
    tid_ui: Int,
    tid_warm: Int,
):
    """One `PipelineBuildTrace` as a complete duration span (`ph: "X"`, `cat: "gpu.pipeline"`) on the
    UI track (`tid_ui`) or the `"EffectWarm"` track (`tid_warm`)."""
    var tid = tid_warm if ev.warm_thread else tid_ui
    out += '{"name":'
    write_json_str(out, ev.key)
    out += ',"cat":"gpu.pipeline","ph":"X","pid":'
    write_u64(out, UInt64(pid))
    out += ',"tid":'
    write_u64(out, UInt64(tid))
    out += ',"ts":'
    write_ns_as_us(out, UInt64(ts_ns))
    out += ',"dur":'
    write_ns_as_us(out, UInt64(ev.dur_ns))
    out += ',"args":{"key":'
    write_json_str(out, ev.key)
    out += ',"warm_thread":'
    out += "true" if ev.warm_thread else "false"
    out += ',"precompiled":'
    out += "true" if ev.precompiled else "false"
    if ev.seq:
        out += ',"seq":'
        write_u64(out, UInt64(ev.seq.value()))
    out += "}}"


def write_layer_target_alloc_json(
    mut out: String, ts_ns: Int, ev: LayerTargetAllocTrace, pid: Int, tid_ui: Int
):
    """One `LayerTargetAllocTrace` as an instant marker (`ph: "i"`, `s: "t"`, `cat: "gpu.layer"`)
    on the UI track (`tid_ui`)."""
    var name = "layer_target_reuse" if ev.reused_pool else "layer_target_alloc"
    out += '{"name":'
    write_json_str(out, name)
    out += ',"cat":"gpu.layer","ph":"i","s":"t","pid":'
    write_u64(out, UInt64(pid))
    out += ',"tid":'
    write_u64(out, UInt64(tid_ui))
    out += ',"ts":'
    write_ns_as_us(out, UInt64(ts_ns))
    out += ',"args":{"width":'
    write_u64(out, UInt64(ev.width))
    out += ',"height":'
    write_u64(out, UInt64(ev.height))
    out += ',"format":'
    write_json_str(out, ev.format)
    out += ',"bytes":'
    write_u64(out, UInt64(ev.bytes))
    out += ',"reused_pool":'
    out += "true" if ev.reused_pool else "false"
    if ev.seq:
        out += ',"seq":'
        write_u64(out, UInt64(ev.seq.value()))
    out += "}}"


def write_present_wait_json(
    mut out: String, ts_ns: Int, ev: PresentWaitTrace, pid: Int, tid_ui: Int, tid_worker: Int
):
    """One `PresentWaitTrace` as a complete duration span (`ph: "X"`) on the UI track
    (`cat: "frame.acquire"`) or the `"PresentWorker"` track (`cat: "gpu.present"`)."""
    var name: String
    var cat: String
    var tid: Int
    if ev.kind == PRESENT_WAIT_ACQUIRE_WORKER:
        name = "acquire_worker_wait"
        cat = "frame.acquire"
        tid = tid_ui
    elif ev.kind == PRESENT_WAIT_ACQUIRE_IMAGE:
        name = "acquire_image_wait"
        cat = "frame.acquire"
        tid = tid_ui
    elif ev.kind == PRESENT_WAIT_WORKER_SUBMIT:
        name = "present_worker_submit"
        cat = "gpu.present"
        tid = tid_worker
    else:
        name = "present_worker_present"
        cat = "gpu.present"
        tid = tid_worker
    out += '{"name":'
    write_json_str(out, name)
    out += ",\"cat\":"
    write_json_str(out, cat)
    out += ',"ph":"X","pid":'
    write_u64(out, UInt64(pid))
    out += ',"tid":'
    write_u64(out, UInt64(tid))
    out += ',"ts":'
    write_ns_as_us(out, UInt64(ts_ns))
    out += ',"dur":'
    write_ns_as_us(out, UInt64(ev.dur_ns))
    out += ',"args":{"seq":'
    write_u64(out, UInt64(ev.seq))
    if ev.waited_on_seq:
        out += ',"waited_on_seq":'
        write_u64(out, UInt64(ev.waited_on_seq.value()))
    out += "}}"
