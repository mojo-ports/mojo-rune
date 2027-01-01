# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/transport/tls/{tests,unix_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Exercises the Unix OpenSSL backend (dlopen) against socketpair peers. Needs a system OpenSSL 3;
# without one the tests assert the clean "system OpenSSL unavailable" failure instead.
# Not ported: the over_read/over_write BIO tests (they need a scripted stream; `Conn` is concrete).
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_http.http_stream import Conn, deadline_after, monotonic_ns
from rune_unix.fd import write as fd_write
from rune_unix.socket import socketpair_cloexec
from rune_update.transport.tls.mod import is_tls_error
from rune_update.transport.tls.unix import client, handshake


def _openssl_available() raises -> Bool:
    try:
        _ = client()
        return True
    except e:
        assert_true("system OpenSSL unavailable" in String(e), String(e))
        return False


def test_client_loads_and_binds_api() raises:
    if _openssl_available():
        var c = client()
        assert_equal(c[].state, 1)
        assert_true(c[].ctx != 0)
        assert_true(c[].bio_method != 0)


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
        _ = s.ssl
    except e:
        raised = True
        assert_true(is_tls_error(e), String("expected Tls error, got ", e))
    assert_true(raised)
    peer.close()


def test_https_stalled_handshake_returns_network_timeout() raises:
    if not _openssl_available():
        return
    var pair = socketpair_cloexec()
    var peer = pair[1]
    var conn = Conn(pair[0])
    conn.deadline_ns = deadline_after(monotonic_ns(), 200_000_000)
    var raised = False
    try:
        var s = handshake("127.0.0.1", conn^)
        _ = s.ssl
    except e:
        raised = True
        assert_true(e.is_timeout(), String("expected timeout, got ", e))
        assert_false(is_tls_error(e))
    assert_true(raised)
    peer.close()


def test_nul_host_rejected() raises:
    if not _openssl_available():
        return
    var pair = socketpair_cloexec()
    var peer = pair[1]
    var raised = False
    try:
        var s = handshake(String("a\0b"), Conn(pair[0]))
        _ = s.ssl
    except e:
        raised = True
        assert_true(is_tls_error(e))
    assert_true(raised)
    peer.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
