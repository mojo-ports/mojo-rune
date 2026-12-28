# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/headers_fast_tests.rs, proxy_tests.rs and tests/http11.rs (pure parts)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the socket-free rune-http tests. The socket tests are in test_http11.mojo and
test_https_proxy.mojo. The SWAR/LUT parity tests are not ported (no SWAR or BYTE_CLASS table exists
in the Mojo port); the byte-class test is kept as a count check against the reference predicates."""

from std.collections import Dict
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_http.http_chunked import ChunkedReader
from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_headers import (
    Headers, find_header_end, is_field_value_byte, is_ows, is_tchar, is_valid_field_value, read_head,
    validate_header_name, validate_header_value,
)
from rune_http.http_io import ByteReader, ScriptedReader
from rune_http.http_message import Method, Request, build_request_head, validate_request_headers
from rune_http.http_parse import BodyFraming, FramingKind, find_crlf, parse_response_head
from rune_http.http_proxy import (
    ProxyConfig, ProxyKind, establish_connect_tunnel, matches_no_proxy, parse_proxy_url, resolve_proxy_with,
)
from rune_http.http_url import Scheme, Url


def bytes_of(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def head_err(raw: List[UInt8], maxh: Int) -> Optional[HttpError]:
    try:
        _ = parse_response_head(Span(raw), maxh)
    except e:
        return e^
    return None


def head_msg(raw: String, maxh: Int = 16) raises -> String:
    var e = head_err(bytes_of(raw), maxh)
    assert_true(Bool(e))
    assert_true(e.value().kind == HttpErrorKind.InvalidResponse)
    return e.value().msg


def hname_msg(s: String) raises -> String:
    try:
        validate_header_name(s)
    except e:
        assert_true(e.kind == HttpErrorKind.InvalidHeader)
        return e.msg
    return "OK"


def hval_msg(s: String) raises -> String:
    try:
        validate_header_value(s)
    except e:
        assert_true(e.kind == HttpErrorKind.InvalidHeader)
        return e.msg
    return "OK"


def url_err(raw: String) -> Optional[HttpError]:
    try:
        _ = Url.parse(raw)
    except e:
        return e^
    return None


def proxy_err(raw: String) -> Optional[HttpError]:
    try:
        _ = parse_proxy_url(raw)
    except e:
        return e^
    return None


def ref_tchar(b: Int) -> Bool:
    if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
        return True
    return b in (33, 35, 36, 37, 38, 39, 42, 43, 45, 46, 94, 95, 96, 124, 126)


def ref_field_ascii(b: Int) -> Bool:
    return b == 9 or b == 32 or (b >= 33 and b <= 126)


def test_byte_class_matches_rfc9110_across_all_bytes() raises:
    var tchar = 0
    var ows = 0
    var value = 0
    for i in range(256):
        var b = UInt8(i)
        assert_equal(is_tchar(b), ref_tchar(i))
        assert_equal(is_ows(b), i == 32 or i == 9)
        assert_equal(is_field_value_byte(b), i == 9 or (i >= 0x20 and i != 0x7F))
        tchar += 1 if ref_tchar(i) else 0
        ows += 1 if (i == 32 or i == 9) else 0
        value += 1 if is_field_value_byte(b) else 0
    assert_equal(tchar, 77)
    assert_equal(ows, 2)
    assert_equal(value, 224)


def naive_end(b: List[UInt8]) -> Int:
    if len(b) < 4:
        return -1
    for i in range(len(b) - 3):
        if b[i] == 13 and b[i + 1] == 10 and b[i + 2] == 13 and b[i + 3] == 10:
            return i
    return -1


def test_find_header_end_and_crlf_samples() raises:
    var samples = List[String]()
    samples.append("")
    samples.append("\r")
    samples.append("\n")
    samples.append("\r\n")
    samples.append("\r\n\r")
    samples.append("\n\r\n\r\n")
    samples.append("\n\r\n\r\nxxx")
    samples.append("\r\n\r\r\n\r\n")
    samples.append("\r\n\r\n\r\n")
    samples.append("\r\r\n")
    samples.append("\n\r\r\n")
    samples.append("0123456\r\n")
    samples.append("0123456\r")
    samples.append("\n\n\n\n\n\n\n\n")
    samples.append("\r\r\r\r\r\r\r\r")
    for s in samples:
        var b = bytes_of(s)
        assert_equal(find_header_end(Span(b)), naive_end(b))
    assert_equal(find_header_end(Span(bytes_of("\n\r\n\r\n"))), 1)
    assert_equal(find_crlf(Span(bytes_of("\r\r\n"))), 1)
    assert_equal(find_crlf(Span(bytes_of("0123456\r"))), -1)
    var r = ScriptedReader.whole(bytes_of("HTTP/1.1 200 OK\r\nX-Pad: 0123456\r\n\r\nbody"))
    var seed = List[UInt8]()
    var head = read_head(r, seed, 128)
    assert_equal(String(unsafe_from_utf8=head), "HTTP/1.1 200 OK\r\nX-Pad: 0123456\r\n\r\n")
    assert_equal(String(unsafe_from_utf8=seed), "body")


def test_validate_header_name_and_value_preserve_exact_errors() raises:
    assert_equal(hname_msg(""), "header name must not be empty")
    assert_equal(hval_msg(""), "OK")
    assert_equal(hval_msg("text/plain;\tcharset=utf-8"), "OK")
    var prefixes = List[String]()
    prefixes.append("")
    prefixes.append("X")
    prefixes.append("ABCD")
    prefixes.append("ABCDEFG")
    prefixes.append("ABCDEFGH")
    prefixes.append("ABCDEFGHIJ")
    for prefix in prefixes:
        for b in range(128):
            var s = String(prefix)
            s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))
            var hex = String("0x")
            comptime digits = "0123456789ABCDEF"
            hex += String(unsafe_from_utf8=[digits.as_bytes()[b >> 4], digits.as_bytes()[b & 15]])
            if ref_tchar(b):
                assert_equal(hname_msg(s), "OK")
            elif b == 13 or b == 10:
                assert_equal(hname_msg(s), "header name contains CR or LF")
            else:
                assert_equal(hname_msg(s), String("header name contains disallowed byte ", hex))
            if ref_field_ascii(b):
                assert_equal(hval_msg(s), "OK")
            elif b == 13 or b == 10:
                assert_equal(hval_msg(s), "header value contains CR or LF")
            else:
                assert_equal(hval_msg(s), String("header value contains disallowed byte ", hex))
        var non_ascii = String(prefix, "caf\u00e9")
        assert_equal(hname_msg(non_ascii), "header name contains disallowed byte 0xC3")
        assert_equal(hval_msg(non_ascii), "header value contains disallowed byte 0xC3")
    assert_equal(hval_msg("0123\r\x0067"), "header value contains CR or LF")
    assert_equal(hval_msg("0123\x00\r67"), "header value contains disallowed byte 0x00")
    assert_equal(hval_msg("01234\u00e9\r9"), "header value contains disallowed byte 0xC3")
    assert_equal(hval_msg("01234567\r\x00"), "header value contains CR or LF")
    assert_equal(hval_msg("01234567\x00\r"), "header value contains disallowed byte 0x00")
    assert_equal(hval_msg("01234567\u00e9\r"), "header value contains disallowed byte 0xC3")


def test_parse_response_head_transfer_encoding() raises:
    for raw in [
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: CHUNKED\r\n\r\n",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: , , ChUnKeD , \r\n\r\n",
    ]:
        var b = bytes_of(raw)
        var h = parse_response_head(Span(b), 16)
        assert_true(h.framing.kind == FramingKind.Chunked)
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, chunked\r\n\r\n"), "unsupported Transfer-Encoding: chunked, chunked")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: CHUNKED\r\nTransfer-Encoding: chunked\r\n\r\n"), "unsupported Transfer-Encoding: chunked, chunked")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: GZIP, CHUNKED\r\n\r\n"), "unsupported Transfer-Encoding: gzip, chunked")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, deflate\r\n\r\n"), "unsupported Transfer-Encoding: chunked, deflate")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: , \r\n\r\n"), "malformed Transfer-Encoding header")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: \r\n\r\n"), "malformed Transfer-Encoding header")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, bad token\r\n\r\n"), "malformed Transfer-Encoding header")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip\r\nContent-Length: 5\r\n\r\n"), "response contains both Transfer-Encoding and Content-Length")
    assert_equal(head_msg("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n"), "response contains both Transfer-Encoding and Content-Length")
    assert_equal(head_msg("HTTP/1.0 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"), "Transfer-Encoding is not permitted in HTTP/1.0 responses")


def pair(a: Int, b: Int) -> List[UInt8]:
    var l = List[UInt8]()
    l.append(UInt8(a))
    if b >= 0:
        l.append(UInt8(b))
    return l^


def test_parse_response_head_obs_text_and_limits() raises:
    # Latin-1 bytes are given as raw byte lists (a Mojo string literal would be UTF-8).
    var raw = List[UInt8]()
    raw.extend(bytes_of("HTTP/1.1 200 Caf"))
    raw.append(0xE9)
    raw.extend(bytes_of("\t01234567\r\nX-Lat: \t01234567\t"))
    raw.append(0x80)
    raw.append(0xE9)
    raw.append(0xFF)
    raw.extend(bytes_of("\t \r\nX-Utf: caf"))
    raw.append(0xC3)
    raw.append(0xA9)
    raw.extend(bytes_of("\t01234567\r\n\r\n"))
    var ok = parse_response_head(Span(raw), 16)
    assert_equal(ok.reason, "Caf\u00e9\t01234567")
    assert_equal(ok.headers.get("x-lat").value(), "01234567\t\u0080\u00e9\u00ff")
    assert_equal(ok.headers.get("x-utf").value(), "caf\u00e9\t01234567")
    var bad = List[List[UInt8]]()
    var tails = List[List[UInt8]]()
    tails.append(pair(0xFF, 0x00))
    tails.append(pair(0xFF, 0x00))
    tails.append(pair(0x7F, 0xFF))
    tails.append(pair(0x1F, -1))
    for tail in tails:
        var b = bytes_of("HTTP/1.1 200 OK\r\nX-Lat: 01234567")
        b.extend(tail.copy())
        b.extend(bytes_of("\r\n\r\n"))
        bad.append(b^)
    for b in bad:
        var e = head_err(b.copy(), 16)
        assert_true(Bool(e))
        assert_equal(e.value().msg, "response header value contains disallowed control byte")
    var reason_bad = bytes_of("HTTP/1.1 200 01234567")
    reason_bad.append(0xFF)
    reason_bad.append(0x7F)
    reason_bad.extend(bytes_of("\r\n\r\n"))
    var re = head_err(reason_bad, 16)
    assert_equal(re.value().msg, "HTTP reason phrase contains disallowed control byte")

    var bare = bytes_of("HTTP/1.1 200 OK\r\n\r\n")
    var one = bytes_of("HTTP/1.1 200 OK\r\nX-A: 1\r\n\r\n")
    var two = bytes_of("HTTP/1.1 200 OK\r\nX-A: 1\r\nX-B: 2\r\n\r\n")
    assert_true(parse_response_head(Span(bare), 0).headers.is_empty())
    var e0 = head_err(one, 0)
    assert_true(e0.value().kind == HttpErrorKind.TooManyHeaders)
    assert_equal(e0.value().count, 1)
    assert_equal(e0.value().max, 0)
    assert_equal(parse_response_head(Span(one), 1).headers.len(), 1)
    var e1 = head_err(two, 1)
    assert_equal(e1.value().count, 2)
    assert_equal(e1.value().max, 1)
    assert_equal(parse_response_head(Span(two), 1 << 62).headers.len(), 2)


def test_smuggling_and_framing_heads() raises:
    for bad in [
        "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: 5, 6\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: +5\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: \r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: 99999999999999999999999\r\n\r\n",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, chunked\r\n\r\n",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked, chunked\r\n\r\n",
        "HTTP/1.0 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length : 5\r\n\r\n",
        "HTTP/1.1 200 OK\r\nX-Fold: a\r\n b\r\n\r\n",
        "HTTP/1.1 200 OK\r\nX-Bare: a\nb\r\n\r\n",
        "HTTP/2.0 200 OK\r\n\r\n",
        "HTTP/1.1 999 Odd\r\n\r\n",
    ]:
        var e = head_err(bytes_of(bad), 32)
        assert_true(Bool(e))
        assert_true(e.value().kind == HttpErrorKind.InvalidResponse)
    var dup = bytes_of("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 5\r\n\r\n")
    var p = parse_response_head(Span(dup), 32)
    assert_true(p.has_content_length)
    assert_equal(p.content_length, UInt64(5))
    for raw in [
        "HTTP/1.1 100 Continue\r\n\r\n",
        "HTTP/1.1 204 No Content\r\nContent-Length: 10\r\n\r\n",
        "HTTP/1.1 304 Not Modified\r\nContent-Length: 42\r\n\r\n",
    ]:
        var b = bytes_of(raw)
        assert_true(parse_response_head(Span(b), 16).framing.kind == FramingKind.NoBody)


struct FlakyReader(ByteReader):
    var data: List[UInt8]
    var pos: Int
    var step: Int
    var would_blocks: Int
    var interrupts: Int

    def __init__(out self, data: List[UInt8]):
        self.data = data.copy()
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
        out[0] = self.data[self.pos]
        self.pos += 1
        return 1


struct BogusCountReader(ByteReader):
    var prefix: List[UInt8]
    var pos: Int

    def __init__(out self, prefix: String):
        self.prefix = bytes_of(prefix)
        self.pos = 0

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        if self.pos < len(self.prefix):
            var take = min(max, len(self.prefix) - self.pos)
            for i in range(take):
                out[i] = self.prefix[self.pos + i]
            self.pos += take
            return take
        return max + 1


def drain[R: ByteReader](mut r: ChunkedReader[R], mut out: List[UInt8]) -> Optional[IoError]:
    """Mirrors read_to_end: returns the first non-Interrupted error."""
    var buf = List[UInt8](length=64, fill=0)
    while True:
        try:
            var n = r.read(buf, 64)
            if n == 0:
                return None
            for i in range(n):
                out.append(buf[i])
        except e:
            if e.kind == IoErrorKind.Interrupted:
                continue
            return e^


def chunk_err(wire: String, ml: Int = 8192, mt: Int = 65536) -> Optional[IoErrorKind]:
    var r = ChunkedReader(ScriptedReader.whole(bytes_of(wire)), ml, mt)
    var out = List[UInt8]()
    var e = drain(r, out)
    if e:
        return e.value().kind
    return None


def test_chunked_reader_preserves_would_block_and_interrupted_and_enforces_limits() raises:
    var wire = "5;ext=1\r\nhello\r\n7\r\n world!\r\n0\r\nX-Check: ok\r\n\r\n"
    var reader = ChunkedReader(FlakyReader(bytes_of(wire)))
    var out = List[UInt8]()
    var tmp = List[UInt8](length=2, fill=0)
    var seen_wb = 0
    var seen_intr = 0
    while True:
        try:
            var n = reader.read(tmp, 2)
            if n == 0:
                break
            for i in range(n):
                out.append(tmp[i])
        except e:
            if e.kind == IoErrorKind.WouldBlock:
                seen_wb += 1
            elif e.kind == IoErrorKind.Interrupted:
                seen_intr += 1
            else:
                assert_true(False)
    assert_true(reader.is_done())
    assert_equal(String(unsafe_from_utf8=out), "hello world!")
    assert_equal(seen_wb, reader.inner.would_blocks)
    assert_equal(seen_intr, reader.inner.interrupts)
    assert_true(seen_wb > 10 and seen_intr > 10)

    assert_true(chunk_err("5;extension=toolong\r\nhello\r\n0\r\n\r\n", 8, 64).value() == IoErrorKind.InvalidData)
    assert_true(chunk_err("0\r\nX-Long: 1234567890\r\n\r\n", 64, 12).value() == IoErrorKind.InvalidData)
    assert_true(chunk_err("10000000000000000\r\n").value() == IoErrorKind.InvalidData)
    assert_true(chunk_err("5\r\nhel").value() == IoErrorKind.UnexpectedEof)
    assert_true(chunk_err("5\nhello\n0\n\n").value() == IoErrorKind.InvalidData)


def test_chunked_extensions() raises:
    var r = ChunkedReader(ScriptedReader.whole(bytes_of("2;a=\"x\\\"y\\\\;z\";flag\r\nhi\r\n0\r\n\r\n")))
    var out = List[UInt8]()
    assert_false(Bool(drain(r, out)))
    assert_equal(String(unsafe_from_utf8=out), "hi")
    for bad in [
        "2;\r\nhi\r\n0\r\n\r\n",
        "2; \r\nhi\r\n0\r\n\r\n",
        "2;a=\r\nhi\r\n0\r\n\r\n",
        "2;=1\r\nhi\r\n0\r\n\r\n",
        "2;a=\"unterminated\r\nhi\r\n0\r\n\r\n",
        "2;a=\"escaped\\\"\r\nhi\r\n0\r\n\r\n",
        "2;a=\"1\"extra\r\nhi\r\n0\r\n\r\n",
        "2;a=1 \r\nhi\r\n0\r\n\r\n",
    ]:
        assert_true(chunk_err(bad).value() == IoErrorKind.InvalidData)


def test_guards_overreporting_readers() raises:
    var bad = BogusCountReader("")
    var seed = List[UInt8]()
    var failed = False
    try:
        _ = read_head(bad, seed, 64)
    except e:
        failed = True
        assert_true(e.kind == HttpErrorKind.Io)
        assert_true(e.io_kind == IoErrorKind.InvalidData)
    assert_true(failed)
    var out = List[UInt8](length=16, fill=0)
    for prefix in ["", "4\r\n"]:
        var r = ChunkedReader(BogusCountReader(prefix))
        for _ in range(2):
            var k = IoErrorKind.Other
            try:
                _ = r.read(out, 16)
            except e:
                k = e.kind
            assert_true(k == IoErrorKind.InvalidData)


def test_read_head_big_header_and_seed_leftover() raises:
    var pad = String()
    for _ in range(32 * 1024):
        pad += "a"
    var big_head = String("HTTP/1.1 200 OK\r\nX-Pad: ", pad, "\r\n\r\n")
    var wire = bytes_of(big_head)
    wire.extend(bytes_of("tail"))
    for limit in [64 * 1024, 40 * 1024]:
        var r = ScriptedReader.whole(wire)
        var seed = List[UInt8]()
        var got = read_head(r, seed, limit)
        assert_equal(String(unsafe_from_utf8=got), big_head)
        assert_equal(String(unsafe_from_utf8=seed), "tail")
    # header larger than the limit
    var r2 = ScriptedReader.whole(wire)
    var seed2 = List[UInt8]()
    var failed = False
    try:
        _ = read_head(r2, seed2, 1000)
    except e:
        failed = True
        assert_true(e.kind == HttpErrorKind.HeaderTooLarge)
        assert_equal(e.max, 1000)
    assert_true(failed)


def env(*pairs: String) -> Dict[String, String]:
    var d = Dict[String, String]()
    var i = 0
    while i + 1 < len(pairs):
        d[String(pairs[i])] = String(pairs[i + 1])
        i += 2
    return d^


def host_of(cfg: ProxyConfig, target: Url, e: Dict[String, String]) raises -> String:
    var ep = resolve_proxy_with(cfg, target, e)
    assert_true(Bool(ep))
    return ep.value().host


def test_env_precedence_https() raises:
    var target = Url.parse("https://updates.example/manifest.json")
    var cfg = ProxyConfig(ProxyKind.FromEnv)
    var all_six = env(
        "ALL_PROXY", "http://all-upper.example:1080", "all_proxy", "http://all-lower.example:1080",
        "HTTPS_PROXY", "http://https-upper.example:8443", "https_proxy", "http://https-lower.example:8443",
        "HTTP_PROXY", "http://http-upper.example:8080", "http_proxy", "http://http-lower.example:8080",
    )
    var ep = resolve_proxy_with(cfg, target, all_six).value().copy()
    assert_equal(ep.host, "all-upper.example")
    assert_equal(ep.port, 1080)
    var ep2 = resolve_proxy_with(cfg, target, env("ALL_PROXY", "   ", "all_proxy", "https://all-lower.example", "HTTPS_PROXY", "http://https-upper.example:8443")).value().copy()
    assert_true(ep2.scheme == Scheme.Https)
    assert_equal(ep2.host, "all-lower.example")
    assert_equal(ep2.port, 443)
    assert_equal(host_of(cfg, target, env("HTTPS_PROXY", "http://https-upper.example:8443", "https_proxy", "http://https-lower.example:8443", "HTTP_PROXY", "http://http-upper.example:8080")), "https-upper.example")
    assert_equal(host_of(cfg, target, env("https_proxy", "http://https-lower.example:8443", "HTTP_PROXY", "http://http-upper.example:8080")), "https-lower.example")
    assert_equal(host_of(cfg, target, env("HTTPS_PROXY", "", "HTTP_PROXY", "http://http-upper.example:8080", "http_proxy", "http://http-lower.example:8080")), "http-upper.example")
    assert_equal(host_of(cfg, target, env("http_proxy", "http://http-lower.example:8080")), "http-lower.example")


def test_env_precedence_http_and_no_proxy_bypass() raises:
    var target = Url.parse("http://updates.example/file")
    var cfg = ProxyConfig(ProxyKind.FromEnv)
    assert_equal(host_of(cfg, target, env("HTTPS_PROXY", "https://https-only.example:8443", "HTTP_PROXY", "http://http-upper.example:8080")), "http-upper.example")
    assert_equal(host_of(cfg, target, env("ALL_PROXY", "http://all.example:3128", "HTTP_PROXY", "http://http-upper.example:8080")), "all.example")
    assert_false(Bool(resolve_proxy_with(cfg, target, env("HTTPS_PROXY", "https://https-only.example:8443"))))
    assert_false(Bool(resolve_proxy_with(cfg, target, env("ALL_PROXY", "http://all.example:3128", "NO_PROXY", "updates.example", "no_proxy", "other.example"))))
    assert_true(Bool(resolve_proxy_with(cfg, target, env("ALL_PROXY", "http://all.example:3128", "NO_PROXY", "other.example", "no_proxy", "updates.example"))))
    assert_false(Bool(resolve_proxy_with(cfg, target, env("ALL_PROXY", "http://all.example:3128", "NO_PROXY", "  ", "no_proxy", ".example"))))
    # explicit configuration
    assert_false(Bool(resolve_proxy_with(ProxyConfig(ProxyKind.NoProxy), target, env("ALL_PROXY", "http://x:1"))))
    assert_equal(host_of(ProxyConfig.with_url("http://p.example:1"), target, env()), "p.example")
    assert_false(Bool(resolve_proxy_with(ProxyConfig.url_with_no_proxy("http://p.example:1", "updates.example"), target, env())))


def test_parse_http_and_https_proxy_urls() raises:
    var d = parse_proxy_url("HTTPS://proxy.example/")
    assert_true(d.scheme == Scheme.Https)
    assert_equal(d.host, "proxy.example")
    assert_equal(d.port, 443)
    assert_false(Bool(d.auth_header))
    var a = parse_proxy_url("https://user:pass@[::1]:8443")
    assert_equal(a.host, "::1")
    assert_equal(a.port, 8443)
    assert_equal(a.auth_header.value(), "Basic dXNlcjpwYXNz")
    var h = parse_proxy_url("http://proxy.example")
    assert_true(h.scheme == Scheme.Http)
    assert_equal(h.port, 80)
    for bad in [
        "", "   ", "proxy.example:8080", "socks5://127.0.0.1:1080", "ftp://proxy.example:21",
        "https://@proxy.example:443", "https://proxy.example:443/path", "https://proxy.example:0",
    ]:
        var e = proxy_err(bad)
        assert_true(Bool(e))
        assert_true(e.value().kind == HttpErrorKind.ProxyFailed)


def test_proxy_auth_percent_decoding_and_no_proxy_edge_cases() raises:
    assert_equal(parse_proxy_url("http://corp%5Calice:p%40ss%3A1%232%20!@proxy.example:8080").auth_header.value(), "Basic Y29ycFxhbGljZTpwQHNzOjEjMiAh")
    assert_equal(parse_proxy_url("http://corp%5calice:p%40ss:1%232%20!@proxy.example:8080").auth_header.value(), "Basic Y29ycFxhbGljZTpwQHNzOjEjMiAh")
    assert_equal(parse_proxy_url("http://corp%5Calice:p%40ss@proxy.example:8080").auth_header.value(), "Basic Y29ycFxhbGljZTpwQHNz")
    assert_equal(parse_proxy_url("http://tok_123@proxy.example:8080").auth_header.value(), "Basic dG9rXzEyMzo=")
    assert_equal(parse_proxy_url("http://:s3cr3t@proxy.example:8080").auth_header.value(), "Basic OnMzY3IzdA==")
    for bad in [
        "http://a%3Ab:pass@proxy.example:8080", "http://a%3ab:pass@proxy.example:8080",
        "http://a%3Ab@proxy.example:8080", "http://user%:pass@proxy.example:8080",
        "http://user%2:pass@proxy.example:8080", "http://user%ZZ:pass@proxy.example:8080",
        "http://user:pass%@proxy.example:8080", "http://user:pass%2@proxy.example:8080",
        "http://user:pass%2G@proxy.example:8080", "http://user%00:pass@proxy.example:8080",
        "http://user%0A:pass@proxy.example:8080", "http://user:pass%0D@proxy.example:8080",
        "http://user:pass%09@proxy.example:8080", "http://user:pass%1F@proxy.example:8080",
        "http://user:pass%7F@proxy.example:8080",
    ]:
        var e = proxy_err(bad)
        assert_true(Bool(e))
        assert_true(e.value().kind == HttpErrorKind.ProxyFailed)
    assert_true(matches_no_proxy("example.com.", "example.com", 443))
    assert_true(matches_no_proxy("example.com", "example.com.", 443))
    assert_true(matches_no_proxy(".example.com.", "SUB.EXAMPLE.COM.", 443))
    assert_true(matches_no_proxy("example.com.:8080", "sub.example.com.", 8080))
    assert_false(matches_no_proxy("example.com.:8080", "sub.example.com.", 443))
    assert_false(matches_no_proxy(".", "example.com", 443))
    assert_false(matches_no_proxy("..", "example.com", 443))
    assert_false(matches_no_proxy("..", ".", 443))
    assert_false(matches_no_proxy("example.com", ".", 443))
    assert_false(matches_no_proxy("example.com", "", 443))
    assert_false(matches_no_proxy(".127.0.0.1", "127.0.0.1", 80))
    assert_false(matches_no_proxy(".::1", "::1", 443))
    assert_true(matches_no_proxy("127.0.0.1", "127.0.0.1", 80))
    assert_true(matches_no_proxy("[fc00::]/7", "fd12:3456::1", 443))
    assert_true(matches_no_proxy("[fc00::]/7", "[fd12:3456::1]", 443))
    assert_false(matches_no_proxy("[fc00::]/7", "fe00::1", 443))
    assert_false(matches_no_proxy("[fc00::]/129", "fd12::1", 443))
    assert_false(matches_no_proxy("[10.0.0.0]/8", "10.0.0.1", 80))
    assert_false(matches_no_proxy("[fc00::]/7", "example.com", 443))


def add(mut rules: List[String], mut hosts: List[String], mut ports: List[Int], r: String, h: String, p: Int):
    rules.append(r)
    hosts.append(h)
    ports.append(p)


def test_no_proxy_rejects_malformed_and_non_ipv6_brackets() raises:
    var rules = List[String]()
    var hosts = List[String]()
    var ports = List[Int]()

    add(rules, hosts, ports, "example.com", "[example.com]", 443)
    add(rules, hosts, ports, "*", "[example.com]", 443)
    add(rules, hosts, ports, "127.0.0.1", "[127.0.0.1]", 80)
    add(rules, hosts, ports, "*", "[127.0.0.1]", 80)
    add(rules, hosts, ports, "::1", "[::1", 443)
    add(rules, hosts, ports, "::1", "::1]", 443)
    add(rules, hosts, ports, "*", "[[::1]]", 443)
    add(rules, hosts, ports, "*", "example].com", 443)
    add(rules, hosts, ports, "*", "example[.com", 443)
    add(rules, hosts, ports, "*", "[]", 443)
    add(rules, hosts, ports, "[example.com]", "example.com", 443)
    add(rules, hosts, ports, "[example.com]:8080", "example.com", 8080)
    add(rules, hosts, ports, "[127.0.0.1]", "127.0.0.1", 80)
    add(rules, hosts, ports, "[127.0.0.1]:8080", "127.0.0.1", 8080)
    add(rules, hosts, ports, "[not-an-ip]", "not-an-ip", 443)
    add(rules, hosts, ports, "[::1", "::1", 443)
    add(rules, hosts, ports, "[[::1]]", "::1", 443)
    add(rules, hosts, ports, "[]", "", 443)
    for i in range(len(rules)):
        assert_false(matches_no_proxy(rules[i], hosts[i], ports[i]))
    assert_true(matches_no_proxy("[::1]", "[::1]", 443))
    assert_true(matches_no_proxy("[::1]", "::1", 443))
    assert_true(matches_no_proxy("[::1]:8443", "[::1]", 8443))
    assert_true(matches_no_proxy("::1", "[0:0:0:0:0:0:0:1]", 443))
    assert_true(matches_no_proxy("*", "[::1]", 443))
    assert_true(matches_no_proxy("[bad.example], example.com", "example.com", 443))
    # CIDR table from the review-regression test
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


def test_empty_port_normalizes_to_scheme_default() raises:
    var http = Url.parse("http://example.com:/path?q=1")
    assert_equal(http.host, "example.com")
    assert_equal(http.port, 80)
    assert_equal(http.host_header(), "example.com")
    assert_equal(http.absolute_form(), "http://example.com/path?q=1")
    var bare = Url.parse("http://example.com:")
    assert_equal(bare.port, 80)
    assert_equal(bare.path_and_query, "/")
    var https = Url.parse("https://example.com:/")
    assert_equal(https.port, 443)
    assert_equal(https.host_header(), "example.com")
    var v6 = Url.parse("http://[::1]:/v6")
    assert_equal(v6.host, "::1")
    assert_equal(v6.port, 80)
    assert_true(v6.is_ipv6)
    assert_equal(v6.host_header(), "[::1]")
    assert_equal(Url.parse("https://[::1]:").port, 443)
    assert_equal(parse_proxy_url("http://proxy.example:").port, 80)
    assert_equal(parse_proxy_url("https://proxy.example:").port, 443)
    assert_equal(parse_proxy_url("http://[::1]:").port, 80)
    for bad in [
        "http://:/", "https://:/", "http://::/", "http://example.com::/", "http://[::1]::/",
        "http://[]:/", "http://example.com:0/", "http://example.com:+80/",
    ]:
        var e = url_err(bad)
        assert_true(Bool(e))
        assert_true(e.value().kind == HttpErrorKind.InvalidUrl)
    for bad in ["http://:", "http://::"]:
        var e = proxy_err(bad)
        assert_true(Bool(e))
        assert_true(e.value().kind == HttpErrorKind.ProxyFailed)


def test_url_parse_and_formatting() raises:
    var u = Url.parse("HTTPS://Example.COM:8443/a/b?x=1#frag")
    assert_equal(String(u), "https://example.com:8443/a/b?x=1")
    assert_equal(u.authority_with_port(), "example.com:8443")
    assert_equal(Url.parse("http://h?q").path_and_query, "/?q")
    assert_equal(Url.parse("http://[FE80::1]:9/").host, "fe80::1")
    for bad in ["", "example.com", "ftp://x/", "http://u@h/", "http://a b/", "http://a:b:c/", "http://[::1", "http://[1::2::3]/"]:
        assert_true(Bool(url_err(bad)))


def tunnel_err(target: Url, auth: Optional[String], mb: Int, mh: Int, mut stream: ScriptedReader) -> Optional[HttpError]:
    var seed = List[UInt8]()
    try:
        establish_connect_tunnel(stream, target, auth, mb, mh, seed)
    except e:
        return e^
    return None


def test_connect_tunnel_enforces_header_count_and_size_limits() raises:
    var target = Url.parse("https://target.example:443/")
    var stream = ScriptedReader.whole(List[UInt8]())
    var e1 = tunnel_err(target, None, 1024, 0, stream)
    assert_true(e1.value().kind == HttpErrorKind.TooManyHeaders)
    assert_equal(e1.value().count, 1)
    assert_equal(e1.value().max, 0)
    assert_equal(len(stream.written), 0)
    var e2 = tunnel_err(target, Optional[String]("Basic dXNlcjpwYXNz"), 1024, 1, stream)
    assert_true(e2.value().kind == HttpErrorKind.TooManyHeaders)
    assert_equal(e2.value().count, 2)
    assert_equal(e2.value().max, 1)
    assert_equal(len(stream.written), 0)
    var e3 = tunnel_err(target, Optional[String]("Basic dXNlcjpwYXNz"), 16, 8, stream)
    assert_true(e3.value().kind == HttpErrorKind.HeaderTooLarge)
    assert_equal(e3.value().max, 16)
    assert_true(e3.value().count > 16)
    assert_equal(len(stream.written), 0)


def test_connect_tunnel_handshake() raises:
    var target = Url.parse("https://[::1]:8443/")
    var reply = bytes_of("HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 Connection Established\r\nContent-Length: 9\r\n\r\nleftover")
    var s = ScriptedReader.whole(reply)
    var seed = List[UInt8]()
    establish_connect_tunnel(s, target, Optional[String]("Basic eA=="), 4096, 16, seed)
    assert_equal(String(unsafe_from_utf8=s.written), "CONNECT [::1]:8443 HTTP/1.1\r\nHost: [::1]:8443\r\nProxy-Authorization: Basic eA==\r\n\r\n")
    assert_equal(String(unsafe_from_utf8=seed), "leftover")
    var rej = ScriptedReader.whole(bytes_of("HTTP/1.1 407 Proxy Authentication Required\r\n\r\n"))
    var e = tunnel_err(target, None, 4096, 16, rej)
    assert_true(e.value().kind == HttpErrorKind.ProxyFailed)
    assert_equal(e.value().msg, "CONNECT [::1]:8443 rejected with HTTP 407 Proxy Authentication Required")
    var bad = ScriptedReader.whole(bytes_of("garbage\r\n\r\n"))
    var e2 = tunnel_err(target, None, 4096, 16, bad)
    assert_equal(e2.value().msg, "invalid CONNECT response: HTTP status line is too short")


def test_request_head_building() raises:
    var req = Request.post("http://example.com:8080/up?x=1").header("X-A", "1").with_body(bytes_of("abc"))
    var url = Url.parse(req.url)
    var ua = Optional[String]("ua/1")
    var flags = validate_request_headers(req.headers, ua, 128)
    var w = build_request_head(req, url, flags, ua, None, 65536, 128)
    assert_equal(String(unsafe_from_utf8=w), "POST /up?x=1 HTTP/1.1\r\nHost: example.com:8080\r\nConnection: close\r\nUser-Agent: ua/1\r\nX-A: 1\r\nContent-Length: 3\r\n\r\n")
    # exceeding max_headers (Host + Connection + User-Agent + Content-Length = 4 > 3)
    var tight = Request.post("http://127.0.0.1:1/p").with_body(bytes_of("x"))
    var tflags = validate_request_headers(tight.headers, ua, 3)
    var raised = False
    try:
        _ = build_request_head(tight, Url.parse(tight.url), tflags, ua, None, 65536, 3)
    except e:
        raised = True
        assert_true(e.kind == HttpErrorKind.TooManyHeaders)
        assert_equal(e.count, 4)
        assert_equal(e.max, 3)
    assert_true(raised)
    # duplicate Host and managed framing headers
    var dup = Request.get("http://h/").header("Host", "a.example").header("host", "b.example")
    var dup_err = False
    try:
        _ = validate_request_headers(dup.headers, None, 128)
    except e2:
        dup_err = True
        assert_true(e2.kind == HttpErrorKind.InvalidHeader)
    assert_true(dup_err)
    var cl = Request.get("http://h/").header("content-length", "1")
    var cl_err = False
    try:
        _ = validate_request_headers(cl.headers, None, 128)
    except e3:
        cl_err = True
        assert_equal(e3.msg, "Content-Length is managed by rune-http")
    assert_true(cl_err)
    # absolute-form through a proxy, proxy auth injected
    var proxy = parse_proxy_url("http://u:p@proxy.example:3128")
    var g = Request.get("http://example.com/x")
    var gf = validate_request_headers(g.headers, None, 128)
    var gw = build_request_head(g, Url.parse(g.url), gf, None, Optional(proxy.copy()), 65536, 128)
    assert_equal(String(unsafe_from_utf8=gw), "GET http://example.com/x HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\nProxy-Authorization: Basic dTpw\r\n\r\n")


def test_headers_map() raises:
    var h = Headers()
    h.append("X-A", "1")
    h.append("x-a", "2")
    h.set("Y", "3")
    assert_equal(h.len(), 3)
    assert_equal(h.get("X-a").value(), "1")
    var all = h.get_all("X-A")
    assert_equal(len(all), 2)
    assert_equal(all[1], "2")
    h.set("x-A", "9")
    assert_equal(h.len(), 2)
    assert_equal(h.get("x-a").value(), "9")
    h.remove("y")
    assert_false(h.contains("Y"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
