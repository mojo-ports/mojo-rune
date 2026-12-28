# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/extensions/xinput.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XInput2 extension (`"XInputExtension"`, 4 requests + XI2 device/raw/enter event types).

Deviations from Rust: requests are free functions taking `mut conn: XcbConn`. `Fp3232` is a
struct; `Fp1616` is `Int32`. The `DeviceClassData` enum keeps only the scroll class payload
(`ScrollClass`); other classes are `kind = Other` with `data_kind` 0.
`XIEventMask` values are `comptime` UInt32 flags. `EventMask` (XISelectEvents input) is
`XiEventMaskInput` to avoid clashing with the core `EventMask` name."""

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.wire import check_capacity, rd_i32, rd_u8, rd_u16, rd_u32, wr_u16, wr_u32
from rune_x11.xproto.types import Timestamp, Window

comptime X11_EXTENSION_NAME = "XInputExtension"

comptime XI_EVENT_DEVICE_CHANGED: UInt32 = 1 << 1
comptime XI_EVENT_KEY_PRESS: UInt32 = 1 << 2
comptime XI_EVENT_KEY_RELEASE: UInt32 = 1 << 3
comptime XI_EVENT_BUTTON_PRESS: UInt32 = 1 << 4
comptime XI_EVENT_BUTTON_RELEASE: UInt32 = 1 << 5
comptime XI_EVENT_MOTION: UInt32 = 1 << 6
comptime XI_EVENT_ENTER: UInt32 = 1 << 7
comptime XI_EVENT_LEAVE: UInt32 = 1 << 8
comptime XI_EVENT_FOCUS_IN: UInt32 = 1 << 9
comptime XI_EVENT_FOCUS_OUT: UInt32 = 1 << 10
comptime XI_EVENT_HIERARCHY: UInt32 = 1 << 11
comptime XI_EVENT_PROPERTY: UInt32 = 1 << 12
comptime XI_EVENT_RAW_KEY_PRESS: UInt32 = 1 << 13
comptime XI_EVENT_RAW_KEY_RELEASE: UInt32 = 1 << 14
comptime XI_EVENT_RAW_BUTTON_PRESS: UInt32 = 1 << 15
comptime XI_EVENT_RAW_BUTTON_RELEASE: UInt32 = 1 << 16
comptime XI_EVENT_RAW_MOTION: UInt32 = 1 << 17
comptime XI_EVENT_TOUCH_BEGIN: UInt32 = 1 << 18
comptime XI_EVENT_TOUCH_UPDATE: UInt32 = 1 << 19
comptime XI_EVENT_TOUCH_END: UInt32 = 1 << 20

comptime XI_POINTER_EMULATED: UInt32 = 1 << 16
comptime XI_KEY_REPEAT: UInt32 = 1 << 16

comptime XI_DEVICE_ALL: UInt16 = 0
comptime XI_DEVICE_ALL_MASTER: UInt16 = 1

comptime Fp1616 = Int32
comptime DeviceId = UInt16


@fieldwise_init
struct Fp3232(Copyable, ImplicitlyCopyable):
    var integral: Int32
    var frac: UInt32


@fieldwise_init
struct XiEventMaskInput(Copyable, Movable):
    """Rust `EventMask { deviceid, mask: Vec<XIEventMask> }` for `XISelectEvents`."""

    var deviceid: DeviceId
    var mask: List[UInt32]


@fieldwise_init
struct ScrollClass(Copyable, ImplicitlyCopyable):
    var number: UInt16
    var scroll_type: UInt16
    var flags: UInt32
    var increment: Fp3232


@fieldwise_init
struct DeviceClass(Copyable, ImplicitlyCopyable):
    var type_: UInt16
    var sourceid: DeviceId
    var has_scroll: Bool
    var scroll: ScrollClass


@fieldwise_init
struct XIDeviceInfo(Copyable, Movable):
    var deviceid: DeviceId
    var type_: UInt16
    var attachment: DeviceId
    var enabled: Bool
    var name: List[UInt8]
    var classes: List[DeviceClass]


@fieldwise_init
struct XIQueryVersionReply(Copyable, ImplicitlyCopyable):
    var major_version: UInt16
    var minor_version: UInt16


struct XIQueryDeviceReply(Copyable, Movable):
    var infos: List[XIDeviceInfo]

    def __init__(out self, var infos: List[XIDeviceInfo]):
        self.infos = infos^


struct XIListPropertiesReply(Copyable, Movable):
    var properties: List[UInt32]

    def __init__(out self, var properties: List[UInt32]):
        self.properties = properties^


# --- XI2 events (`DeviceEvent` is shared by button, motion and touch events) ---

struct DeviceEvent(Copyable, Movable):
    var sequence: UInt16
    var event_type: UInt16
    var deviceid: DeviceId
    var time: Timestamp
    var detail: UInt32
    var root: Window
    var event: Window
    var child: Window
    var root_x: Fp1616
    var root_y: Fp1616
    var event_x: Fp1616
    var event_y: Fp1616
    var sourceid: DeviceId
    var flags: UInt32
    var button_mask: List[UInt32]
    var valuator_mask: List[UInt32]
    var axisvalues: List[Fp3232]

    def __init__(
        out self,
        sequence: UInt16,
        event_type: UInt16,
        deviceid: DeviceId,
        time: Timestamp,
        detail: UInt32,
        root: Window,
        event: Window,
        child: Window,
        root_x: Fp1616,
        root_y: Fp1616,
        event_x: Fp1616,
        event_y: Fp1616,
        sourceid: DeviceId,
        flags: UInt32,
        var button_mask: List[UInt32],
        var valuator_mask: List[UInt32],
        var axisvalues: List[Fp3232],
    ):
        self.sequence = sequence
        self.event_type = event_type
        self.deviceid = deviceid
        self.time = time
        self.detail = detail
        self.root = root
        self.event = event
        self.child = child
        self.root_x = root_x
        self.root_y = root_y
        self.event_x = event_x
        self.event_y = event_y
        self.sourceid = sourceid
        self.flags = flags
        self.button_mask = button_mask^
        self.valuator_mask = valuator_mask^
        self.axisvalues = axisvalues^


@fieldwise_init
struct EnterEvent(Copyable, ImplicitlyCopyable):
    var sequence: UInt16
    var event_type: UInt16
    var deviceid: DeviceId
    var time: Timestamp
    var sourceid: DeviceId
    var mode: UInt8
    var detail: UInt8
    var root: Window
    var event: Window
    var child: Window
    var root_x: Fp1616
    var root_y: Fp1616
    var event_x: Fp1616
    var event_y: Fp1616
    var same_screen: Bool
    var focus: Bool


struct RawEvent(Copyable, Movable):
    var sequence: UInt16
    var event_type: UInt16
    var deviceid: DeviceId
    var time: Timestamp
    var detail: UInt32
    var sourceid: DeviceId
    var flags: UInt32
    var valuator_mask: List[UInt32]
    var axisvalues: List[Fp3232]
    var axisvalues_raw: List[Fp3232]

    def __init__(
        out self,
        sequence: UInt16,
        event_type: UInt16,
        deviceid: DeviceId,
        time: Timestamp,
        detail: UInt32,
        sourceid: DeviceId,
        flags: UInt32,
        var valuator_mask: List[UInt32],
        var axisvalues: List[Fp3232],
        var axisvalues_raw: List[Fp3232],
    ):
        self.sequence = sequence
        self.event_type = event_type
        self.deviceid = deviceid
        self.time = time
        self.detail = detail
        self.sourceid = sourceid
        self.flags = flags
        self.valuator_mask = valuator_mask^
        self.axisvalues = axisvalues^
        self.axisvalues_raw = axisvalues_raw^


@fieldwise_init
struct HierarchyEvent(Copyable, ImplicitlyCopyable):
    var sequence: UInt16
    var deviceid: DeviceId
    var time: Timestamp


@fieldwise_init
struct DeviceChangedEvent(Copyable, ImplicitlyCopyable):
    var sequence: UInt16
    var deviceid: DeviceId
    var time: Timestamp
    var sourceid: DeviceId


def xinput_xi_select_events(mut conn: XcbConn, window: Window, masks: List[XiEventMaskInput]) raises -> VoidCookie:
    """XInput2 minor 46: `XISelectEvents`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    if len(masks) > 65535:
        raise Error("X11 request exceeds maximum length")
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 46
    wr_u32(hdr, 4, window)
    wr_u16(hdr, 8, UInt16(len(masks)))
    var payload = List[UInt8]()
    for i in range(len(masks)):
        if len(masks[i].mask) > 65535:
            raise Error("X11 request exceeds maximum length")
        var dev = masks[i].deviceid
        payload.append(UInt8(dev & 0xFF))
        payload.append(UInt8(dev >> 8))
        var ml = UInt16(len(masks[i].mask))
        payload.append(UInt8(ml & 0xFF))
        payload.append(UInt8(ml >> 8))
        for j in range(len(masks[i].mask)):
            var w = masks[i].mask[j]
            for b in range(4):
                payload.append(UInt8((w >> UInt32(8 * b)) & 0xFF))
    var payloads = List[List[UInt8]]()
    payloads.append(payload^)
    return conn.send_void_checked(hdr, payloads)


