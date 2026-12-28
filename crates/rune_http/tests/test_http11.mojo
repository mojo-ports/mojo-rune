# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/tests/http11.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Loopback network tests for the HTTP/1.1 client (Rust tests/http11.rs, 15 tests).

Servers run on a pthread (see http_test_util.mojo). Request-head assertions run in the test thread
after join, so a failed assert is reported by the test instead of the server thread.
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.time import sleep
from rune_http.http_chunked import ChunkedReader
from rune_http.http_client import Client, ClientConfig
from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_headers import Headers, read_head
from rune_http.http_io import ByteReader, ScriptedReader
from rune_http.http_message import Request, Response
from rune_http.http_parse import BodyFraming, FramingKind, parse_response_head
from rune_http.http_proxy import ProxyConfig, ProxyKind, matches_no_proxy
from rune_http.http_stream import Conn, NoTls, TlsConnector
from rune_http.http_tcp import tcp_accept
from rune_http.http_url import Url
from rune_http.tests.http_test_util import RecordingTls, hold_step, listen_nonblocking_loopback, read_body_step, read_head_step, serve_once, write_each_step, write_port_step, write_step

comptime SEC: Int = 1000000000
comptime MS: Int = 1000000


def direct_client() -> Client[NoTls]:
    return Client[NoTls].with_config(
        ClientConfig.new()
        .proxy(ProxyConfig(ProxyKind.NoProxy))
        .connect_timeout(5 * SEC)
        .header_timeout(5 * SEC)
        .timeout(5 * SEC)
    )


def direct_send(req: Request) raises HttpError -> Response:
    var c = direct_client()
    return c.send(req)


def direct_get(url: String) raises HttpError -> Response:
    var c = direct_client()
    return c.get(url)


def bytes_of(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def port_of(srv_port: Int, path: String) -> String:
    return String("http://127.0.0.1:", srv_port, path)


def text_of(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def test_get_200_ok_headers_and_body() raises:
    var srv = serve_once([
        write_step('HTTP/1.1 200 OK\r\nETag: "abc"\r\nX-Multi: one\r\nX-Multi: two\r\nContent-Length: 11\r\n\r\nhello world'),
    ])
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).user_agent("rune-http-test/1").timeout(5 * SEC)
    )
    var resp = client.send(
        Request.get(port_of(srv.port, "/releases/latest.json?v=1#frag")).header("If-None-Match", '"abc"')
    )
    srv.join()
    var head = srv.heads()[0]
    assert_true(head.startswith("GET /releases/latest.json?v=1 HTTP/1.1\r\n"))
    assert_true("Connection: close\r\n" in head)
    assert_true("User-Agent: rune-http-test/1\r\n" in head)
    assert_true('If-None-Match: "abc"\r\n' in head)
    assert_equal(resp.status, 200)
    assert_equal(resp.reason, "OK")
    assert_equal(resp.content_length.value(), UInt64(11))
    assert_equal(resp.header("etag").value(), '"abc"')
    assert_equal(resp.header("ETAG").value(), '"abc"')
    var multi = resp.headers.get_all("x-multi")
    assert_equal(len(multi), 2)
    assert_equal(multi[0], "one")
    assert_equal(multi[1], "two")
    var body = resp.read_to_end_limited(64)
    assert_equal(text_of(body), "hello world")


def test_get_206_partial_content_with_range_header() raises:
    var srv = serve_once([
        write_step("HTTP/1.1 206 Partial Content\r\nContent-Range: bytes 2-5/10\r\nContent-Length: 4\r\n\r\n2345"),
    ])
    var resp = direct_send(Request.get(port_of(srv.port, "/blob")).range(2, 5))
    srv.join()
    assert_true("Range: bytes=2-5\r\n" in srv.heads()[0])
    assert_equal(resp.status, 206)
    assert_equal(resp.reason, "Partial Content")
    assert_equal(resp.header("content-range").value(), "bytes 2-5/10")
    assert_equal(resp.content_length.value(), UInt64(4))
    assert_equal(text_of(resp.read_to_end_limited(16)), "2345")


def test_status_302_is_not_auto_followed() raises:
    # The server answers with a redirect, then waits 50 ms and checks for a second connection.
    var srv = serve_once([
        write_port_step("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:{port}/next\r\nContent-Length: 5\r\n\r\nmoved"),
    ])
    var resp = direct_get(port_of(srv.port, "/start"))
    assert_equal(resp.status, 302)
    assert_equal(resp.header("location").value(), port_of(srv.port, "/next"))
    srv.join()
    assert_equal(srv.accepted(), 1)
    assert_equal(srv.extra_accepts(), 0)


