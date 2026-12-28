# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/extensions/randr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XRandR extension (`"RANDR"`, 8 requests).

Deviations from Rust: requests are free functions taking `mut conn: XcbConn` (see xproto/mod.mojo).
The `rd_u32_vec` helper returns only the list, so the offset after each list is computed as
`off + 4 * count` here (`_end`). `Vec<T>` is `List[T]`. `NotifyMask` / `ModeFlag` are `UInt16` / `UInt32`."""

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.wire import check_capacity, rd_i16, rd_u8, rd_u16, rd_u32, rd_u32_vec, wr_u16, wr_u32
from rune_x11.xproto.types import Atom, Timestamp, Window

comptime X11_EXTENSION_NAME = "RANDR"

comptime Mode = UInt32
comptime Crtc = UInt32
comptime Output = UInt32

comptime NOTIFY_MASK_SCREEN_CHANGE: UInt16 = 1 << 0
comptime NOTIFY_MASK_CRTC_CHANGE: UInt16 = 1 << 1
comptime NOTIFY_MASK_OUTPUT_CHANGE: UInt16 = 1 << 2
comptime NOTIFY_MASK_OUTPUT_PROPERTY: UInt16 = 1 << 3

comptime MODE_FLAG_HSYNC_POSITIVE: UInt32 = 1 << 0
comptime MODE_FLAG_HSYNC_NEGATIVE: UInt32 = 1 << 1
comptime MODE_FLAG_VSYNC_POSITIVE: UInt32 = 1 << 2
comptime MODE_FLAG_VSYNC_NEGATIVE: UInt32 = 1 << 3
comptime MODE_FLAG_INTERLACE: UInt32 = 1 << 4
comptime MODE_FLAG_DOUBLE_SCAN: UInt32 = 1 << 5


def mode_flag_contains(flags: UInt32, other: UInt32) -> Bool:
    return (flags & other) == other


def _end(off: Int, count: Int) -> Int:
    return off + 4 * count


@fieldwise_init
struct QueryVersionReply(Copyable, ImplicitlyCopyable):
    var major_version: UInt32
    var minor_version: UInt32


@fieldwise_init
struct ModeInfo(Copyable, ImplicitlyCopyable):
    var id: Mode
    var width: UInt16
    var height: UInt16
    var dot_clock: UInt32
    var hsync_start: UInt16
    var hsync_end: UInt16
    var htotal: UInt16
    var hskew: UInt16
    var vsync_start: UInt16
    var vsync_end: UInt16
    var vtotal: UInt16
    var name_len: UInt16
    var mode_flags: UInt32


struct GetScreenResourcesReply(Copyable, Movable):
    var timestamp: Timestamp
    var config_timestamp: Timestamp
    var crtcs: List[Crtc]
    var outputs: List[Output]
    var modes: List[ModeInfo]
    var names: List[UInt8]

    def __init__(
        out self,
        timestamp: Timestamp,
        config_timestamp: Timestamp,
        var crtcs: List[Crtc],
        var outputs: List[Output],
        var modes: List[ModeInfo],
        var names: List[UInt8],
    ):
        self.timestamp = timestamp
        self.config_timestamp = config_timestamp
        self.crtcs = crtcs^
        self.outputs = outputs^
        self.modes = modes^
        self.names = names^


struct GetOutputInfoReply(Copyable, Movable):
    var status: UInt8
    var timestamp: Timestamp
    var crtc: Crtc
    var mm_width: UInt32
    var mm_height: UInt32
    var connection: UInt8
    var subpixel_order: UInt8
    var crtcs: List[Crtc]
    var modes: List[Mode]
    var clones: List[Output]
    var name: List[UInt8]

    def __init__(
        out self,
        status: UInt8,
        timestamp: Timestamp,
        crtc: Crtc,
        mm_width: UInt32,
        mm_height: UInt32,
        connection: UInt8,
        subpixel_order: UInt8,
        var crtcs: List[Crtc],
        var modes: List[Mode],
        var clones: List[Output],
        var name: List[UInt8],
    ):
        self.status = status
        self.timestamp = timestamp
        self.crtc = crtc
        self.mm_width = mm_width
        self.mm_height = mm_height
        self.connection = connection
        self.subpixel_order = subpixel_order
        self.crtcs = crtcs^
        self.modes = modes^
        self.clones = clones^
        self.name = name^


struct GetCrtcInfoReply(Copyable, Movable):
    var status: UInt8
    var timestamp: Timestamp
    var x: Int16
    var y: Int16
    var width: UInt16
    var height: UInt16
    var mode: Mode
    var rotation: UInt16
    var rotations: UInt16
    var outputs: List[Output]
    var possible: List[Output]

    def __init__(
        out self,
        status: UInt8,
        timestamp: Timestamp,
        x: Int16,
        y: Int16,
        width: UInt16,
        height: UInt16,
        mode: Mode,
        rotation: UInt16,
        rotations: UInt16,
        var outputs: List[Output],
        var possible: List[Output],
    ):
        self.status = status
        self.timestamp = timestamp
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.mode = mode
        self.rotation = rotation
        self.rotations = rotations
        self.outputs = outputs^
        self.possible = possible^


@fieldwise_init
struct GetOutputPrimaryReply(Copyable, ImplicitlyCopyable):
    var output: Output


struct MonitorInfo(Copyable, Movable):
    var name: Atom
    var primary: Bool
    var automatic: Bool
    var x: Int16
    var y: Int16
    var width: UInt16
    var height: UInt16
    var width_in_millimeters: UInt32
    var height_in_millimeters: UInt32
    var outputs: List[Output]

    def __init__(
        out self,
        name: Atom,
        primary: Bool,
        automatic: Bool,
        x: Int16,
        y: Int16,
        width: UInt16,
        height: UInt16,
        width_in_millimeters: UInt32,
        height_in_millimeters: UInt32,
        var outputs: List[Output],
    ):
        self.name = name
        self.primary = primary
        self.automatic = automatic
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.width_in_millimeters = width_in_millimeters
        self.height_in_millimeters = height_in_millimeters
        self.outputs = outputs^


struct GetMonitorsReply(Copyable, Movable):
    var timestamp: Timestamp
    var monitors: List[MonitorInfo]

    def __init__(out self, timestamp: Timestamp, var monitors: List[MonitorInfo]):
        self.timestamp = timestamp
        self.monitors = monitors^


@fieldwise_init
struct ScreenChangeNotifyEvent(Copyable, ImplicitlyCopyable):
    var response_type: UInt8
    var rotation: UInt8
    var sequence: UInt16
    var timestamp: Timestamp
    var config_timestamp: Timestamp
    var root: Window
    var request_window: Window
    var size_id: UInt16
    var subpixel_order: UInt16
    var width: UInt16
    var height: UInt16
    var mwidth: UInt16
    var mheight: UInt16


@fieldwise_init
struct NotifyEvent(Copyable, ImplicitlyCopyable):
    var response_type: UInt8
    var sub_code: UInt8
    var sequence: UInt16


def randr_query_version(mut conn: XcbConn, major_version: UInt32, minor_version: UInt32) raises -> ReplyCookie:
    """RANDR minor 0: `QueryVersion`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 0
    wr_u32(hdr, 4, major_version)
    wr_u32(hdr, 8, minor_version)
    return conn.send_reply(hdr, List[List[UInt8]]())


