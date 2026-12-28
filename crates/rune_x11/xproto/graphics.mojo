# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/xproto/graphics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core X11 `xproto` input, focus, graphics, colormap, cursor, extension and keymap requests.

Deviations from Rust: each request is a free function taking `mut conn: XcbConn` (Mojo cannot
add methods to `XcbConn` from another module). Requests return a `VoidCookie` or `ReplyCookie`
(sequence numbers); replies are read with `ReplyCookie.reply_bytes(conn)` and parsed with the
`parse_*` functions in replies.mojo."""

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.wire import wr_i16, wr_u16, wr_u32, u32s_to_bytes
from rune_x11.xproto.types import (
    Colormap, Cursor, Drawable, Font, Gcontext, Keycode, Pixmap, Timestamp, Visualid, Window,
    CreateGCAux,
)


def query_pointer(mut conn: XcbConn, window: Window) raises -> ReplyCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 38
    wr_u32(hdr, 4, window)
    return conn.send_reply(hdr, List[List[UInt8]]())


def translate_coordinates(
    mut conn: XcbConn, src_window: Window, dst_window: Window, src_x: Int16, src_y: Int16
) raises -> ReplyCookie:
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 40
    wr_u32(hdr, 4, src_window)
    wr_u32(hdr, 8, dst_window)
    wr_i16(hdr, 12, src_x)
    wr_i16(hdr, 14, src_y)
    return conn.send_reply(hdr, List[List[UInt8]]())


def warp_pointer(
    mut conn: XcbConn,
    src_window: Window,
    dst_window: Window,
    src_x: Int16,
    src_y: Int16,
    src_width: UInt16,
    src_height: UInt16,
    dst_x: Int16,
    dst_y: Int16,
) raises -> VoidCookie:
    var hdr = List[UInt8](length=24, fill=0)
    hdr[0] = 41
    wr_u32(hdr, 4, src_window)
    wr_u32(hdr, 8, dst_window)
    wr_i16(hdr, 12, src_x)
    wr_i16(hdr, 14, src_y)
    wr_u16(hdr, 16, src_width)
    wr_u16(hdr, 18, src_height)
    wr_i16(hdr, 20, dst_x)
    wr_i16(hdr, 22, dst_y)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def set_input_focus(
    mut conn: XcbConn, revert_to: UInt8, focus: Window, time: Timestamp
) raises -> VoidCookie:
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = 42
    hdr[1] = revert_to
    wr_u32(hdr, 4, focus)
    wr_u32(hdr, 8, time)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def get_input_focus(mut conn: XcbConn) raises -> ReplyCookie:
    var hdr = List[UInt8]()
    hdr.append(43)
    hdr.append(0)
    hdr.append(0)
    hdr.append(0)
    return conn.send_reply(hdr, List[List[UInt8]]())


def open_font(mut conn: XcbConn, fid: Font, name: List[UInt8]) raises -> VoidCookie:
    if len(name) > 65535:
        raise Error("X11 request exceeds maximum length")
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = 45
    wr_u32(hdr, 4, fid)
    wr_u16(hdr, 8, UInt16(len(name)))
    var payloads = List[List[UInt8]]()
    payloads.append(name.copy())
    return conn.send_void_checked(hdr, payloads)


def close_font(mut conn: XcbConn, font: Font) raises -> VoidCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 46
    wr_u32(hdr, 4, font)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def create_pixmap(
    mut conn: XcbConn, depth: UInt8, pid: Pixmap, drawable: Drawable, width: UInt16, height: UInt16
) raises -> VoidCookie:
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 53
    hdr[1] = depth
    wr_u32(hdr, 4, pid)
    wr_u32(hdr, 8, drawable)
    wr_u16(hdr, 12, width)
    wr_u16(hdr, 14, height)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def free_pixmap(mut conn: XcbConn, pixmap: Pixmap) raises -> VoidCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 54
    wr_u32(hdr, 4, pixmap)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def create_gc(mut conn: XcbConn, cid: Gcontext, drawable: Drawable, aux: CreateGCAux) raises -> VoidCookie:
    var packed = aux.pack()
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 55
    wr_u32(hdr, 4, cid)
    wr_u32(hdr, 8, drawable)
    wr_u32(hdr, 12, packed[0])
    var payloads = List[List[UInt8]]()
    payloads.append(u32s_to_bytes(packed[1]))
    return conn.send_void_checked(hdr, payloads)


def free_gc(mut conn: XcbConn, gc: Gcontext) raises -> VoidCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 60
    wr_u32(hdr, 4, gc)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def clear_area(
    mut conn: XcbConn,
    exposures: Bool,
    window: Window,
    x: Int16,
    y: Int16,
    width: UInt16,
    height: UInt16,
) raises -> VoidCookie:
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 61
    hdr[1] = UInt8(1) if exposures else UInt8(0)
    wr_u32(hdr, 4, window)
    wr_i16(hdr, 8, x)
    wr_i16(hdr, 10, y)
    wr_u16(hdr, 12, width)
    wr_u16(hdr, 14, height)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def put_image(
    mut conn: XcbConn,
    format: UInt8,
    drawable: Drawable,
    gc: Gcontext,
    width: UInt16,
    height: UInt16,
    dst_x: Int16,
    dst_y: Int16,
    left_pad: UInt8,
    depth: UInt8,
    data: List[UInt8],
) raises -> VoidCookie:
    """Opcode 72: `PutImage` (automatically handles `BIG-REQUESTS` via `libxcb`)."""
    var hdr = List[UInt8](length=24, fill=0)
    hdr[0] = 72
    hdr[1] = format
    wr_u32(hdr, 4, drawable)
    wr_u32(hdr, 8, gc)
    wr_u16(hdr, 12, width)
    wr_u16(hdr, 14, height)
    wr_i16(hdr, 16, dst_x)
    wr_i16(hdr, 18, dst_y)
    hdr[20] = left_pad
    hdr[21] = depth
    var payloads = List[List[UInt8]]()
    payloads.append(data.copy())
    return conn.send_void_checked(hdr, payloads)


def create_colormap(
    mut conn: XcbConn, alloc: UInt8, mid: Colormap, window: Window, visual: Visualid
) raises -> VoidCookie:
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = 78
    hdr[1] = alloc
    wr_u32(hdr, 4, mid)
    wr_u32(hdr, 8, window)
    wr_u32(hdr, 12, visual)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def free_colormap(mut conn: XcbConn, cmap: Colormap) raises -> VoidCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 79
    wr_u32(hdr, 4, cmap)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def create_cursor(
    mut conn: XcbConn,
    cid: Cursor,
    source: Pixmap,
    mask: Pixmap,
    fore_red: UInt16,
    fore_green: UInt16,
    fore_blue: UInt16,
    back_red: UInt16,
    back_green: UInt16,
    back_blue: UInt16,
    x: UInt16,
    y: UInt16,
) raises -> VoidCookie:
    var hdr = List[UInt8](length=32, fill=0)
    hdr[0] = 93
    wr_u32(hdr, 4, cid)
    wr_u32(hdr, 8, source)
    wr_u32(hdr, 12, mask)
    wr_u16(hdr, 16, fore_red)
    wr_u16(hdr, 18, fore_green)
    wr_u16(hdr, 20, fore_blue)
    wr_u16(hdr, 22, back_red)
    wr_u16(hdr, 24, back_green)
    wr_u16(hdr, 26, back_blue)
    wr_u16(hdr, 28, x)
    wr_u16(hdr, 30, y)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def create_glyph_cursor(
    mut conn: XcbConn,
    cid: Cursor,
    source_font: Font,
    mask_font: Font,
    source_char: UInt16,
    mask_char: UInt16,
    fore_red: UInt16,
    fore_green: UInt16,
    fore_blue: UInt16,
    back_red: UInt16,
    back_green: UInt16,
    back_blue: UInt16,
) raises -> VoidCookie:
    var hdr = List[UInt8](length=32, fill=0)
    hdr[0] = 94
    wr_u32(hdr, 4, cid)
    wr_u32(hdr, 8, source_font)
    wr_u32(hdr, 12, mask_font)
    wr_u16(hdr, 16, source_char)
    wr_u16(hdr, 18, mask_char)
    wr_u16(hdr, 20, fore_red)
    wr_u16(hdr, 22, fore_green)
    wr_u16(hdr, 24, fore_blue)
    wr_u16(hdr, 26, back_red)
    wr_u16(hdr, 28, back_green)
    wr_u16(hdr, 30, back_blue)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def free_cursor(mut conn: XcbConn, cursor: Cursor) raises -> VoidCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 95
    wr_u32(hdr, 4, cursor)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def query_extension(mut conn: XcbConn, name: List[UInt8]) raises -> ReplyCookie:
    if len(name) > 65535:
        raise Error("X11 request exceeds maximum length")
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 98
    wr_u16(hdr, 4, UInt16(len(name)))
    var payloads = List[List[UInt8]]()
    payloads.append(name.copy())
    return conn.send_reply(hdr, payloads)


def get_keyboard_mapping(mut conn: XcbConn, first_keycode: Keycode, count: UInt8) raises -> ReplyCookie:
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = 101
    hdr[4] = first_keycode
    hdr[5] = count
    return conn.send_reply(hdr, List[List[UInt8]]())


def get_modifier_mapping(mut conn: XcbConn) raises -> ReplyCookie:
    var hdr = List[UInt8]()
    hdr.append(119)
    hdr.append(0)
    hdr.append(0)
    hdr.append(0)
    return conn.send_reply(hdr, List[List[UInt8]]())