def test_status_404_returned_as_ok_with_body() raises:
    var srv = serve_once([write_step("HTTP/1.1 404 Not Found\r\nContent-Length: 7\r\n\r\nmissing")])
    var resp = direct_get(port_of(srv.port, "/nope"))
    srv.join()
    assert_equal(resp.status, 404)
    assert_equal(resp.reason, "Not Found")
    assert_equal(text_of(resp.read_to_end_limited(32)), "missing")


def test_head_and_304_and_interim_103_and_post_body() raises:
    var head_srv = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 9999\r\n\r\n")])
    var head_resp = direct_send(Request.head(port_of(head_srv.port, "/file")))
    head_srv.join()
    assert_true(head_srv.heads()[0].startswith("HEAD /file HTTP/1.1\r\n"))
    assert_equal(head_resp.status, 200)
    assert_equal(head_resp.content_length.value(), UInt64(9999))
    assert_equal(len(head_resp.read_to_end_limited(16)), 0)

    var nm_srv = serve_once([
        write_step('HTTP/1.1 103 Early Hints\r\nLink: </a.js>\r\n\r\nHTTP/1.1 304 Not Modified\r\nETag: "v2"\r\nContent-Length: 500\r\n\r\n'),
    ])
    var nm_resp = direct_get(port_of(nm_srv.port, "/manifest"))
    nm_srv.join()
    assert_equal(nm_resp.status, 304)
    assert_equal(nm_resp.header("etag").value(), '"v2"')
    assert_equal(len(nm_resp.read_to_end_limited(16)), 0)

    # POST: the server reads the head, then the 4-byte body ("ping") that follows it.
    var post_srv2 = serve_once([read_body_step(4), write_step("HTTP/1.0 200 OK\r\n\r\npong")])
    var post_resp = direct_send(
        Request.post(port_of(post_srv2.port, "/submit")).with_body(bytes_of("ping"))
    )
    post_srv2.join()
    assert_true(post_srv2.heads()[0].startswith("POST /submit HTTP/1.1\r\n"))
    assert_true("Content-Length: 4\r\n" in post_srv2.heads()[0])
    assert_equal(text_of(post_srv2.body_bytes()), "ping")
    assert_equal(post_resp.status, 200)
    assert_false(post_resp.content_length.__bool__())
    assert_equal(text_of(post_resp.read_to_end_limited(16)), "pong")



def ascii_byte(b: Int) -> String:
    var v = List[UInt8]()
    v.append(UInt8(b))
    return String(unsafe_from_utf8=v)


