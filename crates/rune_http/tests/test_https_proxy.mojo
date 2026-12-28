# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/tests/https_proxy.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Loopback tests for HTTPS proxies, CONNECT tunnels and proxy-header isolation (Rust
tests/https_proxy.rs, 6 tests). TLS is the recording connector from http_test_util; no real TLS."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_http.http_client import Client, ClientConfig
from rune_http.http_error import HttpError, HttpErrorKind, IoErrorKind
from rune_http.http_message import Request
from rune_http.http_parse import BodyFraming, FramingKind, parse_response_head
from rune_http.http_proxy import ProxyConfig, ProxyKind
from rune_http.http_stream import NoTls
from rune_http.http_tcp import tcp_accept
from rune_http.tests.http_test_util import RecordingTls, listen_nonblocking_loopback, read_body_step, read_head_step, serve_once, write_step

comptime SEC: Int = 1000000000


def bytes_of(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def text_of(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def big_string(c: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += c
    return out


def with_byte(prefix: String, b: Int, suffix: String) -> List[UInt8]:
    var out = bytes_of(prefix)
    out.append(UInt8(b))
    for x in bytes_of(suffix):
        out.append(x)
    return out^


def would_block_on_accept(fd: Int32) -> Bool:
    try:
        _ = tcp_accept(fd)
    except e:
        return e.kind == IoErrorKind.WouldBlock
    return False


def test_https_proxy_requires_tls_connector_before_dialing() raises:
    var decoy = listen_nonblocking_loopback()
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("https://127.0.0.1:", decoy[1]))).timeout(5 * SEC)
    )
    var tls_err = False
    try:
        _ = client.get("http://origin.example/item")
    except e:
        tls_err = e.kind == HttpErrorKind.Tls
    assert_true(tls_err)
    assert_true(would_block_on_accept(decoy[0].raw()))


