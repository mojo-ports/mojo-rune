# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/conn.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""X11 connection over libxcb: connect (or borrow a raw connection), setup, id allocation, flush,
extension cache, requests and cookies, reply and event reads.

Deviations from Rust:
- No Drop. The owning connection is closed with the explicit `close()`; a borrowed connection
  never closes the xcb connection. Unawaited cookies are not discarded automatically: call
  `discard(conn)` on them (Rust Drop did this). Mojo 1.3 has no destructor-based cleanup here.
- Requests take `mut conn: XcbConn` (free functions in xproto/ and extensions/) because
  `ext_opcode` may send a `QueryExtension` and update the cache.
- `connect` returns `Tuple[XcbConn, Int]` (connection, default screen); errors are `raise`s.
- `dpy_name` is `has_name` + `name` (Rust `Option<&str>`).
- Cookies hold the 64-bit sequence number and are read with `reply(conn)` / `check(conn)`.
  `ReplyCookie` returns the raw reply bytes; the caller parses them with the `parse_*` functions.
- Replies and events are read from malloc'd libxcb buffers; the bytes are copied out and the
  buffer is freed (`XcbMallocBuf` is not needed)."""

from std.collections import Optional
from std.ffi import external_call
from std.memory import Pointer

from rune_x11.errors import (
    CONNECT_INVALID_SCREEN, CONNECT_LIBXCB_NOT_FOUND, X11Error, connect_failed, connection_closed,
    error_kind_from_wire, parse_error, setup_parse_failed, x11_error_text,
)
from rune_x11.events import Event, parse_xcb_event
from rune_x11.ext_cache import ExtensionCache, ExtensionInformation, ExtensionSet
from rune_x11.ffi import (
    XCB_REQUEST_CHECKED, XCB_REQUEST_REPLY_FDS, XcbLib, open_libxcb, send_slices,
)
from rune_x11.xproto.replies import QueryExtensionReply, parse_query_extension
from rune_x11.setup import Setup
from rune_x11.wire import rd_u16, rd_u32


def read_raw_bytes(addr: Int, n: Int) -> List[UInt8]:
    """Copies `n` bytes starting at address `addr` (libxcb-owned memory)."""
    var out = List[UInt8](capacity=n)
    for i in range(n):
        var p = Pointer[UInt8, MutAnyOrigin](unsafe_from_address=addr + i)
        out.append(p[])
    return out^


def _free_ptr(addr: Int):
    if addr != 0:
        external_call["free", NoneType](addr)


def _decode_generic_error(err: List[UInt8], exts: ExtensionSet) raises -> X11Error:
    """Decodes the 36-byte `xcb_generic_error_t` (Rust `decode_generic_error`)."""
    var shm_base = Optional[UInt8]()
    if exts.shm:
        shm_base = Optional[UInt8](exts.shm.value().first_error)
    var error_code = err[1]
    return X11Error(
        error_kind_from_wire(error_code, shm_base),
        error_code,
        rd_u16(err, 2),
        rd_u32(err, 4),
        rd_u16(err, 8),
        err[10],
    )


struct VoidCookie(Copyable, Movable):
    """Cookie for a void X11 request (no reply body)."""

    var seq: UInt64
    var checked: Bool

    def __init__(out self, seq: UInt64, checked: Bool):
        self.seq = seq
        self.checked = checked

    def sequence_number(self) -> UInt64:
        return self.seq

    def check(self, imm conn: XcbConn) raises:
        """Synchronously checks for a server error for this request (raises it)."""
        var raw = conn.lib.request_check(conn.ptr, UInt32(self.seq & 0xFFFF_FFFF))
        if raw == 0:
            if conn.lib.has_error(conn.ptr) != 0:
                raise connection_closed()
            return
        var err = read_raw_bytes(raw, 36)
        _free_ptr(raw)
        raise Error(x11_error_text(_decode_generic_error(err, conn.exts.snapshot())))

    def ignore_error(self, imm conn: XcbConn):
        """Explicitly ignores any error from this request and releases libxcb's pending slot."""
        if self.checked:
            conn.lib.discard_reply64(conn.ptr, self.seq)