def big_string(c: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += c
    return out


struct FlakyReader(ByteReader):
    """Rust FlakyReader: cycles WouldBlock, Interrupted, one data byte."""

    var data: List[UInt8]
    var pos: Int
    var step: Int
    var would_blocks: Int
    var interrupts: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0
        self.step = 0
        self.would_blocks = 0
        self.interrupts = 0

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        if max == 0:
            return 0
        var phase = self.step % 3
        self.step += 1
        if phase == 0:
            self.would_blocks += 1
            raise IoError(IoErrorKind.WouldBlock, "would block")
        if phase == 1:
            self.interrupts += 1
            raise IoError(IoErrorKind.Interrupted, "interrupted")
        if self.pos >= len(self.data):
            return 0
        if len(out) < 1:
            out.append(0)
        out[0] = self.data[self.pos]
        self.pos += 1
        return 1


def kind_is(opt: Optional[IoErrorKind], want: IoErrorKind) -> Bool:
    return Bool(opt) and opt.value() == want


def read_all_chunked[R: ByteReader](mut r: ChunkedReader[R], mut out: List[UInt8]) -> Optional[IoErrorKind]:
    """Reads to the end of a ChunkedReader. Returns the error kind when the read fails."""
    var buf = List[UInt8](length=64, fill=0)
    while True:
        try:
            var n = r.read(buf, 64)
            if n == 0:
                return None
            for i in range(n):
                out.append(buf[i])
        except e:
            return e.kind


def chunk_error(data: String) raises -> Optional[IoErrorKind]:
    var r = ChunkedReader[ScriptedReader](ScriptedReader.whole(bytes_of(data)))
    var out = List[UInt8]()
    return read_all_chunked(r, out)


struct StallingTls(TlsConnector):
    """Blocks reading one byte from the peer, which never sends one."""

    def __init__(out self):
        pass

    def available(self) -> Bool:
        return True

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> Conn:
        var one = List[UInt8](length=1, fill=0)
        try:
            _ = stream.read(one, 1)
        except e:
            raise HttpError.from_io(e)
        return stream^


struct SlowTls(TlsConnector):
    var delay_ms: Int

    def __init__(out self, delay_ms: Int):
        self.delay_ms = delay_ms

    def available(self) -> Bool:
        return True

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> Conn:
        sleep(Float64(self.delay_ms) / 1000.0)
        return stream^


struct BogusTls(TlsConnector):
    """Returns an in-memory stream that over-reports reads (prefix bytes, then max+1) or writes."""

    var prefix: List[UInt8]
    var overwrite: Bool

    def __init__(out self, prefix: String, overwrite: Bool):
        self.prefix = bytes_of(prefix)
        self.overwrite = overwrite

    def available(self) -> Bool:
        return True

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> Conn:
        return Conn.memory(self.prefix.copy(), True, self.overwrite)


def test_chunked_with_extensions_trailers_and_fragmented_writes() raises:
    var wire = (
        "HTTP/1.1 200 OK\r\n"
        + "Transfer-Encoding: CHUNKED\r\n"
        + "\r\n"
        + "5;ext=alpha;flag\r\n"
        + "hello\r\n"
        + '0006 ;beta="1"\r\n'
        + " world\r\n"
        + "1\r\n"
        + "!\r\n"
        + "0;last=yes\r\n"
        + "X-Digest: sha256=deadbeef\r\n"
        + "X-Trailer: ignored\r\n"
        + "\r\n"
    )
    var srv = serve_once([write_each_step(wire, [45, 60, 78, 95])])
    var resp = direct_get(port_of(srv.port, "/stream"))
    srv.join()
    assert_equal(resp.status, 200)
    assert_false(resp.content_length.__bool__())
    assert_equal(text_of(resp.read_to_end_limited(64)), "hello world!")


def test_chunked_reader_preserves_would_block_and_interrupted_and_enforces_limits() raises:
    var wire = bytes_of("5;ext=1\r\nhello\r\n7\r\n world!\r\n0\r\nX-Check: ok\r\n\r\n")
    var reader = ChunkedReader[FlakyReader](FlakyReader(wire^))
    var out = List[UInt8]()
    var buf = List[UInt8](length=2, fill=0)
    var seen_wb = 0
    var seen_intr = 0
    while True:
        try:
            var n = reader.read(buf, 2)
            if n == 0:
                break
            for i in range(n):
                out.append(buf[i])
        except e:
            if e.kind == IoErrorKind.WouldBlock:
                seen_wb += 1
            elif e.kind == IoErrorKind.Interrupted:
                seen_intr += 1
            else:
                raise Error("unexpected error: " + e.message)
    assert_true(reader.is_done())
    assert_equal(text_of(out), "hello world!")
    assert_equal(seen_wb, reader.inner.would_blocks)
    assert_equal(seen_intr, reader.inner.interrupts)
    assert_true(seen_wb > 10 and seen_intr > 10)

    var sink = List[UInt8]()
    var oversized_line = ChunkedReader[ScriptedReader](ScriptedReader.whole(bytes_of("5;extension=toolong\r\nhello\r\n0\r\n\r\n")), 8, 64)
    assert_true(kind_is(read_all_chunked(oversized_line, sink), IoErrorKind.InvalidData))

    var oversized_trailer = ChunkedReader[ScriptedReader](ScriptedReader.whole(bytes_of("0\r\nX-Long: 1234567890\r\n\r\n")), 64, 12)
    sink = List[UInt8]()
    assert_true(kind_is(read_all_chunked(oversized_trailer, sink), IoErrorKind.InvalidData))

    assert_true(kind_is(chunk_error("10000000000000000\r\n"), IoErrorKind.InvalidData))
    assert_true(kind_is(chunk_error("5\r\nhel"), IoErrorKind.UnexpectedEof))
    assert_true(kind_is(chunk_error("5\nhello\n0\n\n"), IoErrorKind.InvalidData))


def test_connect_proxy_handshake_tls_upgrade_auth_and_ipv6() raises:
    var srv = serve_once([
        write_step("HTTP/1.1 200 Connection Established\r\n\r\n"),
        read_head_step(),
        write_step("HTTP/1.1 200 OK\r\nContent-Length: 8\r\n\r\ntunneled"),
    ])
    var client = Client[NoTls].with_config(
        ClientConfig.new()
        .proxy(ProxyConfig.with_url(String("http://user:pass@127.0.0.1:", srv.port)))
        .timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var resp = client.get("https://target.example:8443/secret")
    assert_equal(resp.status, 200)
    assert_equal(text_of(resp.read_to_end_limited(32)), "tunneled")
    assert_equal(len(client.tls.hosts), 1)
    assert_equal(client.tls.hosts[0], "target.example")
    srv.join()
    var connect_req = srv.heads()[0]
    assert_true(connect_req.startswith("CONNECT target.example:8443 HTTP/1.1\r\n"))
    assert_true("Host: target.example:8443\r\n" in connect_req)
    assert_true("Proxy-Authorization: Basic dXNlcjpwYXNz\r\n" in connect_req)
    assert_true(srv.heads()[1].startswith("GET /secret HTTP/1.1\r\n"))
    assert_true("Host: target.example:8443\r\n" in srv.heads()[1])

    # IPv6 literal through CONNECT must keep brackets on the wire and pass bare `::1` to TLS.
    var v6 = serve_once([
        write_step("HTTP/1.0 200 Connection established\r\n\r\n"),
        read_head_step(),
        write_step("HTTP/1.1 204 No Content\r\n\r\n"),
    ])
    var v6_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://127.0.0.1:", v6.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var v6_resp = v6_client.get("https://[::1]:8443/v6")
    assert_equal(v6_resp.status, 204)
    assert_equal(len(v6_client.tls.hosts), 1)
    assert_equal(v6_client.tls.hosts[0], "::1")
    v6.join()
    assert_true(v6.heads()[0].startswith("CONNECT [::1]:8443 HTTP/1.1\r\n"))
    assert_true("Host: [::1]:8443\r\n" in v6.heads()[1])


def test_connect_proxy_rejection_and_http_proxy_and_no_proxy() raises:
    var rej = serve_once([write_step("HTTP/1.1 407 Proxy Authentication Required\r\n\r\n")])
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://127.0.0.1:", rej.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var failed = False
    try:
        _ = client.get("https://blocked.example/path")
    except e:
        failed = e.kind == HttpErrorKind.ProxyFailed
    assert_true(failed)
    rej.join()

    # Plain HTTP request forwarded in absolute-form through proxy.
    var http_proxy = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")])
    var http_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://127.0.0.1:", http_proxy.port))).timeout(5 * SEC)
    )
    var resp = http_client.get("http://origin.example/item")
    assert_equal(text_of(resp.read_to_end_limited(16)), "ok")
    http_proxy.join()
    assert_true(http_proxy.heads()[0].startswith("GET http://origin.example/item HTTP/1.1\r\n"))

    # NO_PROXY bypasses decoy proxy and hits origin directly.
    var decoy = listen_nonblocking_loopback()
    var origin = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\ndirect")])
    var bypass_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.url_with_no_proxy(String("http://127.0.0.1:", decoy[1]), "example.com, 127.0.0.1")).timeout(5 * SEC)
    )
    var direct = bypass_client.get(String("http://127.0.0.1:", origin.port, "/direct"))
    assert_equal(text_of(direct.read_to_end_limited(16)), "direct")
    var would_block = False
    try:
        _ = tcp_accept(decoy[0].raw())
    except e:
        would_block = e.kind == IoErrorKind.WouldBlock
    assert_true(would_block)
    origin.join()

    assert_true(matches_no_proxy("*", "anything.example", 443))
    assert_true(matches_no_proxy("example.com", "example.com", 443))
    assert_true(matches_no_proxy("example.com", "sub.example.com", 443))
    assert_true(matches_no_proxy(".example.com", "sub.example.com", 443))
    assert_false(matches_no_proxy("example.com", "notexample.com", 443))
    assert_true(matches_no_proxy("example.com:8080", "sub.example.com", 8080))
    assert_false(matches_no_proxy("example.com:8080", "sub.example.com", 443))
    assert_false(matches_no_proxy("0.0.1", "127.0.0.1", 80))
    assert_true(matches_no_proxy("[::1]:8443", "::1", 8443))
    assert_true(matches_no_proxy("0:0:0:0:0:0:0:1", "::1", 443))


