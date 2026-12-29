# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/fetch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pluggable synchronous HTTP transport (`RangeFetcher`), request and response types,
`HttpRangeConfig`, and the redirect-following helper (step 154.15 scope).

Deviations: Rust `dyn RangeFetcher` becomes a generic parameter `[F: RangeFetcher]` (Mojo 1.3 has
no trait objects). The `Send + Sync` bound is dropped (no threads in this port). Rust `Duration`
fields are whole milliseconds (`UInt64`), as in `state.mojo`. `FetchMethod` is `FETCH_HEAD` /
`FETCH_GET` (`UInt8`). `FetchErrorKind` is a `kind` string holding the Rust variant name.
`Result<_, StepError>` becomes `raises StepError`. `RangeFetcher::fetch` returns `FetchResult`
(ok flag plus response or error) instead of `Result`, because Mojo 1.3 cannot read a typed
`raises` payload back in `except`. `Vec<(String, String)>` header lists are
`List[Header]`. Rust `Debug` redaction of custom header values is `debug_string()`.
Rust `#[cold]` / `#[inline(never)]` / layout `const` asserts are not ported.
"""

from rune_media_av.remote.mod import RemoteError, invalid_config
from rune_media_av.remote.cache import ChunkCacheConfig
from rune_media_av.remote.prefetch import PrefetchConfig
from rune_media_av.remote.protocol import ByteRange, Header, find_header
from rune_media_av.remote.state import ReconnectPolicy
from rune_media_av.remote.url.mod import (
    RedirectGuard,
    RedirectStep,
    UrlPolicy,
    ValidatedUrl,
    remote_error_from_error,
    strip_sensitive_headers,
)

comptime DEFAULT_REQUEST_TIMEOUT_MS: UInt64 = 10000
comptime DEFAULT_MAX_SINGLE_FETCH_BYTES: Int = 4 * 1024 * 1024
comptime DEFAULT_MAX_FULL_RESPONSE_BYTES: Int = 8 * 1024 * 1024

comptime FETCH_HEAD: UInt8 = 0
comptime FETCH_GET: UInt8 = 1


def fetch_method_str(method: UInt8) -> String:
    """Canonical uppercase method name (Rust `FetchMethod::as_str`)."""
    if method == FETCH_HEAD:
        return "HEAD"
    return "GET"


struct FetchRequest(Copyable, Movable):
    """One request passed to `RangeFetcher.fetch`. Custom header values are redacted in
    `debug_string()`."""

    var method: UInt8
    var url: ValidatedUrl
    var range: Optional[ByteRange]
    var headers: List[Header]
    var if_range: Optional[String]
    var timeout_ms: UInt64
    var max_body_bytes: Int

    @staticmethod
    def __init__(
        out self,
        method: UInt8,
        var url: ValidatedUrl,
        range: Optional[ByteRange],
        var headers: List[Header],
        var if_range: Optional[String],
        timeout_ms: UInt64,
        max_body_bytes: Int,
    ):
        self.method = method
        self.url = url^
        self.range = range
        self.headers = headers^
        self.if_range = if_range^
        self.timeout_ms = timeout_ms
        self.max_body_bytes = max_body_bytes

    def to_http_headers(self) -> List[Header]:
        """Caller headers plus `Range` and `If-Range` when present."""
        var out = List[Header]()
        for h in self.headers:
            out.append(h.copy())
        if self.range:
            var r = self.range.value().copy()
            out.append(Header("Range", r.to_header_value()))
            if self.if_range:
                out.append(Header("If-Range", self.if_range.value()))
        return out^

    def debug_string(self) -> String:
        """Rust `Debug for FetchRequest`: header names only, never their values."""
        var names = String("[")
        for i in range(len(self.headers)):
            if i > 0:
                names += ", "
            names += self.headers[i].name
        names += "]"
        var range_text = String("None")
        if self.range:
            range_text = "Some(" + self.range.value().to_header_value() + ")"
        var if_range_text = String("None")
        if self.if_range:
            if_range_text = "Some(" + self.if_range.value() + ")"
        return (
            "FetchRequest { method: "
            + fetch_method_str(self.method)
            + ", url: "
            + self.url.as_str()
            + ", range: "
            + range_text
            + ", headers: "
            + names
            + ", if_range: "
            + if_range_text
            + ", timeout_ms: "
            + String(self.timeout_ms)
            + ", max_body_bytes: "
            + String(self.max_body_bytes)
            + " }"
        )


struct FetchResponse(Copyable, Movable):
    """Raw HTTP response from `RangeFetcher.fetch`. Redirects are returned, not followed."""

    var status: UInt16
    var headers: List[Header]
    var body: List[UInt8]

    def __init__(out self, status: UInt16, var headers: List[Header], var body: List[UInt8]):
        self.status = status
        self.headers = headers^
        self.body = body^

    @staticmethod
    def partial(range: ByteRange, total: UInt64, var body: List[UInt8]) -> FetchResponse:
        """`206 Partial Content` with `Accept-Ranges`, `Content-Range` and `Content-Length`."""
        var headers = List[Header]()
        headers.append(Header("Accept-Ranges", "bytes"))
        headers.append(
            Header(
                "Content-Range",
                "bytes " + String(range.start()) + "-" + String(range.end()) + "/" + String(total),
            )
        )
        headers.append(Header("Content-Length", String(len(body))))
        return FetchResponse(206, headers^, body^)

    @staticmethod
    def ok(var body: List[UInt8]) -> FetchResponse:
        """`200 OK` full body with `Content-Length`."""
        var headers = List[Header]()
        headers.append(Header("Content-Length", String(len(body))))
        return FetchResponse(200, headers^, body^)

    @staticmethod
    def head_ok(total_len: UInt64) -> FetchResponse:
        """`200 OK` for `HEAD`, advertising `total_len` and `Accept-Ranges: bytes`."""
        var headers = List[Header]()
        headers.append(Header("Accept-Ranges", "bytes"))
        headers.append(Header("Content-Length", String(total_len)))
        return FetchResponse(200, headers^, List[UInt8]())

    @staticmethod
    def redirect(status: UInt16, location: String) -> FetchResponse:
        var headers = List[Header]()
        headers.append(Header("Location", location))
        return FetchResponse(status, headers^, List[UInt8]())

    @staticmethod
    def not_satisfiable(total: UInt64) -> FetchResponse:
        """`416 Range Not Satisfiable` advertising `total`."""
        var headers = List[Header]()
        headers.append(Header("Content-Range", "bytes */" + String(total)))
        return FetchResponse(416, headers^, List[UInt8]())

    def with_header(var self, name: String, value: String) -> FetchResponse:
        """Appends or replaces a header (case-insensitive name match)."""
        var lname = name.lower()
        var kept = List[Header]()
        for h in self.headers:
            if h.name.lower() != lname:
                kept.append(h.copy())
        kept.append(Header(name, value))
        self.headers = kept^
        return self^

    def with_etag(var self, etag: String) -> FetchResponse:
        return self^.with_header("ETag", etag)

    def with_last_modified(var self, last_modified: String) -> FetchResponse:
        return self^.with_header("Last-Modified", last_modified)

    def with_accept_ranges(var self, value: String) -> FetchResponse:
        return self^.with_header("Accept-Ranges", value)

    def with_content_type(var self, value: String) -> FetchResponse:
        return self^.with_header("Content-Type", value)

    def with_retry_after(var self, secs: UInt64) -> FetchResponse:
        return self^.with_header("Retry-After", String(secs))

    def header(self, name: String) -> Optional[String]:
        """First header value matching `name` (ASCII case-insensitive)."""
        return find_header(self.headers, name)


comptime FETCH_ERR_TIMEOUT: String = "Timeout"
comptime FETCH_ERR_DISCONNECTED: String = "Disconnected"
comptime FETCH_ERR_DNS: String = "DnsFailure"
comptime FETCH_ERR_TLS: String = "TlsFailure"
comptime FETCH_ERR_CANCELLED: String = "Cancelled"
comptime FETCH_ERR_PROTOCOL: String = "Protocol"


struct FetchError(Copyable, Movable):
    """Rust `FetchError`. `kind` is the Rust `FetchErrorKind` variant name."""

    var kind: String
    var message: String
    var retryable: Bool

    def __init__(out self, kind: String, message: String, retryable: Bool):
        self.kind = kind
        self.message = message
        self.retryable = retryable

    @staticmethod
    def timeout(msg: String) -> FetchError:
        return FetchError(FETCH_ERR_TIMEOUT, msg, True)

    @staticmethod
    def disconnected(msg: String) -> FetchError:
        return FetchError(FETCH_ERR_DISCONNECTED, msg, True)

    @staticmethod
    def dns(msg: String) -> FetchError:
        return FetchError(FETCH_ERR_DNS, msg, True)

    @staticmethod
    def tls(msg: String) -> FetchError:
        return FetchError(FETCH_ERR_TLS, msg, False)

    @staticmethod
    def cancelled() -> FetchError:
        return FetchError(FETCH_ERR_CANCELLED, "request cancelled", False)

    @staticmethod
    def protocol(msg: String) -> FetchError:
        return FetchError(FETCH_ERR_PROTOCOL, msg, False)

    def to_string(self) -> String:
        """Rust `Display for FetchError`: the message."""
        return self.message


struct FetchResult(Copyable, Movable):
    """Result of one `RangeFetcher.fetch` call: `ok` selects `response` or `error`.

    Rust returns `Result<FetchResponse, FetchError>`. Mojo 1.3 cannot read a typed `raises` payload
    back in `except`, so the transport error is returned as a value instead of raised.
    """

    var ok: Bool
    var response: FetchResponse
    var error: FetchError

    def __init__(out self, ok: Bool, var response: FetchResponse, var error: FetchError):
        self.ok = ok
        self.response = response^
        self.error = error^

    @staticmethod
    def success(var response: FetchResponse) -> FetchResult:
        return FetchResult(True, response^, FetchError.cancelled())

    @staticmethod
    def failure(var error: FetchError) -> FetchResult:
        return FetchResult(
            False, FetchResponse(0, List[Header](), List[UInt8]()), error^
        )


trait RangeFetcher:
    """Pluggable synchronous HTTP transport. Implementations must not follow redirects, must
    validate resolved IPs with `UrlPolicy.validate_ip`, and must cap body reads at
    `max_body_bytes`."""

    def fetch(self, request: FetchRequest) -> FetchResult:
        ...


struct HttpRangeConfig(Copyable, Movable):
    """Rust `HttpRangeConfig`: complete configuration for an HTTP range stream."""

    var url_policy: UrlPolicy
    var cache: ChunkCacheConfig
    var reconnect: ReconnectPolicy
    var prefetch: PrefetchConfig
    var request_timeout_ms: UInt64
    var max_single_fetch_bytes: Int
    var max_full_response_bytes: Int
    var require_range_support: Bool
    var probe_on_open: Bool

    @staticmethod
    def __init__(
        out self,
        var url_policy: UrlPolicy,
        var cache: ChunkCacheConfig,
        var reconnect: ReconnectPolicy,
        var prefetch: PrefetchConfig,
        request_timeout_ms: UInt64,
        max_single_fetch_bytes: Int,
        max_full_response_bytes: Int,
        require_range_support: Bool,
        probe_on_open: Bool,
    ):
        self.url_policy = url_policy^
        self.cache = cache^
        self.reconnect = reconnect^
        self.prefetch = prefetch^
        self.request_timeout_ms = request_timeout_ms
        self.max_single_fetch_bytes = max_single_fetch_bytes
        self.max_full_response_bytes = max_full_response_bytes
        self.require_range_support = require_range_support
        self.probe_on_open = probe_on_open

    @staticmethod
    def default() -> HttpRangeConfig:
        return HttpRangeConfig(
            UrlPolicy.strict(),
            ChunkCacheConfig.default(),
            ReconnectPolicy.default(),
            PrefetchConfig.default(),
            DEFAULT_REQUEST_TIMEOUT_MS,
            DEFAULT_MAX_SINGLE_FETCH_BYTES,
            DEFAULT_MAX_FULL_RESPONSE_BYTES,
            False,
            True,
        )

    def validate(self) raises RemoteError:
        """Validates sub-configurations and payload ceilings."""
        self.cache.validate()
        self.reconnect.validate()
        self.prefetch.validate()
        if self.request_timeout_ms == 0:
            raise invalid_config("request_timeout must be non-zero")
        if self.max_single_fetch_bytes < self.cache.chunk_size:
            raise invalid_config(
                "max_single_fetch_bytes "
                + String(self.max_single_fetch_bytes)
                + " must be at least chunk_size "
                + String(self.cache.chunk_size)
            )
        if self.max_full_response_bytes == 0:
            raise invalid_config("max_full_response_bytes must be non-zero")


struct RedirectOutcome(Copyable, Movable):
    """Rust `RedirectOutcome`: the final response plus redirect bookkeeping."""

    var response: FetchResponse
    var permanent_url: Optional[ValidatedUrl]
    var effective_headers: List[Header]

    @staticmethod
    def __init__(
        out self,
        var response: FetchResponse,
        var permanent_url: Optional[ValidatedUrl],
        var effective_headers: List[Header],
    ):
        self.response = response^
        self.permanent_url = permanent_url^
        self.effective_headers = effective_headers^


struct StepError(Copyable, Movable):
    """Rust `StepError`: a transport error (retryable by the caller) or a fatal `RemoteError`."""

    var is_transport: Bool
    var transport_err: FetchError
    var fatal_err: RemoteError

    def __init__(out self, is_transport: Bool, var transport_err: FetchError, var fatal_err: RemoteError):
        self.is_transport = is_transport
        self.transport_err = transport_err^
        self.fatal_err = fatal_err^

    @staticmethod
    def from_transport(var err: FetchError) -> StepError:
        return StepError(True, err^, RemoteError("Cancelled", ""))

    @staticmethod
    def from_fatal(var err: RemoteError) -> StepError:
        return StepError(False, FetchError.cancelled(), err^)


def is_retryable_status(status: UInt16) -> Bool:
    return status == 429 or (status >= 500 and status <= 599)


def fetch_following_redirects[
    F: RangeFetcher
](
    fetcher: F,
    config: HttpRangeConfig,
    method: UInt8,
    range: Optional[ByteRange],
    var initial_url: ValidatedUrl,
    var active_headers: List[Header],
    if_range: Optional[String],
) raises StepError -> RedirectOutcome:
    """Sends the request and follows redirects under the URL policy, stripping credentials on
    cross-origin hops."""
    var chain = RedirectGuard.new(initial_url^)
    var saw_permanent = False
    var max_body_bytes: Int
    if method == FETCH_HEAD:
        max_body_bytes = 0
    else:
        var range_cap = config.max_full_response_bytes
        if range:
            var rl = range.value().copy().len()
            if rl > UInt64(config.max_single_fetch_bytes):
                range_cap = config.max_single_fetch_bytes
            else:
                range_cap = Int(rl)
        if config.require_range_support:
            max_body_bytes = range_cap
        else:
            max_body_bytes = max(range_cap, config.max_full_response_bytes)

    while True:
        var req = FetchRequest(
            method,
            chain.current(),
            range,
            active_headers.copy(),
            if_range.copy(),
            config.request_timeout_ms,
            max_body_bytes,
        )
        var result = fetcher.fetch(req)
        if not result.ok:
            raise StepError.from_transport(result.error.copy())
        var resp = result.response.copy()

        if resp.status == 301 or resp.status == 302 or resp.status == 303 or resp.status == 307 or resp.status == 308:
            var location = resp.header("location")
            if not location:
                raise StepError.from_fatal(
                    RemoteError(
                        "RedirectRejected",
                        "HTTP " + String(resp.status) + " redirect missing Location header",
                    )
                )
            var step: RedirectStep
            try:
                step = chain.step(location.value(), config.url_policy)
            except e:
                raise StepError.from_fatal(remote_error_from_error(e))
            if resp.status == 301 or resp.status == 308:
                saw_permanent = True
            if step.strip_credentials:
                strip_sensitive_headers(active_headers)
            continue

        var permanent: Optional[ValidatedUrl] = None
        if saw_permanent:
            permanent = chain.current()
        return RedirectOutcome(resp^, permanent^, active_headers^)
