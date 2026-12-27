# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/proxy.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HTTP proxy resolution (HTTP_PROXY/HTTPS_PROXY/NO_PROXY) and CONNECT tunnel handshake.
Environment lookup takes an explicit Dict instead of a closure; read_env_var is not ported."""

from std.collections import Dict
from rune_http.http_error import HttpError, HttpErrorKind
from rune_http.http_headers import validate_header_value
from rune_http.http_io import ByteStream
from rune_http.http_parse import ParsedHead, read_connect_response_head
from rune_http.http_url import (
    Scheme, Url, parse_host_port, parse_ipv4, parse_ipv6, is_ipv6, to_ascii_lowercase,
    find_byte, rfind_byte, sub, sub_from,
)

comptime B64_TABLE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


enum ProxyKind(Copyable, ImplicitlyCopyable, Equatable):
    case FromEnv
    case NoProxy
    case ExplicitUrl


struct ProxyConfig(Copyable):
    var kind: ProxyKind
    var url: String
    var no_proxy: Optional[String]

    def __init__(out self, kind: ProxyKind = ProxyKind.FromEnv):
        self.kind = kind
        self.url = String()
        self.no_proxy = None

    @staticmethod
    def with_url(url: String) -> Self:
        var c = Self(ProxyKind.ExplicitUrl)
        c.url = url
        return c^

    @staticmethod
    def url_with_no_proxy(url: String, no_proxy: String) -> Self:
        var c = Self(ProxyKind.ExplicitUrl)
        c.url = url
        c.no_proxy = no_proxy
        return c^


struct ProxyEndpoint(Copyable):
    var scheme: Scheme
    var host: String
    var port: Int
    var auth_header: Optional[String]

    def __init__(out self, scheme: Scheme, host: String, port: Int, auth_header: Optional[String]):
        self.scheme = scheme
        self.host = host
        self.port = port
        self.auth_header = auth_header


def is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def trim_ascii(s: String) -> String:
    var b = s.as_bytes()
    var a = 0
    var e = len(b)
    while a < e and is_ascii_ws(b[a]):
        a += 1
    while e > a and is_ascii_ws(b[e - 1]):
        e -= 1
    return sub(s, a, e)


def split_commas(s: String) -> List[String]:
    var out = List[String]()
    var start = 0
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == 44:
            out.append(sub(s, start, i))
            start = i + 1
    out.append(sub_from(s, start))
    return out^


def has_suffix(s: String, suf: String) -> Bool:
    return s.endswith(suf)


struct Ip(Copyable):
    """IpAddr: v6 False -> v4 in lo (UInt32 value); True -> 128-bit value."""

    var v6: Bool
    var v: UInt128

    def __init__(out self, v6: Bool, v: UInt128):
        self.v6 = v6
        self.v = v

    def __eq__(self, other: Self) -> Bool:
        return self.v6 == other.v6 and self.v == other.v


def parse_ip(s: String) -> Optional[Ip]:
    var a = parse_ipv4(s)
    if a:
        return Ip(False, UInt128(a.value()))
    var g = parse_ipv6(s)
    if g:
        var acc: UInt128 = 0
        for x in g.value():
            acc = (acc << 16) | UInt128(x)
        return Ip(True, acc)
    return None


def parse_u16_str(s: String) -> Optional[Int]:
    """str::parse::<u16>(): optional leading '+', digits only, no empty string."""
    var b = s.as_bytes()
    var i = 0
    if len(b) > 0 and b[0] == 43:
        i = 1
    if i >= len(b):
        return None
    var n = 0
    while i < len(b):
        if not (b[i] >= 48 and b[i] <= 57):
            return None
        n = n * 10 + Int(b[i]) - 48
        if n > 65535:
            return None
        i += 1
    return n


def matches_cidr(ip: Ip, rule: String) -> Bool:
    var slash = find_byte(rule, 47)
    if slash < 0:
        return False
    var addr_str = sub(rule, 0, slash)
    var prefix_str = sub_from(rule, slash + 1)
    if prefix_str.byte_length() == 0:
        return False
    for c in prefix_str.as_bytes():
        if not (c >= 48 and c <= 57):
            return False
    var prefix_opt = parse_u16_str(prefix_str)
    if not prefix_opt or prefix_opt.value() > 255:
        return False
    var prefix = prefix_opt.value()
    var bare_addr = addr_str
    var ab = addr_str.as_bytes()
    if len(ab) >= 2 and ab[0] == 91 and ab[len(ab) - 1] == 93:
        bare_addr = sub(addr_str, 1, len(ab) - 1)
    var net_opt = parse_ip(bare_addr)
    if not net_opt:
        return False
    var net = net_opt.value().copy()
    if len(ab) > 0 and ab[0] == 91 and not net.v6:
        return False
    if ip.v6 != net.v6:
        return False
    if not ip.v6:
        if prefix > 32:
            return False
        if prefix == 0:
            return True
        var mask = (UInt128(0xFFFFFFFF) << UInt128(32 - prefix)) & UInt128(0xFFFFFFFF)
        return (ip.v & mask) == (net.v & mask)
    if prefix > 128:
        return False
    if prefix == 0:
        return True
    var mask6 = UInt128.max << UInt128(128 - prefix)
    return (ip.v & mask6) == (net.v & mask6)


struct NoProxyEntry(Copyable):
    var host: String
    var has_port: Bool
    var port: Int

    def __init__(out self, host: String, has_port: Bool, port: Int):
        self.host = host
        self.has_port = has_port
        self.port = port


def parse_no_proxy_entry(entry: String) -> Optional[NoProxyEntry]:
    var eb = entry.as_bytes()
    if len(eb) > 0 and eb[0] == 91:
        var after_open = sub_from(entry, 1)
        var close = find_byte(after_open, 93)
        if close < 0:
            return None
        var addr = sub(after_open, 0, close)
        var rest = sub_from(after_open, close + 1)
        if not is_ipv6(addr):
            return None
        if rest.byte_length() == 0:
            return NoProxyEntry(addr, False, 0)
        if rest.as_bytes()[0] == 47:
            return NoProxyEntry(entry, False, 0)
        if rest.as_bytes()[0] != 58:
            return None
        var p = parse_u16_str(sub_from(rest, 1))
        if not p:
            return None
        return NoProxyEntry(addr, True, p.value())
    var colon = rfind_byte(entry, 58)
    if colon >= 0:
        var host = sub(entry, 0, colon)
        var port_str = sub_from(entry, colon + 1)
        if find_byte(host, 58) >= 0:
            return NoProxyEntry(entry, False, 0)
        if port_str.byte_length() == 0:
            return None
        var p2 = parse_u16_str(port_str)
        if not p2:
            return None
        return NoProxyEntry(host, True, p2.value())
    return NoProxyEntry(entry, False, 0)


def strip_trailing_dot(s: String) -> String:
    if s.endswith("."):
        return sub(s, 0, s.byte_length() - 1)
    return s


def matches_no_proxy(no_proxy: String, host: String, port: Int) -> Bool:
    var bare_host = host
    if find_byte(host, 91) >= 0 or find_byte(host, 93) >= 0:
        if not (host.startswith("[") and host.endswith("]")) or host.byte_length() < 2:
            return False
        var inner = sub(host, 1, host.byte_length() - 1)
        if not is_ipv6(inner):
            return False
        bare_host = inner
    var host_lc = to_ascii_lowercase(bare_host)
    var host_domain = strip_trailing_dot(host_lc)
    var host_ip = parse_ip(bare_host)
    for raw_entry in split_commas(no_proxy):
        var entry = trim_ascii(raw_entry)
        if entry.byte_length() == 0:
            continue
        if entry == "*":
            return True
        var parsed = parse_no_proxy_entry(entry)
        if not parsed:
            continue
        var rule_host = parsed.value().host
        if parsed.value().has_port and parsed.value().port != port:
            continue
        if host_ip:
            var rip = parse_ip(rule_host)
            if (rip and rip.value() == host_ip.value()) or matches_cidr(host_ip.value(), rule_host):
                return True
            continue
        var suffix = rule_host
        if rule_host.startswith("."):
            suffix = sub_from(rule_host, 1)
        if find_byte(rule_host, 47) >= 0 or Bool(parse_ip(rule_host)) or Bool(parse_ip(suffix)):
            continue
        var suffix_lc = to_ascii_lowercase(suffix)
        var suffix_domain = strip_trailing_dot(suffix_lc)
        if host_domain.byte_length() == 0 or suffix_domain.byte_length() == 0:
            continue
        if host_domain == suffix_domain:
            return True
        if host_domain.endswith(suffix_domain):
            var prefix = sub(host_domain, 0, host_domain.byte_length() - suffix_domain.byte_length())
            if prefix.endswith("."):
                return True
    return False


def first_non_empty_env(keys: List[String], env: Dict[String, String]) -> Optional[String]:
    for key in keys:
        var v = env.get(key)
        if v and trim_ascii(v.value()).byte_length() > 0:
            return v.value()
    return None


def resolve_proxy_with(config: ProxyConfig, target: Url, env: Dict[String, String]) raises HttpError -> Optional[ProxyEndpoint]:
    var raw_url: Optional[String]
    var no_proxy: Optional[String]
    if config.kind == ProxyKind.NoProxy:
        return None
    elif config.kind == ProxyKind.ExplicitUrl:
        raw_url = config.url
        no_proxy = config.no_proxy.copy()
    else:
        no_proxy = first_non_empty_env(["NO_PROXY", "no_proxy"], env)
        if target.scheme == Scheme.Http:
            raw_url = first_non_empty_env(["ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy"], env)
        else:
            raw_url = first_non_empty_env(["ALL_PROXY", "all_proxy", "HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"], env)
    if no_proxy and matches_no_proxy(no_proxy.value(), target.host, target.port):
        return None
    if not raw_url:
        return None
    return parse_proxy_url(raw_url.value())


def decode_hex_digit(b: UInt8) raises HttpError -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    raise HttpError.proxy_failed("proxy URL userinfo contains invalid percent-encoding")


def decode_proxy_userinfo(raw: String) raises HttpError -> List[UInt8]:
    var bytes = raw.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i < len(bytes):
        var b: UInt8
        if bytes[i] == 37:
            if i + 2 >= len(bytes):
                raise HttpError.proxy_failed("proxy URL userinfo contains incomplete percent-encoding")
            var hi = decode_hex_digit(bytes[i + 1])
            var lo = decode_hex_digit(bytes[i + 2])
            i += 3
            b = UInt8((hi << 4) | lo)
        else:
            b = bytes[i]
            i += 1
        if b < 0x20 or b == 0x7F:
            raise HttpError.proxy_failed("proxy URL userinfo contains disallowed control byte")
        out.append(b)
    return out^


def encode_base64(input: Span[mut=False, UInt8, _]) -> String:
    var tbl = B64_TABLE.as_bytes()
    var out = List[UInt8]()
    var n = len(input)
    var i = 0
    while i + 3 <= n:
        var v = (UInt32(input[i]) << 16) | (UInt32(input[i + 1]) << 8) | UInt32(input[i + 2])
        out.append(tbl[Int((v >> 18) & 0x3F)])
        out.append(tbl[Int((v >> 12) & 0x3F)])
        out.append(tbl[Int((v >> 6) & 0x3F)])
        out.append(tbl[Int(v & 0x3F)])
        i += 3
    var rem = n - i
    if rem == 1:
        var v = UInt32(input[i]) << 16
        out.append(tbl[Int((v >> 18) & 0x3F)])
        out.append(tbl[Int((v >> 12) & 0x3F)])
        out.append(61)
        out.append(61)
    elif rem == 2:
        var v = (UInt32(input[i]) << 16) | (UInt32(input[i + 1]) << 8)
        out.append(tbl[Int((v >> 18) & 0x3F)])
        out.append(tbl[Int((v >> 12) & 0x3F)])
        out.append(tbl[Int((v >> 6) & 0x3F)])
        out.append(61)
    return String(unsafe_from_utf8=out)


def parse_proxy_url(raw: String) raises HttpError -> ProxyEndpoint:
    var trimmed = trim_ascii(raw)
    if trimmed.byte_length() == 0:
        raise HttpError.proxy_failed("proxy URL must not be empty")
    for b in trimmed.as_bytes():
        if b <= 0x20 or b >= 0x7F:
            raise HttpError.proxy_failed("proxy URL contains disallowed whitespace, control, or non-ASCII byte")
    var tb = trimmed.as_bytes()
    var sep = -1
    for i in range(len(tb) - 2):
        if tb[i] == 58 and tb[i + 1] == 47 and tb[i + 2] == 47:
            sep = i
            break
    if sep < 0:
        raise HttpError.proxy_failed("proxy URL must start with http:// or https://")
    var scheme_raw = sub(trimmed, 0, sep)
    var rest = sub_from(trimmed, sep + 3)
    var scheme: Scheme
    var sl = to_ascii_lowercase(scheme_raw)
    if sl == "http":
        scheme = Scheme.Http
    elif sl == "https":
        scheme = Scheme.Https
    else:
        raise HttpError.proxy_failed(String("unsupported proxy scheme '", scheme_raw, "' (only http:// and https:// are supported)"))
    var authority = rest
    if rest.endswith("/"):
        authority = sub(rest, 0, rest.byte_length() - 1)
    for c in authority.as_bytes():
        if c == 47 or c == 63 or c == 35 or c == 92:
            raise HttpError.proxy_failed("proxy URL must not include a path, query, fragment, or backslash")
    var auth_header: Optional[String] = None
    var hostport = authority
    var at = rfind_byte(authority, 64)
    if at >= 0:
        var userinfo = sub(authority, 0, at)
        hostport = sub_from(authority, at + 1)
        if userinfo.byte_length() == 0:
            raise HttpError.proxy_failed("proxy URL has empty userinfo")
        var colon = find_byte(userinfo, 58)
        var raw_user = userinfo
        var raw_pass = String()
        if colon >= 0:
            raw_user = sub(userinfo, 0, colon)
            raw_pass = sub_from(userinfo, colon + 1)
        var user = decode_proxy_userinfo(raw_user)
        for c in user:
            if c == 58:
                raise HttpError.proxy_failed("proxy URL username must not contain ':'")
        var pass_ = decode_proxy_userinfo(raw_pass)
        var creds = List[UInt8]()
        creds.extend(user.copy())
        creds.append(58)
        creds.extend(pass_.copy())
        var header = String("Basic ", encode_base64(Span(creds)))
        try:
            validate_header_value(header)
        except e:
            raise HttpError.proxy_failed(e.message())
        auth_header = header
    try:
        var hp = parse_host_port(hostport, scheme.default_port())
        return ProxyEndpoint(scheme, hp.host, hp.port, auth_header)
    except e2:
        raise HttpError.proxy_failed(e2.message())


def establish_connect_tunnel[S: ByteStream](mut stream: S, target: Url, proxy_auth: Optional[String], max_header_bytes: Int, max_headers: Int, mut seed: List[UInt8]) raises HttpError:
    """CONNECT handshake. Rust returns the leftover bytes; here they are stored in `seed`."""
    var authority = target.authority_with_port()
    var connect_header_count = 1
    var wire = String("CONNECT ", authority, " HTTP/1.1\r\nHost: ", authority, "\r\n")
    if proxy_auth:
        connect_header_count += 1
        wire += String("Proxy-Authorization: ", proxy_auth.value(), "\r\n")
    wire += "\r\n"
    if connect_header_count > max_headers:
        raise HttpError.too_many_headers(connect_header_count, max_headers)
    if wire.byte_length() > max_header_bytes:
        raise HttpError.header_too_large(wire.byte_length(), max_header_bytes)
    try:
        stream.write_all(wire.as_bytes())
    except err:
        if err.kind == HttpErrorKind.Timeout:
            raise err^
        raise HttpError.proxy_failed(String("writing CONNECT request: ", err.message()))
    seed = List[UInt8]()
    var parsed: ParsedHead
    try:
        parsed = read_connect_response_head(stream, seed, max_header_bytes, max_headers)
    except err2:
        if err2.kind == HttpErrorKind.InvalidResponse:
            raise HttpError.proxy_failed(String("invalid CONNECT response: ", err2.msg))
        raise err2^
    if parsed.status < 200 or parsed.status > 299:
        var detail: String
        if parsed.reason.byte_length() == 0:
            detail = String("CONNECT ", authority, " rejected with HTTP ", parsed.status)
        else:
            detail = String("CONNECT ", authority, " rejected with HTTP ", parsed.status, " ", parsed.reason)
        raise HttpError.proxy_failed(detail)