def test_oversized_header_and_too_many_headers_rejected() raises:
    var srv = serve_once([write_step("HTTP/1.1 200 OK\r\nX-Big: " + big_string("a", 2048) + "\r\n\r\n")])
    var client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).max_header_bytes(256).timeout(5 * SEC)
    )
    var got_too_large = False
    var max_seen = 0
    try:
        _ = client.get(port_of(srv.port, "/big"))
    except e:
        got_too_large = e.kind == HttpErrorKind.HeaderTooLarge
        max_seen = e.max
    assert_true(got_too_large)
    assert_equal(max_seen, 256)
    srv.join()

    # Small header block followed immediately by a body larger than `max_header_bytes` succeeds.
    var ok_srv = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 512\r\n\r\n" + big_string("z", 512))])
    var small_limit_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).max_header_bytes(64).timeout(5 * SEC)
    )
    var resp = small_limit_client.get(port_of(ok_srv.port, "/fit"))
    assert_equal(len(resp.read_to_end_limited(1024)), 512)
    ok_srv.join()

    # Too many headers rejected.
    var too_many = False
    var count = 0
    try:
        _ = parse_response_head(bytes_of("HTTP/1.1 200 OK\r\nX-1: a\r\nX-2: b\r\nX-3: c\r\n\r\n"), 2)
    except e:
        too_many = e.kind == HttpErrorKind.TooManyHeaders
        count = e.count
    assert_true(too_many)
    assert_equal(count, 3)



