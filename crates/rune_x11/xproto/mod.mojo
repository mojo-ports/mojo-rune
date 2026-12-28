# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/xproto/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core X11 `xproto` requests (opcodes 1 to 34) as free functions on `XcbConn`.

Deviations from Rust:
- Requests are free functions taking `mut conn: XcbConn` (Mojo cannot add methods to `XcbConn` from
  another module). The graphics and input requests (opcodes 38 to 119) are in graphics.mojo.
- Rust `WindowWrapper` (destroy on drop) is `WindowWrapper` with an explicit `close(conn)`.
- `impl Into<Atom>` arguments are `Atom` (`UInt32`).
- `send_event` takes the 32-byte event as `List[UInt8]` (Rust `IntoRawEvent`)."""

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.wire import u16s_to_bytes, u32s_to_bytes, wr_i16, wr_u16, wr_u32
from rune_x11.xproto.types import (
    Atom, Colormap, Cursor, Drawable, Timestamp, Visualid, Window, ConfigureWindowAux,
    ChangeWindowAttributesAux, CreateWindowAux,
)


struct WindowWrapper(Copyable, Movable):
    """Temporary X11 window created by `WindowWrapper.create`; `close` destroys it."""

    var window: Window

    def __init__(out self, window: Window):
        self.window = window

    @staticmethod
    def create(
        mut conn: XcbConn,
        depth: UInt8,
        parent: Window,
        x: Int16,
        y: Int16,
        width: UInt16,
        height: UInt16,
        border_width: UInt16,
        class_: UInt16,
        visual: Visualid,
        aux: CreateWindowAux,
    ) raises -> WindowWrapper:
        var window = conn.generate_id()
        var cookie = create_window(
            conn, depth, window, parent, x, y, width, height, border_width, class_, visual, aux
        )
        cookie.ignore_error(conn)
        return WindowWrapper(window)

    def close(mut self, mut conn: XcbConn):
        """Destroys the window; errors are ignored (Rust `Drop`)."""
        try:
            var c = destroy_window(conn, self.window)
            c.ignore_error(conn)
        except:
            pass


def create_window(
    mut conn: XcbConn,
    depth: UInt8,
    wid: Window,
    parent: Window,
    x: Int16,
    y: Int16,
    width: UInt16,
    height: UInt16,
    border_width: UInt16,
    class_: UInt16,
    visual: Visualid,
    aux: CreateWindowAux,
) raises -> VoidCookie:
    """Opcode 1: `CreateWindow`."""
    var packed = aux.pack()
    var hdr = List[UInt8](length=32, fill=0)
    hdr[0] = 1
    hdr[1] = depth
    wr_u32(hdr, 4, wid)
    wr_u32(hdr, 8, parent)
    wr_i16(hdr, 12, x)
    wr_i16(hdr, 14, y)
    wr_u16(hdr, 16, width)
    wr_u16(hdr, 18, height)
    wr_u16(hdr, 20, border_width)
    wr_u16(hdr, 22, class_)
    wr_u32(hdr, 24, visual)
    wr_u32(hdr, 28, packed[0])
    var payloads = List[List[UInt8]]()
    payloads.append(u32s_to_bytes(packed[1]))
    return conn.send_void_checked(hdr, payloads)


def change_window_attributes(
    mut conn: XcbConn, window: Window, aux: ChangeWindowAttributesAux
) raises -> VoidCookie:
    """Opcode 2: `ChangeWindowAttributes`."""
    var packed = aux.pack()
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = 2
    wr_u32(hdr, 4, window)
    wr_u32(hdr, 8, packed[0])
    var payloads = List[List[UInt8]]()
    payloads.append(u32s_to_bytes(packed[1]))
    return conn.send_void_checked(hdr, payloads)


def get_window_attributes(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    """Opcode 3: `GetWindowAttributes`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 3
    wr_u32(hdr, 4, window)
    return conn.send_reply(hdr, List[List[UInt8]]())


def destroy_window(mut conn: XcbConn, window: Window) raises -> VoidCookie:
    """Opcode 4: `DestroyWindow`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 4
    wr_u32(hdr, 4, window)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def reparent_window(
    mut conn: XcbConn, window: Window, parent: Window, x: Int16, y: Int16
) raises -> VoidCookie:
    """Opcode 7: `ReparentWindow`."""
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 7
    wr_u32(hdr, 4, window)
    wr_u32(hdr, 8, parent)
    wr_i16(hdr, 12, x)
    wr_i16(hdr, 14, y)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def map_window(mut conn: XcbConn, window: Window) raises -> VoidCookie:
    """Opcode 8: `MapWindow`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 8
    wr_u32(hdr, 4, window)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def unmap_window(mut conn: XcbConn, window: Window) raises -> VoidCookie:
    """Opcode 10: `UnmapWindow`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 10
    wr_u32(hdr, 4, window)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def configure_window(mut conn: XcbConn, window: Window, aux: ConfigureWindowAux) raises -> VoidCookie:
    """Opcode 12: `ConfigureWindow`."""
    var packed = aux.pack()
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = 12
    wr_u32(hdr, 4, window)
    wr_u16(hdr, 8, packed[0])
    var payloads = List[List[UInt8]]()
    payloads.append(u32s_to_bytes(packed[1]))
    return conn.send_void_checked(hdr, payloads)


def get_geometry(mut conn: XcbConn, drawable: Drawable) raises -> ReplyCookie:
    """Opcode 14: `GetGeometry`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 14
    wr_u32(hdr, 4, drawable)
    return conn.send_reply(hdr, List[List[UInt8]]())