struct ReplyCookie(Copyable, Movable):
    """Cookie for an X11 request that returns a reply (raw bytes; parse with the `parse_*` function)."""

    var seq: UInt64
    var fds: Bool

    def __init__(out self, seq: UInt64, fds: Bool):
        self.seq = seq
        self.fds = fds

    def reply(self, imm conn: XcbConn) raises -> List[UInt8]:
        """Blocks until the reply arrives and returns its bytes."""
        var r = conn.wait_reply_raw(self.seq)
        _free_ptr(r[0])
        return r[1].copy()

    def reply_fds(self, imm conn: XcbConn) raises -> Tuple[List[UInt8], List[Int32]]:
        """Blocks until the reply arrives; returns its bytes and the file descriptors it carries
        (ownership of each fd passes to the caller)."""
        var r = conn.wait_reply_raw(self.seq)
        var buf = r[1].copy()
        var reply_ptr = r[0]
        var nfd = Int(buf[1]) if len(buf) > 1 else 0
        var fds = List[Int32]()
        if nfd > 0:
            var fds_ptr = conn.lib.get_reply_fds(conn.ptr, reply_ptr, len(buf))
            if fds_ptr == 0:
                _free_ptr(reply_ptr)
                raise Error("X11 reply FD passing failed")
            for i in range(nfd):
                var fd = Pointer[Int32, MutAnyOrigin](unsafe_from_address=fds_ptr + 4 * i)[]
                if fd < 0:
                    _free_ptr(reply_ptr)
                    raise Error("X11 reply FD passing failed")
                fds.append(fd)
        _free_ptr(reply_ptr)
        return (buf^, fds^)

    def discard(self, imm conn: XcbConn):
        """Discards the reply without waiting (Rust `discard_reply_and_noop`)."""
        conn.lib.discard_reply64(conn.ptr, self.seq)


