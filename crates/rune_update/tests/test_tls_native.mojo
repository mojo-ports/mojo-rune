# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/transport/tls/{tests,macos}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported against `handshake` directly (the upstream tests go through UreqTransport, step 148.20):
#   - https_rejects_plain_http_peer_as_tls_error: the peer is a socketpair end that already holds the
#     plain HTTP response (no server thread needed).
#   - https_stalled_handshake_returns_network_timeout: a silent socketpair peer and a 200 ms deadline.
# Not ported: the two windows-only tests (Windows is not a Mojo target); macos.rs has no inline tests.
# Also covers the pure helpers (map_read_close_status, translate_err, bare host, IP literals).
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_stream import Conn, deadline_after, monotonic_ns
from rune_unix.fd import write as fd_write
from rune_unix.socket import socketpair_cloexec
from rune_update.transport.tls.mod import (
    TlsIoError,
    bare_tls_host,
    is_ip_literal,
    is_raw_network_io_kind,
    is_tls_error,
    map_stream_io_err,
    tls_io_to_http,
    unauthenticated_eof_error,
)
from rune_update.transport.tls.macos import (
    errSSLClosedAbort,
    errSSLClosedGraceful,
    errSSLClosedNoNotify,
    errSSLPeerAuthCompleted,
    errSSLWouldBlock,
    errSecIO,
    handshake,
    map_read_close_status,
    translate_err,
)


def test_https_rejects_plain_http_peer_as_tls_error() raises:
    var pair = socketpair_cloexec()
    var peer = pair[1]
    var resp = String("HTTP/1.1 200 OK\r\nContent-Length: 7\r\nConnection: close\r\n\r\nnot-tls")
    var payload = List[UInt8]()
    for b in resp.as_bytes():
        payload.append(b)
    _ = fd_write(peer.raw(), payload)
    var conn = Conn(pair[0])
    conn.deadline_ns = deadline_after(monotonic_ns(), 3_000_000_000)
    var raised = False
    try:
        var s = handshake("127.0.0.1", conn^)
        _ = s.connected
    except e:
        raised = True
        assert_true(is_tls_error(e), String("expected Tls error, got ", e))
    assert_true(raised)
    peer.close()


def test_https_stalled_handshake_returns_network_timeout() raises:
    var pair = socketpair_cloexec()
    var peer = pair[1]
    var conn = Conn(pair[0])
    conn.deadline_ns = deadline_after(monotonic_ns(), 200_000_000)
    var raised = False
    try:
        var s = handshake("127.0.0.1", conn^)
        _ = s.connected
    except e:
        raised = True
        assert_true(e.is_timeout(), String("expected timeout, got ", e))
        assert_false(is_tls_error(e))
    assert_true(raised)
    peer.close()


def test_read_close_status_mapping() raises:
    var none = Optional[IoError]()
    var g = map_read_close_status(errSSLClosedGraceful, none).value().copy()
    assert_true(g.ok)
    var g2 = map_read_close_status(errSSLClosedGraceful, Optional(IoError(IoErrorKind.TimedOut, "t"))).value().copy()
    assert_false(g2.ok)
    assert_true(g2.err.kind == IoErrorKind.TimedOut)
    var a = map_read_close_status(errSSLClosedAbort, none).value().copy()
    assert_false(a.ok)
    assert_true(a.err.kind == IoErrorKind.UnexpectedEof)
    assert_equal(a.err.message, "TLS peer closed without close_notify")
    var n = map_read_close_status(errSSLClosedNoNotify, Optional(IoError(IoErrorKind.Other, "x"))).value().copy()
    assert_equal(n.err.message, "x")
    assert_false(Bool(map_read_close_status(errSSLPeerAuthCompleted, none)))
    assert_false(Bool(map_read_close_status(errSecIO, none)))


def test_translate_err_and_status_constants() raises:
    assert_equal(translate_err(IoErrorKind.WouldBlock), errSSLWouldBlock)
    assert_equal(translate_err(IoErrorKind.TimedOut), errSecIO)
    assert_equal(translate_err(IoErrorKind.Other), errSecIO)
    assert_equal(errSSLClosedGraceful, Int32(-9805))
    assert_equal(errSSLClosedAbort, Int32(-9806))
    assert_equal(errSSLClosedNoNotify, Int32(-9816))
    assert_equal(errSSLPeerAuthCompleted, Int32(-9841))
    assert_equal(errSecIO, Int32(-36))


def test_error_classification() raises:
    assert_true(is_raw_network_io_kind(IoErrorKind.TimedOut))
    assert_true(is_raw_network_io_kind(IoErrorKind.WouldBlock))
    assert_false(is_raw_network_io_kind(IoErrorKind.Other))
    assert_false(is_raw_network_io_kind(IoErrorKind.InvalidData))
    var raw = map_stream_io_err(IoError(IoErrorKind.TimedOut, "request read timeout"), "TLS read failed")
    assert_false(raw.tls)
    assert_equal(raw.err.message, "request read timeout")
    assert_true(tls_io_to_http(raw).is_timeout())
    var tagged = map_stream_io_err(IoError(IoErrorKind.Other, "bad record"), "TLS read failed")
    assert_true(tagged.tls)
    assert_equal(tagged.err.message, "TLS read failed: bad record")
    assert_true(is_tls_error(tls_io_to_http(tagged)))
    assert_equal(unauthenticated_eof_error(True).message, "EOF inside TLS record")
    assert_equal(unauthenticated_eof_error(False).message, "TLS peer closed without close_notify")


def test_hosts() raises:
    assert_true(is_ip_literal("127.0.0.1"))
    assert_true(is_ip_literal("::1"))
    assert_true(is_ip_literal("2001:db8::1"))
    assert_false(is_ip_literal("example.com"))
    assert_false(is_ip_literal("256.0.0.1"))
    assert_false(is_ip_literal("[::1]"))
    assert_equal(bare_tls_host("[::1]"), "::1")
    assert_equal(bare_tls_host("example.com"), "example.com")
    assert_equal(bare_tls_host("["), "[")
    var raised = False
    try:
        _ = bare_tls_host("[]")
    except e:
        raised = True
        assert_equal(e.message(), "TLS error: Empty host for TLS")
    assert_true(raised)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
