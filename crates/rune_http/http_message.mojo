# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/message.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HTTP/1.1 request and response types, and request wire-head serialization.

Deviations from Rust:
- Durations are Int nanoseconds. -1 means "not set" (Rust None); 0 is an expired timeout.
- Response.body is a public field instead of a `body()` accessor."""

from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_headers import Header, Headers, validate_header_name, validate_header_value
from rune_http.http_proxy import ProxyEndpoint
from rune_http.http_stream import BodyReader
from rune_http.http_url import Url, to_ascii_lowercase


enum Method(Copyable, ImplicitlyCopyable, Equatable):
    case Get
    case Head
    case Post
    case Put
    case Delete

    def as_str(self) -> String:
        match self:
            case Self.Get:
                return "GET"
            case Self.Head:
                return "HEAD"
            case Self.Post:
                return "POST"
            case Self.Put:
                return "PUT"
            case Self.Delete:
                return "DELETE"


struct Request(Copyable):
    var method: Method
    var url: String
    var headers: List[Header]
    var has_body: Bool
    var body: List[UInt8]
    var connect_timeout_ns: Int  # -1 = None
    var header_timeout_ns: Int  # -1 = None
    var timeout_ns: Int  # -1 = None

    def __init__(out self, method: Method, url: String):
        self.method = method
        self.url = url
        self.headers = List[Header]()
        self.has_body = False
        self.body = List[UInt8]()
        self.connect_timeout_ns = -1
        self.header_timeout_ns = -1
        self.timeout_ns = -1

    @staticmethod
    def get(url: String) -> Self:
        return Self(Method.Get, url)

    @staticmethod
    def head(url: String) -> Self:
        return Self(Method.Head, url)

    @staticmethod
    def post(url: String) -> Self:
        return Self(Method.Post, url)

    def header(var self, name: String, value: String) -> Self:
        self.headers.append(Header(name, value))
        return self^

    def range(var self, start: UInt64, end_inclusive: UInt64) -> Self:
        return self^.header("Range", String("bytes=", start, "-", end_inclusive))

    def range_from(var self, start: UInt64) -> Self:
        return self^.header("Range", String("bytes=", start, "-"))

    def with_body(var self, body: List[UInt8]) -> Self:
        self.has_body = True
        self.body = body.copy()
        return self^

    def timeout(var self, ns: Int) -> Self:
        """Global request timeout (connect, headers and body)."""
        self.timeout_ns = ns
        return self^

    def connect_timeout(var self, ns: Int) -> Self:
        self.connect_timeout_ns = ns
        return self^

    def header_timeout(var self, ns: Int) -> Self:
        self.header_timeout_ns = ns
        return self^


struct Response(Movable):
    """Status line, headers and a streaming body (Rust Response)."""

    var status: Int
    var reason: String
    var headers: Headers
    var content_length: Optional[UInt64]
    var body: BodyReader

    def __init__(out self, status: Int, var reason: String, var headers: Headers, content_length: Optional[UInt64], var body: BodyReader):
        self.status = status
        self.reason = reason^
        self.headers = headers^
        self.content_length = content_length
        self.body = body^

    def header(self, name: String) -> Optional[String]:
        return self.headers.get(name)

    def read_to_end_limited(mut self, max_bytes: Int) raises HttpError -> List[UInt8]:
        """Reads the body to EOF. Fails when it is longer than `max_bytes`."""
        var out = List[UInt8]()
        var scratch = List[UInt8](length=8 * 1024, fill=0)
        while True:
            var remaining = max_bytes - len(out)
            if remaining < 0:
                remaining = 0
            var probe = min(remaining + 1, 8 * 1024)
            var n: Int
            try:
                n = self.body.read(scratch, probe)
            except e:
                if e.kind == IoErrorKind.Interrupted:
                    continue
                raise HttpError.from_io(e)
            if n == 0:
                return out^
            if n > probe:
                raise HttpError.from_io(IoError(IoErrorKind.InvalidData, String("reader reported ", n, " bytes for a ", probe, "-byte body buffer")))
            if n > remaining:
                raise HttpError.invalid_response(String("response body exceeds limit of ", max_bytes, " bytes"))
            for i in range(n):
                out.append(scratch[i])


struct HeaderFlags(Copyable):
    var has_host: Bool
    var has_connection: Bool
    var has_user_agent: Bool
    var has_proxy_auth: Bool
    var proxy_auth: String

    def __init__(out self):
        self.has_host = False
        self.has_connection = False
        self.has_user_agent = False
        self.has_proxy_auth = False
        self.proxy_auth = String()


def validate_request_headers(headers: List[Header], user_agent: Optional[String], max_headers: Int) raises HttpError -> HeaderFlags:
    if len(headers) > max_headers + 1:
        raise HttpError.too_many_headers(len(headers), max_headers)
    var flags = HeaderFlags()
    for h in headers:
        validate_header_name(h.name)
        validate_header_value(h.value)
        var n = to_ascii_lowercase(h.name)
        if n == "transfer-encoding":
            raise HttpError.invalid_header("Transfer-Encoding is managed by rune-http")
        if n == "content-length":
            raise HttpError.invalid_header("Content-Length is managed by rune-http")
        if n == "host":
            if flags.has_host:
                raise HttpError.invalid_header("duplicate Host header in request")
            flags.has_host = True
        elif n == "connection":
            flags.has_connection = True
        elif n == "user-agent":
            flags.has_user_agent = True
        elif n == "proxy-authorization":
            if flags.has_proxy_auth:
                raise HttpError.invalid_header("duplicate Proxy-Authorization header in request")
            flags.has_proxy_auth = True
            flags.proxy_auth = h.value
    if not flags.has_proxy_auth and len(headers) > max_headers:
        raise HttpError.too_many_headers(len(headers), max_headers)
    if not flags.has_user_agent and user_agent:
        validate_header_value(user_agent.value())
    return flags^


def build_request_head(request: Request, url: Url, flags: HeaderFlags, user_agent: Optional[String], http_proxy: Optional[ProxyEndpoint], max_header_bytes: Int, max_headers: Int) raises HttpError -> List[UInt8]:
    var wire = String(request.method.as_str(), " ")
    if http_proxy:
        wire += url.absolute_form()
    else:
        wire += url.path_and_query
    wire += " HTTP/1.1\r\n"
    var total_headers = len(request.headers)
    if not flags.has_host:
        total_headers += 1
        wire += String("Host: ", url.host_header(), "\r\n")
    if not flags.has_connection:
        total_headers += 1
        wire += "Connection: close\r\n"
    if not flags.has_user_agent and user_agent:
        total_headers += 1
        wire += String("User-Agent: ", user_agent.value(), "\r\n")
    if not flags.has_proxy_auth and http_proxy and http_proxy.value().auth_header:
        total_headers += 1
        wire += String("Proxy-Authorization: ", http_proxy.value().auth_header.value(), "\r\n")
    for h in request.headers:
        if not http_proxy and to_ascii_lowercase(h.name) == "proxy-authorization":
            total_headers -= 1
            continue
        wire += String(h.name, ": ", h.value, "\r\n")
    if request.has_body:
        total_headers += 1
        wire += String("Content-Length: ", len(request.body), "\r\n")
    elif request.method == Method.Post or request.method == Method.Put:
        total_headers += 1
        wire += "Content-Length: 0\r\n"
    if total_headers > max_headers:
        raise HttpError.too_many_headers(total_headers, max_headers)
    wire += "\r\n"
    if wire.byte_length() > max_header_bytes:
        raise HttpError.header_too_large(wire.byte_length(), max_header_bytes)
    return List[UInt8](wire.as_bytes())