struct XcbConn(Movable):
    var lib: XcbLib
    var ptr: Int
    var owning: Bool
    var setup: Setup
    var max_req_bytes: Int
    var exts: ExtensionCache

    def __init__(
        out self,
        var lib: XcbLib,
        ptr: Int,
        owning: Bool,
        var setup: Setup,
        max_req_bytes: Int,
    ):
        self.lib = lib^
        self.ptr = ptr
        self.owning = owning
        self.setup = setup^
        self.max_req_bytes = max_req_bytes
        self.exts = ExtensionCache()

    @staticmethod
    def connect(has_name: Bool, name: String) raises -> Tuple[XcbConn, Int]:
        """Connects to `name` (or `$DISPLAY` when `has_name` is False). Returns (conn, screen)."""
        var maybe = open_libxcb()
        if not maybe:
            raise Error(CONNECT_LIBXCB_NOT_FOUND)
        var lib = maybe.take()
        var screen_mem = List[Int32](length=1, fill=0)
        var c_name: Int = 0
        var name_buf = List[UInt8]()
        if has_name:
            for b in name.as_bytes():
                if b == 0:
                    raise Error("invalid X11 display name")
                name_buf.append(b)
            name_buf.append(0)
            c_name = Int(name_buf.unsafe_ptr())
        var raw = lib.connect(c_name, Int(screen_mem.unsafe_ptr()))
        var screen = Int(screen_mem[0])
        if raw == 0:
            raise connect_failed(-1)
        var err = lib.has_error(raw)
        if err != 0:
            lib.disconnect(raw)
            raise connect_failed(err)
        var conn = XcbConn._from_live(lib^, raw, True)
        if screen < 0 or screen >= len(conn.setup.roots):
            raise Error(CONNECT_INVALID_SCREEN)
        return (conn^, screen)

    @staticmethod
    def borrow_raw(raw: Int) raises -> XcbConn:
        """Wraps a live `xcb_connection_t*` owned by someone else (no close)."""
        var maybe = open_libxcb()
        if not maybe:
            raise Error(CONNECT_LIBXCB_NOT_FOUND)
        var lib = maybe.take()
        if raw == 0:
            raise connect_failed(-1)
        var err = lib.has_error(raw)
        if err != 0:
            raise connect_failed(err)
        return XcbConn._from_live(lib^, raw, False)

    @staticmethod
    def _from_live(var lib: XcbLib, raw: Int, owning: Bool) raises -> XcbConn:
        var setup_ptr = lib.get_setup(raw)
        if setup_ptr == 0:
            if owning:
                lib.disconnect(raw)
            raise setup_parse_failed("insufficient X11 wire data")
        var hdr = read_raw_bytes(setup_ptr, 8)
        var extra_words = Int(rd_u16(hdr, 6))
        var total = 8 + extra_words * 4
        var setup_bytes = read_raw_bytes(setup_ptr, total)
        var setup: Setup
        try:
            setup = Setup.parse(setup_bytes)
        except e:
            if owning:
                lib.disconnect(raw)
            raise e^
        var max_words = Int(lib.get_maximum_request_length(raw))
        var max_req = max_words * 4 if max_words > 0 else Int(setup.maximum_request_length) * 4
        return XcbConn(lib^, raw, owning, setup^, max_req)

    def get_raw_xcb_connection(self) -> Int:
        return self.ptr

    def maximum_request_bytes(self) -> Int:
        return self.max_req_bytes

    def generate_id(self) raises -> UInt32:
        """Allocates a fresh X11 resource ID (XID)."""
        var id = self.lib.generate_id(self.ptr)
        if id == 0xFFFF_FFFF:
            if self.lib.has_error(self.ptr) != 0:
                raise connection_closed()
            raise Error("X11 XIDs exhausted")
        return id

    def flush(self) raises:
        var ok = self.lib.flush(self.ptr)
        if ok <= 0:
            raise connection_closed()

    def close(mut self):
        """Explicit close of an owned connection (no-op when borrowed)."""
        if self.owning and self.ptr != 0:
            self.lib.disconnect(self.ptr)
            self.ptr = 0

    # --- extension cache ---

    def _query_extension(self, name: String) raises -> ReplyCookie:
        """Sends `QueryExtension` (opcode 98) for `name`; parse the reply with `parse_query_extension`."""
        var bytes = name.as_bytes()
        var hdr = List[UInt8](length=8, fill=0)
        hdr[0] = 98
        hdr[4] = UInt8(len(bytes) & 0xFF)
        hdr[5] = UInt8((len(bytes) >> 8) & 0xFF)
        var payloads = List[List[UInt8]]()
        var nb = List[UInt8](capacity=len(bytes))
        for b in bytes:
            nb.append(b)
        payloads.append(nb^)
        return self.send_reply(hdr, payloads)

    def extension_information(mut self, name: String) raises -> Optional[ExtensionInformation]:
        """Queries and caches X11 extension metadata via `QueryExtension`."""
        var hit = self.exts.get(name)
        if hit[0]:
            return hit[1]
        var cookie = self._query_extension(name)
        var reply = parse_query_extension(cookie.reply(self))
        var info = _extension_info_from_reply(reply)
        self.exts.insert(name, info)
        return info

    def prefetch_extensions(mut self, names: List[String]) raises:
        """Pipelined `QueryExtension` prefetch for every uncached entry in `names`. Sends all
        uncached requests and flushes before awaiting any reply."""
        if len(names) == 0:
            return
        var pending = List[String]()
        for i in range(len(names)):
            var n = names[i]
            var seen = False
            for p in pending:
                if p == n:
                    seen = True
            if not seen and not self.exts.get(n)[0]:
                pending.append(n)
        if len(pending) == 0:
            return
        var cookies = List[ReplyCookie]()
        for i in range(len(pending)):
            cookies.append(self._query_extension(pending[i]))
        self.flush()
        var resolved_names = List[String]()
        var resolved_infos = List[Optional[ExtensionInformation]]()
        var has_err = False
        var first_msg = String("")
        for i in range(len(cookies)):
            try:
                var reply = parse_query_extension(cookies[i].reply(self))
                resolved_names.append(pending[i])
                resolved_infos.append(_extension_info_from_reply(reply))
            except e:
                if not has_err:
                    has_err = True
                    first_msg = String(e)
        self.exts.insert_batch(resolved_names, resolved_infos)
        if has_err:
            raise Error(first_msg)

    def ext_opcode(mut self, name: String) raises -> UInt8:
        var info = self.extension_information(name)
        if not info:
            raise Error("unsupported X11 extension")
        return info.value().major_opcode

    def extension_snapshot(self) -> ExtensionSet:
        return self.exts.snapshot()

    # --- requests ---

    def send_void_checked(self, hdr: List[UInt8], payloads: List[List[UInt8]]) raises -> VoidCookie:
        var seq = send_slices(self.lib, self.ptr, self.max_req_bytes, XCB_REQUEST_CHECKED, True, hdr, payloads)
        return VoidCookie(seq, True)

    def send_void_unchecked(self, hdr: List[UInt8], payloads: List[List[UInt8]]) raises -> VoidCookie:
        var seq = send_slices(self.lib, self.ptr, self.max_req_bytes, 0, True, hdr, payloads)
        return VoidCookie(seq, False)

    def send_reply(self, hdr: List[UInt8], payloads: List[List[UInt8]]) raises -> ReplyCookie:
        var seq = send_slices(self.lib, self.ptr, self.max_req_bytes, XCB_REQUEST_CHECKED, False, hdr, payloads)
        return ReplyCookie(seq, False)

    def send_reply_fds(self, hdr: List[UInt8], payloads: List[List[UInt8]]) raises -> ReplyCookie:
        var seq = send_slices(
            self.lib,
            self.ptr,
            self.max_req_bytes,
            XCB_REQUEST_CHECKED | XCB_REQUEST_REPLY_FDS,
            False,
            hdr,
            payloads,
        )
        return ReplyCookie(seq, True)

    def wait_reply_raw(self, seq: UInt64) raises -> Tuple[Int, List[UInt8]]:
        """Waits for the reply to `seq`. Returns (malloc'd reply pointer, reply bytes). The caller
        frees the pointer (`_free_ptr`) after reading any fds."""
        var err_slot = List[Int](length=1, fill=0)
        var raw_reply = self.lib.wait_for_reply64(self.ptr, seq, Int(err_slot.unsafe_ptr()))
        var raw_err = err_slot[0]
        if raw_err != 0:
            var err_bytes = read_raw_bytes(raw_err, 36)
            _free_ptr(raw_err)
            _free_ptr(raw_reply)
            raise Error(x11_error_text(_decode_generic_error(err_bytes, self.exts.snapshot())))
        if raw_reply == 0:
            raise connection_closed()
        var hdr = read_raw_bytes(raw_reply, 8)
        var extra = Int(rd_u32(hdr, 4))
        var total = extra * 4 + 32
        var bytes = read_raw_bytes(raw_reply, total)
        return (raw_reply, bytes^)

    # --- events ---

    def _event_len(self, raw: Int) -> Int:
        var hdr = read_raw_bytes(raw, 8)
        var rt = hdr[0] & 0x7F
        if rt == 0:
            return 32
        if rt == 35:
            return Int(rd_u32(hdr, 4)) * 4 + 36
        return 32

    def poll_for_event(mut self) raises -> Optional[Event]:
        """Non-blocking: the next event already queued in libxcb or readable on the socket."""
        var raw = self.lib.poll_for_event(self.ptr)
        if raw == 0:
            if self.lib.has_error(self.ptr) != 0:
                raise connection_closed()
            return None
        var buf = read_raw_bytes(raw, self._event_len(raw))
        _free_ptr(raw)
        var exts = self.exts.snapshot()
        return Optional[Event](parse_xcb_event(buf, exts))

    def wait_for_event(mut self) raises -> Event:
        """Blocks until the next X11 event arrives on the connection."""
        var raw = self.lib.wait_for_event(self.ptr)
        if raw == 0:
            raise connection_closed()
        var buf = read_raw_bytes(raw, self._event_len(raw))
        _free_ptr(raw)
        var exts = self.exts.snapshot()
        return parse_xcb_event(buf, exts)


def _extension_info_from_reply(reply: QueryExtensionReply) -> Optional[ExtensionInformation]:
    if reply.present:
        return Optional[ExtensionInformation](
            ExtensionInformation(reply.major_opcode, reply.first_event, reply.first_error)
        )
    return None