def test_https_proxy_wraps_proxy_tls_before_connect_and_origin_tls() raises:
    var srv = serve_once([
        write_step("HTTP/1.1 200 Connection Established\r\n\r\n"),
        read_head_step(),
        write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"),
    ])
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("https://user:pass@127.0.0.1:", srv.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var resp = client.get("https://target.example:8443/release.json")
    assert_equal(resp.status, 200)
    assert_equal(text_of(resp.read_to_end_limited(16)), "ok")
    assert_equal(len(client.tls.hosts), 2)
    assert_equal(client.tls.hosts[0], "127.0.0.1")
    assert_equal(client.tls.hosts[1], "target.example")
    srv.join()
    var connect_req = srv.heads()[0]
    assert_true(connect_req.startswith("CONNECT target.example:8443 HTTP/1.1\r\n"))
    assert_true("Proxy-Authorization: Basic dXNlcjpwYXNz\r\n" in connect_req)
    assert_true(srv.heads()[1].startswith("GET /release.json HTTP/1.1\r\n"))
    assert_false("Proxy-Authorization" in srv.heads()[1])


def test_https_proxy_wraps_proxy_tls_for_plain_http_target() raises:
    var srv = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nplain")])
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("https://user:pass@127.0.0.1:", srv.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var resp = client.get("http://origin.example/item")
    assert_equal(resp.status, 200)
    assert_equal(text_of(resp.read_to_end_limited(16)), "plain")
    assert_equal(len(client.tls.hosts), 1)
    assert_equal(client.tls.hosts[0], "127.0.0.1")
    srv.join()
    assert_true(srv.heads()[0].startswith("GET http://origin.example/item HTTP/1.1\r\n"))
    assert_true("Proxy-Authorization: Basic dXNlcjpwYXNz\r\n" in srv.heads()[0])


def test_connect_2xx_ignores_framing_headers_and_parser_handles_obs_text_and_304_te() raises:
    # RFC 9110 section 9.3.6: 2xx CONNECT responses ignore Transfer-Encoding and Content-Length.
    var srv = serve_once([
        write_step("HTTP/1.0 200 Connection Established\r\nTransfer-Encoding: gzip, chunked\r\nContent-Length: 10\r\n\r\n"),
        read_head_step(),
        write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"),
    ])
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://corp%5Calice:p%40ss@127.0.0.1:", srv.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var resp = client.get("https://target.example:8443/tunnel")
    assert_equal(resp.status, 200)
    assert_equal(text_of(resp.read_to_end_limited(16)), "ok")
    assert_equal(len(client.tls.hosts), 1)
    assert_equal(client.tls.hosts[0], "target.example")
    srv.join()
    assert_true(srv.heads()[0].startswith("CONNECT target.example:8443 HTTP/1.1\r\n"))
    assert_true("Proxy-Authorization: Basic Y29ycFxhbGljZTpwQHNz\r\n" in srv.heads()[0])
    assert_true(srv.heads()[1].startswith("GET /tunnel HTTP/1.1\r\n"))

    # Non-2xx CONNECT responses still enforce strict framing validation.
    var bad = serve_once([
        write_step("HTTP/1.1 407 Proxy Auth Required\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n"),
    ])
    var bad_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://127.0.0.1:", bad.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var proxy_msg_ok = False
    var proxy_failed = False
    try:
        _ = bad_client.get("https://target.example:8443/rejected")
    except e:
        proxy_failed = e.kind == HttpErrorKind.ProxyFailed
        proxy_msg_ok = "invalid CONNECT response" in e.message()
    assert_true(proxy_failed)
    assert_true(proxy_msg_ok)
    bad.join()

    # Bodyless 1xx/204/304 responses accept Transfer-Encoding (even non-chunked) as None, while
    # dual Transfer-Encoding + Content-Length remains rejected on non-CONNECT responses.
    var bodyless = List[String]()
    bodyless.append("HTTP/1.1 103 Early Hints\r\nTransfer-Encoding: chunked\r\n\r\n")
    bodyless.append("HTTP/1.1 204 No Content\r\nTransfer-Encoding: gzip\r\n\r\n")
    bodyless.append("HTTP/1.1 304 Not Modified\r\nTransfer-Encoding: gzip, chunked\r\n\r\n")
    for i in range(len(bodyless)):
        var head = parse_response_head(bytes_of(bodyless[i]), 16)
        assert_true(head.framing.kind == FramingKind.NoBody)
    var dual = List[String]()
    dual.append("HTTP/1.1 304 Not Modified\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n")
    dual.append("HTTP/1.1 204 No Content\r\nTransfer-Encoding: chunked\r\nContent-Length: 0\r\n\r\n")
    for i in range(len(dual)):
        var rejected = False
        try:
            _ = parse_response_head(bytes_of(dual[i]), 16)
        except e:
            rejected = e.kind == HttpErrorKind.InvalidResponse
        assert_true(rejected)

    # Valid UTF-8 stays UTF-8; invalid UTF-8 obs-text widens as ISO-8859-1 in reason and values.
    var obs_raw = with_byte("HTTP/1.1 200 Caf", 0xE9, "\r\nX-Latin1: resum")
    obs_raw.append(0xE9)
    obs_raw.append(0xFF)
    for x in bytes_of("\r\nX-Utf8: caf"):
        obs_raw.append(x)
    obs_raw.append(0xC3)
    obs_raw.append(0xA9)
    for x in bytes_of("\r\n\r\n"):
        obs_raw.append(x)
    var obs = parse_response_head(obs_raw, 16)
    assert_equal(obs.reason, "Caf\u00e9")
    assert_equal(obs.headers.get("x-latin1").value(), "resum\u00e9\u00ff")
    assert_equal(obs.headers.get("x-utf8").value(), "caf\u00e9")

    # Control bytes remain rejected in both reason phrases and header values.
    var controls = List[List[UInt8]]()
    controls.append(with_byte("HTTP/1.1 200 O", 0x07, "K\r\n\r\n"))
    controls.append(with_byte("HTTP/1.1 200 O", 0x7F, "K\r\n\r\n"))
    controls.append(with_byte("HTTP/1.1 200 OK\r\nX-Bad: a", 0x00, "b\r\n\r\n"))
    controls.append(with_byte("HTTP/1.1 200 OK\r\nX-Bad: a", 0x1F, "b\r\n\r\n"))
    controls.append(with_byte("HTTP/1.1 200 OK\r\nX-Bad: a", 0x7F, "b\r\n\r\n"))
    for i in range(len(controls)):
        var rejected = False
        try:
            _ = parse_response_head(controls[i], 16)
        except e:
            rejected = e.kind == HttpErrorKind.InvalidResponse
        assert_true(rejected)


def test_proxy_authorization_isolation_connect_forwarding_and_limits() raises:
    # Duplicate Proxy-Authorization (case-insensitive) is rejected before dialing.
    var decoy = listen_nonblocking_loopback()
    var decoy_port = decoy[1]
    var dup = Request.get(String("http://127.0.0.1:", decoy_port, "/")).header("Proxy-Authorization", "Basic YQ==").header("proxy-authorization", "Basic Yg==")
    var dup_client = Client[NoTls].with_config(ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)))
    var dup_msg_ok = False
    try:
        _ = dup_client.send(dup)
    except e:
        dup_msg_ok = e.kind == HttpErrorKind.InvalidHeader and e.msg == "duplicate Proxy-Authorization header in request"
    assert_true(dup_msg_ok)
    assert_true(would_block_on_accept(decoy[0].raw()))

    # Direct request strips caller Proxy-Authorization and decrements total_headers (fits in 2).
    var direct = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")])
    var direct_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).max_headers(2).timeout(5 * SEC)
    )
    var resp = direct_client.send(
        Request.get(String("http://127.0.0.1:", direct.port, "/direct"))
        .header("Host", String("127.0.0.1:", direct.port))
        .header("Connection", "close")
        .header("Proxy-Authorization", "Basic c2VjcmV0")
    )
    assert_equal(resp.status, 200)
    assert_equal(text_of(resp.read_to_end_limited(16)), "ok")
    direct.join()
    assert_false("proxy-authorization" in direct.heads()[0].lower())

    # The same 3 explicit headers fail when max_headers=1, when no Proxy-Authorization is present,
    # or when forwarded over a plain-HTTP proxy that retains Proxy-Authorization.
    var tight1 = Client[NoTls].with_config(ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).max_headers(1))
    var too1 = False
    var max1 = 0
    try:
        _ = tight1.send(
            Request.get(String("http://127.0.0.1:", decoy_port, "/direct"))
            .header("Host", String("127.0.0.1:", decoy_port))
            .header("Connection", "close")
            .header("Proxy-Authorization", "Basic c2VjcmV0")
        )
    except e:
        too1 = e.kind == HttpErrorKind.TooManyHeaders
        max1 = e.max
    assert_true(too1)
    assert_equal(max1, 1)

    var tight2 = Client[NoTls].with_config(ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).max_headers(2))
    var too2 = False
    var count2 = 0
    try:
        _ = tight2.send(
            Request.get(String("http://127.0.0.1:", decoy_port, "/direct"))
            .header("Host", String("127.0.0.1:", decoy_port))
            .header("Connection", "close")
            .header("X-Extra", "1")
        )
    except e:
        too2 = e.kind == HttpErrorKind.TooManyHeaders
        count2 = e.count
    assert_true(too2)
    assert_equal(count2, 3)

    var plain_proxy = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://127.0.0.1:", decoy_port))).max_headers(2)
    )
    var too3 = False
    var count3 = 0
    try:
        _ = plain_proxy.send(
            Request.get("http://origin.example/item")
            .header("Host", "origin.example")
            .header("Connection", "close")
            .header("Proxy-Authorization", "Basic c2VjcmV0")
        )
    except e:
        too3 = e.kind == HttpErrorKind.TooManyHeaders
        count3 = e.count
    assert_true(too3)
    assert_equal(count3, 3)
    assert_true(would_block_on_accept(decoy[0].raw()))

    # NO_PROXY bypass also strips caller Proxy-Authorization from the direct origin request.
    var bypass = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")])
    var bypass_client = Client[NoTls].with_config(
        ClientConfig.new()
        .proxy(ProxyConfig.url_with_no_proxy(String("http://user:pass@127.0.0.1:", decoy_port), "127.0.0.1"))
        .timeout(5 * SEC)
    )
    var bypass_resp = bypass_client.send(
        Request.get(String("http://127.0.0.1:", bypass.port, "/bypass")).header("pRoXy-AuThOrIzAtIoN", "Bearer bypassed")
    )
    assert_equal(bypass_resp.status, 200)
    assert_equal(text_of(bypass_resp.read_to_end_limited(16)), "ok")
    bypass.join()
    assert_false("proxy-authorization" in bypass.heads()[0].lower())
    assert_true(would_block_on_accept(decoy[0].raw()))

    # HTTPS CONNECT forwards caller Proxy-Authorization (overriding proxy URL auth) and omits it
    # from the tunneled origin request, fitting within max_headers=2 for both heads.
    var connect_srv = serve_once([
        write_step("HTTP/1.1 200 Connection Established\r\n\r\n"),
        read_head_step(),
        write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"),
    ])
    var connect_client = Client[NoTls].with_config(
        ClientConfig.new()
        .proxy(ProxyConfig.with_url(String("http://user:pass@127.0.0.1:", connect_srv.port)))
        .max_headers(2)
        .timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var connect_resp = connect_client.send(
        Request.get("https://target.example/secret").header("proxy-authorization", "Bearer req-tok")
    )
    assert_equal(connect_resp.status, 200)
    assert_equal(text_of(connect_resp.read_to_end_limited(16)), "ok")
    connect_srv.join()
    var connect_req = connect_srv.heads()[0]
    assert_true(connect_req.startswith("CONNECT target.example:443 HTTP/1.1\r\n"))
    assert_true("Proxy-Authorization: Bearer req-tok\r\n" in connect_req)
    assert_false("dXNlcjpwYXNz" in connect_req)
    assert_true(connect_srv.heads()[1].startswith("GET /secret HTTP/1.1\r\n"))
    assert_false("proxy-authorization" in connect_srv.heads()[1].lower())

    # Plain HTTP absolute-form proxy preserves caller Proxy-Authorization over proxy URL auth.
    var plain = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")])
    var plain_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://user:pass@127.0.0.1:", plain.port))).timeout(5 * SEC)
    )
    var plain_resp = plain_client.send(
        Request.get("http://origin.example/item").header("pRoXy-AuThOrIzAtIoN", "Bearer req-tok")
    )
    assert_equal(plain_resp.status, 200)
    assert_equal(text_of(plain_resp.read_to_end_limited(16)), "ok")
    plain.join()
    assert_true(plain.heads()[0].startswith("GET http://origin.example/item HTTP/1.1\r\n"))
    assert_true("pRoXy-AuThOrIzAtIoN: Bearer req-tok\r\n" in plain.heads()[0])
    assert_false("dXNlcjpwYXNz" in plain.heads()[0])

    # CONNECT head exceeding max_header_bytes fails before writing to the proxy socket.
    var big = serve_once([read_body_step(1)], False)
    var big_client = Client[NoTls].with_config(
        ClientConfig.new()
        .proxy(ProxyConfig.with_url(String("http://127.0.0.1:", big.port)))
        .max_header_bytes(64)
        .timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var too_large = False
    var size = 0
    var max_bytes = 0
    try:
        _ = big_client.send(
            Request.get("https://a/").header("Proxy-Authorization", "Basic " + big_string("A", 48))
        )
    except e:
        too_large = e.kind == HttpErrorKind.HeaderTooLarge
        size = e.count
        max_bytes = e.max
    assert_true(too_large)
    assert_true(size > 64)
    assert_equal(max_bytes, 64)
    big.join()
    assert_equal(len(big.body_bytes()), 0)


def test_transfer_encoding_ignores_empty_list_elements_and_rejects_empty_values() raises:
    var chunked = List[String]()
    chunked.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: , chunked\r\n\r\n")
    chunked.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, \r\n\r\n")
    chunked.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: , , CHUNKED , ,\r\n\r\n")
    for i in range(len(chunked)):
        var head = parse_response_head(bytes_of(chunked[i]), 16)
        assert_true(head.framing.kind == FramingKind.Chunked)

    var bodyless = List[String]()
    bodyless.append("HTTP/1.1 204 No Content\r\nTransfer-Encoding: , chunked\r\n\r\n")
    bodyless.append("HTTP/1.1 304 Not Modified\r\nTransfer-Encoding: gzip, , chunked\r\n\r\n")
    for i in range(len(bodyless)):
        var head = parse_response_head(bytes_of(bodyless[i]), 16)
        assert_true(head.framing.kind == FramingKind.NoBody)

    var statuses = List[String]()
    statuses.append("200 OK")
    statuses.append("204 No Content")
    statuses.append("304 Not Modified")
    var values = List[String]()
    values.append("")
    values.append("   ")
    values.append(", ")
    values.append(",,,")
    for s in statuses:
        for v in values:
            var raw = "HTTP/1.1 " + s + "\r\nTransfer-Encoding: " + v + "\r\n\r\n"
            var rejected = False
            try:
                _ = parse_response_head(bytes_of(raw), 16)
            except e:
                rejected = e.kind == HttpErrorKind.InvalidResponse
            assert_true(rejected)

    var invalid = List[String]()
    invalid.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, , chunked\r\n\r\n")
    invalid.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, , chunked\r\n\r\n")
    invalid.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: , chunked\r\nContent-Length: 5\r\n\r\n")
    invalid.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: \r\n\r\n")
    invalid.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: , bad token\r\n\r\n")
    for i in range(len(invalid)):
        var rejected = False
        try:
            _ = parse_response_head(bytes_of(invalid[i]), 16)
        except e:
            rejected = e.kind == HttpErrorKind.InvalidResponse
        assert_true(rejected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