def test_crlf_injection_and_invalid_urls_rejected_before_connect() raises:
    var listener = listen_nonblocking_loopback()
    var port = listener[1]
    var client = direct_client()
    var base = String("http://127.0.0.1:", port, "/ok")
    var nul = ascii_byte(0)
    var bad_reqs = List[Request]()
    bad_reqs.append(Request.get(base).header("X-Test", "ok\r\nX-Injected: 1"))
    bad_reqs.append(Request.get(base).header("X-Test", "ok\nX-Injected: 1"))
    bad_reqs.append(Request.get(base).header("X-Test", "ok\rX-Injected: 1"))
    bad_reqs.append(Request.get(base).header("X-Test", "ok" + nul + "nul"))
    bad_reqs.append(Request.get(base).header("X-Bad\r\nName", "v"))
    bad_reqs.append(Request.get(base).header("X-Bad Name", "v"))
    bad_reqs.append(Request.get(base).header("X-Bad:Name", "v"))
    bad_reqs.append(Request.get(base).header("", "v"))
    bad_reqs.append(Request.get(base).header("Transfer-Encoding", "chunked"))
    bad_reqs.append(Request.get(base).header("Content-Length", "0"))
    for i in range(len(bad_reqs)):
        var rejected = False
        try:
            _ = client.send(bad_reqs[i])
        except e:
            rejected = e.kind == HttpErrorKind.InvalidHeader
        assert_true(rejected, String("bad request ", i))

    var bad_urls = List[String]()
    bad_urls.append(String("http://127.0.0.1:", port, "/ HTTP/1.1\r\nX-Evil: 1"))
    bad_urls.append("ftp://127.0.0.1/file")
    bad_urls.append(String("http://user:pass@127.0.0.1:", port, "/"))
    bad_urls.append(String("http://127.0.0.1\\@127.0.0.1:", port, "/"))
    bad_urls.append("http://127.0.0.1:0/")
    for i in range(len(bad_urls)):
        var rejected = False
        try:
            _ = client.get(bad_urls[i])
        except e:
            rejected = e.kind == HttpErrorKind.InvalidUrl
        assert_true(rejected, String("bad url ", i))

    var hdrs = Headers()
    var header_rejected = False
    try:
        hdrs.append("X-A", "1\r\n2")
    except e:
        header_rejected = e.kind == HttpErrorKind.InvalidHeader
    assert_true(header_rejected)
    var url_bad = False
    try:
        _ = Url.parse("http://::1/")
    except e:
        url_bad = True
    assert_true(url_bad)

    # Missing TLS connector for HTTPS fails before dialing.
    var tls_err = False
    try:
        _ = client.get(String("https://127.0.0.1:", port, "/"))
    except e:
        tls_err = e.kind == HttpErrorKind.Tls
    assert_true(tls_err)

    var would_block = False
    try:
        _ = tcp_accept(listener[0].raw())
    except e:
        would_block = e.kind == IoErrorKind.WouldBlock
    assert_true(would_block)


