# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/url.rs
# (with the `UrlPolicy` impl from url/host.rs). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""URL validation, scheme restriction, SSRF guards, redirect chain enforcement and header
sanitization for remote HTTP range streaming (step 154.15 scope).

Deviations: Rust `UrlScheme` enum becomes a `UInt8` code (`SCHEME_HTTP` / `SCHEME_HTTPS`) with
`scheme_str` and `scheme_default_port`. Rust `Option<u16>` port becomes `Optional[UInt16]`.
Rust `Result<_, RemoteError>` becomes `raises RemoteError`. The Rust `Display` / `Debug` impls
are not ported (the canonical string is `as_str()`). Rust `pub(crate)` helpers are plain
module-level functions. Rust `Vec<(String, String)>` header lists are `List[Header]`.
Rust `Duration` and `Cow` do not appear in this file.
"""

from rune_media_av.remote.mod import RemoteError, blocked_host, invalid_header, invalid_url
from rune_media_av.remote.protocol import Header, trim
from rune_media_av.remote.url.host import (
    IpLiteral,
    format_ip,
    is_blocked_hostname,
    is_blocked_ip,
    normalize_host_for_match,
    parse_authority,
    parse_literal_ip,
    _bytes,
    _find_sub,
    _str,
)

comptime MAX_REDIRECTS_CAP: Int = 16
comptime DEFAULT_MAX_URL_BYTES: Int = 8 * 1024

comptime SCHEME_HTTP: UInt8 = 0
comptime SCHEME_HTTPS: UInt8 = 1


def scheme_str(scheme: UInt8) -> String:
    """Canonical lowercase scheme name (Rust `UrlScheme::as_str`)."""
    if scheme == SCHEME_HTTPS:
        return "https"
    return "http"


def scheme_default_port(scheme: UInt8) -> UInt16:
    """Default TCP port for the scheme (Rust `UrlScheme::default_port`)."""
    if scheme == SCHEME_HTTPS:
        return 443
    return 80


def _has_forbidden_url_bytes(bs: List[UInt8]) -> Bool:
    for b in bs:
        if b <= 0x20 or b == 0x7F:
            return True
    return False


def _starts_with(s: String, prefix: String) -> Bool:
    var a = _bytes(s)
    var b = _bytes(prefix)
    if len(b) > len(a):
        return False
    for j in range(len(b)):
        if a[j] != b[j]:
            return False
    return True


def _index_of_byte(bs: List[UInt8], ch: UInt8) -> Int:
    for i in range(len(bs)):
        if bs[i] == ch:
            return i
    return -1


def _last_index_of_byte(bs: List[UInt8], ch: UInt8) -> Int:
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == ch:
            return i
        i -= 1
    return -1


def _redirect_rejected(msg: String) -> RemoteError:
    return RemoteError("RedirectRejected", msg)


def remote_error_from_error(e: Error) -> RemoteError:
    """Recovers a `RemoteError` from a caught `Error`.

    Mojo 1.3 does not expose a typed `raises` payload in `except`, so the kind is read back from
    the `Display` prefix that `RemoteError.to_string()` writes. Unknown text maps to `Transport`.
    """
    var text = String(e)
    var prefixes = List[String]()
    prefixes.append("invalid remote media URL: ")
    prefixes.append("remote host blocked by URL policy: ")
    prefixes.append("remote redirect rejected: ")
    prefixes.append("invalid HTTP header: ")
    prefixes.append("invalid remote stream configuration: ")
    prefixes.append("invalid HTTP byte range: ")
    var kinds = List[String]()
    kinds.append("InvalidUrl")
    kinds.append("BlockedHost")
    kinds.append("RedirectRejected")
    kinds.append("InvalidHeader")
    kinds.append("InvalidConfig")
    kinds.append("InvalidRange")
    for i in range(len(prefixes)):
        var p = prefixes[i]
        var tb = _bytes(text)
        var pb = _bytes(p)
        if len(tb) >= len(pb) and _str(tb, 0, len(pb)) == p:
            return RemoteError(kinds[i], _str(tb, len(pb), len(tb)))
    return RemoteError("Transport", text)


struct UrlPolicy(Copyable, Movable):
    """Rust `UrlPolicy`: SSRF, scheme and redirect policy. Use `strict()` for the default."""

    var allow_http: Bool
    var allow_private_hosts: Bool
    var allow_https_downgrade: Bool
    var max_redirects: Int
    var max_url_bytes: Int
    var strip_credentials_on_cross_origin: Bool
    var allowed_hosts: List[String]

    @staticmethod
    def __init__(
        out self,
        allow_http: Bool,
        allow_private_hosts: Bool,
        allow_https_downgrade: Bool,
        max_redirects: Int,
        max_url_bytes: Int,
        strip_credentials_on_cross_origin: Bool,
        var allowed_hosts: List[String],
    ):
        self.allow_http = allow_http
        self.allow_private_hosts = allow_private_hosts
        self.allow_https_downgrade = allow_https_downgrade
        self.max_redirects = max_redirects
        self.max_url_bytes = max_url_bytes
        self.strip_credentials_on_cross_origin = strip_credentials_on_cross_origin
        self.allowed_hosts = allowed_hosts^

    @staticmethod
    def strict() -> UrlPolicy:
        """Default hardened policy: http and https, private hosts blocked, no downgrade,
        5 redirects, credentials stripped on cross-origin redirects."""
        return UrlPolicy(True, False, False, 5, DEFAULT_MAX_URL_BYTES, True, List[String]())

    @staticmethod
    def https_only() -> UrlPolicy:
        return UrlPolicy(False, False, False, 5, DEFAULT_MAX_URL_BYTES, True, List[String]())

    @staticmethod
    def allow_local_dev() -> UrlPolicy:
        return UrlPolicy(True, True, False, 5, DEFAULT_MAX_URL_BYTES, True, List[String]())

    def with_allowed_hosts(var self, var hosts: List[String]) -> UrlPolicy:
        """Restricts requests to the given hostnames (normalized to lowercase, empties dropped)."""
        var kept = List[String]()
        for h in hosts:
            var n = normalize_host_for_match(h)
            if len(_bytes(n)) > 0:
                kept.append(n)
        self.allowed_hosts = kept^
        return self^

    def effective_max_redirects(self) -> Int:
        if self.max_redirects < MAX_REDIRECTS_CAP:
            return self.max_redirects
        return MAX_REDIRECTS_CAP

    def validate_ip(self, ip: IpLiteral) raises RemoteError:
        """SSRF check for a resolved IP. Custom fetchers call this after DNS resolution."""
        if self.allow_private_hosts:
            return
        if is_blocked_ip(ip):
            raise blocked_host(
                "IP address "
                + format_ip(ip)
                + " is in a private, loopback, link-local, or reserved range"
            )

    def validate_host(self, host: String) raises RemoteError:
        """Allowlist and SSRF check for a parsed host."""
        var normalized = normalize_host_for_match(host)
        if len(_bytes(normalized)) == 0:
            raise invalid_url("empty host")
        if len(self.allowed_hosts) > 0:
            var listed = False
            for allowed in self.allowed_hosts:
                if allowed == normalized:
                    listed = True
            if not listed:
                raise blocked_host(
                    "host '" + normalized + "' is not in the configured allowlist"
                )
        var lit = parse_literal_ip(normalized)
        if lit:
            self.validate_ip(lit.value().copy())
            return
        if not self.allow_private_hosts and is_blocked_hostname(normalized):
            raise blocked_host(
                "host '" + normalized + "' targets a loopback, local, or metadata domain"
            )


def _write_origin(scheme: UInt8, host: String, port: Optional[UInt16]) -> String:
    var out = scheme_str(scheme) + "://"
    if _find_sub(host, ":") >= 0:
        out += "[" + host + "]"
    else:
        out += host
    if port:
        var p = port.value()
        if p != scheme_default_port(scheme):
            out += ":" + String(Int(p))
    return out


def _split_authority_and_path(after_scheme: String) raises RemoteError -> Tuple[String, String]:
    var ab = _bytes(after_scheme)
    if len(ab) == 0:
        raise invalid_url("missing host")
    var split_idx = -1
    for i in range(len(ab)):
        if ab[i] == 47 or ab[i] == 63:  # '/' or '?'
            split_idx = i
            break
    var authority: String
    var rest: String
    if split_idx >= 0:
        authority = _str(ab, 0, split_idx)
        rest = _str(ab, split_idx, len(ab))
    else:
        authority = after_scheme
        rest = ""
    if _index_of_byte(_bytes(authority), 92) >= 0:  # backslash
        raise invalid_url("authority must not contain backslashes")
    if _index_of_byte(_bytes(authority), 64) >= 0:  # '@'
        raise invalid_url("embedded userinfo credentials (user@host) are forbidden")
    var path_and_query: String
    if len(_bytes(rest)) == 0:
        path_and_query = "/"
    elif _starts_with(rest, "?"):
        path_and_query = "/" + rest
    else:
        path_and_query = rest
    return (authority, path_and_query)


struct ValidatedUrl(Copyable, Movable):
    """Rust `ValidatedUrl`: normalized `http`/`https` URL, fragment stripped, SSRF checked."""

    var scheme_code: UInt8
    var host_name: String
    var port_opt: Optional[UInt16]
    var pq: String
    var canonical: String

    @staticmethod
    def __init__(
        out self,
        scheme_code: UInt8,
        var host_name: String,
        port_opt: Optional[UInt16],
        var pq: String,
        var canonical: String,
    ):
        self.scheme_code = scheme_code
        self.host_name = host_name^
        self.port_opt = port_opt
        self.pq = pq^
        self.canonical = canonical^

    @staticmethod
    def parse(raw: String, policy: UrlPolicy) raises RemoteError -> ValidatedUrl:
        var rb = _bytes(raw)
        if len(rb) == 0:
            raise invalid_url("URL must not be empty")
        if len(rb) > policy.max_url_bytes:
            raise invalid_url(
                "URL length "
                + String(len(rb))
                + " exceeds "
                + String(policy.max_url_bytes)
                + "-byte limit"
            )
        if _has_forbidden_url_bytes(rb):
            raise invalid_url("URL contains whitespace or ASCII control characters")

        var hash_at = _index_of_byte(rb, 35)  # '#'
        var without_fragment = raw
        if hash_at >= 0:
            without_fragment = _str(rb, 0, hash_at)
        var wf = _bytes(without_fragment)
        var scheme_sep = _find_sub(without_fragment, "://")
        if scheme_sep < 0:
            raise invalid_url("URL must include an explicit http:// or https:// scheme")

        var scheme_raw = _str(wf, 0, scheme_sep)
        var scheme_lower = scheme_raw.lower()
        var scheme: UInt8
        if scheme_lower == "https":
            scheme = SCHEME_HTTPS
        elif scheme_lower == "http":
            if not policy.allow_http:
                raise invalid_url("cleartext http:// scheme is disabled by URL policy")
            scheme = SCHEME_HTTP
        else:
            raise invalid_url(
                "unsupported URL scheme '"
                + scheme_raw
                + "' (only http and https are allowed)"
            )

        var after_scheme = _str(wf, scheme_sep + 3, len(wf))
        var sp = _split_authority_and_path(after_scheme)
        var authority = sp[0]
        var pq = sp[1]
        var hp = parse_authority(authority)
        var host = hp[0]
        var port = hp[1]
        policy.validate_host(host)

        var canonical = _write_origin(scheme, host, port) + pq
        return ValidatedUrl(scheme, host, port, pq, canonical)

    def scheme(self) -> UInt8:
        return self.scheme_code

    def host(self) -> String:
        return self.host_name

    def port(self) -> Optional[UInt16]:
        return self.port_opt

    def effective_port(self) -> UInt16:
        if self.port_opt:
            return self.port_opt.value()
        return scheme_default_port(self.scheme_code)

    def path_and_query(self) -> String:
        return self.pq

    def path(self) -> String:
        var pb = _bytes(self.pq)
        var q = _index_of_byte(pb, 63)  # '?'
        if q >= 0:
            return _str(pb, 0, q)
        return self.pq

    def as_str(self) -> String:
        return self.canonical

    def is_same_origin(self, other: ValidatedUrl) -> Bool:
        return (
            self.scheme_code == other.scheme_code
            and self.host_name == other.host_name
            and self.effective_port() == other.effective_port()
        )

    def resolve_redirect(self, location: String, policy: UrlPolicy) raises RemoteError -> ValidatedUrl:
        """Resolves a `Location` value against `self` and validates it under `policy`."""
        var loc = trim(location)
        if len(_bytes(loc)) == 0:
            raise _redirect_rejected("empty Location header")
        if _has_forbidden_url_bytes(_bytes(loc)):
            raise _redirect_rejected("Location header contains whitespace or control characters")

        var resolved: String
        if _find_sub(loc, "://") >= 0:
            resolved = loc
        elif _starts_with(loc, "//"):
            resolved = scheme_str(self.scheme_code) + "://" + _str(_bytes(loc), 2, len(_bytes(loc)))
        else:
            var base: String
            if _starts_with(loc, "/"):
                base = ""
            elif _starts_with(loc, "?"):
                base = self.path()
            else:
                var p = _bytes(self.path())
                var idx = _last_index_of_byte(p, 47)  # '/'
                if idx >= 0:
                    base = _str(p, 0, idx + 1)
                else:
                    base = "/"
            resolved = _write_origin(self.scheme_code, self.host_name, self.port_opt) + base + loc

        try:
            return ValidatedUrl.parse(resolved, policy)
        except e:
            var err = remote_error_from_error(e)
            if err.kind == "BlockedHost":
                raise err^
            raise _redirect_rejected(err.to_string())


struct RedirectStep(Copyable, Movable):
    """Rust `RedirectStep`: one validated redirect hop."""

    var next_url: ValidatedUrl
    var cross_origin: Bool
    var strip_credentials: Bool
    var hop: Int

    def __init__(out self, var next_url: ValidatedUrl, cross_origin: Bool, strip_credentials: Bool, hop: Int):
        self.next_url = next_url^
        self.cross_origin = cross_origin
        self.strip_credentials = strip_credentials
        self.hop = hop


struct RedirectGuard(Copyable, Movable):
    """Rust `RedirectGuard`: caps hops, rejects loops and https-to-http downgrades, re-runs SSRF."""

    var current_url: ValidatedUrl
    var visited: List[String]
    var hops: Int

    @staticmethod
    def new(var initial: ValidatedUrl) -> RedirectGuard:
        var visited = List[String]()
        visited.append(initial.as_str())
        return RedirectGuard(initial^, visited^, 0)

    def __init__(out self, var current_url: ValidatedUrl, var visited: List[String], hops: Int):
        self.current_url = current_url^
        self.visited = visited^
        self.hops = hops

    def current(self) -> ValidatedUrl:
        return self.current_url.copy()

    def step(mut self, location: String, policy: UrlPolicy) raises RemoteError -> RedirectStep:
        var max_hops = policy.effective_max_redirects()
        if self.hops >= max_hops:
            raise _redirect_rejected("redirect count exceeded limit of " + String(max_hops))

        var next_url = self.current_url.resolve_redirect(location, policy)

        if (
            not policy.allow_https_downgrade
            and self.current_url.scheme() == SCHEME_HTTPS
            and next_url.scheme() == SCHEME_HTTP
        ):
            raise _redirect_rejected("https-to-http redirect downgrade is forbidden")

        var next_text = next_url.as_str()
        for seen in self.visited:
            if seen == next_text:
                raise _redirect_rejected("redirect loop detected targeting " + next_text)

        var cross_origin = not self.current_url.is_same_origin(next_url)
        var strip_credentials = cross_origin and policy.strip_credentials_on_cross_origin
        self.hops += 1
        self.visited.append(next_text)
        self.current_url = next_url.copy()
        return RedirectStep(next_url^, cross_origin, strip_credentials, self.hops)


def _is_token_byte(b: UInt8) -> Bool:
    if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
        return True
    for t in _bytes("!#$%&'*+-.^_`|~"):
        if t == b:
            return True
    return False


def _is_reserved_transport_header(name: String) -> Bool:
    var n = name.lower()
    return (
        n == "range"
        or n == "if-range"
        or n == "host"
        or n == "content-length"
        or n == "transfer-encoding"
        or n == "connection"
        or n == "keep-alive"
        or n == "upgrade"
        or n == "te"
    )


def validate_custom_header(name: String, value: String) raises RemoteError:
    """CRLF injection and reserved-header check for a caller-supplied header."""
    var nb = _bytes(name)
    if len(nb) == 0:
        raise invalid_header("invalid header name '" + name + "'")
    for b in nb:
        if not _is_token_byte(b):
            raise invalid_header("invalid header name '" + name + "'")
    for b in _bytes(value):
        if b == 13 or b == 10 or b == 0:
            raise invalid_header("header '" + name + "' value contains CR, LF, or NUL")
    if _is_reserved_transport_header(name):
        raise invalid_header(
            "header '" + name + "' is managed by the range transport and cannot be overridden"
        )


def is_sensitive_header(name: String) -> Bool:
    var n = name.lower()
    return (
        n == "authorization"
        or n == "proxy-authorization"
        or n == "cookie"
        or n == "set-cookie"
        or n == "x-api-key"
        or n == "x-auth-token"
    )


def strip_sensitive_headers(mut headers: List[Header]):
    """Drops credential headers before following a cross-origin redirect."""
    var kept = List[Header]()
    for h in headers:
        if not is_sensitive_header(h.name):
            kept.append(h.copy())
    headers = kept^
