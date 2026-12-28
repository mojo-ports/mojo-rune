# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/window_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cursor, icon, window attribute, monitor and Wayland state tests (upstream window_tests.rs, the
subset that needs no platform module). The Windows, macOS, X11, Wayland and web extension hooks and
the `EventLoopBuilder` checks are not ported yet (step 115 and later)."""

from std.memory import ArcPointer
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_window.cursor import BadImage, Cursor, CursorIcon, CustomCursor, CustomCursorSource, MAX_CURSOR_SIZE
from rune_window.dpi import LogicalPosition, LogicalSize, PhysicalPosition, PhysicalSize, Position, Size
from rune_window.icon import BadIcon, Icon, IconData
from rune_window.monitor import MonitorHandle, MonitorInfo, MonitorNativeId, VideoModeInfo, VideoModeLoader
from rune_window.window import (
    ActivationToken,
    Fullscreen,
    ResizeDirection,
    Theme,
    WaylandTiledEdges,
    WaylandWmCapabilities,
    WaylandWmState,
    WindowAttributes,
    WindowButtons,
    WindowLevel,
    cursor_icon_for_resize,
)


def _bad_image_is(err: BadImage, kind: UInt8) -> Bool:
    return err.kind == kind


def test_custom_cursor_and_icon_validation_including_zero_dimensions() raises:
    var valid_rgba = List[UInt8]()
    for _ in range(4 * 4 * 4):
        valid_rgba.append(255)
    var src = CustomCursorSource.from_rgba(valid_rgba.copy(), 4, 4, 2, 3)
    assert_equal(Int(src.width), 4)
    assert_equal(Int(src.height), 4)
    assert_equal(Int(src.hotspot_x), 2)
    assert_equal(Int(src.hotspot_y), 3)
    assert_equal(len(src.rgba), 64)

    var cursor = CustomCursor.from_source(src.copy())
    var cursor_clone = cursor.copy()
    assert_true(Cursor.Custom(cursor.copy()) == Cursor.Custom(cursor_clone.copy()))
    assert_true(cursor.same_source(cursor_clone))

    var zeros3 = List[UInt8]()
    for _ in range(3):
        zeros3.append(0)
    var bad_bytes = CustomCursorSource.validate_rgba(len(zeros3), 1, 1, 0, 0)
    assert_true(Bool(bad_bytes) and _bad_image_is(bad_bytes.value(), BadImage.KIND_BYTE_COUNT))
    assert_true(bad_bytes.value().pixel_count == 3)

    var zeros16 = List[UInt8]()
    for _ in range(16):
        zeros16.append(0)
    var bad_dims = CustomCursorSource.validate_rgba(len(zeros16), 4, 4, 0, 0)
    assert_true(Bool(bad_dims) and _bad_image_is(bad_dims.value(), BadImage.KIND_DIMENSIONS))
    assert_true(bad_dims.value().width_x_height == 16 and bad_dims.value().pixel_count == 4)

    var bad_hot = CustomCursorSource.validate_rgba(len(zeros16), 2, 2, 2, 0)
    assert_true(Bool(bad_hot) and _bad_image_is(bad_hot.value(), BadImage.KIND_HOTSPOT))
    assert_true(bad_hot.value().hotspot_x == 2 and bad_hot.value().hotspot_y == 0)

    var none_list = List[UInt8]()
    var too_large = CustomCursorSource.validate_rgba(len(none_list), MAX_CURSOR_SIZE + 1, 1, 0, 0)
    assert_true(Bool(too_large) and _bad_image_is(too_large.value(), BadImage.KIND_TOO_LARGE))

    var icon = Icon.from_rgba(valid_rgba.copy(), 4, 4)
    assert_equal(Int(icon.width()), 4)
    assert_equal(Int(icon.height()), 4)
    assert_equal(len(icon.rgba()), 64)

    var empty = List[UInt8]()
    var zero_zero = Icon.validate_rgba(len(empty), 0, 0)
    assert_true(Bool(zero_zero) and zero_zero.value().kind == BadIcon.KIND_ZERO_DIMENSIONS)
    assert_true(zero_zero.value().width == 0 and zero_zero.value().height == 0)
    var zero_h = Icon.validate_rgba(len(empty), 0, 16)
    assert_true(Bool(zero_h) and zero_h.value().height == 16)

    var five = List[UInt8]()
    for _ in range(5):
        five.append(0)
    var bad_five = Icon.validate_rgba(len(five), 1, 1)
    assert_true(Bool(bad_five) and bad_five.value().kind == BadIcon.KIND_BYTE_COUNT)
    assert_true(bad_five.value().pixel_count == 5)

    var eight = List[UInt8]()
    for _ in range(8):
        eight.append(0)
    var bad_eight = Icon.validate_rgba(len(eight), 4, 4)
    assert_true(Bool(bad_eight) and bad_eight.value().kind == BadIcon.KIND_DIMENSIONS)
    assert_true(bad_eight.value().width_x_height == 16 and bad_eight.value().pixel_count == 2)


def test_cursor_icon_css_names_and_resize_direction_mapping() raises:
    assert_equal(String(CursorIcon.Default.name()), "default")
    assert_equal(String(CursorIcon.Pointer.name()), "pointer")
    assert_equal(String(CursorIcon.ColResize.name()), "col-resize")
    assert_equal(String(CursorIcon.NwseResize.name()), "nwse-resize")
    assert_equal(String(CursorIcon.ZoomOut.name()), "zoom-out")

    assert_true(cursor_icon_for_resize(ResizeDirection.NorthEast) == CursorIcon.NeResize)
    assert_true(cursor_icon_for_resize(ResizeDirection.SouthWest) == CursorIcon.SwResize)
    assert_true(cursor_icon_for_resize(ResizeDirection.West) == CursorIcon.WResize)


def test_window_button_and_wayland_edge_helpers() raises:
    var buttons = WindowButtons.all()
    assert_true(buttons.contains(WindowButtons.CLOSE))
    assert_true(buttons.contains(WindowButtons.MINIMIZE | WindowButtons.MAXIMIZE))
    assert_false(WindowButtons(WindowButtons.CLOSE).contains(WindowButtons.MAXIMIZE))

    var edges = WaylandTiledEdges.from_array(SIMD[DType.bool, 4](True, False, True, False))
    assert_true(edges.top and not edges.right and edges.bottom and not edges.left)
    var back = edges.to_array()
    assert_true(back[0] and not back[1] and back[2] and not back[3])

    var caps = WaylandWmCapabilities(WaylandWmCapabilities.FULLSCREEN | WaylandWmCapabilities.MINIMIZE)
    assert_true(caps.contains(WaylandWmCapabilities.FULLSCREEN))
    assert_false(caps.contains(WaylandWmCapabilities.WINDOW_MENU))

    assert_equal(ActivationToken.from_raw(String("tok-123")).into_raw(), "tok-123")


def test_windows_resource_icon_constructors() raises:
    var res_icon = Icon.from_resource(UInt16(1), Optional[PhysicalSize[DType.uint32]](PhysicalSize[DType.uint32](32, 32)))
    assert_equal(Int(res_icon.width()), 32)
    assert_equal(Int(res_icon.height()), 32)
    assert_true(len(res_icon.rgba()) == 0)
    assert_true(
        res_icon.data
        == IconData.WindowsResource(UInt16(1), Optional[PhysicalSize[DType.uint32]](PhysicalSize[DType.uint32](32, 32)))
    )

    var named_icon = Icon.from_resource_name(String("APP_ICON"), Optional[PhysicalSize[DType.uint32]]())
    assert_equal(Int(named_icon.width()), 0)

    var zero = Icon.validate_resource_size(Optional[PhysicalSize[DType.uint32]](PhysicalSize[DType.uint32](0, 32)))
    assert_true(Bool(zero) and zero.value().kind == BadIcon.KIND_ZERO_DIMENSIONS)
    assert_true(zero.value().width == 0 and zero.value().height == 32)


def test_window_attributes_defaults_and_builders() raises:
    var defaults = WindowAttributes.new()
    assert_true(defaults.resizable)
    assert_true(defaults.visible)
    assert_true(defaults.decorations)
    assert_true(defaults.active)
    assert_false(defaults.transparent())
    assert_true(defaults.enabled_buttons == WindowButtons.all())
    assert_true(defaults.window_level == WindowLevel.Normal)

    var icon = Icon.from_rgba(List[UInt8](length=16, fill=0), 2, 2)
    var attrs = (
        WindowAttributes.new()
        .with_title(String("Editor"))
        .with_inner_size(Size(LogicalSize[DType.float64](1280.0, 800.0)))
        .with_min_inner_size(Size(LogicalSize[DType.float64](400.0, 300.0)))
        .with_max_inner_size(Size(PhysicalSize[DType.uint32](3840, 2160)))
        .with_position(Position(LogicalPosition[DType.float64](40.0, 60.0)))
        .with_resizable(False)
        .with_enabled_buttons(WindowButtons(WindowButtons.CLOSE | WindowButtons.MINIMIZE))
        .with_maximized(True)
        .with_visible(False)
        .with_transparent(True)
        .with_blur(True)
        .with_decorations(False)
        .with_window_level(WindowLevel.AlwaysOnTop)
        .with_window_icon(Optional[Icon](icon.copy()))
        .with_theme(Optional[Theme](Theme.Dark))
        .with_resize_increments(Size(PhysicalSize[DType.uint32](8, 16)))
        .with_content_protected(True)
        .with_active(False)
        .with_cursor(Cursor.Icon(CursorIcon.Pointer))
        .with_fullscreen(Optional[Fullscreen](Fullscreen.Borderless(Optional[MonitorHandle]())))
        .with_activation_token(Optional[ActivationToken](ActivationToken.from_raw(String("xdg-tok"))))
    )
    assert_true(attrs.title == "Editor")
    assert_true(attrs.inner_size.value() == Size(LogicalSize[DType.float64](1280.0, 800.0)))
    assert_true(attrs.transparent())
    assert_true(attrs.enabled_buttons == WindowButtons(WindowButtons.CLOSE | WindowButtons.MINIMIZE))
    assert_true(attrs.preferred_theme.value() == Theme.Dark)
    assert_true(attrs.activation_token.value().as_str() == "xdg-tok")
    assert_true(attrs.cursor == Cursor.Icon(CursorIcon.Pointer))


def _monitor_info(name: String, var native: MonitorNativeId, mode_count: Int) -> MonitorInfo:
    var modes = List[VideoModeInfo]()
    modes.append(VideoModeInfo(PhysicalSize[DType.uint32](2560, 1440), UInt16(32), UInt32(120_000)))
    if mode_count > 1:
        modes.append(VideoModeInfo(PhysicalSize[DType.uint32](1920, 1080), UInt16(32), UInt32(60_000)))
    return MonitorInfo(
        Optional[String](name),
        PhysicalSize[DType.uint32](2560, 1440),
        PhysicalPosition[DType.int32](0, 0),
        2.0,
        Optional[UInt32](UInt32(120_000)),
        native^,
        modes^,
    )


def test_monitor_eq_ord_consistency_and_wayland_wm_tuple() raises:
    var mon_a = MonitorHandle(_monitor_info(String("Primary"), MonitorNativeId.Wayland(17), 1))
    var mon_b = MonitorHandle(_monitor_info(String("Primary"), MonitorNativeId.Wayland(17), 2))
    assert_false(mon_a == mon_b)
    assert_true(mon_a.cmp(mon_b) != 0)
    assert_true(mon_a == mon_a.copy())

    var wm = WaylandWmState(
        False,
        Optional[WaylandTiledEdges](WaylandTiledEdges.from_array(SIMD[DType.bool, 4](True, False, True, False))),
        Optional[WaylandWmCapabilities](WaylandWmCapabilities(WaylandWmCapabilities.MAXIMIZE | WaylandWmCapabilities.MINIMIZE)),
    )
    var tup = wm.to_tuple()
    assert_false(tup[0])
    assert_true(tup[1].value() == SIMD[DType.bool, 4](True, False, True, False))
    assert_true(tup[2].value() == 0b1010)


struct _CountingLoader(Copyable, VideoModeLoader):
    var calls: ArcPointer[Int]

    def __init__(out self):
        self.calls = ArcPointer(0)

    def load(self, info: MonitorInfo) -> List[VideoModeInfo]:
        self.calls[] += 1
        var modes = List[VideoModeInfo]()
        modes.append(VideoModeInfo(info.size.copy(), UInt16(32), info.refresh_rate_millihertz.value()))
        modes.append(VideoModeInfo(PhysicalSize[DType.uint32](1920, 1080), UInt16(32), UInt32(60_000)))
        return modes^


def test_monitor_handle_lazy_video_modes_defers_load_and_keeps_identity_stable() raises:
    var loader = _CountingLoader()
    var base = MonitorInfo(
        Optional[String](String("\\\\.\\DISPLAY1")),
        PhysicalSize[DType.uint32](2560, 1440),
        PhysicalPosition[DType.int32](0, 0),
        1.5,
        Optional[UInt32](UInt32(144_000)),
        MonitorNativeId.Windows(0x1001, String("\\\\.\\DISPLAY1")),
        List[VideoModeInfo](),
    )
    var other_base = base.copy()
    other_base.native_id = MonitorNativeId.Windows(0x2002, String("\\\\.\\DISPLAY2"))

    var mon = MonitorHandle.with_lazy_video_modes(base.copy())
    var mon_other = MonitorHandle.with_lazy_video_modes(other_base.copy())
    assert_true(mon.has_lazy_video_modes())
    assert_false(mon.has_loaded_lazy_video_modes())

    assert_true(mon.size() == PhysicalSize[DType.uint32](2560, 1440))
    assert_true(mon.refresh_rate_millihertz().value() == 144_000)
    assert_true(mon.scale_factor() == 1.5)
    var cloned = mon.copy()
    assert_true(mon == cloned)
    assert_false(mon == mon_other)
    assert_true(loader.calls[] == 0)
    assert_false(mon.has_loaded_lazy_video_modes())

    var modes = mon.video_modes(loader.copy())
    assert_equal(loader.calls[], 1)
    assert_true(mon.has_loaded_lazy_video_modes())
    assert_true(cloned.has_loaded_lazy_video_modes())
    assert_equal(len(modes), 2)
    assert_true(modes[0].size() == PhysicalSize[DType.uint32](2560, 1440))
    assert_equal(Int(modes[0].refresh_rate_millihertz()), 144_000)
    assert_true(modes[0].get_monitor() == mon)
    assert_equal(len(mon.video_modes(loader.copy())), 2)
    assert_equal(len(cloned.video_modes(loader.copy())), 2)
    assert_equal(len(mon.info(loader.copy()).video_modes), 2)
    assert_equal(loader.calls[], 1)

    var mon_unloaded = MonitorHandle.with_lazy_video_modes(base.copy())
    assert_true(mon == mon_unloaded)
    assert_true(mon.cmp(mon_unloaded) == 0)
    assert_false(mon_unloaded.has_loaded_lazy_video_modes())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