def test_timeout_handling_for_headers_body_tls_and_zero() raises:
    # Zero timeout expires immediately.
    var zero_err = False
    var zero_msg = String()
    var zero_is_timeout = False
    var zc = direct_client()
    try:
        _ = zc.send(Request.get("http://127.0.0.1:1/zero").timeout(0))
    except e:
        zero_err = True
        zero_is_timeout = e.is_timeout()
        zero_msg = e.message().lower()
    assert_true(zero_err)
    assert_true(zero_is_timeout)
    assert_true("timeout" in zero_msg)

    # Stalled response headers: the server holds the connection past the client's timeout.
    var stall = serve_once([hold_step(600)])
    var stall_err = False
    var stall_kind = HttpErrorKind.Io
    var stall_msg = String()
    try:
        _ = direct_send(Request.get(port_of(stall.port, "/stall")).timeout(150 * MS))
    except e:
        stall_err = True
        stall_kind = e.kind
        stall_msg = e.message().lower()
    assert_true(stall_err)
    assert_true(stall_kind == HttpErrorKind.Timeout)
    assert_true("timeout" in stall_msg)
    stall.join()

    # Stalled response body after headers arrive promptly.
    var body_srv = serve_once([
        write_step("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nabc"),
        hold_step(600),
    ])
    var resp = direct_send(Request.get(port_of(body_srv.port, "/slowbody")).timeout(150 * MS))
    var body_timeout = False
    try:
        _ = resp.read_to_end_limited(256)
    except e:
        body_timeout = e.kind == HttpErrorKind.Timeout
    assert_true(body_timeout)
    body_srv.join()

    # Stalled TLS handshake: the peer never answers the TLS read.
    var tls_srv = serve_once([hold_step(600)], False)
    var tls_client = Client[NoTls].with_config(ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy))).with_tls(StallingTls())
    var tls_timeout = False
    var tls_msg = String()
    try:
        _ = tls_client.send(Request.get(String("https://127.0.0.1:", tls_srv.port, "/tls")).timeout(150 * MS))
    except e:
        tls_timeout = e.kind == HttpErrorKind.Timeout
        tls_msg = e.message().lower()
    assert_true(tls_timeout)
    assert_true("timeout" in tls_msg)
    tls_srv.join()


def test_rejects_dual_te_cl_and_conflicting_content_length_and_smuggling() raises:
    var smuggle = serve_once([
        write_step("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n0\r\n\r\n"),
    ])
    var dual = False
    try:
        _ = direct_get(port_of(smuggle.port, "/smuggle"))
    except e:
        dual = e.kind == HttpErrorKind.InvalidResponse
    assert_true(dual)
    smuggle.join()

    var bad_heads = List[String]()
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length: 5, 6\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length: +5\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length: \r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length: 99999999999999999999999\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, chunked\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, chunked\r\n\r\n")
    bad_heads.append("HTTP/1.0 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nContent-Length : 5\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nX-Fold: a\r\n b\r\n\r\n")
    bad_heads.append("HTTP/1.1 200 OK\r\nX-Bare: a\nb\r\n\r\n")
    bad_heads.append("HTTP/2.0 200 OK\r\n\r\n")
    bad_heads.append("HTTP/1.1 999 Odd\r\n\r\n")
    for i in range(len(bad_heads)):
        var rejected = False
        try:
            _ = parse_response_head(bytes_of(bad_heads[i]), 32)
        except e:
            rejected = e.kind == HttpErrorKind.InvalidResponse
        assert_true(rejected, String("bad head ", i))

    # Identical duplicate Content-Length values are accepted per RFC 9112 section 6.3.
    var parsed = parse_response_head(bytes_of("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 5\r\n\r\n"), 32)
    assert_equal(parsed.content_length, UInt64(5))

    # Truncated fixed-length body reports UnexpectedEof.
    var trunc = serve_once([write_step("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nhi")])
    var resp = direct_get(port_of(trunc.port, "/trunc"))
    var eof = False
    try:
        _ = resp.read_to_end_limited(64)
    except e:
        eof = e.kind == HttpErrorKind.Io and e.io_kind == IoErrorKind.UnexpectedEof
    assert_true(eof)
    trunc.join()


