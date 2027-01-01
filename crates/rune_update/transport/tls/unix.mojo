# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/transport/tls/unix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runtime-`dlopen` OpenSSL TLS 1.2/1.3 stream wrapper for Linux and BSD desktop targets.

Loads the host's `libssl.so.3` (falling back to `libssl.so.1.1` / `libssl.so`) on first HTTPS
connection, using the host OS's compiled-in CA trust store (`SSL_CTX_set_default_verify_paths`).

This file is compile-checked only: the build host is macOS, where `libssl.so.*` does not exist, so
`handshake` there fails at `dlopen` with a TLS error ("system OpenSSL unavailable"). The logic that
does not touch OpenSSL is shared with, and tested through, the macOS backend.

Deviations from Rust:
- Function pointers are kept as addresses in one `OpenSslApi` (index per symbol), loaded in a loop,
  and called through typed C function pointers (`as_fn`). `CLIENT` is a process-wide `Global`.
- No `catch_unwind`: Mojo has no unwinding, so the panic arms of the BIO callbacks are omitted.
- The BIO callbacks work on the concrete `rune_http` `Conn`; `Conn` has no flush, so BIO_CTRL_FLUSH
  returns 1 without work. `bio_set_flags` is applied for WouldBlock as in Rust.
- A stream error carries its TLS marking in `last_error_tls`, as in macos.mojo.
- The `leak` of the dlopen handles is kept (handles are never closed after success).
- `libc::dlopen` flags RTLD_LAZY | RTLD_LOCAL are the Linux values (0x1 | 0)."""

from std.ffi import external_call
from std.memory.alloc import unsafe_alloc

from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_io import ByteStream
from rune_http.http_stream import Conn
from rune_objc.runtime.mod import as_fn, cstr, fn_addr
from rune_thread.global_state import Global
from rune_update.transport.tls.mod import (
    TlsIoError,
    bare_tls_host,
    is_ip_literal,
    tls_error,
    tls_io_to_http,
)

comptime SSL_VERIFY_PEER = Int32(1)
comptime SSL_CTRL_MODE = Int32(33)
comptime SSL_CTRL_SET_TLSEXT_HOSTNAME = Int32(55)
comptime SSL_CTRL_SET_MIN_PROTO_VERSION = Int32(123)
comptime SSL_MODE_AUTO_RETRY = 0x4
comptime TLSEXT_NAMETYPE_HOST_NAME = 0
comptime TLS1_2_VERSION = 0x0303
comptime X509_V_OK = 0
comptime X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS = UInt32(0x4)

comptime SSL_ERROR_SYSCALL = Int32(5)
comptime SSL_ERROR_ZERO_RETURN = Int32(6)
comptime SSL_ERROR_WANT_READ = Int32(2)
comptime SSL_ERROR_WANT_WRITE = Int32(3)

comptime BIO_TYPE_SOURCE_SINK = Int32(0x0400)
comptime BIO_TYPE_RUNE = BIO_TYPE_SOURCE_SINK | Int32(0x70)
comptime BIO_CTRL_GET_CLOSE = Int32(8)
comptime BIO_CTRL_SET_CLOSE = Int32(9)
comptime BIO_CTRL_FLUSH = Int32(11)
comptime BIO_CTRL_DUP = Int32(12)
comptime BIO_NOCLOSE = Int32(0)
comptime BIO_FLAGS_READ = Int32(0x1)
comptime BIO_FLAGS_WRITE = Int32(0x2)
comptime BIO_FLAGS_RWS = Int32(0x7)
comptime BIO_FLAGS_SHOULD_RETRY = Int32(0x8)

comptime RTLD_LAZY_LOCAL = Int32(0x1)

# Symbol table indices (order matches `_API_NAMES`).
comptime S_TLS_CLIENT_METHOD = 0
comptime S_CTX_NEW = 1
comptime S_CTX_FREE = 2
comptime S_CTX_SET_DEFAULT_VERIFY_PATHS = 3
comptime S_CTX_SET_VERIFY = 4
comptime S_CTX_CTRL = 5
comptime S_SSL_NEW = 6
comptime S_SSL_FREE = 7
comptime S_SET_BIO = 8
comptime S_SET1_HOST = 9
comptime S_SSL_CTRL = 10
comptime S_CONNECT = 11
comptime S_READ = 12
comptime S_WRITE = 13
comptime S_GET_ERROR = 14
comptime S_GET_PEER_CERT = 15
comptime S_X509_FREE = 16
comptime S_GET_VERIFY_RESULT = 17
comptime S_GET0_PARAM = 18
comptime S_PARAM_SET_HOSTFLAGS = 19
comptime S_PARAM_SET1_IP_ASC = 20
comptime S_BIO_METH_NEW = 21
comptime S_BIO_METH_FREE = 22
comptime S_BIO_METH_SET_WRITE = 23
comptime S_BIO_METH_SET_READ = 24
comptime S_BIO_METH_SET_CTRL = 25
comptime S_BIO_NEW = 26
comptime S_BIO_SET_DATA = 27
comptime S_BIO_GET_DATA = 28
comptime S_BIO_SET_INIT = 29
comptime S_BIO_SET_SHUTDOWN = 30
comptime S_BIO_GET_SHUTDOWN = 31
comptime S_BIO_CLEAR_FLAGS = 32
comptime S_BIO_SET_FLAGS = 33
comptime S_ERR_GET_ERROR = 34
comptime S_ERR_ERROR_STRING_N = 35
comptime N_SYMS = 36


def _api_names() -> List[String]:
    var n = List[String]()
    n.append("TLS_client_method")
    n.append("SSL_CTX_new")
    n.append("SSL_CTX_free")
    n.append("SSL_CTX_set_default_verify_paths")
    n.append("SSL_CTX_set_verify")
    n.append("SSL_CTX_ctrl")
    n.append("SSL_new")
    n.append("SSL_free")
    n.append("SSL_set_bio")
    n.append("SSL_set1_host")
    n.append("SSL_ctrl")
    n.append("SSL_connect")
    n.append("SSL_read")
    n.append("SSL_write")
    n.append("SSL_get_error")
    n.append("")  # peer certificate: SSL_get1_peer_certificate, else SSL_get_peer_certificate
    n.append("X509_free")
    n.append("SSL_get_verify_result")
    n.append("SSL_get0_param")
    n.append("X509_VERIFY_PARAM_set_hostflags")
    n.append("X509_VERIFY_PARAM_set1_ip_asc")
    n.append("BIO_meth_new")
    n.append("BIO_meth_free")
    n.append("BIO_meth_set_write")
    n.append("BIO_meth_set_read")
    n.append("BIO_meth_set_ctrl")
    n.append("BIO_new")
    n.append("BIO_set_data")
    n.append("BIO_get_data")
    n.append("BIO_set_init")
    n.append("BIO_set_shutdown")
    n.append("BIO_get_shutdown")
    n.append("BIO_clear_flags")
    n.append("BIO_set_flags")
    n.append("ERR_get_error")
    n.append("ERR_error_string_n")
    return n^


struct OpenSslClient(Defaultable, Movable):
    """The loaded API plus the shared `SSL_CTX` and `BIO_METHOD` (set once, immutable after).
    `state`: 0 not tried, 1 ready, 2 failed (`error` holds the message)."""

    var fns: List[Int]
    var ctx: Int
    var bio_method: Int
    var state: Int
    var error: String

    def __init__(out self):
        self.fns = List[Int](length=N_SYMS, fill=0)
        self.ctx = 0
        self.bio_method = 0
        self.state = 0
        self.error = String()


comptime CLIENT = Global["rune_update.tls.unix.client", OpenSslClient]


def _dlopen(name: String) -> Int:
    var c = cstr(name)
    var h = external_call["dlopen", Int](c.unsafe_ptr(), RTLD_LAZY_LOCAL)
    _ = len(c)
    return h


def _dlsym(handle: Int, name: String) -> Int:
    var c = cstr(name)
    var p = external_call["dlsym", Int](handle, c.unsafe_ptr())
    _ = len(c)
    return p


def _load_sym(primary: Int, secondary: Int, name: String) -> Int:
    var p = _dlsym(primary, name)
    if p == 0 and secondary != 0:
        p = _dlsym(secondary, name)
    return p


def _load_api(ssl: Int, crypto: Int, mut fns: List[Int]) -> Optional[String]:
    """Fills `fns`; returns an error message when a symbol is missing."""
    var names = _api_names()
    for i in range(N_SYMS):
        if i == S_GET_PEER_CERT:
            # OpenSSL 3.0 renamed SSL_get_peer_certificate to SSL_get1_peer_certificate.
            var p = _load_sym(ssl, crypto, "SSL_get1_peer_certificate")
            if p == 0:
                p = _load_sym(ssl, crypto, "SSL_get_peer_certificate")
            if p == 0:
                return String("missing OpenSSL peer certificate symbol")
            fns[i] = p
            continue
        var p = _load_sym(ssl, crypto, names[i])
        if p == 0:
            return String("missing OpenSSL symbol")
        fns[i] = p
    return None


def drain_openssl_errors(api: List[Int]) -> String:
    var parts = String()
    var first = True
    var buf = List[UInt8](length=256, fill=0)
    while True:
        var code = as_fn[def() thin abi("C") -> UInt](api[S_ERR_GET_ERROR])()
        if code == 0:
            break
        as_fn[def(UInt, Int, Int) thin abi("C") -> None](api[S_ERR_ERROR_STRING_N])(code, Int(buf.unsafe_ptr()), 256)
        var n = 0
        while n < 256 and buf[n] != 0:
            n += 1
        if not first:
            parts += "; "
        first = False
        parts += String(unsafe_from_utf8=Span(buf)[0:n])
    if first:
        return String("unknown OpenSSL error")
    return parts^


def clear_openssl_errors(api: List[Int]):
    while as_fn[def() thin abi("C") -> UInt](api[S_ERR_GET_ERROR])() != 0:
        pass


struct BioState(Movable):
    var sock: Conn
    var has_err: Bool
    var err: IoError

    def __init__(out self, var sock: Conn):
        self.sock = sock^
        self.has_err = False
        self.err = IoError(IoErrorKind.Other, String())


def _bio_state(bio: Int) -> Int:
    var c = Global_client()
    return as_fn[def(Int) thin abi("C") -> Int](c[].fns[S_BIO_GET_DATA])(bio)


def Global_client() -> Pointer[OpenSslClient, MutUntrackedOrigin]:
    return CLIENT.get()


def bio_read(bio: Int, dst: Int, length: Int32) abi("C") -> Int32:
    var c = Global_client()
    if c[].state != 1:
        return -1
    var api = c[].fns.copy()
    if bio == 0 or dst == 0 or length <= 0:
        return 0
    var data = as_fn[def(Int) thin abi("C") -> Int](api[S_BIO_GET_DATA])(bio)
    if data == 0:
        return -1
    as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_CLEAR_FLAGS])(bio, BIO_FLAGS_RWS | BIO_FLAGS_SHOULD_RETRY)
    var state = Pointer[BioState, MutUntrackedOrigin](unsafe_from_address=data)
    var cap = Int(length)
    var tmp = List[UInt8]()
    while True:
        try:
            var n = state[].sock.read(tmp, cap)
            if n > cap:
                state[].has_err = True
                state[].err = IoError(IoErrorKind.InvalidData, "TLS transport read exceeded buffer length")
                return -1
            var p = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=dst)
            for i in range(n):
                p[unsafe_offset=i] = tmp[i]
            return Int32(n)
        except e:
            if e.kind == IoErrorKind.Interrupted:
                continue
            if e.kind == IoErrorKind.WouldBlock:
                as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_SET_FLAGS])(
                    bio, BIO_FLAGS_READ | BIO_FLAGS_SHOULD_RETRY
                )
                return -1
            state[].has_err = True
            state[].err = e^
            return -1


def bio_write(bio: Int, src: Int, length: Int32) abi("C") -> Int32:
    var c = Global_client()
    if c[].state != 1:
        return -1
    var api = c[].fns.copy()
    if bio == 0 or src == 0 or length <= 0:
        return 0
    var data = as_fn[def(Int) thin abi("C") -> Int](api[S_BIO_GET_DATA])(bio)
    if data == 0:
        return -1
    as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_CLEAR_FLAGS])(bio, BIO_FLAGS_RWS | BIO_FLAGS_SHOULD_RETRY)
    var state = Pointer[BioState, MutUntrackedOrigin](unsafe_from_address=data)
    var cap = Int(length)
    var buf = List[UInt8](length=cap, fill=0)
    var p = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=src)
    for i in range(cap):
        buf[i] = p[unsafe_offset=i]
    while True:
        try:
            var n = state[].sock.write(Span(buf))
            if n > cap:
                state[].has_err = True
                state[].err = IoError(IoErrorKind.InvalidData, "TLS transport write exceeded buffer length")
                return -1
            return Int32(n)
        except e:
            if e.kind == IoErrorKind.Interrupted:
                continue
            if e.kind == IoErrorKind.WouldBlock:
                as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_SET_FLAGS])(
                    bio, BIO_FLAGS_WRITE | BIO_FLAGS_SHOULD_RETRY
                )
                return -1
            state[].has_err = True
            state[].err = e^
            return -1


def bio_ctrl(bio: Int, cmd: Int32, num: Int, ptr: Int) abi("C") -> Int:
    var c = Global_client()
    if c[].state != 1 or bio == 0:
        return 0
    var api = c[].fns.copy()
    if cmd == BIO_CTRL_FLUSH:
        # `Conn` has no flush; Rust flushes the underlying stream (a no-op for TCP).
        if as_fn[def(Int) thin abi("C") -> Int](api[S_BIO_GET_DATA])(bio) == 0:
            return 0
        return 1
    if cmd == BIO_CTRL_DUP:
        return 1
    if cmd == BIO_CTRL_GET_CLOSE:
        return Int(as_fn[def(Int) thin abi("C") -> Int32](api[S_BIO_GET_SHUTDOWN])(bio))
    if cmd == BIO_CTRL_SET_CLOSE:
        as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_SET_SHUTDOWN])(bio, Int32(num))
        return 1
    return 0


def _try_init_pair(ssl_name: String, crypto_name: String, mut client: OpenSslClient) -> Optional[String]:
    var ssl_h = _dlopen(ssl_name)
    if ssl_h == 0:
        return String("could not dlopen ", ssl_name)
    var crypto_h = _dlopen(crypto_name)
    var fns = List[Int](length=N_SYMS, fill=0)
    var missing = _load_api(ssl_h, crypto_h, fns)
    if missing:
        _ = external_call["dlclose", Int32](ssl_h)
        if crypto_h != 0:
            _ = external_call["dlclose", Int32](crypto_h)
        return String(ssl_name, ": ", missing.value())
    var method = as_fn[def() thin abi("C") -> Int](fns[S_TLS_CLIENT_METHOD])()
    var ctx = as_fn[def(Int) thin abi("C") -> Int](fns[S_CTX_NEW])(method)
    if ctx == 0:
        return String("SSL_CTX_new failed")
    as_fn[def(Int, Int32, Int) thin abi("C") -> None](fns[S_CTX_SET_VERIFY])(ctx, SSL_VERIFY_PEER, 0)
    var paths_ok = as_fn[def(Int) thin abi("C") -> Int32](fns[S_CTX_SET_DEFAULT_VERIFY_PATHS])(ctx) == 1
    var ctrl = as_fn[def(Int, Int32, Int, Int) thin abi("C") -> Int](fns[S_CTX_CTRL])
    var proto_ok = ctrl(ctx, SSL_CTRL_SET_MIN_PROTO_VERSION, TLS1_2_VERSION, 0) == 1
    _ = ctrl(ctx, SSL_CTRL_MODE, SSL_MODE_AUTO_RETRY, 0)
    if not (paths_ok and proto_ok):
        var msg = drain_openssl_errors(fns)
        as_fn[def(Int) thin abi("C") -> None](fns[S_CTX_FREE])(ctx)
        return String("failed to configure OpenSSL context: ", msg)

    var name = cstr("rune-update-tls")
    var bm = as_fn[def(Int32, Int) thin abi("C") -> Int](fns[S_BIO_METH_NEW])(BIO_TYPE_RUNE, Int(name.unsafe_ptr()))
    _ = len(name)
    var wf: def(Int, Int, Int32) thin abi("C") -> Int32 = bio_write
    var rf: def(Int, Int, Int32) thin abi("C") -> Int32 = bio_read
    var cf: def(Int, Int32, Int, Int) thin abi("C") -> Int = bio_ctrl
    var bio_ok = bm != 0
    if bio_ok:
        bio_ok = (
            as_fn[def(Int, Int) thin abi("C") -> Int32](fns[S_BIO_METH_SET_WRITE])(bm, fn_addr(wf)) == 1
            and as_fn[def(Int, Int) thin abi("C") -> Int32](fns[S_BIO_METH_SET_READ])(bm, fn_addr(rf)) == 1
            and as_fn[def(Int, Int) thin abi("C") -> Int32](fns[S_BIO_METH_SET_CTRL])(bm, fn_addr(cf)) == 1
        )
    if not bio_ok:
        if bm != 0:
            as_fn[def(Int) thin abi("C") -> None](fns[S_BIO_METH_FREE])(bm)
        as_fn[def(Int) thin abi("C") -> None](fns[S_CTX_FREE])(ctx)
        return String("failed to initialize OpenSSL custom BIO method")
    # Handles are intentionally leaked: `client` keeps function pointers until process exit.
    client.fns = fns^
    client.ctx = ctx
    client.bio_method = bm
    client.state = 1
    return None


def client() raises HttpError -> Pointer[OpenSslClient, MutUntrackedOrigin]:
    var g = CLIENT.get()
    if g[].state == 0:
        var last = String()
        var pairs = List[String]()
        pairs.append("libssl.so.3")
        pairs.append("libcrypto.so.3")
        pairs.append("libssl.so.1.1")
        pairs.append("libcrypto.so.1.1")
        pairs.append("libssl.so")
        pairs.append("libcrypto.so")
        # macOS Homebrew fallbacks (lets the Unix backend be exercised on a developer machine).
        pairs.append("/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib")
        pairs.append("/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib")
        pairs.append("/usr/local/opt/openssl@3/lib/libssl.3.dylib")
        pairs.append("/usr/local/opt/openssl@3/lib/libcrypto.3.dylib")
        for i in range(len(pairs) // 2):
            var r = _try_init_pair(pairs[2 * i], pairs[2 * i + 1], g[])
            if not r:
                break
            last = r.value()
        if g[].state != 1:
            g[].state = 2
            g[].error = String("system OpenSSL unavailable (", last, ")")
    if g[].state != 1:
        raise tls_error(g[].error)
    return g


struct NativeStream(ByteStream, Movable):
    var api: List[Int]
    var ssl: Int
    var state: Pointer[BioState, MutUntrackedOrigin]
    var last_error_tls: Bool

    def __init__(out self, var api: List[Int], ssl: Int, state: Pointer[BioState, MutUntrackedOrigin]):
        self.api = api^
        self.ssl = ssl
        self.state = state
        self.last_error_tls = False

    def __deinit__(deinit self):
        # SSL_free releases `ssl` and its owned BIO before `state` is reclaimed.
        as_fn[def(Int) thin abi("C") -> None](self.api[S_SSL_FREE])(self.ssl)
        self.state.unsafe_deinit_pointee()
        self.state.unsafe_free()

    def _finish_io_error(mut self, rc: Int32, context: String) -> TlsIoError:
        var has = self.state[].has_err
        var captured = self.state[].err.copy()
        self.state[].has_err = False
        var code = as_fn[def(Int, Int32) thin abi("C") -> Int32](self.api[S_GET_ERROR])(self.ssl, rc)
        var detail = drain_openssl_errors(self.api)
        if has:
            return TlsIoError(captured^, False)
        if code == SSL_ERROR_WANT_READ or code == SSL_ERROR_WANT_WRITE:
            return TlsIoError(IoError(IoErrorKind.WouldBlock, String(context, ": would block")), False)
        if code == SSL_ERROR_SYSCALL and rc == 0:
            return TlsIoError(IoError(IoErrorKind.UnexpectedEof, String(context, ": unexpected EOF")), False)
        return TlsIoError(
            IoError(IoErrorKind.Other, String(context, " (ssl_err=", code, "): ", detail)),
            True,
        )

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        while len(out) < max:
            out.append(0)
        if max == 0:
            return 0
        clear_openssl_errors(self.api)
        var length = Int32(min(max, 0x7FFFFFFF))
        var buf = List[UInt8](length=Int(length), fill=0)
        var rc = as_fn[def(Int, Int, Int32) thin abi("C") -> Int32](self.api[S_READ])(
            self.ssl, Int(buf.unsafe_ptr()), length
        )
        if rc > 0:
            for i in range(Int(rc)):
                out[i] = buf[i]
            return Int(rc)
        var code = as_fn[def(Int, Int32) thin abi("C") -> Int32](self.api[S_GET_ERROR])(self.ssl, rc)
        if code == SSL_ERROR_ZERO_RETURN:
            clear_openssl_errors(self.api)
            return 0
        var e = self._finish_io_error(rc, "TLS read failed")
        self.last_error_tls = e.tls
        raise e.err.copy()

    def write(mut self, data: Span[mut=False, UInt8, _]) raises IoError -> Int:
        if len(data) == 0:
            return 0
        clear_openssl_errors(self.api)
        var length = Int32(min(len(data), 0x7FFFFFFF))
        var rc = as_fn[def(Int, Int, Int32) thin abi("C") -> Int32](self.api[S_WRITE])(
            self.ssl, Int(data.unsafe_ptr()), length
        )
        if rc > 0:
            return Int(rc)
        var e = self._finish_io_error(rc, "TLS write failed")
        self.last_error_tls = e.tls
        raise e.err.copy()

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
                if self.last_error_tls:
                    raise tls_io_to_http(TlsIoError(e^, True))
                raise HttpError.from_io(e)
            if n == 0:
                raise HttpError.from_io(IoError(IoErrorKind.Other, "failed to write request bytes to stream"))
            off += n


def handshake(host: String, var sock: Conn) raises HttpError -> NativeStream:
    var cl = client()
    var api = cl[].fns.copy()
    for b in host.as_bytes():
        if b == 0:
            raise tls_error("TLS host contains NUL byte")
    var c_host = cstr(host)

    clear_openssl_errors(api)
    var ssl = as_fn[def(Int) thin abi("C") -> Int](api[S_SSL_NEW])(cl[].ctx)
    if ssl == 0:
        raise tls_error(String("SSL_new failed: ", drain_openssl_errors(api)))
    var bio = as_fn[def(Int) thin abi("C") -> Int](api[S_BIO_NEW])(cl[].bio_method)
    if bio == 0:
        var msg = drain_openssl_errors(api)
        as_fn[def(Int) thin abi("C") -> None](api[S_SSL_FREE])(ssl)
        raise tls_error(String("BIO_new failed: ", msg))

    var sp = unsafe_alloc[BioState](1)
    sp.unsafe_write(BioState(sock^))
    var state = Pointer[BioState, MutUntrackedOrigin](unsafe_from_address=Int(sp))
    as_fn[def(Int, Int) thin abi("C") -> None](api[S_BIO_SET_DATA])(bio, Int(sp))
    as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_SET_SHUTDOWN])(bio, BIO_NOCLOSE)
    as_fn[def(Int, Int32) thin abi("C") -> None](api[S_BIO_SET_INIT])(bio, Int32(1))
    as_fn[def(Int, Int, Int) thin abi("C") -> None](api[S_SET_BIO])(ssl, bio, bio)
    var stream = NativeStream(api.copy(), ssl, state)

    # Strict peer identity verification (SNI for DNS names only, per RFC 6066).
    var identity_ok = False
    var param = as_fn[def(Int) thin abi("C") -> Int](api[S_GET0_PARAM])(ssl)
    if is_ip_literal(host):
        identity_ok = (
            param != 0
            and as_fn[def(Int, Int) thin abi("C") -> Int32](api[S_PARAM_SET1_IP_ASC])(param, Int(c_host.unsafe_ptr())) == 1
        )
    elif param != 0:
        as_fn[def(Int, UInt32) thin abi("C") -> None](api[S_PARAM_SET_HOSTFLAGS])(
            param, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS
        )
        identity_ok = (
            as_fn[def(Int, Int) thin abi("C") -> Int32](api[S_SET1_HOST])(ssl, Int(c_host.unsafe_ptr())) == 1
            and as_fn[def(Int, Int32, Int, Int) thin abi("C") -> Int](api[S_SSL_CTRL])(
                ssl, SSL_CTRL_SET_TLSEXT_HOSTNAME, TLSEXT_NAMETYPE_HOST_NAME, Int(c_host.unsafe_ptr())
            )
            == 1
        )
    if not identity_ok:
        _ = len(c_host)
        raise tls_error(String("failed to configure TLS hostname verification: ", drain_openssl_errors(api)))

    var rc = as_fn[def(Int) thin abi("C") -> Int32](api[S_CONNECT])(ssl)
    _ = len(c_host)
    if rc == 1:
        # Reject handshakes without a peer certificate even if verify reports X509_V_OK.
        var cert = as_fn[def(Int) thin abi("C") -> Int](api[S_GET_PEER_CERT])(ssl)
        if cert == 0:
            raise tls_error("TLS server did not present a peer certificate")
        as_fn[def(Int) thin abi("C") -> None](api[S_X509_FREE])(cert)
        var verify = as_fn[def(Int) thin abi("C") -> Int](api[S_GET_VERIFY_RESULT])(ssl)
        if verify != X509_V_OK:
            raise tls_error(String("TLS certificate verification failed (code ", verify, ")"))
        return stream^
    var e = stream._finish_io_error(rc, "TLS handshake failed")
    raise tls_io_to_http(e)


struct NativeTlsConnector(Movable):
    """Linux/BSD connector: same shape as `rune_http` `TlsConnector.connect` but returns a
    `NativeStream` (see mod.mojo deviations)."""

    def __init__(out self):
        pass

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> NativeStream:
        var bare = bare_tls_host(host)
        return handshake(bare, stream^)
