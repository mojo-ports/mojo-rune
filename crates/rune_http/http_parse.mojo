# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strict RFC 9112 HTTP/1.1 status-line and response header parser."""

from rune_http.http_error import HttpError
from rune_http.http_headers import slice_bytes, Header, Headers, is_tchar, is_valid_field_value, read_head, trim_ows
from rune_http.http_io import ByteReader
from rune_http.http_url import to_ascii_lowercase

comptime MAX_INTERIM_RESPONSES = 8


enum HttpVersion(Copyable, ImplicitlyCopyable, Equatable):
    case Http10
    case Http11


enum FramingKind(Copyable, ImplicitlyCopyable, Equatable):
    case NoBody
    case ContentLength
    case Chunked
    case UntilEof


struct BodyFraming(Copyable, Equatable):
    """kind plus the declared length (valid for ContentLength)."""

    var kind: FramingKind
    var length: UInt64

    def __init__(out self, kind: FramingKind, length: UInt64 = 0):
        self.kind = kind
        self.length = length

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and (self.kind != FramingKind.ContentLength or self.length == other.length)


struct ParsedHead(Copyable):
    var version: HttpVersion
    var status: Int
    var reason: String
    var headers: Headers
    var has_content_length: Bool
    var content_length: UInt64
    var framing: BodyFraming

    def __init__(out self, version: HttpVersion, status: Int, reason: String):
        self.version = version
        self.status = status
        self.reason = reason
        self.headers = Headers()
        self.has_content_length = False
        self.content_length = 0
        self.framing = BodyFraming(FramingKind.UntilEof)


enum TeKind(Copyable, ImplicitlyCopyable, Equatable):
    case NoTe
    case Chunked
    case Unsupported


def find_crlf(bytes: Span[mut=False, UInt8, _]) -> Int:
    if len(bytes) < 2:
        return -1
    for i in range(len(bytes) - 1):
        if bytes[i] == 13 and bytes[i + 1] == 10:
            return i
    return -1


def bytes_to_string_utf8(bytes: Span[mut=False, UInt8, _]) -> Optional[String]:
    """Some(string) when valid UTF-8, mirroring std::str::from_utf8."""
    var i = 0
    var n = len(bytes)
    while i < n:
        var b = Int(bytes[i])
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if b < 0x80:
            i += 1
            continue
        elif b >= 0xC2 and b <= 0xDF:
            need = 1
        elif b == 0xE0:
            need = 2
            lo = 0xA0
        elif b >= 0xE1 and b <= 0xEC:
            need = 2
        elif b == 0xED:
            need = 2
            hi = 0x9F
        elif b >= 0xEE and b <= 0xEF:
            need = 2
        elif b == 0xF0:
            need = 3
            lo = 0x90
        elif b >= 0xF1 and b <= 0xF3:
            need = 3
        elif b == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return None
        if i + need >= n:
            return None
        var c1 = Int(bytes[i + 1])
        if c1 < lo or c1 > hi:
            return None
        for k in range(2, need + 1):
            var c = Int(bytes[i + k])
            if c < 0x80 or c > 0xBF:
                return None
        i += need + 1
    return String(unsafe_from_utf8=bytes)


def decode_field_text(bytes: Span[mut=False, UInt8, _]) -> String:
    """UTF-8 when valid, otherwise each byte widened as ISO-8859-1."""
    var s = bytes_to_string_utf8(bytes)
    if s:
        return s.value()
    var out = String()
    for b in bytes:
        out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))
    return out^


