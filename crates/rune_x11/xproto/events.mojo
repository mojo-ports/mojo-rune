# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/xproto/events.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core X11 `xproto` event structs, `ClientMessageData`, and the raw 32-byte serializers.

Deviations from Rust:
- `ClientMessageData([u8; 20])` is a `List[UInt8]` of length 20 (`as_data8`, `as_data16`, `as_data32`
  are functions here). `From<[u16;10]>` / `From<[u32;5]>` are `client_message_data16` / `_data32`.
- Rust `IntoRawEvent` is a set of `*_to_raw` functions; `XcbConn::send_event` takes a `List[UInt8]`
  of 32 bytes built by the caller.
- Rust `try_parse` returning `(event, rest)` is `parse_*(buf)` returning the event; the caller slices
  `buf[32:]` when it needs the rest.
- `KeyReleaseEvent`, `ButtonPressEvent`, `ButtonReleaseEvent` and `MotionNotifyEvent` are aliases of
  `KeyPressEvent` (`comptime`), as in Rust."""

from rune_x11.wire import rd_i16, rd_u8, rd_u16, rd_u32, wr_i16, wr_u16, wr_u32
from rune_x11.xproto.types import (
    Atom, Keycode, Timestamp, Window, CLIENT_MESSAGE_EVENT,
)


def client_message_data16(words: List[UInt16]) -> List[UInt8]:
    var out = List[UInt8](length=20, fill=0)
    for i in range(10):
        out[i * 2] = UInt8(words[i] & 0xFF)
        out[i * 2 + 1] = UInt8(words[i] >> 8)
    return out^


def client_message_data32(words: List[UInt32]) -> List[UInt8]:
    var out = List[UInt8](length=20, fill=0)
    for i in range(5):
        wr_u32(out, i * 4, words[i])
    return out^


def client_message_as_data16(data: List[UInt8]) -> List[UInt16]:
    var out = List[UInt16](length=10, fill=0)
    for i in range(10):
        out[i] = UInt16(data[i * 2]) | (UInt16(data[i * 2 + 1]) << 8)
    return out^


def client_message_as_data32(data: List[UInt8]) raises -> List[UInt32]:
    var out = List[UInt32](length=5, fill=0)
    for i in range(5):
        out[i] = rd_u32(data, i * 4)
    return out^


@fieldwise_init
struct KeyPressEvent(Copyable, Movable):
    var response_type: UInt8
    var detail: Keycode
    var sequence: UInt16
    var time: Timestamp
    var root: Window
    var event: Window
    var child: Window
    var root_x: Int16
    var root_y: Int16
    var event_x: Int16
    var event_y: Int16
    var state: UInt16
    var same_screen: Bool


comptime KeyReleaseEvent = KeyPressEvent
comptime ButtonPressEvent = KeyPressEvent
comptime ButtonReleaseEvent = KeyPressEvent
comptime MotionNotifyEvent = KeyPressEvent


@fieldwise_init
struct EnterNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var detail: UInt8
    var sequence: UInt16
    var time: Timestamp
    var root: Window
    var event: Window
    var child: Window
    var root_x: Int16
    var root_y: Int16
    var event_x: Int16
    var event_y: Int16
    var state: UInt16
    var mode: UInt8
    var same_screen_focus: UInt8


comptime LeaveNotifyEvent = EnterNotifyEvent


@fieldwise_init
struct FocusInEvent(Copyable, Movable):
    var response_type: UInt8
    var detail: UInt8
    var sequence: UInt16
    var event: Window
    var mode: UInt8


comptime FocusOutEvent = FocusInEvent


@fieldwise_init
struct ExposeEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var window: Window
    var x: UInt16
    var y: UInt16
    var width: UInt16
    var height: UInt16
    var count: UInt16


@fieldwise_init
struct VisibilityNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var window: Window
    var state: UInt8


@fieldwise_init
struct CreateNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var parent: Window
    var window: Window
    var x: Int16
    var y: Int16
    var width: UInt16
    var height: UInt16
    var border_width: UInt16
    var override_redirect: Bool


@fieldwise_init
struct DestroyNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var event: Window
    var window: Window


@fieldwise_init
struct UnmapNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var event: Window
    var window: Window
    var from_configure: Bool


@fieldwise_init
struct MapNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var event: Window
    var window: Window
    var override_redirect: Bool


@fieldwise_init
struct ReparentNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var event: Window
    var window: Window
    var parent: Window
    var x: Int16
    var y: Int16
    var override_redirect: Bool


@fieldwise_init
struct ConfigureNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var event: Window
    var window: Window
    var above_sibling: Window
    var x: Int16
    var y: Int16
    var width: UInt16
    var height: UInt16
    var border_width: UInt16
    var override_redirect: Bool


def configure_notify_serialize(e: ConfigureNotifyEvent) -> List[UInt8]:
    """Serializes into a 32-byte X11 wire event packet."""
    var b = List[UInt8](length=32, fill=0)
    b[0] = e.response_type
    wr_u16(b, 2, e.sequence)
    wr_u32(b, 4, e.event)
    wr_u32(b, 8, e.window)
    wr_u32(b, 12, e.above_sibling)
    wr_i16(b, 16, e.x)
    wr_i16(b, 18, e.y)
    wr_u16(b, 20, e.width)
    wr_u16(b, 22, e.height)
    wr_u16(b, 24, e.border_width)
    b[26] = UInt8(1) if e.override_redirect else UInt8(0)
    return b^


def parse_configure_notify(buf: List[UInt8]) raises -> ConfigureNotifyEvent:
    """Parses a 32-byte `ConfigureNotify` wire packet (the rest of `buf` is ignored)."""
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return ConfigureNotifyEvent(
        rd_u8(buf, 0),
        rd_u16(buf, 2),
        rd_u32(buf, 4),
        rd_u32(buf, 8),
        rd_u32(buf, 12),
        rd_i16(buf, 16),
        rd_i16(buf, 18),
        rd_u16(buf, 20),
        rd_u16(buf, 22),
        rd_u16(buf, 24),
        rd_u8(buf, 26) != 0,
    )


@fieldwise_init
struct PropertyNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var window: Window
    var atom: Atom
    var time: Timestamp
    var state: UInt8


@fieldwise_init
struct SelectionClearEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var time: Timestamp
    var owner: Window
    var selection: Atom


@fieldwise_init
struct SelectionRequestEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var time: Timestamp
    var owner: Window
    var requestor: Window
    var selection: Atom
    var target: Atom
    var property: Atom


@fieldwise_init
struct SelectionNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var time: Timestamp
    var requestor: Window
    var selection: Atom
    var target: Atom
    var property: Atom


def selection_notify_to_raw(e: SelectionNotifyEvent) -> List[UInt8]:
    var b = List[UInt8](length=32, fill=0)
    b[0] = e.response_type
    wr_u16(b, 2, e.sequence)
    wr_u32(b, 4, e.time)
    wr_u32(b, 8, e.requestor)
    wr_u32(b, 12, e.selection)
    wr_u32(b, 16, e.target)
    wr_u32(b, 20, e.property)
    return b^


@fieldwise_init
struct ClientMessageEvent(Copyable, Movable):
    var response_type: UInt8
    var format: UInt8
    var sequence: UInt16
    var window: Window
    var type_: Atom
    var data: List[UInt8]  # 20 bytes


def client_message_new(
    format: UInt8, window: Window, type_: Atom, var data: List[UInt8]
) -> ClientMessageEvent:
    return ClientMessageEvent(CLIENT_MESSAGE_EVENT, format, 0, window, type_, data^)


def client_message_to_raw(e: ClientMessageEvent) -> List[UInt8]:
    var b = List[UInt8](length=32, fill=0)
    b[0] = e.response_type
    b[1] = e.format
    wr_u16(b, 2, e.sequence)
    wr_u32(b, 4, e.window)
    wr_u32(b, 8, e.type_)
    for i in range(20):
        b[12 + i] = e.data[i]
    return b^


@fieldwise_init
struct MappingNotifyEvent(Copyable, Movable):
    var response_type: UInt8
    var sequence: UInt16
    var request: UInt8
    var first_keycode: Keycode
    var count: UInt8
