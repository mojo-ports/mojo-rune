# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/extensions/misc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`XFIXES` (2), `SYNC` (4), `SHAPE` (3), `MIT-SHM` (4), `RENDER` (4), and `DRI3` (2) extensions.

Deviations from Rust:
- Rust `pub mod xfixes { ... }` etc. are prefixed names here (`xfixes_*`, `sync_*`, `shape_*`,
  `shm_*`, `render_*`, `dri3_*`). Constants are `comptime` values.
- Requests are free functions taking `mut conn: XcbConn` (see xproto/mod.mojo).
- DRI3 `Open` uses `send_reply_fds`; the reply is read with `reply_fds(conn)`, which returns the
  bytes and the received fds (`parse_dri3_open`).
- `CreatePictureAux` is empty and is not passed (Rust `_aux` was unused).
- `Int64` (SYNC) is a struct of `hi: Int32` and `lo: UInt32`."""

from rune_x11.conn import ReplyCookie, VoidCookie, XcbConn
from rune_x11.wire import check_capacity, rd_i16, rd_u8, rd_u16, rd_u32, wr_i16, wr_i32, wr_u16, wr_u32
from rune_x11.xproto.types import Atom, Colormap, Cursor, Drawable, Gcontext, Pixmap, Timestamp, Window

comptime XFIXES_EXTENSION_NAME = "XFIXES"
comptime SYNC_EXTENSION_NAME = "SYNC"
comptime SHAPE_EXTENSION_NAME = "SHAPE"
comptime SHM_EXTENSION_NAME = "MIT-SHM"
comptime RENDER_EXTENSION_NAME = "RENDER"
comptime DRI3_EXTENSION_NAME = "DRI3"

comptime XFIXES_SELECTION_SET_OWNER: UInt32 = 1 << 0
comptime XFIXES_SELECTION_WINDOW_DESTROY: UInt32 = 1 << 1
comptime XFIXES_SELECTION_CLIENT_CLOSE: UInt32 = 1 << 2

comptime SHAPE_SO_SET: UInt8 = 0
comptime SHAPE_SO_UNION: UInt8 = 1
comptime SHAPE_SO_INTERSECT: UInt8 = 2
comptime SHAPE_SO_SUBTRACT: UInt8 = 3
comptime SHAPE_SO_INVERT: UInt8 = 4
comptime SHAPE_SK_BOUNDING: UInt8 = 0
comptime SHAPE_SK_CLIP: UInt8 = 1
comptime SHAPE_SK_INPUT: UInt8 = 2

comptime RENDER_PICT_TYPE_INDEXED: UInt8 = 0
comptime RENDER_PICT_TYPE_DIRECT: UInt8 = 1

comptime Counter = UInt32
comptime Seg = UInt32
comptime Pictformat = UInt32
comptime Picture = UInt32


@fieldwise_init
struct Int64(Copyable, ImplicitlyCopyable):
    var hi: Int32
    var lo: UInt32


@fieldwise_init
struct QueryVersionReply(Copyable, ImplicitlyCopyable):
    """XFIXES / SHAPE / DRI3 style `major/minor` replies (SHAPE uses u16, the rest u32).
    SHAPE's reply is `ShapeQueryVersionReply` below."""

    var major_version: UInt32
    var minor_version: UInt32


@fieldwise_init
struct ShapeQueryVersionReply(Copyable, ImplicitlyCopyable):
    var major_version: UInt16
    var minor_version: UInt16


@fieldwise_init
struct XfixesSelectionNotifyEvent(Copyable, ImplicitlyCopyable):
    var response_type: UInt8
    var subtype: UInt8
    var sequence: UInt16
    var window: Window
    var owner: Window
    var selection: Atom
    var timestamp: Timestamp
    var selection_timestamp: Timestamp


@fieldwise_init
struct SyncInitializeReply(Copyable, ImplicitlyCopyable):
    var major_version: UInt8
    var minor_version: UInt8


@fieldwise_init
struct ShmQueryVersionReply(Copyable, ImplicitlyCopyable):
    var shared_pixmaps: Bool
    var major_version: UInt16
    var minor_version: UInt16
    var uid: UInt16
    var gid: UInt16
    var pixmap_format: UInt8


@fieldwise_init
struct ShmCompletionEvent(Copyable, ImplicitlyCopyable):
    var response_type: UInt8
    var sequence: UInt16
    var drawable: Drawable
    var minor_event: UInt16
    var major_event: UInt8
    var shmseg: Seg
    var offset: UInt32


@fieldwise_init
struct RenderDirectformat(Copyable, ImplicitlyCopyable):
    var red_shift: UInt16
    var red_mask: UInt16
    var green_shift: UInt16
    var green_mask: UInt16
    var blue_shift: UInt16
    var blue_mask: UInt16
    var alpha_shift: UInt16
    var alpha_mask: UInt16