def parse_status_line(line: Span[mut=False, UInt8, _], mut version: HttpVersion, mut status: Int, mut reason: String) raises HttpError:
    if len(line) < 12:
        raise HttpError.invalid_response("HTTP status line is too short")
    var v = String(unsafe_from_utf8=Span(line)[0:8])
    if v == "HTTP/1.1":
        version = HttpVersion.Http11
    elif v == "HTTP/1.0":
        version = HttpVersion.Http10
    else:
        raise HttpError.invalid_response("unsupported or malformed HTTP version in status line")
    if line[8] != 32:
        raise HttpError.invalid_response("expected SP after HTTP version in status line")
    for i in range(9, 12):
        if not (line[i] >= 48 and line[i] <= 57):
            raise HttpError.invalid_response("HTTP status code must be three ASCII digits")
    status = Int(line[9] - 48) * 100 + Int(line[10] - 48) * 10 + Int(line[11] - 48)
    if status < 100 or status > 599:
        raise HttpError.invalid_response(String("HTTP status code out of range: ", status))
    var reason_start: Int
    if len(line) == 12:
        reason_start = 12
    elif line[12] == 32:
        reason_start = 13
    else:
        raise HttpError.invalid_response("expected SP or CRLF after HTTP status code")
    var reason_bytes = slice_bytes(line, reason_start, len(line))
    if not is_valid_field_value(Span(reason_bytes)):
        raise HttpError.invalid_response("HTTP reason phrase contains disallowed control byte")
    reason = decode_field_text(Span(reason_bytes))


def parse_content_length(value: Span[mut=False, UInt8, _], mut has: Bool, mut slot: UInt64) raises HttpError:
    var start = 0
    var n = len(value)
    while True:
        var end = start
        while end < n and value[end] != 44:
            end += 1
        var digits = trim_ows(Span(value)[start:end])
        var bad = len(digits) == 0
        for d in Span(digits):
            if not (d >= 48 and d <= 57):
                bad = True
        if bad:
            raise HttpError.invalid_response("malformed Content-Length header")
        var parsed: UInt64 = 0
        for d in Span(digits):
            var dv = UInt64(d - 48)
            if parsed > (UInt64.max - dv) // 10:
                raise HttpError.invalid_response("Content-Length overflows u64")
            parsed = parsed * 10 + dv
        if has and slot != parsed:
            raise HttpError.invalid_response(String("conflicting Content-Length headers (", slot, " vs ", parsed, ")"))
        has = True
        slot = parsed
        if end >= n:
            break
        start = end + 1


def parse_transfer_encoding(value: Span[mut=False, UInt8, _], mut state: TeKind, mut codings: List[String]) raises HttpError:
    var saw_token = False
    var start = 0
    var n = len(value)
    while True:
        var end = start
        while end < n and value[end] != 44:
            end += 1
        var token = trim_ows(Span(value)[start:end])
        if len(token) > 0:
            for t in Span(token):
                if not is_tchar(t):
                    raise HttpError.invalid_response("malformed Transfer-Encoding header")
            saw_token = True
            var lower = to_ascii_lowercase(String(unsafe_from_utf8=Span(token)))
            if state == TeKind.NoTe and lower == "chunked":
                state = TeKind.Chunked
            elif state == TeKind.NoTe:
                state = TeKind.Unsupported
                codings.append(lower)
            elif state == TeKind.Chunked:
                state = TeKind.Unsupported
                codings.append("chunked")
                codings.append(lower)
            else:
                codings.append(lower)
        if end >= n:
            break
        start = end + 1
    if not saw_token:
        raise HttpError.invalid_response("malformed Transfer-Encoding header")


