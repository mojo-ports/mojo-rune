from std.memory import bitcast
from rune_window.cursor import Cursor, CursorIcon, CustomCursor, CustomCursorSource
from rune_window.dpi import PhysicalPosition, PhysicalSize
from rune_window.event import Force, InnerSizeCell, InnerSizeWriter
from rune_window.event_state import ElementState
from rune_window.icon import Icon
from rune_window.monitor import MonitorInfo, MonitorNativeId, VideoModeInfo
from rune_window.window import (
    ActivationToken,
    ResizeDirection,
    WaylandTiledEdges,
    WaylandWmCapabilities,
    WaylandWmState,
    WindowButtons,
    cursor_icon_for_resize,
)


def sat_dec(x: Int) -> Int:
    return x - 1 if x > 0 else 0


def bytes_for(w: Int, h: Int, delta: Int) -> Int:
    var base = w * h * 4 if w * h <= 65536 else 4
    return max(base + delta, 0)


def pattern(n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((i * 7) % 256))
    return out^


def checksum(b: List[UInt8]) -> UInt64:
    var s: UInt64 = 0
    for i in range(len(b)):
        s += UInt64(b[i])
    return s


def make_mon(
    var name: Optional[String],
    size: PhysicalSize[DType.uint32],
    pos: PhysicalPosition[DType.int32],
    scale: Float64,
    refresh: Optional[UInt32],
    var native_id: MonitorNativeId,
    var modes: List[VideoModeInfo],
) -> MonitorInfo:
    return MonitorInfo(name^, size, pos, scale, refresh, native_id^, modes^)


def mode(w: UInt32, h: UInt32, bits: UInt16, refresh: UInt32) -> VideoModeInfo:
    return VideoModeInfo(PhysicalSize[DType.uint32](w, h), bits, refresh)


def live_inner_size() raises:
    var cell = InnerSizeCell(PhysicalSize[DType.uint32](10, 20))
    var w = cell.writer()
    var w2 = w.copy()
    var other = InnerSizeCell(PhysicalSize[DType.uint32](1, 1))
    var w_other = other.writer()
    print("isw_eq", Int(w == w2), Int(w == w_other))
    try:
        w.request_inner_size(PhysicalSize[DType.uint32](30, 40))
        var s = cell.size()
        print("isw_ok", s.width, s.height)
    except e:
        print("isw_err", String(e))


def make_writer(size: PhysicalSize[DType.uint32]) -> InnerSizeWriter:
    var cell = InnerSizeCell(size)
    return cell.writer()


def dropped_inner_size() raises:
    var w = make_writer(PhysicalSize[DType.uint32](10, 20))
    try:
        w.request_inner_size(PhysicalSize[DType.uint32](5, 6))
        print("isw_dropped_ok")
    except e:
        print("isw_dropped_err", String(e))