def randr_select_input(mut conn: XcbConn, window: Window, enable: UInt16) raises -> VoidCookie:
    """RANDR minor 4: `SelectInput`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 4
    wr_u32(hdr, 4, window)
    wr_u16(hdr, 8, enable)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def randr_get_screen_resources(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    """RANDR minor 8: `GetScreenResources`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 8
    wr_u32(hdr, 4, window)
    return conn.send_reply(hdr, List[List[UInt8]]())


def randr_get_output_info(mut conn: XcbConn, output: Output, config_timestamp: Timestamp) raises -> ReplyCookie:
    """RANDR minor 9: `GetOutputInfo`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 9
    wr_u32(hdr, 4, output)
    wr_u32(hdr, 8, config_timestamp)
    return conn.send_reply(hdr, List[List[UInt8]]())


def randr_get_crtc_info(mut conn: XcbConn, crtc: Crtc, config_timestamp: Timestamp) raises -> ReplyCookie:
    """RANDR minor 20: `GetCrtcInfo`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 20
    wr_u32(hdr, 4, crtc)
    wr_u32(hdr, 8, config_timestamp)
    return conn.send_reply(hdr, List[List[UInt8]]())


def randr_get_screen_resources_current(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    """RANDR minor 25: `GetScreenResourcesCurrent`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 25
    wr_u32(hdr, 4, window)
    return conn.send_reply(hdr, List[List[UInt8]]())


def randr_get_output_primary(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    """RANDR minor 31: `GetOutputPrimary`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 31
    wr_u32(hdr, 4, window)
    return conn.send_reply(hdr, List[List[UInt8]]())


def randr_get_monitors(mut conn: XcbConn, window: Window, get_active: Bool) raises -> ReplyCookie:
    """RANDR minor 42: `GetMonitors`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 42
    wr_u32(hdr, 4, window)
    hdr[8] = UInt8(1) if get_active else UInt8(0)
    return conn.send_reply(hdr, List[List[UInt8]]())


def parse_query_version(buf: List[UInt8]) raises -> QueryVersionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return QueryVersionReply(rd_u32(buf, 8), rd_u32(buf, 12))


def parse_screen_resources(buf: List[UInt8]) raises -> GetScreenResourcesReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var timestamp = rd_u32(buf, 8)
    var config_timestamp = rd_u32(buf, 12)
    var num_crtcs = Int(rd_u16(buf, 16))
    var num_outputs = Int(rd_u16(buf, 18))
    var num_modes = Int(rd_u16(buf, 20))
    var names_len = Int(rd_u16(buf, 22))
    var crtcs = rd_u32_vec(buf, 32, num_crtcs)
    var pos = _end(32, num_crtcs)
    var outputs = rd_u32_vec(buf, pos, num_outputs)
    pos = _end(pos, num_outputs)
    _ = check_capacity(len(buf) - pos, num_modes, 32)
    var modes = List[ModeInfo]()
    for _ in range(num_modes):
        if len(buf) - pos < 32:
            raise Error("X11 wire parse error: insufficient X11 wire data")
        modes.append(
            ModeInfo(
                rd_u32(buf, pos),
                rd_u16(buf, pos + 4),
                rd_u16(buf, pos + 6),
                rd_u32(buf, pos + 8),
                rd_u16(buf, pos + 12),
                rd_u16(buf, pos + 14),
                rd_u16(buf, pos + 16),
                rd_u16(buf, pos + 18),
                rd_u16(buf, pos + 20),
                rd_u16(buf, pos + 22),
                rd_u16(buf, pos + 24),
                rd_u16(buf, pos + 26),
                rd_u32(buf, pos + 28),
            )
        )
        pos += 32
    var end = pos + names_len
    if end > len(buf):
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var names = List[UInt8](capacity=names_len)
    for i in range(pos, end):
        names.append(buf[i])
    return GetScreenResourcesReply(timestamp, config_timestamp, crtcs^, outputs^, modes^, names^)


def parse_output_info(buf: List[UInt8]) raises -> GetOutputInfoReply:
    if len(buf) < 36:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var status = rd_u8(buf, 1)
    var timestamp = rd_u32(buf, 8)
    var crtc = rd_u32(buf, 12)
    var mm_width = rd_u32(buf, 16)
    var mm_height = rd_u32(buf, 20)
    var connection = rd_u8(buf, 24)
    var subpixel_order = rd_u8(buf, 25)
    var num_crtcs = Int(rd_u16(buf, 26))
    var num_modes = Int(rd_u16(buf, 28))
    var num_clones = Int(rd_u16(buf, 32))
    var name_len = Int(rd_u16(buf, 34))
    var crtcs = rd_u32_vec(buf, 36, num_crtcs)
    var pos = _end(36, num_crtcs)
    var modes = rd_u32_vec(buf, pos, num_modes)
    pos = _end(pos, num_modes)
    var clones = rd_u32_vec(buf, pos, num_clones)
    pos = _end(pos, num_clones)
    var end = pos + name_len
    if end > len(buf):
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var name = List[UInt8](capacity=name_len)
    for i in range(pos, end):
        name.append(buf[i])
    return GetOutputInfoReply(
        status, timestamp, crtc, mm_width, mm_height, connection, subpixel_order,
        crtcs^, modes^, clones^, name^,
    )


def parse_crtc_info(buf: List[UInt8]) raises -> GetCrtcInfoReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var num_outputs = Int(rd_u16(buf, 28))
    var num_possible = Int(rd_u16(buf, 30))
    var outputs = rd_u32_vec(buf, 32, num_outputs)
    var possible = rd_u32_vec(buf, _end(32, num_outputs), num_possible)
    return GetCrtcInfoReply(
        rd_u8(buf, 1),
        rd_u32(buf, 8),
        rd_i16(buf, 12),
        rd_i16(buf, 14),
        rd_u16(buf, 16),
        rd_u16(buf, 18),
        rd_u32(buf, 20),
        rd_u16(buf, 24),
        rd_u16(buf, 26),
        outputs^,
        possible^,
    )


def parse_output_primary(buf: List[UInt8]) raises -> GetOutputPrimaryReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return GetOutputPrimaryReply(rd_u32(buf, 8))


def parse_monitors(buf: List[UInt8]) raises -> GetMonitorsReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var timestamp = rd_u32(buf, 8)
    var n_monitors = Int(rd_u32(buf, 12))
    var pos = 32
    _ = check_capacity(len(buf) - pos, n_monitors, 24)
    var monitors = List[MonitorInfo]()
    for _ in range(n_monitors):
        if len(buf) - pos < 24:
            raise Error("X11 wire parse error: insufficient X11 wire data")
        var name = rd_u32(buf, pos)
        var primary = rd_u8(buf, pos + 4) != 0
        var automatic = rd_u8(buf, pos + 5) != 0
        var n_output = Int(rd_u16(buf, pos + 6))
        var x = rd_i16(buf, pos + 8)
        var y = rd_i16(buf, pos + 10)
        var width = rd_u16(buf, pos + 12)
        var height = rd_u16(buf, pos + 14)
        var wmm = rd_u32(buf, pos + 16)
        var hmm = rd_u32(buf, pos + 20)
        pos += 24
        var outputs = rd_u32_vec(buf, pos, n_output)
        pos = _end(pos, n_output)
        monitors.append(MonitorInfo(name, primary, automatic, x, y, width, height, wmm, hmm, outputs^))
    return GetMonitorsReply(timestamp, monitors^)
