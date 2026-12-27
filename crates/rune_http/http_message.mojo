# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/message.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HTTP/1.1 request, method, and wire-head serialization. Response (streaming BodyReader) and
the Duration timeout fields of Request are not ported (they need sockets/clocks)."""

from rune_http.http_error import HttpError
from rune_http.http_headers import Header, validate_header_name, validate_header_value
from rune_http.http_proxy import ProxyEndpoint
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

    def __init__(out self, method: Method, url: String):
        self.method = method
        self.url = url
        self.headers = List[Header]()
        self.has_body = False
        self.body = List[UInt8]()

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