def test_review_regressions_deadlines_cidr_connect_1xx_framing_extensions_and_header_count() raises:
    # Expired connect_deadline is caught right after tls.connect instead of being reset to header_timeout.
    var slow_srv = serve_once([hold_step(300)], False)
    var slow_client = Client[NoTls].with_config(
        ClientConfig.new()
        .proxy(ProxyConfig(ProxyKind.NoProxy))
        .connect_timeout(40 * MS)
        .header_timeout(5 * SEC)
        .timeout(5 * SEC)
    ).with_tls(SlowTls(120))
    var slow_timeout = False
    try:
        _ = slow_client.get(String("https://127.0.0.1:", slow_srv.port, "/slow-tls"))
    except e:
        slow_timeout = e.kind == HttpErrorKind.Timeout
    assert_true(slow_timeout)
    slow_srv.join()

    # NO_PROXY IPv4 and IPv6 CIDR prefixes (including /0 and out-of-range masks).
    assert_true(matches_no_proxy("10.0.0.0/8", "10.25.3.4", 443))
    assert_false(matches_no_proxy("10.0.0.0/8", "11.0.0.1", 443))
    assert_true(matches_no_proxy("192.168.0.0/16", "192.168.42.9", 80))
    assert_false(matches_no_proxy("192.168.0.0/16", "192.169.0.1", 80))
    assert_true(matches_no_proxy("0.0.0.0/0", "203.0.113.5", 443))
    assert_false(matches_no_proxy("0.0.0.0/0", "::1", 443))
    assert_true(matches_no_proxy("fc00::/7", "fd12:3456::1", 443))
    assert_false(matches_no_proxy("fc00::/7", "fe00::1", 443))
    assert_true(matches_no_proxy("fe80::/10", "febf::1", 443))
    assert_false(matches_no_proxy("fe80::/10", "fec0::1", 443))
    assert_true(matches_no_proxy("::1/128", "::1", 8443))
    assert_false(matches_no_proxy("::1/128", "::2", 8443))
    assert_true(matches_no_proxy("::/0", "2001:db8::1", 443))
    assert_false(matches_no_proxy("10.0.0.0/33", "10.0.0.1", 80))
    assert_false(matches_no_proxy("::1/129", "::1", 80))
    assert_false(matches_no_proxy("10.0.0.0/8", "example.com", 80))

    # CONNECT skips 1xx interim responses before 200 Connection Established.
    var p_srv = serve_once([
        write_step("HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 Connection Established\r\n\r\n"),
        read_head_step(),
        write_step("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"),
    ])
    var proxy_client = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig.with_url(String("http://127.0.0.1:", p_srv.port))).timeout(5 * SEC)
    ).with_tls(RecordingTls())
    var resp = proxy_client.get("https://target.example/interim")
    assert_equal(text_of(resp.read_to_end_limited(16)), "ok")
    p_srv.join()

    # parse_response_head reports BodyFraming::None directly for 1xx, 204, and 304.
    var nobody = List[String]()
    nobody.append("HTTP/1.1 100 Continue\r\n\r\n")
    nobody.append("HTTP/1.1 204 No Content\r\nContent-Length: 10\r\n\r\n")
    nobody.append("HTTP/1.1 304 Not Modified\r\nContent-Length: 42\r\n\r\n")
    for i in range(len(nobody)):
        var head = parse_response_head(bytes_of(nobody[i]), 16)
        assert_true(head.framing.kind == FramingKind.NoBody)

    # RFC 9112 section 7.1.1 chunk extensions: quoted escapes allowed, malformed forms rejected.
    var ok_ext = ChunkedReader[ScriptedReader](ScriptedReader.whole(bytes_of('2;a="x\\"y\\\\;z";flag\r\nhi\r\n0\r\n\r\n')))
    var out = List[UInt8]()
    assert_false(Bool(read_all_chunked(ok_ext, out)))
    assert_equal(text_of(out), "hi")
    var bad_ext = List[String]()
    bad_ext.append("2;\r\nhi\r\n0\r\n\r\n")
    bad_ext.append("2; \r\nhi\r\n0\r\n\r\n")
    bad_ext.append("2;a=\r\nhi\r\n0\r\n\r\n")
    bad_ext.append("2;=1\r\nhi\r\n0\r\n\r\n")
    bad_ext.append('2;a="unterminated\r\nhi\r\n0\r\n\r\n')
    bad_ext.append('2;a="escaped\\"\r\nhi\r\n0\r\n\r\n')
    bad_ext.append('2;a="1"extra\r\nhi\r\n0\r\n\r\n')
    bad_ext.append("2;a=1 \r\nhi\r\n0\r\n\r\n")
    for i in range(len(bad_ext)):
        assert_true(kind_is(chunk_error(bad_ext[i]), IoErrorKind.InvalidData))

    # Generated headers (Host, Connection, User-Agent, Content-Length) count toward max_headers.
    var decoy = listen_nonblocking_loopback()
    var d_port = decoy[1]
    var tight = Client[NoTls].with_config(
        ClientConfig.new().proxy(ProxyConfig(ProxyKind.NoProxy)).user_agent("ua/1").max_headers(3)
    )
    var too_many = False
    var count = 0
    var max_seen = 0
    try:
        _ = tight.send(Request.post(String("http://127.0.0.1:", d_port, "/p")).with_body(bytes_of("x")))
    except e:
        too_many = e.kind == HttpErrorKind.TooManyHeaders
        count = e.count
        max_seen = e.max
    assert_true(too_many)
    assert_equal(count, 4)
    assert_equal(max_seen, 3)
    var would_block = False
    try:
        _ = tcp_accept(decoy[0].raw())
    except e:
        would_block = e.kind == IoErrorKind.WouldBlock
    assert_true(would_block)