@fieldwise_init
struct RenderPictforminfo(Copyable, ImplicitlyCopyable):
    var id: Pictformat
    var type_: UInt8
    var depth: UInt8
    var direct: RenderDirectformat
    var colormap: Colormap


struct QueryPictFormatsReply(Copyable, Movable):
    var formats: List[RenderPictforminfo]

    def __init__(out self, var formats: List[RenderPictforminfo]):
        self.formats = formats^


@fieldwise_init
struct Dri3QueryVersionReply(Copyable, ImplicitlyCopyable):
    var major_version: UInt32
    var minor_version: UInt32


struct Dri3OpenReply(Copyable, Movable):
    """`device_fd` is the first received fd (Rust `OwnedFd`); the caller closes it."""

    var nfd: UInt8
    var device_fd: Int32

    def __init__(out self, nfd: UInt8, device_fd: Int32):
        self.nfd = nfd
        self.device_fd = device_fd


# --- XFIXES ---

def xfixes_query_version(mut conn: XcbConn, client_major: UInt32, client_minor: UInt32) raises -> ReplyCookie:
    """XFIXES minor 0: `QueryVersion`."""
    var maj = conn.ext_opcode(XFIXES_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 0
    wr_u32(hdr, 4, client_major)
    wr_u32(hdr, 8, client_minor)
    return conn.send_reply(hdr, List[List[UInt8]]())


def xfixes_select_selection_input(
    mut conn: XcbConn, window: Window, selection: Atom, event_mask: UInt32
) raises -> VoidCookie:
    """XFIXES minor 2: `SelectSelectionInput`."""
    var maj = conn.ext_opcode(XFIXES_EXTENSION_NAME)
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = maj
    hdr[1] = 2
    wr_u32(hdr, 4, window)
    wr_u32(hdr, 8, selection)
    wr_u32(hdr, 12, event_mask)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def parse_xfixes_query_version(buf: List[UInt8]) raises -> QueryVersionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return QueryVersionReply(rd_u32(buf, 8), rd_u32(buf, 12))


# --- SYNC ---

def sync_initialize(mut conn: XcbConn, desired_major: UInt8, desired_minor: UInt8) raises -> ReplyCookie:
    """SYNC minor 0: `Initialize`."""
    var maj = conn.ext_opcode(SYNC_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 0
    hdr[4] = desired_major
    hdr[5] = desired_minor
    return conn.send_reply(hdr, List[List[UInt8]]())


def sync_create_counter(mut conn: XcbConn, id: Counter, initial_value: Int64) raises -> VoidCookie:
    """SYNC minor 2: `CreateCounter`."""
    var maj = conn.ext_opcode(SYNC_EXTENSION_NAME)
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = maj
    hdr[1] = 2
    wr_u32(hdr, 4, id)
    wr_i32(hdr, 8, initial_value.hi)
    wr_u32(hdr, 12, initial_value.lo)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def sync_set_counter(mut conn: XcbConn, counter: Counter, value: Int64) raises -> VoidCookie:
    """SYNC minor 3: `SetCounter`."""
    var maj = conn.ext_opcode(SYNC_EXTENSION_NAME)
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = maj
    hdr[1] = 3
    wr_u32(hdr, 4, counter)
    wr_i32(hdr, 8, value.hi)
    wr_u32(hdr, 12, value.lo)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def sync_destroy_counter(mut conn: XcbConn, counter: Counter) raises -> VoidCookie:
    """SYNC minor 6: `DestroyCounter`."""
    var maj = conn.ext_opcode(SYNC_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 6
    wr_u32(hdr, 4, counter)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def parse_sync_initialize(buf: List[UInt8]) raises -> SyncInitializeReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return SyncInitializeReply(rd_u8(buf, 8), rd_u8(buf, 9))


# --- SHAPE ---

def shape_query_version(mut conn: XcbConn) raises -> ReplyCookie:
    """SHAPE minor 0: `QueryVersion`."""
    var maj = conn.ext_opcode(SHAPE_EXTENSION_NAME)
    var hdr = List[UInt8](length=4, fill=0)
    hdr[0] = maj
    return conn.send_reply(hdr, List[List[UInt8]]())


def shape_rectangles(
    mut conn: XcbConn,
    operation: UInt8,
    destination_kind: UInt8,
    ordering: UInt8,
    destination_window: Window,
    x_offset: Int16,
    y_offset: Int16,
    rect_x: List[Int16],
    rect_y: List[Int16],
    rect_w: List[UInt16],
    rect_h: List[UInt16],
) raises -> VoidCookie:
    """SHAPE minor 1: `Rectangles`. Rectangles are given as parallel lists (Rust `&[Rectangle]`)."""
    var maj = conn.ext_opcode(SHAPE_EXTENSION_NAME)
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = maj
    hdr[1] = 1
    hdr[4] = operation
    hdr[5] = destination_kind
    hdr[6] = ordering
    wr_u32(hdr, 8, destination_window)
    wr_i16(hdr, 12, x_offset)
    wr_i16(hdr, 14, y_offset)
    var n = len(rect_x)
    var payload_len = n * 8
    if payload_len + 16 > conn.maximum_request_bytes():
        raise Error("X11 request exceeds maximum length")
    var payload = List[UInt8](length=payload_len, fill=0)
    for i in range(n):
        wr_i16(payload, i * 8, rect_x[i])
        wr_i16(payload, i * 8 + 2, rect_y[i])
        wr_u16(payload, i * 8 + 4, rect_w[i])
        wr_u16(payload, i * 8 + 6, rect_h[i])
    var payloads = List[List[UInt8]]()
    payloads.append(payload^)
    return conn.send_void_checked(hdr, payloads)


def shape_mask(
    mut conn: XcbConn,
    operation: UInt8,
    destination_kind: UInt8,
    destination_window: Window,
    x_offset: Int16,
    y_offset: Int16,
    source_bitmap: Pixmap,
) raises -> VoidCookie:
    """SHAPE minor 2: `Mask`."""
    var maj = conn.ext_opcode(SHAPE_EXTENSION_NAME)
    var hdr = List[UInt8](length=20, fill=0)
    hdr[0] = maj
    hdr[1] = 2
    hdr[4] = operation
    hdr[5] = destination_kind
    wr_u32(hdr, 8, destination_window)
    wr_i16(hdr, 12, x_offset)
    wr_i16(hdr, 14, y_offset)
    wr_u32(hdr, 16, source_bitmap)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def parse_shape_query_version(buf: List[UInt8]) raises -> ShapeQueryVersionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return ShapeQueryVersionReply(rd_u16(buf, 8), rd_u16(buf, 10))


# --- MIT-SHM ---

def shm_query_version(mut conn: XcbConn) raises -> ReplyCookie:
    """MIT-SHM minor 0: `QueryVersion`."""
    var maj = conn.ext_opcode(SHM_EXTENSION_NAME)
    var hdr = List[UInt8](length=4, fill=0)
    hdr[0] = maj
    return conn.send_reply(hdr, List[List[UInt8]]())


def shm_attach(mut conn: XcbConn, shmseg: Seg, shmid: UInt32, read_only: Bool) raises -> VoidCookie:
    """MIT-SHM minor 1: `Attach` (checked, so `ShmAttach` errors surface via `check`)."""
    var maj = conn.ext_opcode(SHM_EXTENSION_NAME)
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = maj
    hdr[1] = 1
    wr_u32(hdr, 4, shmseg)
    wr_u32(hdr, 8, shmid)
    hdr[12] = UInt8(1) if read_only else UInt8(0)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def shm_detach(mut conn: XcbConn, shmseg: Seg) raises -> VoidCookie:
    """MIT-SHM minor 2: `Detach`."""
    var maj = conn.ext_opcode(SHM_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 2
    wr_u32(hdr, 4, shmseg)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def shm_put_image(
    mut conn: XcbConn,
    drawable: Drawable,
    gc: Gcontext,
    total_width: UInt16,
    total_height: UInt16,
    src_x: UInt16,
    src_y: UInt16,
    src_width: UInt16,
    src_height: UInt16,
    dst_x: Int16,
    dst_y: Int16,
    depth: UInt8,
    format: UInt8,
    send_event: Bool,
    shmseg: Seg,
    offset: UInt32,
) raises -> VoidCookie:
    """MIT-SHM minor 3: `PutImage` (sent unchecked, so async errors arrive on the event queue)."""
    var maj = conn.ext_opcode(SHM_EXTENSION_NAME)
    var hdr = List[UInt8](length=40, fill=0)
    hdr[0] = maj
    hdr[1] = 3
    wr_u32(hdr, 4, drawable)
    wr_u32(hdr, 8, gc)
    wr_u16(hdr, 12, total_width)
    wr_u16(hdr, 14, total_height)
    wr_u16(hdr, 16, src_x)
    wr_u16(hdr, 18, src_y)
    wr_u16(hdr, 20, src_width)
    wr_u16(hdr, 22, src_height)
    wr_i16(hdr, 24, dst_x)
    wr_i16(hdr, 26, dst_y)
    hdr[28] = depth
    hdr[29] = format
    hdr[30] = UInt8(1) if send_event else UInt8(0)
    wr_u32(hdr, 32, shmseg)
    wr_u32(hdr, 36, offset)
    return conn.send_void_unchecked(hdr, List[List[UInt8]]())


def parse_shm_query_version(buf: List[UInt8]) raises -> ShmQueryVersionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return ShmQueryVersionReply(
        rd_u8(buf, 1) != 0,
        rd_u16(buf, 8),
        rd_u16(buf, 10),
        rd_u16(buf, 12),
        rd_u16(buf, 14),
        rd_u8(buf, 16),
    )


# --- RENDER ---

def render_query_pict_formats(mut conn: XcbConn) raises -> ReplyCookie:
    """RENDER minor 1: `QueryPictFormats`."""
    var maj = conn.ext_opcode(RENDER_EXTENSION_NAME)
    var hdr = List[UInt8](length=4, fill=0)
    hdr[0] = maj
    hdr[1] = 1
    return conn.send_reply(hdr, List[List[UInt8]]())


def render_create_picture(
    mut conn: XcbConn, pid: Picture, drawable: Drawable, format: Pictformat
) raises -> VoidCookie:
    """RENDER minor 4: `CreatePicture` (no value list)."""
    var maj = conn.ext_opcode(RENDER_EXTENSION_NAME)
    var hdr = List[UInt8](length=20, fill=0)
    hdr[0] = maj
    hdr[1] = 4
    wr_u32(hdr, 4, pid)
    wr_u32(hdr, 8, drawable)
    wr_u32(hdr, 12, format)
    wr_u32(hdr, 16, 0)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def render_free_picture(mut conn: XcbConn, picture: Picture) raises -> VoidCookie:
    """RENDER minor 7: `FreePicture`."""
    var maj = conn.ext_opcode(RENDER_EXTENSION_NAME)
    var hdr = List[UInt8](length=8, fill=0)
    hdr[0] = maj
    hdr[1] = 7
    wr_u32(hdr, 4, picture)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def render_create_cursor(mut conn: XcbConn, cid: Cursor, source: Picture, x: UInt16, y: UInt16) raises -> VoidCookie:
    """RENDER minor 27: `CreateCursor`."""
    var maj = conn.ext_opcode(RENDER_EXTENSION_NAME)
    var hdr = List[UInt8](length=16, fill=0)
    hdr[0] = maj
    hdr[1] = 27
    wr_u32(hdr, 4, cid)
    wr_u32(hdr, 8, source)
    wr_u16(hdr, 12, x)
    wr_u16(hdr, 14, y)
    return conn.send_void_checked(hdr, List[List[UInt8]]())


def parse_pict_formats(buf: List[UInt8]) raises -> QueryPictFormatsReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var num_formats = Int(rd_u32(buf, 8))
    var pos = 32
    _ = check_capacity(len(buf) - pos, num_formats, 28)
    var formats = List[RenderPictforminfo]()
    for _ in range(num_formats):
        if len(buf) - pos < 28:
            raise Error("X11 wire parse error: insufficient X11 wire data")
        formats.append(
            RenderPictforminfo(
                rd_u32(buf, pos),
                rd_u8(buf, pos + 4),
                rd_u8(buf, pos + 5),
                RenderDirectformat(
                    rd_u16(buf, pos + 8),
                    rd_u16(buf, pos + 10),
                    rd_u16(buf, pos + 12),
                    rd_u16(buf, pos + 14),
                    rd_u16(buf, pos + 16),
                    rd_u16(buf, pos + 18),
                    rd_u16(buf, pos + 20),
                    rd_u16(buf, pos + 22),
                ),
                rd_u32(buf, pos + 24),
            )
        )
        pos += 28
    return QueryPictFormatsReply(formats^)


# --- DRI3 ---

def dri3_query_version(mut conn: XcbConn, major_version: UInt32, minor_version: UInt32) raises -> ReplyCookie:
    """DRI3 minor 0: `QueryVersion`."""
    var maj = conn.ext_opcode(DRI3_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 0
    wr_u32(hdr, 4, major_version)
    wr_u32(hdr, 8, minor_version)
    return conn.send_reply(hdr, List[List[UInt8]]())


def dri3_open(mut conn: XcbConn, drawable: Drawable, provider: UInt32) raises -> ReplyCookie:
    """DRI3 minor 1: `Open`. Read with `reply_fds` (the reply carries one fd per `nfd`)."""
    var maj = conn.ext_opcode(DRI3_EXTENSION_NAME)
    var hdr = List[UInt8](length=12, fill=0)
    hdr[0] = maj
    hdr[1] = 1
    wr_u32(hdr, 4, drawable)
    wr_u32(hdr, 8, provider)
    return conn.send_reply_fds(hdr, List[List[UInt8]]())


def parse_dri3_query_version(buf: List[UInt8]) raises -> Dri3QueryVersionReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return Dri3QueryVersionReply(rd_u32(buf, 8), rd_u32(buf, 12))


def parse_dri3_open(buf: List[UInt8], fds: List[Int32]) raises -> Dri3OpenReply:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var nfd = rd_u8(buf, 1)
    if len(fds) == 0:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return Dri3OpenReply(nfd, fds[0])
