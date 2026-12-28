# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/monitor.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lazy video-mode loading for a macOS-id monitor (upstream monitor.rs `tests`)."""

from std.memory import ArcPointer
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_window.dpi import PhysicalPosition, PhysicalSize
from rune_window.monitor import MonitorHandle, MonitorInfo, MonitorNativeId, VideoModeInfo, VideoModeLoader


struct _MacLoader(Copyable, VideoModeLoader):
    var calls: ArcPointer[Int]

    def __init__(out self):
        self.calls = ArcPointer(0)

    def load(self, info: MonitorInfo) -> List[VideoModeInfo]:
        self.calls[] += 1
        var modes = List[VideoModeInfo]()
        var display_id: UInt32
        match info.native_id:
            case MonitorNativeId.MacOS(id):
                display_id = id
            case _:
                return modes^
        modes.append(
            VideoModeInfo(
                PhysicalSize[DType.uint32](2560 + display_id, 1600),
                UInt16(32),
                info.refresh_rate_millihertz.value(),
            )
        )
        return modes^


def test_lazy_video_modes_info_first_loads_once_for_macos_id() raises:
    var loader = _MacLoader()
    var modes_eager = List[VideoModeInfo]()
    modes_eager.append(VideoModeInfo(PhysicalSize[DType.uint32](800, 600), UInt16(32), UInt32(60_000)))
    var base = MonitorInfo(
        Optional[String](String("Monitor #1")),
        PhysicalSize[DType.uint32](2560, 1600),
        PhysicalPosition[DType.int32](0, 0),
        2.0,
        Optional[UInt32](UInt32(120_000)),
        MonitorNativeId.MacOS(42),
        modes_eager^,
    )
    var eager_empty = MonitorHandle(
        MonitorInfo(
            base.name.copy(),
            base.size.copy(),
            base.position.copy(),
            base.scale_factor,
            base.refresh_rate_millihertz,
            base.native_id.copy(),
            List[VideoModeInfo](),
        )
    )
    var mon = MonitorHandle.with_lazy_video_modes(base.copy())

    assert_true(mon.has_lazy_video_modes())
    assert_false(mon.has_loaded_lazy_video_modes())
    assert_true(mon == eager_empty)
    assert_equal(loader.calls[], 0)

    var info = mon.info(loader.copy())
    assert_equal(loader.calls[], 1)
    assert_true(mon.has_loaded_lazy_video_modes())
    assert_equal(len(info.video_modes), 1)
    assert_true(info.video_modes[0].size == PhysicalSize[DType.uint32](2602, 1600))
    assert_equal(Int(info.video_modes[0].refresh_rate_millihertz), 120_000)
    assert_equal(len(mon.video_modes(loader.copy())), 1)
    assert_equal(loader.calls[], 1)
    assert_true(mon == eager_empty)


def _hash_of(mon: MonitorHandle) -> UInt64:
    return hash(mon)


def test_monitor_eq_cmp_hash_consistency() raises:
    # Mirrors upstream `monitor_eq_ord_hash_consistency...`: equal handles hash equal, and a
    # handle with an extra video mode is unequal and orders after the base one.
    var mode = VideoModeInfo(PhysicalSize[DType.uint32](2560, 1440), UInt16(32), UInt32(120_000))
    var base_modes = List[VideoModeInfo]()
    base_modes.append(mode.copy())
    var base_info = MonitorInfo(
        Optional[String](String("Primary")),
        PhysicalSize[DType.uint32](2560, 1440),
        PhysicalPosition[DType.int32](0, 0),
        2.0,
        Optional[UInt32](UInt32(120_000)),
        MonitorNativeId.Wayland(17),
        base_modes^,
    )
    var other_info = base_info.copy()
    other_info.video_modes.append(
        VideoModeInfo(PhysicalSize[DType.uint32](1920, 1080), UInt16(32), UInt32(60_000))
    )
    var mon_a = MonitorHandle(base_info.copy())
    var mon_b = MonitorHandle(other_info^)
    assert_false(mon_a == mon_b)
    assert_true(mon_a.cmp(mon_b) != 0)
    assert_equal(_hash_of(mon_a), _hash_of(mon_a.copy()))
    assert_equal(_hash_of(mon_a), _hash_of(MonitorHandle(base_info^)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
