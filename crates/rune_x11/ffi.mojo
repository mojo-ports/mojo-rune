# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`dlopen("libxcb.so.1")` transport: the libxcb entry points the connection uses.

Deviations from Rust:
- Rust `XcbLib` holds resolved function pointers; here `XcbLib` owns an `OwnedDLHandle` and each
  method calls `handle.call["xcb_...", Ret](...)`. The all-symbols-present check is `has_all`.
- Pointers are `Int` addresses (0 = NULL). `xcb_connection_t*` is an `Int`.
- `OnceLock` caching is not ported: `open_libxcb()` is called once by the connection.
- Rust `XcbMallocBuf` (free-on-drop) is not ported: callers free with `free_buf` explicitly.
- Only the calls the connect path uses are wrapped here (connect, disconnect, has_error, fd,
  get_setup, generate_id, max request length, flush). The request, reply and event calls are
  pending with the rest of the x11 port.
- On macOS libxcb is not expected; `open_libxcb()` returns None there (the same as Rust
  `cfg` for apple targets it would not compile at all)."""

from std.collections import Optional
from std.ffi import OwnedDLHandle, external_call
from std.sys import CompilationTarget

comptime XCB_REQUEST_CHECKED: Int32 = 1 << 0
comptime XCB_REQUEST_RAW: Int32 = 1 << 1
comptime XCB_REQUEST_DISCARD_REPLY: Int32 = 1 << 2
comptime XCB_REQUEST_REPLY_FDS: Int32 = 1 << 3


def libxcb_sonames() -> List[String]:
    return ["libxcb.so.1", "libxcb.so"]


def _required() -> List[String]:
    return [
        "xcb_connect", "xcb_disconnect", "xcb_connection_has_error", "xcb_get_file_descriptor",
        "xcb_get_setup", "xcb_generate_id", "xcb_get_maximum_request_length", "xcb_flush",
        "xcb_send_request64", "xcb_wait_for_reply64", "xcb_get_reply_fds", "xcb_request_check",
        "xcb_discard_reply64", "xcb_poll_for_event", "xcb_wait_for_event",
    ]


struct XcbLib(Movable):
    var lib: OwnedDLHandle

    def __init__(out self, var lib: OwnedDLHandle):
        self.lib = lib^

    def connect(self, name: Int, screen_out: Int) -> Int:
        return self.lib.call["xcb_connect", Int](name, screen_out)

    def disconnect(self, conn: Int):
        self.lib.call["xcb_disconnect", NoneType](conn)

    def has_error(self, conn: Int) -> Int32:
        return self.lib.call["xcb_connection_has_error", Int32](conn)

    def get_file_descriptor(self, conn: Int) -> Int32:
        return self.lib.call["xcb_get_file_descriptor", Int32](conn)

    def get_setup(self, conn: Int) -> Int:
        return self.lib.call["xcb_get_setup", Int](conn)

    def generate_id(self, conn: Int) -> UInt32:
        return self.lib.call["xcb_generate_id", UInt32](conn)

    def get_maximum_request_length(self, conn: Int) -> UInt32:
        return self.lib.call["xcb_get_maximum_request_length", UInt32](conn)

    def flush(self, conn: Int) -> Int32:
        return self.lib.call["xcb_flush", Int32](conn)

    def send_request64(self, conn: Int, flags: Int32, iov: Int, req: Int) -> UInt64:
        return self.lib.call["xcb_send_request64", UInt64](conn, flags, iov, req)

    def wait_for_reply64(self, conn: Int, seq: UInt64, err_out: Int) -> Int:
        return self.lib.call["xcb_wait_for_reply64", Int](conn, seq, err_out)

    def get_reply_fds(self, conn: Int, reply: Int, nfd: Int) -> Int:
        return self.lib.call["xcb_get_reply_fds", Int](conn, reply, nfd)

    def request_check(self, conn: Int, seq: UInt32) -> Int:
        return self.lib.call["xcb_request_check", Int](conn, seq)

    def discard_reply64(self, conn: Int, seq: UInt64):
        self.lib.call["xcb_discard_reply64", NoneType](conn, seq)

    def poll_for_event(self, conn: Int) -> Int:
        return self.lib.call["xcb_poll_for_event", Int](conn)

    def wait_for_event(self, conn: Int) -> Int:
        return self.lib.call["xcb_wait_for_event", Int](conn)


def open_libxcb() -> Optional[XcbLib]:
    """Loads libxcb.so.1 (or libxcb.so) and checks every required symbol, or returns None."""
    comptime if CompilationTarget.is_macos():
        return None
    var names = libxcb_sonames()
    var required = _required()
    for i in range(len(names)):
        try:
            var h = OwnedDLHandle(names[i])
            var ok = True
            for j in range(len(required)):
                if not h.check_symbol(required[j]):
                    ok = False
                    break
            if ok:
                return Optional[XcbLib](XcbLib(h^))
        except:
            pass
    return None


# --- Request transport (xcb_send_request64 with an iovec array) ---

comptime IOV_SCRATCH_SLOTS = 2
comptime IOV_ARRAY_LEN = IOV_SCRATCH_SLOTS + 2 + 3 * 2
comptime STANDARD_MAX_REQUEST_BYTES = 65535 * 4


def checked_request_wire_len(header_len: Int, payloads: List[List[UInt8]], max_req_bytes: Int) raises -> Int:
    """Rust `checked_request_wire_len`: padded length (+4 for BIG-REQUESTS) must fit `max_req_bytes`."""
    var total = header_len
    for i in range(len(payloads)):
        var n = len(payloads[i])
        var rem = n & 3
        var pad = 0 if rem == 0 else 4 - rem
        total += n + pad
    var wire_len = total + 4 if total > STANDARD_MAX_REQUEST_BYTES else total
    if wire_len > max_req_bytes:
        raise Error("X11 request exceeds maximum length")
    return wire_len


def send_slices(
    lib: XcbLib,
    conn: Int,
    max_req_bytes: Int,
    flags: Int32,
    is_void: Bool,
    header: List[UInt8],
    payloads: List[List[UInt8]],
) raises -> UInt64:
    """Sends one request (Rust `send_slices`). `iov` words: base, len per entry; entries 0..1 are the
    libxcb scratch slots, entry 2 is the mutable 4-byte header word, then header tail and payloads
    with 4-byte tail padding. The header is copied so libxcb never writes into caller memory."""
    _ = checked_request_wire_len(len(header), payloads, max_req_bytes)
    var hdr_word = List[UInt32](length=1, fill=0)
    hdr_word[0] = rd_u32_le(header, 0)
    var iov = List[Int](length=2 * IOV_ARRAY_LEN, fill=0)
    var idx = IOV_SCRATCH_SLOTS
    iov[2 * idx] = Int(hdr_word.unsafe_ptr())
    iov[2 * idx + 1] = 4
    idx += 1
    if len(header) > 4:
        iov[2 * idx] = Int(header.unsafe_ptr()) + 4
        iov[2 * idx + 1] = len(header) - 4
        idx += 1
    var pad = List[UInt8](length=4, fill=0)
    var pad_addr = Int(pad.unsafe_ptr())
    for i in range(len(payloads)):
        var n = len(payloads[i])
        if n > 0:
            iov[2 * idx] = Int(payloads[i].unsafe_ptr())
            iov[2 * idx + 1] = n
            idx += 1
            var rem = n & 3
            if rem != 0:
                iov[2 * idx] = pad_addr
                iov[2 * idx + 1] = 4 - rem
                idx += 1
    # Request record: count (usize), ext (NULL), opcode (u8), isvoid (u8), padded to 24 bytes.
    var req = List[Int](length=3, fill=0)
    req[0] = idx - IOV_SCRATCH_SLOTS
    req[1] = 0
    req[2] = Int(header[0]) | (Int(1) << 8 if is_void else 0)
    var vec = Int(iov.unsafe_ptr()) + 2 * IOV_SCRATCH_SLOTS * 8
    var seq = lib.send_request64(conn, flags, vec, Int(req.unsafe_ptr()))
    # Keep the header word, iovec array, padding and payload buffers alive across the call.
    _ = req[0]
    _ = hdr_word[0]
    _ = iov[0]
    _ = pad[0]
    _ = len(payloads)
    if seq == 0 or lib.has_error(conn) != 0:
        raise Error("X11 connection closed")
    return seq


def rd_u32_le(buf: List[UInt8], off: Int) -> UInt32:
    var v: UInt32 = 0
    for i in range(4):
        v |= UInt32(buf[off + i]) << UInt32(8 * i)
    return v
