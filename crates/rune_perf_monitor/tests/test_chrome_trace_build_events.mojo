# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/chrome_trace/build_events.rs
# and src/chrome_trace/json.rs (direct writer checks)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Direct checks of the build-events payload writers and JSON helpers (step 149.18).

Upstream build_events.rs and json.rs carry no `#[test]` functions of their own; their behaviour is
exercised through chrome_trace_tests.rs, which is ported in tests/test_chrome_trace.mojo (149.16).
These checks pin the per-payload field and track layout directly, without the recorder.

DEFERRED (one marker each, needs WindowMonitor from 149.4 / 149.15):
- window_monitor_records_pipeline_and_layer_events_into_chrome_trace (chrome_trace_tests.rs)
"""
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_perf_monitor.chrome_trace.build_events import (
    write_layer_target_alloc_json,
    write_pipeline_build_json,
    write_present_wait_json,
)
from rune_perf_monitor.chrome_trace.json import (
    TID_EFFECT_WARM,
    TID_GPU,
    TID_PRESENT_WORKER,
    TID_UI,
    write_gpu_meta,
    write_meta_name,
    write_meta_sort_index,
    write_sep,
)
from rune_perf_monitor.chrome_trace.mod import (
    PRESENT_WAIT_ACQUIRE_IMAGE,
    PRESENT_WAIT_ACQUIRE_WORKER,
    PRESENT_WAIT_WORKER_PRESENT,
    PRESENT_WAIT_WORKER_SUBMIT,
    LayerTargetAllocTrace,
    PipelineBuildTrace,
    PresentWaitTrace,
)
from rune_present.gpu import GpuMeta

comptime PID: Int = 1


def _has(s: String, needle: String) -> Bool:
    return needle in s


def test_pipeline_build_ui_track() raises:
    var out = String()
    write_pipeline_build_json(
        out, 2_000_000, PipelineBuildTrace("shader_a", 500_000, False, False, Optional[Int](9)), PID, TID_UI, TID_EFFECT_WARM
    )
    assert_true(_has(out, '"cat":"gpu.pipeline","ph":"X"'))
    assert_true(_has(out, '"tid":1,"ts":2000'))
    assert_true(_has(out, '"dur":500'))
    assert_true(_has(out, '"warm_thread":false'))
    assert_true(_has(out, '"precompiled":false'))
    assert_true(_has(out, '"seq":9}}'))


def test_pipeline_build_warm_track_and_no_seq() raises:
    var out = String()
    write_pipeline_build_json(
        out, 0, PipelineBuildTrace("shader_b", 1_000, True, True, Optional[Int]()), PID, TID_UI, TID_EFFECT_WARM
    )
    assert_true(_has(out, '"tid":3,'))
    assert_true(_has(out, '"warm_thread":true'))
    assert_true(_has(out, '"precompiled":true'))
    assert_false(_has(out, '"seq"'))


def test_layer_target_alloc_marker_names() raises:
    var alloc = String()
    write_layer_target_alloc_json(alloc, 5_000, LayerTargetAllocTrace(64, 32, "bgra8", 8192, False, Optional[Int]()), PID, TID_UI)
    assert_true(_has(alloc, '"name":"layer_target_alloc"'))
    assert_true(_has(alloc, '"cat":"gpu.layer","ph":"i","s":"t"'))
    assert_true(_has(alloc, '"width":64,"height":32,"format":"bgra8","bytes":8192'))
    assert_true(_has(alloc, '"reused_pool":false'))
    assert_false(_has(alloc, '"seq"'))

    var reuse = String()
    write_layer_target_alloc_json(reuse, 5_000, LayerTargetAllocTrace(64, 32, "bgra8", 8192, True, Optional[Int](4)), PID, TID_UI)
    assert_true(_has(reuse, '"name":"layer_target_reuse"'))
    assert_true(_has(reuse, '"reused_pool":true'))
    assert_true(_has(reuse, '"seq":4}}'))


def test_present_wait_names_and_tracks() raises:
    var acq = String()
    write_present_wait_json(acq, 1_000, PresentWaitTrace(PRESENT_WAIT_ACQUIRE_WORKER, 3, Optional[Int](2), 250), PID, TID_UI, TID_PRESENT_WORKER)
    assert_true(_has(acq, '"name":"acquire_worker_wait","cat":"frame.acquire"'))
    assert_true(_has(acq, '"tid":1,'))
    assert_true(_has(acq, '"args":{"seq":3,"waited_on_seq":2}'))

    var img = String()
    write_present_wait_json(img, 1_000, PresentWaitTrace(PRESENT_WAIT_ACQUIRE_IMAGE, 3, Optional[Int](), 250), PID, TID_UI, TID_PRESENT_WORKER)
    assert_true(_has(img, '"name":"acquire_image_wait"'))
    assert_true(_has(img, '"tid":1,'))
    assert_false(_has(img, 'waited_on_seq'))

    var sub = String()
    write_present_wait_json(sub, 1_000, PresentWaitTrace(PRESENT_WAIT_WORKER_SUBMIT, 3, Optional[Int](), 250), PID, TID_UI, TID_PRESENT_WORKER)
    assert_true(_has(sub, '"name":"present_worker_submit","cat":"gpu.present"'))
    assert_true(_has(sub, '"tid":4,'))

    var pres = String()
    write_present_wait_json(pres, 1_000, PresentWaitTrace(PRESENT_WAIT_WORKER_PRESENT, 3, Optional[Int](), 250), PID, TID_UI, TID_PRESENT_WORKER)
    assert_true(_has(pres, '"name":"present_worker_present","cat":"gpu.present"'))
    assert_true(_has(pres, '"tid":4,'))


def test_write_sep_comma_only_between_events() raises:
    var out = String()
    var first = True
    write_sep(out, first)
    assert_equal(out, "")
    assert_false(first)
    write_sep(out, first)
    assert_equal(out, ",")
    write_sep(out, first)
    assert_equal(out, ",,")


def test_meta_name_and_sort_index() raises:
    var out = String()
    var first = True
    write_meta_name(out, first, "thread_name", TID_GPU, "GPU")
    write_meta_sort_index(out, first, TID_GPU, 2)
    assert_true(_has(out, '{"name":"thread_name","ph":"M","pid":1,"tid":2,"args":{"name":"GPU"}}'))
    assert_true(_has(out, ',{"name":"thread_sort_index","ph":"M","pid":1,"tid":2,"args":{"sort_index":2}}'))


def test_gpu_meta_block() raises:
    var gpu = GpuMeta()
    gpu.adapter_name = String("TestAdapter")
    gpu.vendor_id = 4318
    gpu.device_id = 7
    gpu.backend = String("metal")
    gpu.driver = String("drv")
    gpu.driver_info = String("info")
    gpu.surface_format = String("bgra8")
    gpu.present_mode = String("fifo")
    gpu.frame_latency = 2
    gpu.forces_whole_frames = True
    var out = String()
    write_gpu_meta(out, gpu)
    assert_true(_has(out, '"adapterName":"TestAdapter","vendorId":4318,"deviceId":7'))
    assert_true(_has(out, '"backend":"metal"'))
    assert_true(_has(out, '"frameLatency":2,"forcesWholeFrames":true}'))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