def query_tree(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    """Opcode 15: `QueryTree`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 15
    wr_u32(hdr, 4, window)
    return conn.send_reply(hdr, List[List[UInt8]]())


def intern_atom(mut conn: XcbConn, only_if_exists: Bool, name: List[UInt8]) raises -> ReplyCookie:
    """Opcode 16: `InternAtom`."""
    if len(name) > 65535:
        raise Error("X11 request exceeds maximum length")
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 16
    hdr[1] = UInt8(1) if only_if_exists else UInt8(0)
    wr_u16(hdr, 4, UInt16(len(name)))
    var payloads = List[List[UInt8]]()
    payloads.append(name.copy())
    return conn.send_reply(hdr, payloads)


def get_atom_name(mut conn: XcbConn, atom: Atom) raises -> ReplyCookie:
    """Opcode 17: `GetAtomName`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 17
    wr_u32(hdr, 4, atom)
    return conn.send_reply(hdr, List[List[UInt8]]())


def _change_property_inner(
    mut conn: XcbConn,
    mode: UInt8,
    window: Window,
    property: Atom,
    type_: Atom,
    format: UInt8,
    data_len: UInt32,
    data: List[UInt8],
) raises -> VoidCookie:
    var hdr = List[UInt8](length=24, fill=0)
    hdr[0] = 18
    hdr[1] = mode
    wr_u32(hdr, 4, window)
    wr_u32(hdr, 8, property)
    wr_u32(hdr, 12, type_)
    hdr[16] = format
    wr_u32(hdr, 20, data_len)
    var payloads = List[List[UInt8]]()
    payloads.append(data.copy())
    return conn.send_void_checked(hdr, payloads)


def change_property(
    mut conn: XcbConn,
    mode: UInt8,
    window: Window,
    property: Atom,
    type_: Atom,
    format: UInt8,
    data_len: UInt32,
    data: List[UInt8],
) raises -> VoidCookie:
    """Opcode 18: `ChangeProperty` (raw)."""
    return _change_property_inner(conn, mode, window, property, type_, format, data_len, data)


def change_property8(
    mut conn: XcbConn, mode: UInt8, window: Window, property: Atom, type_: Atom, data: List[UInt8]
) raises -> VoidCookie:
    """Convenience helper for 8-bit `ChangeProperty`."""
    if len(data) > 0xFFFF_FFFF:
        raise Error("X11 request exceeds maximum length")
    return _change_property_inner(conn, mode, window, property, type_, 8, UInt32(len(data)), data)


def change_property16(
    mut conn: XcbConn, mode: UInt8, window: Window, property: Atom, type_: Atom, data: List[UInt16]
) raises -> VoidCookie:
    """Convenience helper for 16-bit `ChangeProperty`."""
    var bytes = u16s_to_bytes(data)
    return _change_property_inner(conn, mode, window, property, type_, 16, UInt32(len(data)), bytes)


def change_property32(
    mut conn: XcbConn, mode: UInt8, window: Window, property: Atom, type_: Atom, data: List[UInt32]
) raises -> VoidCookie:
    """Convenience helper for 32-bit `ChangeProperty`."""
    var bytes = u32s_to_bytes(data)
    return _change_property_inner(conn, mode, window, property, type_, 32, UInt32(len(data)), bytes)


def delete_property(mut conn: XcbConn, window: Window, property: Atom) raises -> VoidCookie:
    """Opcode 19: `DeleteProperty`."""
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = 19
    wr_u32(hdr, 4, window)
    wr_u32(hdr, 8, property)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def get_property(
    mut conn: XcbConn,
    delete: Bool,
    window: Window,
    property: Atom,
    type_: Atom,
    long_offset: UInt32,
    long_length: UInt32,
) raises -> ReplyCookie:
    """Opcode 20: `GetProperty`."""
    var hdr = List[UInt8](length=24, fill=0)
    hdr[0] = 20
    hdr[1] = UInt8(1) if delete else UInt8(0)
    wr_u32(hdr, 4, window)
    wr_u32(hdr, 8, property)
    wr_u32(hdr, 12, type_)
    wr_u32(hdr, 16, long_offset)
    wr_u32(hdr, 20, long_length)
    return conn.send_reply(hdr, List[List[UInt8]]())


def set_selection_owner(mut conn: XcbConn, owner: Window, selection: Atom, time: Timestamp) raises -> VoidCookie:
    """Opcode 22: `SetSelectionOwner`."""
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 22
    wr_u32(hdr, 4, owner)
    wr_u32(hdr, 8, selection)
    wr_u32(hdr, 12, time)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def get_selection_owner(mut conn: XcbConn, selection: Atom) raises -> ReplyCookie:
    """Opcode 23: `GetSelectionOwner`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 23
    wr_u32(hdr, 4, selection)
    return conn.send_reply(hdr, List[List[UInt8]]())


def convert_selection(
    mut conn: XcbConn,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
    time: Timestamp,
) raises -> VoidCookie:
    """Opcode 24: `ConvertSelection`."""
    var hdr = List[UInt8](length=24, fill=0)
    hdr[0] = 24
    wr_u32(hdr, 4, requestor)
    wr_u32(hdr, 8, selection)
    wr_u32(hdr, 12, target)
    wr_u32(hdr, 16, property)
    wr_u32(hdr, 20, time)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def send_event(
    mut conn: XcbConn, propagate: Bool, destination: Window, event_mask: UInt32, var event: List[UInt8]
) raises -> VoidCookie:
    """Opcode 25: `SendEvent` with a 32-byte raw event (use the `*_to_raw` serializers)."""
    if len(event) != 32:
        raise Error("X11 send_event needs a 32-byte event")
    var hdr = List[UInt8](length=44, fill=0)
    hdr[0] = 25
    hdr[1] = UInt8(1) if propagate else UInt8(0)
    wr_u32(hdr, 4, destination)
    wr_u32(hdr, 8, event_mask)
    for i in range(32):
        hdr[12 + i] = event[i]
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def grab_pointer(
    mut conn: XcbConn,
    owner_events: Bool,
    grab_window: Window,
    event_mask: UInt32,
    pointer_mode: UInt8,
    keyboard_mode: UInt8,
    confine_to: Window,
    cursor: Cursor,
    time: Timestamp,
) raises -> ReplyCookie:
    """Opcode 26: `GrabPointer`."""
    var hdr = List[UInt8](length=24, fill=0)
    hdr[0] = 26
    hdr[1] = UInt8(1) if owner_events else UInt8(0)
    wr_u32(hdr, 4, grab_window)
    wr_u16(hdr, 8, UInt16(event_mask & 0xFFFF))
    hdr[10] = pointer_mode
    hdr[11] = keyboard_mode
    wr_u32(hdr, 12, confine_to)
    wr_u32(hdr, 16, cursor)
    wr_u32(hdr, 20, time)
    return conn.send_reply(hdr, List[List[UInt8]]())


def ungrab_pointer(mut conn: XcbConn, time: Timestamp) raises -> VoidCookie:
    """Opcode 27: `UngrabPointer`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 27
    wr_u32(hdr, 4, time)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def grab_keyboard(
    mut conn: XcbConn,
    owner_events: Bool,
    grab_window: Window,
    time: Timestamp,
    pointer_mode: UInt8,
    keyboard_mode: UInt8,
) raises -> ReplyCookie:
    """Opcode 31: `GrabKeyboard`."""
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 31
    hdr[1] = UInt8(1) if owner_events else UInt8(0)
    wr_u32(hdr, 4, grab_window)
    wr_u32(hdr, 8, time)
    hdr[12] = pointer_mode
    hdr[13] = keyboard_mode
    return conn.send_reply(hdr, List[List[UInt8]]())


def ungrab_keyboard(mut conn: XcbConn, time: Timestamp) raises -> VoidCookie:
    """Opcode 32: `UngrabKeyboard`."""
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 32
    wr_u32(hdr, 4, time)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def grab_key(
    mut conn: XcbConn,
    owner_events: Bool,
    grab_window: Window,
    modifiers: UInt16,
    key: UInt8,
    pointer_mode: UInt8,
    keyboard_mode: UInt8,
) raises -> VoidCookie:
    """Opcode 33: `GrabKey`."""
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 33
    hdr[1] = UInt8(1) if owner_events else UInt8(0)
    wr_u32(hdr, 4, grab_window)
    wr_u16(hdr, 8, modifiers)
    hdr[10] = key
    hdr[11] = pointer_mode
    hdr[12] = keyboard_mode
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def ungrab_key(mut conn: XcbConn, key: UInt8, grab_window: Window, modifiers: UInt16) raises -> VoidCookie:
    """Opcode 34: `UngrabKey`."""
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = 34
    hdr[1] = key
    wr_u32(hdr, 4, grab_window)
    wr_u16(hdr, 8, modifiers)
    return conn.send_void_checked(hdr, List[List[UInt8]]())
