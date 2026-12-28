# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/extensions/xkb.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XKEYBOARD extension (`"XKEYBOARD"`, 3 requests + 3 multiplexed event types).

Deviations from Rust: requests are free functions taking `mut conn: XcbConn`. The `ID`,
`PerClientFlag`, `EventType` and `MapPart` newtypes are `comptime` constants of the wire type.
`SelectEventsAux` is empty and is not passed (Rust `_details` was unused)."""

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.wire import rd_u8, rd_u16, rd_u32, wr_u16, wr_u32
from rune_x11.xproto.types import Timestamp

comptime X11_EXTENSION_NAME = "XKEYBOARD"

comptime XKB_ID_USE_CORE_KBD: UInt16 = 0x0100
comptime XKB_PER_CLIENT_DETECTABLE_AUTO_REPEAT: UInt32 = 1 << 0
comptime XKB_EVENT_TYPE_NEW_KEYBOARD_NOTIFY: UInt16 = 1 << 0
comptime XKB_EVENT_TYPE_MAP_NOTIFY: UInt16 = 1 << 1
comptime XKB_EVENT_TYPE_STATE_NOTIFY: UInt16 = 1 << 2
comptime XKB_MAP_PART_KEY_TYPES: UInt16 = 1 << 0
comptime XKB_MAP_PART_KEY_SYMS: UInt16 = 1 << 1
comptime XKB_MAP_PART_MODIFIER_MAP: UInt16 = 1 << 2
comptime XKB_MAP_PART_EXPLICIT_COMPONENTS: UInt16 = 1 << 3
comptime XKB_MAP_PART_KEY_ACTIONS: UInt16 = 1 << 4
comptime XKB_MAP_PART_KEY_BEHAVIORS: UInt16 = 1 << 5
comptime XKB_MAP_PART_VIRTUAL_MODS: UInt16 = 1 << 6
comptime XKB_MAP_PART_VIRTUAL_MOD_MAP: UInt16 = 1 << 7
comptime XKB_MAP_PART_ALL: UInt16 = 0x00FF


@fieldwise_init
struct UseExtensionReply(Copyable, ImplicitlyCopyable):
    var supported: Bool
    var server_major: UInt16
    var server_minor: UInt16


@fieldwise_init
struct PerClientFlagsReply(Copyable, ImplicitlyCopyable):
    var device_id: UInt8
    var supported: UInt32
    var value: UInt32
    var auto_ctrls: UInt32
    var auto_ctrls_values: UInt32


@fieldwise_init
struct NewKeyboardNotifyEvent(Copyable, ImplicitlyCopyable):
    var sequence: UInt16
    var time: Timestamp
    var device_id: UInt8


@fieldwise_init
struct XkbMapNotifyEvent(Copyable, ImplicitlyCopyable):
    var sequence: UInt16
    var time: Timestamp
    var device_id: UInt8


@fieldwise_init
struct StateNotifyEvent(Copyable, ImplicitlyCopyable):
    var sequence: UInt16
    var time: Timestamp
    var device_id: UInt8
    var mods: UInt16
    var base_mods: UInt16
    var latched_mods: UInt16
    var locked_mods: UInt16
    var group: UInt8
    var base_group: Int16
    var latched_group: Int16
    var locked_group: UInt8


def xkb_use_extension(mut conn: XcbConn, wanted_major: UInt16, wanted_minor: UInt16) raises -> ReplyCookie:
    """XKEYBOARD minor 0: `UseExtension`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 0
    wr_u16(hdr, 4, wanted_major)
    wr_u16(hdr, 6, wanted_minor)
    return conn.send_reply(hdr, List[List[UInt8]]())


def encode_select_events_header(
    major_opcode: UInt8,
    device_spec: UInt16,
    clear: UInt16,
    select_all: UInt16,
    affect_map: UInt16,
    map: UInt16,
) -> List[UInt8]:
    var affect_which = clear | select_all
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = major_opcode
    hdr[1] = 1
    wr_u16(hdr, 4, device_spec)
    wr_u16(hdr, 6, affect_which)
    wr_u16(hdr, 8, clear)
    wr_u16(hdr, 10, select_all)
    wr_u16(hdr, 12, affect_map)
    wr_u16(hdr, 14, map)
    return hdr^


def xkb_select_events(
    mut conn: XcbConn,
    device_spec: UInt16,
    clear: UInt16,
    select_all: UInt16,
    affect_map: UInt16,
    map: UInt16,
) raises -> VoidCookie:
    """XKEYBOARD minor 1: `SelectEvents`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = encode_select_events_header(maj, device_spec, clear, select_all, affect_map, map)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def xkb_per_client_flags(
    mut conn: XcbConn,
    device_spec: UInt16,
    change: UInt32,
    value: UInt32,
    ctrls_to_change: UInt32,
    auto_ctrls: UInt32,
    auto_ctrls_values: UInt32,
) raises -> ReplyCookie:
    """XKEYBOARD minor 21: `PerClientFlags`."""
    var maj = conn.ext_opcode(X11_EXTENSION_NAME)
    var hdr = List[UInt8](length=28, fill=0)
    hdr[0] = maj
    hdr[1] = 21
    wr_u16(hdr, 4, device_spec)
    wr_u32(hdr, 8, change)
    wr_u32(hdr, 12, value)
    wr_u32(hdr, 16, ctrls_to_change)
    wr_u32(hdr, 20, auto_ctrls)
    wr_u32(hdr, 24, auto_ctrls_values)
    return conn.send_reply(hdr, List[List[UInt8]]())


def parse_use_extension(buf: List[UInt8]) raises -> UseExtensionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return UseExtensionReply(rd_u8(buf, 1) != 0, rd_u16(buf, 8), rd_u16(buf, 10))


def parse_per_client_flags(buf: List[UInt8]) raises -> PerClientFlagsReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return PerClientFlagsReply(
        rd_u8(buf, 1), rd_u32(buf, 8), rd_u32(buf, 12), rd_u32(buf, 16), rd_u32(buf, 20)
    )
