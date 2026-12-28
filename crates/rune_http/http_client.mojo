# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/client.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Blocking HTTP/1.1 client: ClientConfig, Client (send), and the dial, proxy, CONNECT and TLS steps.

Deviations from Rust:
- `Client` is generic over its TLS connector (`Client[NoTls]` by default, `with_tls` returns
  `Client[T]`), instead of holding an `Arc<dyn TlsConnector>`. `NoTls.available()` is false, so
  https:// fails before dialing, as the Rust `None` case does.
- Timeouts are Int nanoseconds: -1 is None, and 0 is an already-expired deadline.
- DNS is a synchronous getaddrinfo (see http_tcp.mojo). No DNS worker pool or resolve cache.
- Proxy environment variables are read with getenv once per send.
"""

from std.os import getenv
from rune_http.http_chunked import DEFAULT_MAX_CHUNK_LINE_BYTES, DEFAULT_MAX_TRAILER_BYTES
from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_headers import DEFAULT_MAX_HEADER_BYTES, DEFAULT_MAX_HEADERS
from rune_http.http_message import HeaderFlags, Method, Request, Response, build_request_head, validate_request_headers
from rune_http.http_parse import FramingKind, read_final_response_head
from rune_http.http_proxy import ProxyConfig, ProxyEndpoint, ProxyKind, establish_connect_tunnel, resolve_proxy_with
from rune_http.http_stream import BodyReader, Conn, NoTls, TlsConnector, deadline_after, deadline_expired, monotonic_ns, write_all_retry
from rune_http.http_tcp import HostAddr, resolve_host, tcp_connect
from rune_http.http_url import Scheme, Url

comptime DEFAULT_CONNECT_TIMEOUT_NS: Int = 30 * 1000000000
comptime DEFAULT_HEADER_TIMEOUT_NS: Int = 60 * 1000000000
comptime DEFAULT_TIMEOUT_NS: Int = 60 * 1000000000


struct ClientConfig(Copyable):
    """Client configuration (Rust ClientConfig). Timeouts: -1 = None."""

    var connect_timeout_ns: Int
    var header_timeout_ns: Int
    var timeout_ns: Int
    var header_bytes_limit: Int
    var headers_limit: Int
    var chunk_line_limit: Int
    var trailer_limit: Int
    var proxy_cfg: ProxyConfig
    var agent: Optional[String]

    def __init__(out self):
        self.connect_timeout_ns = DEFAULT_CONNECT_TIMEOUT_NS
        self.header_timeout_ns = DEFAULT_HEADER_TIMEOUT_NS
        self.timeout_ns = DEFAULT_TIMEOUT_NS
        self.header_bytes_limit = DEFAULT_MAX_HEADER_BYTES
        self.headers_limit = DEFAULT_MAX_HEADERS
        self.chunk_line_limit = DEFAULT_MAX_CHUNK_LINE_BYTES
        self.trailer_limit = DEFAULT_MAX_TRAILER_BYTES
        self.proxy_cfg = ProxyConfig()
        self.agent = None

    @staticmethod
    def new() -> ClientConfig:
        return ClientConfig()

    def connect_timeout(var self, ns: Int) -> Self:
        self.connect_timeout_ns = ns
        return self^

    def header_timeout(var self, ns: Int) -> Self:
        self.header_timeout_ns = ns
        return self^

    def timeout(var self, ns: Int) -> Self:
        self.timeout_ns = ns
        return self^

    def max_header_bytes(var self, n: Int) -> Self:
        self.header_bytes_limit = n
        return self^

    def max_headers(var self, n: Int) -> Self:
        self.headers_limit = n
        return self^

    def max_chunk_line_bytes(var self, n: Int) -> Self:
        self.chunk_line_limit = n
        return self^

    def max_trailer_bytes(var self, n: Int) -> Self:
        self.trailer_limit = n
        return self^

    def proxy(var self, var p: ProxyConfig) -> Self:
        self.proxy_cfg = p^
        return self^

    def user_agent(var self, var ua: String) -> Self:
        self.agent = ua^
        return self^


def _earlier(a: Int, b: Int) -> Int:
    """Earlier of two optional absolute deadlines (0 = none)."""
    if a == 0:
        return b
    if b == 0:
        return a
    return min(a, b)


def _check_deadline(deadline_ns: Int, context: String) raises HttpError:
    if deadline_expired(deadline_ns):
        raise HttpError(HttpErrorKind.Timeout, context)


def _env_snapshot() -> Dict[String, String]:
    """The proxy variables that resolve_proxy reads, keeping only non-empty values."""
    var env = Dict[String, String]()
    for key in ["ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy", "NO_PROXY", "no_proxy"]:
        var v = getenv(key)
        if v.byte_length() > 0:
            env[key] = v
    return env^


def _dial(host: String, port: Int, deadline_ns: Int, is_proxy: Bool) raises HttpError -> Conn:
    """Resolves `host` and connects to the first address that accepts (Rust dial_tcp + connect_addrs)."""
    var label = String(host, ":", port)
    if deadline_expired(deadline_ns):
        raise HttpError(HttpErrorKind.Timeout, String("connect timeout for ", label))
    var addrs: List[HostAddr]
    try:
        addrs = resolve_host(host, port)
    except e:
        raise HttpError(HttpErrorKind.Dns, String(label, ": ", e.message))
    if len(addrs) == 0:
        raise HttpError(HttpErrorKind.Dns, String(label, ": no addresses resolved"))
    var last_kind = IoErrorKind.Other
    var last_msg = String("no addresses tried")
    for i in range(len(addrs)):
        try:
            var fd = tcp_connect(addrs[i], port, deadline_ns)
            return Conn(fd^)
        except e:
            if e.kind == IoErrorKind.TimedOut and deadline_expired(deadline_ns):
                raise HttpError(HttpErrorKind.Timeout, String("connect timeout for ", label))
            last_kind = e.kind
            last_msg = e.message
    if last_kind == IoErrorKind.TimedOut:
        raise HttpError(HttpErrorKind.Timeout, String("connect timeout for ", label))
    if is_proxy:
        raise HttpError(HttpErrorKind.ProxyFailed, String("connect to proxy ", label, ": ", last_msg))
    raise HttpError(HttpErrorKind.Connect, String(label, ": ", last_msg))


struct Client[TLS: TlsConnector](Movable):
    """Blocking HTTP/1.1 client with no automatic redirects (Rust Client)."""

    var config: ClientConfig
    var tls: Self.TLS

    def __init__(out self, var config: ClientConfig, var tls: Self.TLS):
        self.config = config^
        self.tls = tls^

    @staticmethod
    def with_config(var config: ClientConfig) -> Client[NoTls]:
        return Client[NoTls](config^, NoTls())

    def with_tls[T2: TlsConnector](var self, var tls: T2) -> Client[T2]:
        return Client[T2](self.config.copy(), tls^)

    def get(mut self, url: String) raises HttpError -> Response:
        return self.send(Request.get(url))

    def send(mut self, request: Request) raises HttpError -> Response:
        """Executes `request`. Non-2xx statuses are returned as responses; redirects are not followed."""
        var url = Url.parse(request.url)
        var flags = validate_request_headers(request.headers, self.config.agent, self.config.headers_limit)
        if url.scheme == Scheme.Https and not self.tls.available():
            raise HttpError(HttpErrorKind.Tls, "HTTPS request requires a configured TlsConnector")

        var proxy = resolve_proxy_with(self.config.proxy_cfg, url, _env_snapshot())
        if proxy and proxy.value().scheme == Scheme.Https and not self.tls.available():
            raise HttpError(HttpErrorKind.Tls, "HTTPS proxy requires a configured TlsConnector")
        var http_proxy = Optional[ProxyEndpoint](None)
        if url.scheme == Scheme.Http and proxy:
            http_proxy = proxy.copy()
        var head_bytes = build_request_head(
            request, url, flags, self.config.agent, http_proxy, self.config.header_bytes_limit, self.config.headers_limit
        )

        var started = monotonic_ns()
        var global_deadline = 0
        var req_timeout = request.timeout_ns if request.timeout_ns >= 0 else self.config.timeout_ns
        if req_timeout >= 0:
            global_deadline = deadline_after(started, req_timeout)
        var connect_dur = request.connect_timeout_ns if request.connect_timeout_ns >= 0 else self.config.connect_timeout_ns
        var connect_deadline = global_deadline
        if connect_dur >= 0:
            connect_deadline = _earlier(global_deadline, deadline_after(started, connect_dur))

        var conn: Conn
        if proxy:
            conn = _dial(proxy.value().host, proxy.value().port, connect_deadline, True)
        else:
            conn = _dial(url.host, url.port, connect_deadline, False)
        _check_deadline(connect_deadline, "connect timeout")
        _check_deadline(global_deadline, "request timeout")
        conn.deadline_ns = connect_deadline

        var seed = List[UInt8]()
        if proxy and proxy.value().scheme == Scheme.Https:
            conn = self.tls.connect(proxy.value().host, conn^)
            _check_deadline(connect_deadline, "connect timeout")
            _check_deadline(global_deadline, "request timeout")

        if proxy and url.scheme == Scheme.Https:
            var auth = Optional[String](flags.proxy_auth) if flags.has_proxy_auth else proxy.value().auth_header
            establish_connect_tunnel(conn, url, auth, self.config.header_bytes_limit, self.config.headers_limit, seed)
            _check_deadline(connect_deadline, "connect timeout")
            _check_deadline(global_deadline, "request timeout")

        if url.scheme == Scheme.Https:
            if len(seed) > 0:
                conn = conn^.with_prefix(seed^)
                seed = List[UInt8]()
            conn = self.tls.connect(url.host, conn^)

        _check_deadline(connect_deadline, "connect timeout")
        _check_deadline(global_deadline, "request timeout")
        var after_connect = monotonic_ns()
        var header_deadline = global_deadline
        if self.config.header_timeout_ns >= 0 or request.header_timeout_ns >= 0:
            var hdr = request.header_timeout_ns if request.header_timeout_ns >= 0 else self.config.header_timeout_ns
            header_deadline = _earlier(global_deadline, deadline_after(after_connect, hdr))
        conn.deadline_ns = header_deadline

        write_all_retry(conn, head_bytes)
        if request.has_body and len(request.body) > 0:
            write_all_retry(conn, request.body)

        var parsed = read_final_response_head(conn, seed, self.config.header_bytes_limit, self.config.headers_limit)
        conn.deadline_ns = global_deadline

        var body: BodyReader
        if request.method == Method.Head:
            body = BodyReader.empty()
        else:
            conn = conn^.with_prefix(seed^)
            if parsed.framing.kind == FramingKind.NoBody or (parsed.framing.kind == FramingKind.ContentLength and parsed.framing.length == 0):
                body = BodyReader.empty()
            elif parsed.framing.kind == FramingKind.ContentLength:
                body = BodyReader.fixed(conn^, parsed.framing.length)
            elif parsed.framing.kind == FramingKind.Chunked:
                body = BodyReader.chunked(conn^, self.config.chunk_line_limit, self.config.trailer_limit)
            else:
                body = BodyReader.until_eof(conn^)

        var cl = Optional[UInt64](None)
        if parsed.has_content_length:
            cl = Optional[UInt64](parsed.content_length)
        return Response(parsed.status, parsed.reason, parsed.headers.copy(), cl, body^)