def xinput_xi_query_version(mut conn: XcbConn, major_version: UInt16, minor_version: UInt16) raises -> ReplyCookie:
    """XInput2 minor 47: `XIQueryVersion`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 47
    wr_u16(hdr, 4, major_version)
    wr_u16(hdr, 6, minor_version)
    return conn.send_reply(hdr, List[List[UInt8]]())


def xinput_xi_query_device(mut conn: XcbConn, deviceid: DeviceId) raises -> ReplyCookie:
    """XInput2 minor 48: `XIQueryDevice`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 48
    wr_u16(hdr, 4, deviceid)
    return conn.send_reply(hdr, List[List[UInt8]]())


def xinput_xi_list_properties(mut conn: XcbConn, deviceid: DeviceId) raises -> ReplyCookie:
    """XInput2 minor 56: `XIListProperties`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 56
    wr_u16(hdr, 4, deviceid)
    return conn.send_reply(hdr, List[List[UInt8]]())


def parse_xi_query_version(buf: List[UInt8]) raises -> XIQueryVersionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return XIQueryVersionReply(rd_u16(buf, 8), rd_u16(buf, 10))


def parse_xi_query_device(buf: List[UInt8]) raises -> XIQueryDeviceReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var num_infos = Int(rd_u16(buf, 8))
    var pos = 32
    _ = check_capacity(len(buf) - pos, num_infos, 12)
    var infos = List[XIDeviceInfo]()
    for _ in range(num_infos):
        if len(buf) - pos < 12:
            raise Error("X11 wire parse error: insufficient X11 wire data")
        var deviceid = rd_u16(buf, pos)
        var type_ = rd_u16(buf, pos + 2)
        var attachment = rd_u16(buf, pos + 4)
        var num_classes = Int(rd_u16(buf, pos + 6))
        var name_len = Int(rd_u16(buf, pos + 8))
        var enabled = rd_u8(buf, pos + 10) != 0
        pos += 12
        var name_end = pos + name_len
        if name_end > len(buf):
            raise Error("X11 wire parse error: insufficient X11 wire data")
        var name = List[UInt8](capacity=name_len)
        for i in range(pos, name_end):
            name.append(buf[i])
        var name_padded = (name_len + 3) & ~3
        pos += name_padded
        _ = check_capacity(len(buf) - pos, num_classes, 8)
        var classes = List[DeviceClass]()
        for _ in range(num_classes):
            if len(buf) - pos < 8:
                raise Error("X11 wire parse error: insufficient X11 wire data")
            var ctype = rd_u16(buf, pos)
            var clen_bytes = Int(rd_u16(buf, pos + 2)) * 4
            if clen_bytes < 8 or len(buf) - pos < clen_bytes:
                raise Error("X11 wire parse error: insufficient X11 wire data")
            var sourceid = rd_u16(buf, pos + 4)
            if ctype == 3 and clen_bytes >= 24:
                var sc = ScrollClass(
                    rd_u16(buf, pos + 6),
                    rd_u16(buf, pos + 8),
                    rd_u32(buf, pos + 12),
                    Fp3232(rd_i32(buf, pos + 16), rd_u32(buf, pos + 20)),
                )
                classes.append(DeviceClass(ctype, sourceid, True, sc))
            else:
                var empty = ScrollClass(0, 0, 0, Fp3232(0, 0))
                classes.append(DeviceClass(ctype, sourceid, False, empty))
            pos += clen_bytes
        infos.append(XIDeviceInfo(deviceid, type_, attachment, enabled, name^, classes^))
    return XIQueryDeviceReply(infos^)


def parse_xi_list_properties(buf: List[UInt8]) raises -> XIListPropertiesReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var num = Int(rd_u16(buf, 8))
    var count = check_capacity(len(buf) - 32, num, 4)
    var props = List[UInt32]()
    for i in range(count):
        props.append(rd_u32(buf, 32 + i * 4))
    return XIListPropertiesReply(props^)