def test_guards_overreporting_readers_geometric_read_head_and_duplicate_host() raises:
    # read_head over a reader that reports more bytes than asked for.
    var bad_head = Conn.memory(List[UInt8](), True, False)
    var seed = List[UInt8]()
    var head_invalid = False
    try:
        _ = read_head(bad_head, seed, 64)
    except e:
        head_invalid = e.kind == HttpErrorKind.Io and e.io_kind == IoErrorKind.InvalidData
    assert_true(head_invalid)

    for prefix in ["", "4\r\n"]:
        var r = ChunkedReader[Conn](Conn.memory(bytes_of(prefix), True, False))
        var out = List[UInt8](length=16, fill=0)
        for _ in range(2):
            var invalid = False
            try:
                _ = r.read(out, 16)
            except e:
                invalid = e.kind == IoErrorKind.InvalidData
            assert_true(invalid)

    # Over-reporting write, fixed-length BodyReader, and UntilEof read_to_end_limited counts.
    var url = String("https://127.0.0.1:", listen_nonblocking_loopback()[1], "/")
    var over_write_err = False
    var over_client = direct_client().with_tls(BogusTls("", True))
    try:
        _ = over_client.get(url)
    except e:
        over_write_err = e.kind == HttpErrorKind.Io and e.io_kind == IoErrorKind.InvalidData
    assert_true(over_write_err)

    var fixed_client = direct_client().with_tls(BogusTls("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n", False))
    var fixed_resp = fixed_client.get(url)
    var out = List[UInt8](length=16, fill=0)
    var fixed_invalid = False
    try:
        _ = fixed_resp.body.read(out, 16)
    except e:
        fixed_invalid = e.kind == IoErrorKind.InvalidData
    assert_true(fixed_invalid)
    var second_fails = False
    try:
        _ = fixed_resp.body.read(out, 16)
    except e:
        second_fails = True
    assert_true(second_fails)

    var eof_client = direct_client().with_tls(BogusTls("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n", False))
    var eof_resp = eof_client.get(url)
    var eof_invalid = False
    try:
        _ = eof_resp.read_to_end_limited(4)
    except e:
        eof_invalid = e.kind == HttpErrorKind.Io and e.io_kind == IoErrorKind.InvalidData
    assert_true(eof_invalid)

    # Geometric growth for read_head across 32 KiB+ headers, clamped to max_header_bytes.
    var big_head = String("HTTP/1.1 200 OK\r\nX-Pad: ", big_string("a", 32 * 1024), "\r\n\r\n")
    var wire = bytes_of(big_head + "tail")
    for limit in [64 * 1024, 40 * 1024]:
        var cursor = Conn.memory(wire.copy(), False, False)
        var s2 = List[UInt8]()
        var got = read_head(cursor, s2, limit)
        assert_equal(text_of(got), big_head)
        assert_equal(text_of(s2), "tail")

    # Duplicate Host headers (case-insensitive) are rejected before dialing.
    var decoy = listen_nonblocking_loopback()
    var dup = Request.get(String("http://127.0.0.1:", decoy[1], "/")).header("Host", "a.example").header("host", "b.example")
    var dup_err = False
    try:
        _ = direct_send(dup)
    except e:
        dup_err = e.kind == HttpErrorKind.InvalidHeader
    assert_true(dup_err)
    var would_block = False
    try:
        _ = tcp_accept(decoy[0].raw())
    except e:
        would_block = e.kind == IoErrorKind.WouldBlock
    assert_true(would_block)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