def main() raises:
    # CursorIcon names.
    var icons: List[CursorIcon] = [
        CursorIcon.Default, CursorIcon.ContextMenu, CursorIcon.Help, CursorIcon.Pointer,
        CursorIcon.Progress, CursorIcon.Wait, CursorIcon.Cell, CursorIcon.Crosshair,
        CursorIcon.Text, CursorIcon.VerticalText, CursorIcon.Alias, CursorIcon.Copy,
        CursorIcon.Move, CursorIcon.NoDrop, CursorIcon.NotAllowed, CursorIcon.Grab,
        CursorIcon.Grabbing, CursorIcon.EResize, CursorIcon.NResize, CursorIcon.NeResize,
        CursorIcon.NwResize, CursorIcon.SResize, CursorIcon.SeResize, CursorIcon.SwResize,
        CursorIcon.WResize, CursorIcon.EwResize, CursorIcon.NsResize, CursorIcon.NeswResize,
        CursorIcon.NwseResize, CursorIcon.ColResize, CursorIcon.RowResize, CursorIcon.AllScroll,
        CursorIcon.ZoomIn, CursorIcon.ZoomOut,
    ]
    for i in range(len(icons)):
        print("icon_name", i, icons[i].name())
    print("cursor_default_is_icon_default", Int(Cursor.default_cursor() == Cursor.Icon(CursorIcon.Default)))

    # Custom cursor validation sweep.
    var dims: List[Int] = [0, 1, 2, 3, 5, 7, 63, 64, 65, 2047, 2048, 2049, 65535]
    var deltas: List[Int] = [-4, -1, 0, 1, 4]
    for di in range(len(dims)):
        var w = dims[di]
        for dj in range(len(dims)):
            var h = dims[dj]
            for dk in range(len(deltas)):
                var n = bytes_for(w, h, deltas[dk])
                var hx_list: List[Int] = [0, 1, sat_dec(w), w, 65535]
                var hy_list: List[Int] = [0, 1, sat_dec(h), h, 65535]
                for a in range(len(hx_list)):
                    for b in range(len(hy_list)):
                        try:
                            var s = CustomCursorSource.from_rgba(
                                pattern(n), UInt16(w), UInt16(h), UInt16(hx_list[a]), UInt16(hy_list[b])
                            )
                            print(
                                "cursor_ok", s.width, s.height, s.hotspot_x, s.hotspot_y,
                                len(s.rgba), checksum(s.rgba),
                            )
                        except e:
                            print("cursor_err", String(e))

    # CustomCursor identity.
    var src = CustomCursorSource.from_rgba([UInt8(1), 2, 3, 4], 1, 1, 0, 0)
    var a = CustomCursor.from_source(src.copy())
    var b = a.copy()
    var c = CustomCursor.from_source(src.copy())
    print("cc_identity", Int(a.same_source(b)), Int(a.same_source(c)), a.get_source().width)

    # Icon RGBA validation sweep.
    for di in range(len(dims)):
        var w = dims[di]
        for dj in range(len(dims)):
            var h = dims[dj]
            for dk in range(len(deltas)):
                var n = bytes_for(w, h, deltas[dk])
                try:
                    var icon = Icon.from_rgba(pattern(n), UInt32(w), UInt32(h))
                    print("icon_ok", icon.width(), icon.height(), len(icon.rgba()), checksum(icon.rgba()))
                except e:
                    print("icon_err", String(e))

    # WindowButtons.
    print("buttons_default", WindowButtons().bits)
    for bi in range(9):
        for fi in range(9):
            print("buttons_contains", bi, fi, Int(WindowButtons(UInt32(bi)).contains(UInt32(fi))))

    # Resize direction to cursor icon.
    var dirs: List[ResizeDirection] = [
        ResizeDirection.East, ResizeDirection.North, ResizeDirection.NorthEast,
        ResizeDirection.NorthWest, ResizeDirection.South, ResizeDirection.SouthEast,
        ResizeDirection.SouthWest, ResizeDirection.West,
    ]
    for i in range(len(dirs)):
        print("resize_cursor", cursor_icon_for_resize(dirs[i]).name())

    # Wayland tiled edges round trip.
    for m in range(16):
        var arr = WaylandTiledEdges.from_array(
            SIMD[DType.bool, 4](m & 1 != 0, m & 2 != 0, m & 4 != 0, m & 8 != 0)
        ).to_array()
        print("tiled", Int(arr[0]), Int(arr[1]), Int(arr[2]), Int(arr[3]))

    # Wayland WM state to_tuple.
    for sd in range(2):
        for ti in range(17):
            for ci in range(17):
                var tiled = Optional[WaylandTiledEdges]()
                if ti > 0:
                    var m = ti - 1
                    tiled = Optional[WaylandTiledEdges](
                        WaylandTiledEdges.from_array(
                            SIMD[DType.bool, 4](m & 1 != 0, m & 2 != 0, m & 4 != 0, m & 8 != 0)
                        )
                    )
                var caps = Optional[WaylandWmCapabilities]()
                if ci > 0:
                    caps = Optional[WaylandWmCapabilities](WaylandWmCapabilities(UInt16(ci - 1)))
                var state = WaylandWmState(sd == 1, tiled, caps)
                var t = state.to_tuple()
                var e = String("-")
                if t[1]:
                    var v = t[1].value()
                    e = ""
                    for k in range(4):
                        e += "1" if v[k] else "0"
                var k_str = String("-")
                if t[2]:
                    k_str = String(t[2].value())
                print("wm", Int(t[0]), e, k_str)

    # Activation token round trip.
    var tokens: List[String] = ["", "abc", "tok-123", "é✓"]
    for i in range(len(tokens)):
        var t = ActivationToken.from_raw(tokens[i])
        print("token", t.as_str(), t.copy().into_raw())

    # ElementState.
    print("elem", Int(ElementState.Pressed.is_pressed()), Int(ElementState.Released.is_pressed()))

    # Force normalization.
    var forces: List[Float64] = [0.0, 0.5, 1.0, 2.0, 0.333333, -0.25]
    var maxes: List[Float64] = [0.0, 1.0, 2.0, -1.0, 3.0, 0.7]
    var alts = List[Optional[Float64]]()
    alts.append(Optional[Float64]())
    alts.append(Optional[Float64](0.0))
    alts.append(Optional[Float64](0.1))
    alts.append(Optional[Float64](0.5))
    alts.append(Optional[Float64](1.5707963267948966))
    alts.append(Optional[Float64](3.141592653589793))
    alts.append(Optional[Float64](-0.5))
    alts.append(Optional[Float64](1e-300))
    for i in range(len(forces)):
        for j in range(len(maxes)):
            for k in range(len(alts)):
                var v = Force.Calibrated(forces[i], maxes[j], alts[k]).normalized()
                print("force", bitcast[DType.uint64](v))
    var norms: List[Float64] = [0.0, 0.25, 1.0, -0.5]
    for i in range(len(norms)):
        print("force_norm", bitcast[DType.uint64](Force.Normalized(norms[i]).normalized()))

    # InnerSizeWriter.
    live_inner_size()
    dropped_inner_size()

    # Monitor ordering.
    var mons = List[MonitorInfo]()
    mons.append(make_mon(
        Optional[String]("A"), PhysicalSize[DType.uint32](1920, 1080), PhysicalPosition[DType.int32](0, 0),
        2.0, Optional[UInt32](60000), MonitorNativeId.Unknown(UInt64(1)), List[VideoModeInfo](),
    ))
    mons.append(make_mon(
        Optional[String](), PhysicalSize[DType.uint32](1920, 1080), PhysicalPosition[DType.int32](0, 0),
        2.0, Optional[UInt32](), MonitorNativeId.Unknown(UInt64(1)), List[VideoModeInfo](),
    ))
    var m2_modes = List[VideoModeInfo]()
    m2_modes.append(mode(3024, 1964, 32, 120000))
    mons.append(make_mon(
        Optional[String]("Built-in"), PhysicalSize[DType.uint32](3024, 1964), PhysicalPosition[DType.int32](0, 0),
        2.0, Optional[UInt32](120000), MonitorNativeId.MacOS(UInt32(5)), m2_modes^,
    ))
    var m3_modes = List[VideoModeInfo]()
    m3_modes.append(mode(1512, 982, 32, 60000))
    m3_modes.append(mode(3024, 1964, 32, 120000))
    mons.append(make_mon(
        Optional[String]("Built-in"), PhysicalSize[DType.uint32](3024, 1964), PhysicalPosition[DType.int32](0, 0),
        2.0, Optional[UInt32](120000), MonitorNativeId.MacOS(UInt32(5)), m3_modes^,
    ))
    mons.append(make_mon(
        Optional[String]("DELL"), PhysicalSize[DType.uint32](2560, 1440), PhysicalPosition[DType.int32](-2560, 0),
        1.25, Optional[UInt32](59940), MonitorNativeId.Windows(Int64(-7), String("\\\\.\\DISPLAY1")),
        List[VideoModeInfo](),
    ))
    mons.append(make_mon(
        Optional[String]("DELL"), PhysicalSize[DType.uint32](2560, 1440), PhysicalPosition[DType.int32](-2560, 0),
        1.25, Optional[UInt32](59940), MonitorNativeId.Windows(Int64(3), String("\\\\.\\DISPLAY2")),
        List[VideoModeInfo](),
    ))
    mons.append(make_mon(
        Optional[String](), PhysicalSize[DType.uint32](1280, 720), PhysicalPosition[DType.int32](100, 100),
        1.0, Optional[UInt32](), MonitorNativeId.Wayland(UInt32(2)), List[VideoModeInfo](),
    ))
    var m7_modes = List[VideoModeInfo]()
    m7_modes.append(mode(1280, 720, 24, 0))
    mons.append(make_mon(
        Optional[String]("x"), PhysicalSize[DType.uint32](1280, 720), PhysicalPosition[DType.int32](0, 0),
        1.0000001, Optional[UInt32](0), MonitorNativeId.X11(UInt32(9)), m7_modes^,
    ))
    mons.append(make_mon(
        Optional[String](""), PhysicalSize[DType.uint32](800, 600), PhysicalPosition[DType.int32](0, 0),
        0.0, Optional[UInt32](), MonitorNativeId.Web(UInt32(0)), List[VideoModeInfo](),
    ))
    for i in range(len(mons)):
        for j in range(len(mons)):
            print("mon_cmp", i, j, mons[i].cmp(mons[j]))

    var modes = List[VideoModeInfo]()
    modes.append(mode(1920, 1080, 32, 60000))
    modes.append(mode(1920, 1080, 24, 60000))
    modes.append(mode(1920, 1080, 32, 120000))
    modes.append(mode(1280, 720, 32, 60000))
    modes.append(mode(3840, 2160, 16, 30000))
    for i in range(len(modes)):
        for j in range(len(modes)):
            print("mode_cmp", i, j, modes[i].cmp(modes[j]))
