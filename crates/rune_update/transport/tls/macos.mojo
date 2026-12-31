# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/transport/tls/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS `Security.framework` TLS 1.2+ stream wrapper (Secure Transport + `SecTrust`).

Calls Apple's Security and CoreFoundation C APIs directly. Enforces TLS 1.2+, sends SNI for DNS
hostnames only (not IP literals, RFC 6066), and breaks on server authentication
(`kSSLSessionOptionBreakOnServerAuth`) to evaluate the peer's `SecTrustRef` via
`SecTrustEvaluateWithError` with an explicit `SecPolicyCreateSSL(true, host)`, so DNS names and IP
SANs are verified strictly against the system trust store.

Deviations from Rust:
- Symbols are resolved with `dlsym` after `dlopen` of the two frameworks and called through typed C
  function pointers (`as_fn`); the read/write callbacks are Mojo `abi("C")` functions.
- No `catch_unwind` / `resume_unwind`: Mojo has no unwinding, so the `panic` slot of `Connection`
  and `resume_if_panicked` are omitted. Callback errors are `IoError` values, as in Rust.
- `Connection` holds the concrete `rune_http` `Conn` (not `Box<dyn IoStream>`); `Conn` has no
  flush, so the post-write flush is a no-op (a TCP stream's `flush` is also a no-op in Rust).
- `translate_err` has fewer inputs: `IoErrorKind` lacks ConnectionReset/NotConnected, so only
  WouldBlock maps to `errSSLWouldBlock` and every other kind to `errSecIO`.
- `NativeStream` read/write raise `IoError`; whether the failure is TLS-marked (Rust
  `io::Error::other(TlsError)`) is exposed as `last_error_tls`.
- Rust `Send` impls and `Drop` field ordering are replaced by `__deinit__` (SSLClose, release the
  context, then free the callback state)."""

from std.ffi import external_call
from std.memory.alloc import unsafe_alloc

from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_io import ByteStream
from rune_http.http_stream import Conn, write_all_retry
from rune_objc.runtime.mod import as_fn, cstr, fn_addr, sym
from rune_update.transport.tls.mod import (
    TlsIoError,
    bare_tls_host,
    is_ip_literal,
    map_stream_io_err,
    tls_error,
    unauthenticated_eof_error,
)

comptime MAX_AUTH_BREAKS = 4

comptime OSStatus = Int32
comptime kCFStringEncodingUTF8 = UInt32(0x08000100)
comptime errSecSuccess = Int32(0)
comptime errSecIO = Int32(-36)
comptime errSecParam = Int32(-50)
comptime errSecBadReq = Int32(-909)
comptime errSSLWouldBlock = Int32(-9803)
comptime errSSLClosedGraceful = Int32(-9805)
comptime errSSLClosedAbort = Int32(-9806)
comptime errSSLClosedNoNotify = Int32(-9816)
comptime errSSLPeerAuthCompleted = Int32(-9841)
comptime kSSLClientSide = Int32(1)
comptime kSSLStreamType = Int32(0)
comptime kTLSProtocol12 = Int32(8)
comptime kSSLSessionOptionBreakOnServerAuth = Int32(0)
comptime kSSLIdle = Int32(0)

comptime _SECURITY = "/System/Library/Frameworks/Security.framework/Security"
comptime _CF = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"

comptime F_I_V = def(Int) thin abi("C") -> None
comptime F_II_I32 = def(Int, Int) thin abi("C") -> Int32


def _load_frameworks():
    """`dlopen` Security and CoreFoundation (idempotent; only bumps the image refcount)."""
    var a = cstr(_SECURITY)
    _ = external_call["dlopen", Int](a.unsafe_ptr(), Int32(2))
    var b = cstr(_CF)
    _ = external_call["dlopen", Int](b.unsafe_ptr(), Int32(2))
    _ = len(a)
    _ = len(b)


def _peek_int(addr: Int) -> Int:
    return Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _poke_int(addr: Int, v: Int):
    Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[] = v


def cf_release(p: Int):
    as_fn[F_I_V](sym("CFRelease"))(p)


struct CfRef(Movable):
    """Owned +1 CoreFoundation / Security object released via CFRelease on drop (0 = none)."""

    var ptr: Int

    def __init__(out self, ptr: Int):
        self.ptr = ptr

    def __deinit__(deinit self):
        if self.ptr != 0:
            cf_release(self.ptr)


def cf_string_from_str(text: String) -> Int:
    """A +1 CFString for `text` (0 on failure)."""
    var bytes = text.as_bytes()
    var f = as_fn[def(Int, Int, Int, UInt32, UInt8) thin abi("C") -> Int](sym("CFStringCreateWithBytes"))
    var p = Int(bytes.unsafe_ptr()) if len(bytes) > 0 else 0
    var r = f(0, p, len(bytes), kCFStringEncodingUTF8, UInt8(0))
    _ = len(text.as_bytes())
    return r


def cf_string_to_str(cf: Int) -> Optional[String]:
    var length = as_fn[def(Int) thin abi("C") -> Int](sym("CFStringGetLength"))(cf)
    if length <= 0:
        if length == 0:
            return String()
        return None
    var max_size = as_fn[def(Int, UInt32) thin abi("C") -> Int](sym("CFStringGetMaximumSizeForEncoding"))(
        length, kCFStringEncodingUTF8
    )
    if max_size < 0:
        return None
    var buf_len = max_size + 1
    var buf = List[UInt8](length=buf_len, fill=0)
    var ok = as_fn[def(Int, Int, Int, UInt32) thin abi("C") -> UInt8](sym("CFStringGetCString"))(
        cf, Int(buf.unsafe_ptr()), buf_len, kCFStringEncodingUTF8
    )
    if ok == 0:
        return None
    var n = 0
    while n < buf_len and buf[n] != 0:
        n += 1
    return String(unsafe_from_utf8=Span(buf)[0:n])


def format_owned_cf_message(raw: Int, code: OSStatus) -> Optional[String]:
    if raw == 0:
        return None
    var owner = CfRef(raw)
    var msg = cf_string_to_str(raw)
    _ = owner.ptr
    if not msg:
        return None
    if msg.value().byte_length() == 0:
        return None
    return String(msg.value(), " (OSStatus ", code, ")")


def format_os_status(status: OSStatus) -> String:
    var raw = as_fn[def(Int32, Int) thin abi("C") -> Int](sym("SecCopyErrorMessageString"))(status, 0)
    var m = format_owned_cf_message(raw, status)
    if m:
        return m.value()
    return String("OSStatus ", status)


def format_cf_error(err: Int) -> String:
    var code = Int32(as_fn[def(Int) thin abi("C") -> Int](sym("CFErrorGetCode"))(err))
    var desc = as_fn[def(Int) thin abi("C") -> Int](sym("CFErrorCopyDescription"))(err)
    var m = format_owned_cf_message(desc, code)
    if m:
        return m.value()
    return format_os_status(code)


struct Connection(Movable):
    """Callback state registered with SSLSetConnection (heap allocated so moving `NativeStream`
    keeps the pointer valid). Captures the last underlying `IoError` (such as a timeout) because
    Secure Transport collapses transport failures to errSecIO."""

    var sock: Conn
    var has_err: Bool
    var err: IoError

    def __init__(out self, var sock: Conn):
        self.sock = sock^
        self.has_err = False
        self.err = IoError(IoErrorKind.Other, String())


def translate_err(kind: IoErrorKind) -> OSStatus:
    """Maps an io error kind to the OSStatus Secure Transport expects. Never synthesizes
    errSSLClosedGraceful, which is reserved for peer-authenticated close_notify alerts."""
    if kind == IoErrorKind.WouldBlock:
        return errSSLWouldBlock
    return errSecIO


def _record_io_err(mut conn: Connection, var err: IoError) -> OSStatus:
    var code = translate_err(err.kind)
    conn.has_err = True
    conn.err = err^
    return code


def _read_all_cb(mut conn: Connection, dst: Int, n: Int) -> Tuple[OSStatus, Int]:
    var total = 0
    var tmp = List[UInt8]()
    while total < n:
        var got: Int
        try:
            got = conn.sock.read(tmp, n - total)
        except e:
            if e.kind == IoErrorKind.Interrupted:
                continue
            return (_record_io_err(conn, e^), total)
        if got == 0:
            return (errSSLClosedNoNotify, total)
        if got > n - total:
            return (errSecIO, total)
        var p = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=dst + total)
        for i in range(got):
            p[unsafe_offset=i] = tmp[i]
        total += got
    return (errSecSuccess, total)


def _write_all_cb(mut conn: Connection, src: Int, n: Int) -> Tuple[OSStatus, Int]:
    var total = 0
    var p = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=src)
    while total < n:
        var chunk = List[UInt8](length=n - total, fill=0)
        for i in range(n - total):
            chunk[i] = p[unsafe_offset=total + i]
        var wrote: Int
        try:
            wrote = conn.sock.write(Span(chunk))
        except e:
            if e.kind == IoErrorKind.Interrupted:
                continue
            return (_record_io_err(conn, e^), total)
        if wrote == 0:
            return (errSSLClosedNoNotify, total)
        if wrote > n - total:
            return (errSecIO, total)
        total += wrote
    return (errSecSuccess, total)


def read_func(connection: Int, data: Int, data_length: Int) abi("C") -> Int32:
    """SSLReadFunc: short reads loop until filled (Secure Transport requests exact record
    lengths), Interrupted retries, EOF is errSSLClosedNoNotify, other errors are recorded."""
    if connection == 0 or data_length == 0:
        return errSecParam
    var requested = _peek_int(data_length)
    if requested == 0:
        return errSecSuccess
    if data == 0:
        _poke_int(data_length, 0)
        return errSecParam
    var conn = Pointer[Connection, MutUntrackedOrigin](unsafe_from_address=connection)
    var r = _read_all_cb(conn[], data, requested)
    _poke_int(data_length, r[1])
    return r[0]


def write_func(connection: Int, data: Int, data_length: Int) abi("C") -> Int32:
    """SSLWriteFunc: writes every byte (no-op flush)."""
    if connection == 0 or data_length == 0:
        return errSecParam
    var requested = _peek_int(data_length)
    if requested == 0:
        return errSecSuccess
    if data == 0:
        _poke_int(data_length, 0)
        return errSecParam
    var conn = Pointer[Connection, MutUntrackedOrigin](unsafe_from_address=connection)
    var r = _write_all_cb(conn[], data, requested)
    _poke_int(data_length, r[1])
    return r[0]


def _ok_or_status(status: OSStatus) raises String:
    if status != errSecSuccess:
        raise format_os_status(status)


def _check_status(status: OSStatus, call: String) raises HttpError:
    if status != errSecSuccess:
        raise tls_error(String("TLS handshake failed (", call, "): ", format_os_status(status)))


def verify_peer_trust(ctx: Int, host: String) raises String:
    """Evaluates the peer's chain via SecTrustEvaluateWithError with a server SSL policy bound to
    `host`, failing closed if absent."""
    var state_buf = List[Int32](length=2, fill=0)
    var st = as_fn[F_II_I32](sym("SSLGetSessionState"))(ctx, Int(state_buf.unsafe_ptr()))
    _ok_or_status(st)
    if state_buf[0] == kSSLIdle:
        raise format_os_status(errSecBadReq)

    var out = List[Int](length=1, fill=0)
    var cs = as_fn[F_II_I32](sym("SSLCopyPeerTrust"))(ctx, Int(out.unsafe_ptr()))
    _ok_or_status(cs)
    var trust = CfRef(out[0])
    if trust.ptr == 0:
        raise "TLS server did not present a peer certificate"

    var cf_host = CfRef(cf_string_from_str(host))
    if cf_host.ptr == 0:
        raise "failed to encode TLS hostname as CFString"
    var policy = CfRef(as_fn[def(UInt8, Int) thin abi("C") -> Int](sym("SecPolicyCreateSSL"))(UInt8(1), cf_host.ptr))
    if policy.ptr == 0:
        raise "SecPolicyCreateSSL returned null"
    var ps = as_fn[F_II_I32](sym("SecTrustSetPolicies"))(trust.ptr, policy.ptr)
    _ok_or_status(ps)

    var err_slot = List[Int](length=1, fill=0)
    var trusted = as_fn[def(Int, Int) thin abi("C") -> UInt8](sym("SecTrustEvaluateWithError"))(
        trust.ptr, Int(err_slot.unsafe_ptr())
    )
    var cf_err = CfRef(err_slot[0])
    if trusted != 0:
        return
    if cf_err.ptr != 0:
        raise format_cf_error(cf_err.ptr)
    raise "certificate trust evaluation failed"


def _check_auth_break(ctx: Int, host: String, mut auth_breaks: Int) raises String:
    auth_breaks += 1
    if auth_breaks > MAX_AUTH_BREAKS:
        raise "too many server authentication rounds"
    verify_peer_trust(ctx, host)


struct NativeStream(ByteStream, Movable):
    var ctx: Int
    var conn: Pointer[Connection, MutUntrackedOrigin]
    var host: String
    var connected: Bool
    var last_error_tls: Bool

    def __init__(out self, ctx: Int, conn: Pointer[Connection, MutUntrackedOrigin], host: String):
        self.ctx = ctx
        self.conn = conn
        self.host = host
        self.connected = False
        self.last_error_tls = False

    def __deinit__(deinit self):
        if self.ctx != 0:
            if self.connected and not self.conn[].has_err:
                # Best-effort close_notify while ctx and conn are live; status ignored.
                _ = as_fn[def(Int) thin abi("C") -> Int32](sym("SSLClose"))(self.ctx)
            cf_release(self.ctx)
        self.conn.unsafe_deinit_pointee()
        self.conn.unsafe_free()

    def _clear_err(mut self):
        self.conn[].has_err = False

    def _take_err(mut self) -> Optional[IoError]:
        if not self.conn[].has_err:
            return None
        self.conn[].has_err = False
        return self.conn[].err.copy()

    def _finish_stream_err(mut self, status: OSStatus, context: String) -> IoError:
        var captured = self._take_err()
        if captured:
            self.last_error_tls = False
            return captured.value().copy()
        var m = map_stream_io_err(IoError(IoErrorKind.Other, format_os_status(status)), context)
        self.last_error_tls = m.tls
        return m.err.copy()

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        while len(out) < max:
            out.append(0)
        if max == 0:
            return 0
        var auth_breaks = 0
        while True:
            self._clear_err()
            # Cap reads to already-buffered decrypted bytes so SSLRead does not block waiting for
            # another record on an idle keep-alive socket.
            var buffered = List[Int](length=1, fill=0)
            var bs = as_fn[F_II_I32](sym("SSLGetBufferedReadSize"))(self.ctx, Int(buffered.unsafe_ptr()))
            var to_read = max
            if bs == errSecSuccess and buffered[0] > 0:
                to_read = min(buffered[0], max)
            var nread_slot = List[Int](length=1, fill=0)
            var buf = List[UInt8](length=to_read, fill=0)
            var status = as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](sym("SSLRead"))(
                self.ctx, Int(buf.unsafe_ptr()), to_read, Int(nread_slot.unsafe_ptr())
            )
            var nread = nread_slot[0]
            if nread > 0:
                for i in range(nread):
                    out[i] = buf[i]
                return nread
            var closed = map_read_close_status(status, self._take_err())
            if closed:
                var c = closed.value().copy()
                if c.ok:
                    return 0
                self.last_error_tls = False
                raise c.err.copy()
            if status == errSSLPeerAuthCompleted:
                try:
                    _check_auth_break(self.ctx, self.host, auth_breaks)
                except msg:
                    var m = map_stream_io_err(IoError(IoErrorKind.Other, msg), "TLS read failed")
                    self.last_error_tls = m.tls
                    raise m.err.copy()
            else:
                raise self._finish_stream_err(status, "TLS read failed")

    def write(mut self, data: Span[mut=False, UInt8, _]) raises IoError -> Int:
        if len(data) == 0:
            return 0
        self._clear_err()
        var slot = List[Int](length=1, fill=0)
        var status = as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](sym("SSLWrite"))(
            self.ctx, Int(data.unsafe_ptr()), len(data), Int(slot.unsafe_ptr())
        )
        # Base success on nwritten: SSLWrite can report a trailing status after a prefix.
        if slot[0] > 0:
            return slot[0]
        raise self._finish_stream_err(status, "TLS write failed")

    def write_all(mut self, data: Span[mut=False, UInt8, _]) raises HttpError:
        var tmp = List[UInt8](length=len(data), fill=0)
        for i in range(len(data)):
            tmp[i] = data[i]
        var off = 0
        while off < len(tmp):
            var n: Int
            try:
                n = self.write(Span(tmp)[off:])
            except e:
                if e.kind == IoErrorKind.Interrupted:
                    continue
                raise HttpError.from_io(e)
            if n == 0:
                raise HttpError.from_io(IoError(IoErrorKind.Other, "failed to write request bytes to stream"))
            off += n


@fieldwise_init
struct CloseResult(Copyable):
    """`Ok(0)` (ok True) or the error to return from a zero-byte read."""

    var ok: Bool
    var err: IoError


def map_read_close_status(status: OSStatus, captured: Optional[IoError]) -> Optional[CloseResult]:
    """Maps Secure Transport close statuses on zero-byte reads (RFC 5246 7.2.1 / RFC 8446 6.1).

    Only an authenticated close_notify (errSSLClosedGraceful with no captured I/O error) is a clean
    EOF. errSSLClosedNoNotify and errSSLClosedAbort return the captured I/O error or
    UnexpectedEof, so unauthenticated closes cannot truncate bodies."""
    if status == errSSLClosedGraceful:
        if captured:
            return CloseResult(False, captured.value().copy())
        return CloseResult(True, IoError(IoErrorKind.Other, String()))
    if status == errSSLClosedAbort or status == errSSLClosedNoNotify:
        if captured:
            return CloseResult(False, captured.value().copy())
        return CloseResult(False, unauthenticated_eof_error(False))
    return None


def _create_stream(host: String, var sock: Conn) raises HttpError -> NativeStream:
    for b in host.as_bytes():
        if b == 0:
            raise tls_error("TLS host contains NUL byte")
    _load_frameworks()
    var ctx_raw = as_fn[def(Int, Int32, Int32) thin abi("C") -> Int](sym("SSLCreateContext"))(
        0, kSSLClientSide, kSSLStreamType
    )
    if ctx_raw == 0:
        raise tls_error("TLS handshake failed: SSLCreateContext returned null")
    var conn_ptr = unsafe_alloc[Connection](1)
    conn_ptr.unsafe_write(Connection(sock^))
    var conn = Pointer[Connection, MutUntrackedOrigin](unsafe_from_address=Int(conn_ptr))
    # Owning wrapper from here: dropping it releases ctx and frees `conn` on every error path.
    var stream = NativeStream(ctx_raw, conn, host)

    _check_status(
        as_fn[def(Int, Int32) thin abi("C") -> Int32](sym("SSLSetProtocolVersionMin"))(ctx_raw, kTLSProtocol12),
        "SSLSetProtocolVersionMin",
    )
    # RFC 6066 forbids IP literals in SNI; verify_peer_trust still passes `host` to
    # SecPolicyCreateSSL so certificate IP SANs are verified strictly.
    if not is_ip_literal(host):
        var hb = host.as_bytes()
        _check_status(
            as_fn[def(Int, Int, Int) thin abi("C") -> Int32](sym("SSLSetPeerDomainName"))(
                ctx_raw, Int(hb.unsafe_ptr()), len(hb)
            ),
            "SSLSetPeerDomainName",
        )
        _ = len(host.as_bytes())
    _check_status(
        as_fn[def(Int, Int32, UInt8) thin abi("C") -> Int32](sym("SSLSetSessionOption"))(
            ctx_raw, kSSLSessionOptionBreakOnServerAuth, UInt8(1)
        ),
        "SSLSetSessionOption",
    )
    var rf: def(Int, Int, Int) thin abi("C") -> Int32 = read_func
    var wf: def(Int, Int, Int) thin abi("C") -> Int32 = write_func
    _check_status(
        as_fn[def(Int, Int, Int) thin abi("C") -> Int32](sym("SSLSetIOFuncs"))(ctx_raw, fn_addr(rf), fn_addr(wf)),
        "SSLSetIOFuncs",
    )
    _check_status(
        as_fn[F_II_I32](sym("SSLSetConnection"))(ctx_raw, Int(conn_ptr)),
        "SSLSetConnection",
    )
    return stream^


def handshake(host: String, var sock: Conn) raises HttpError -> NativeStream:
    var stream = _create_stream(host, sock^)
    var auth_breaks = 0
    while True:
        stream._clear_err()
        var status = as_fn[def(Int) thin abi("C") -> Int32](sym("SSLHandshake"))(stream.ctx)
        if status == errSecSuccess:
            stream._clear_err()
            stream.connected = True
            return stream^
        elif status == errSSLPeerAuthCompleted:
            try:
                _check_auth_break(stream.ctx, host, auth_breaks)
            except msg:
                raise tls_error(String("TLS handshake failed: ", msg))
        elif status == errSSLWouldBlock:
            var captured = stream._take_err()
            if captured:
                raise HttpError.from_io(captured.value())
            raise tls_error("TLS handshake unexpectedly returned WouldBlock")
        else:
            var captured = stream._take_err()
            if captured:
                raise HttpError.from_io(captured.value())
            raise tls_error(String("TLS handshake failed: ", format_os_status(status)))


struct NativeTlsConnector(Movable):
    """macOS connector: `connect` has the shape of `rune_http` `TlsConnector.connect` but returns a
    `NativeStream` (see mod.mojo deviations)."""

    def __init__(out self):
        pass

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> NativeStream:
        var bare = bare_tls_host(host)
        return handshake(bare, stream^)