def parse_response_head_inner(raw: Span[mut=False, UInt8, _], max_headers: Int, is_connect: Bool) raises HttpError -> ParsedHead:
    var n = len(raw)
    if n < 4 or raw[n - 4] != 13 or raw[n - 3] != 10 or raw[n - 2] != 13 or raw[n - 1] != 10:
        raise HttpError.invalid_response("response head missing CRLFCRLF terminator")
    var head = slice_bytes(raw, 0, n - 4)
    var version = HttpVersion.Http11
    var status = 0
    var reason = String()
    var sl = find_crlf(head)
    var rest_start: Int
    if sl >= 0:
        parse_status_line(Span(head)[0:sl], version, status, reason)
        rest_start = sl + 2
    else:
        parse_status_line(Span(head), version, status, reason)
        rest_start = len(head)
    var connect_2xx = is_connect and status >= 200 and status <= 299
    var out = ParsedHead(version, status, reason)
    var te = TeKind.NoTe
    var codings = List[String]()
    var has_cl = False
    var cl: UInt64 = 0
    var pos = rest_start
    var nentries = 0
    while pos < len(head):
        var p = find_crlf(Span(head)[pos : len(head)])
        var line: List[UInt8]
        if p >= 0:
            line = slice_bytes(head, pos, pos + p)
            pos = pos + p + 2
        else:
            line = slice_bytes(head, pos, len(head))
            pos = len(head)
        if len(line) == 0:
            raise HttpError.invalid_response("unexpected empty line inside response headers")
        if line[0] == 32 or line[0] == 9:
            raise HttpError.invalid_response("obsolete header folding (obs-fold) is not allowed")
        var colon = -1
        for i in range(len(line)):
            if line[i] == 58:
                colon = i
                break
        if colon < 0:
            raise HttpError.invalid_response("response header line missing ':' separator")
        var name_bytes = slice_bytes(line, 0, colon)
        var name_ok = len(name_bytes) > 0
        for c in Span(name_bytes):
            if not is_tchar(c):
                name_ok = False
        if not name_ok:
            raise HttpError.invalid_response("response header name is empty or contains invalid bytes")
        if nentries >= max_headers:
            raise HttpError.too_many_headers(nentries + 1, max_headers)
        var trimmed = trim_ows(Span(line)[colon + 1 : len(line)])
        if not is_valid_field_value(Span(trimmed)):
            raise HttpError.invalid_response("response header value contains disallowed control byte")
        var name = String(unsafe_from_utf8=name_bytes)
        if not connect_2xx:
            var lname = to_ascii_lowercase(name)
            if lname == "transfer-encoding":
                if version == HttpVersion.Http10:
                    raise HttpError.invalid_response("Transfer-Encoding is not permitted in HTTP/1.0 responses")
                parse_transfer_encoding(Span(trimmed), te, codings)
            elif lname == "content-length":
                parse_content_length(Span(trimmed), has_cl, cl)
        out.headers.entries.append(Header(name, decode_field_text(Span(trimmed))))
        nentries += 1
    var is_bodyless = connect_2xx or (status >= 100 and status <= 199) or status == 204 or status == 304
    out.has_content_length = has_cl
    out.content_length = cl
    if te != TeKind.NoTe and has_cl:
        raise HttpError.invalid_response("response contains both Transfer-Encoding and Content-Length")
    if te != TeKind.NoTe and is_bodyless:
        out.framing = BodyFraming(FramingKind.NoBody)
    elif te == TeKind.Chunked:
        out.framing = BodyFraming(FramingKind.Chunked)
    elif te == TeKind.Unsupported:
        var joined = String()
        for i in range(len(codings)):
            if i > 0:
                joined += ", "
            joined += codings[i]
        raise HttpError.invalid_response(String("unsupported Transfer-Encoding: ", joined))
    elif is_bodyless:
        out.framing = BodyFraming(FramingKind.NoBody)
    elif has_cl:
        out.framing = BodyFraming(FramingKind.ContentLength, cl)
    else:
        out.framing = BodyFraming(FramingKind.UntilEof)
    return out^


def parse_response_head(raw: Span[mut=False, UInt8, _], max_headers: Int) raises HttpError -> ParsedHead:
    return parse_response_head_inner(raw, max_headers, False)


def read_response_head_inner[R: ByteReader](mut reader: R, mut seed: List[UInt8], max_header_bytes: Int, max_headers: Int, is_connect: Bool) raises HttpError -> ParsedHead:
    var interim_count = 0
    while True:
        var raw = read_head(reader, seed, max_header_bytes)
        var parsed = parse_response_head_inner(Span(raw), max_headers, is_connect)
        if parsed.status >= 100 and parsed.status <= 199 and parsed.status != 101:
            interim_count += 1
            if interim_count > MAX_INTERIM_RESPONSES:
                raise HttpError.invalid_response("too many 1xx interim responses")
            continue
        return parsed^


def read_final_response_head[R: ByteReader](mut reader: R, mut seed: List[UInt8], max_header_bytes: Int, max_headers: Int) raises HttpError -> ParsedHead:
    return read_response_head_inner(reader, seed, max_header_bytes, max_headers, False)


def read_connect_response_head[R: ByteReader](mut reader: R, mut seed: List[UInt8], max_header_bytes: Int, max_headers: Int) raises HttpError -> ParsedHead:
    return read_response_head_inner(reader, seed, max_header_bytes, max_headers, True)
