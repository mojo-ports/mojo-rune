# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strict HTTP/HTTPS URL parser and authority formatter, plus the IPv4/IPv6 literal parsers
that std::net provides to the Rust crate (same strictness: no leading zeros in IPv4 octets,
1-4 hex digits per IPv6 group, embedded IPv4 tail)."""

from rune_http.http_error import HttpError


enum Scheme(Copyable, ImplicitlyCopyable, Equatable):
    case Http
    case Https

    def default_port(self) -> Int:
        match self:
            case Self.Http:
                return 80
            case Self.Https:
                return 443

    def as_str(self) -> String:
        match self:
            case Self.Http:
                return "http"
            case Self.Https:
                return "https"


def hex_val(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    return -1


def read_ipv4_at(b: Span[mut=False, UInt8, _], pos: Int, mut out: UInt32) -> Int:
    """Parses a dotted quad starting at pos. Returns the end position or -1 (no partial consume)."""
    var p = pos
    var value: UInt32 = 0
    for octet in range(4):
        if octet > 0:
            if p >= len(b) or b[p] != 46:
                return -1
            p += 1
        var digits = 0
        var n = 0
        var first_zero = False
        while p < len(b) and b[p] >= 48 and b[p] <= 57:
            if digits == 0 and b[p] == 48:
                first_zero = True
            n = n * 10 + Int(b[p]) - 48
            digits += 1
            p += 1
            if digits > 3:
                return -1
        if digits == 0 or (digits > 1 and first_zero) or n > 255:
            return -1
        value = (value << 8) | UInt32(n)
    out = value
    return p


def parse_ipv4(s: String) -> Optional[UInt32]:
    var b = s.as_bytes()
    var v: UInt32 = 0
    var end = read_ipv4_at(b, 0, v)
    if end == len(b):
        return v
    return None


def read_hex_group(b: Span[mut=False, UInt8, _], pos: Int, mut out: Int) -> Int:
    var p = pos
    var n = 0
    var digits = 0
    while p < len(b) and hex_val(b[p]) >= 0:
        n = n * 16 + hex_val(b[p])
        digits += 1
        p += 1
        if digits > 4:
            return -1
    if digits == 0:
        return -1
    out = n
    return p


def read_groups(b: Span[mut=False, UInt8, _], mut pos: Int, mut groups: List[Int], limit: Int, mut ipv4: Bool) -> Int:
    """Rust read_groups over groups[..limit]; returns the number of groups read."""
    ipv4 = False
    for i in range(limit):
        if i < limit - 1:
            var p = pos
            var ok = True
            if i > 0:
                if p < len(b) and b[p] == 58:
                    p += 1
                else:
                    ok = False
            if ok:
                var v: UInt32 = 0
                var e = read_ipv4_at(b, p, v)
                if e >= 0:
                    groups[i] = Int(v >> 16)
                    groups[i + 1] = Int(v & 0xFFFF)
                    pos = e
                    ipv4 = True
                    return i + 2
        var p2 = pos
        var ok2 = True
        if i > 0:
            if p2 < len(b) and b[p2] == 58:
                p2 += 1
            else:
                ok2 = False
        if ok2:
            var g = 0
            var e2 = read_hex_group(b, p2, g)
            if e2 >= 0:
                groups[i] = g
                pos = e2
                continue
        return i
    return limit


def parse_ipv6(s: String) -> Optional[List[Int]]:
    """Returns the eight 16-bit groups, or None when `s` is not a valid IPv6 address."""
    var b = s.as_bytes()
    var pos = 0
    var head = List[Int](length=8, fill=0)
    var head_ipv4 = False
    var head_size = read_groups(b, pos, head, 8, head_ipv4)
    if head_size == 8:
        if pos == len(b):
            return head^
        return None
    if head_ipv4:
        return None
    if pos + 2 > len(b) or b[pos] != 58 or b[pos + 1] != 58:
        return None
    pos += 2
    var limit = 8 - (head_size + 1)
    var tail = List[Int](length=8, fill=0)
    var tail_ipv4 = False
    var tail_size = read_groups(b, pos, tail, limit, tail_ipv4)
    if pos != len(b):
        return None
    for k in range(tail_size):
        head[8 - tail_size + k] = tail[k]
    return head^


def is_ipv6(s: String) -> Bool:
    return Bool(parse_ipv6(s))


def to_ascii_lowercase(s: String) -> String:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c + 32 if (c >= 65 and c <= 90) else c)
    return String(unsafe_from_utf8=out)


def eq_ignore_ascii_case(a: String, b: String) -> Bool:
    return to_ascii_lowercase(a) == to_ascii_lowercase(b)


def find_byte(s: String, c: UInt8) -> Int:
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == c:
            return i
    return -1


def rfind_byte(s: String, c: UInt8) -> Int:
    var b = s.as_bytes()
    var i = len(b) - 1
    while i >= 0:
        if b[i] == c:
            return i
        i -= 1
    return -1


def sub(s: String, a: Int, b: Int) -> String:
    return String(unsafe_from_utf8=s.as_bytes()[a:b])


def sub_from(s: String, a: Int) -> String:
    return sub(s, a, s.byte_length())


def is_alnum(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def parse_port(port_str: String, default_port: Int) raises HttpError -> Int:
    if port_str.byte_length() == 0:
        return default_port
    for c in port_str.as_bytes():
        if not (c >= 48 and c <= 57):
            raise HttpError.invalid_url(String("invalid port: ", port_str))
    var n = 0
    for c in port_str.as_bytes():
        n = n * 10 + Int(c) - 48
        if n > 65535:
            raise HttpError.invalid_url(String("port out of range: ", port_str))
    if n == 0:
        raise HttpError.invalid_url("port 0 is not valid")
    return n


@fieldwise_init
struct HostPort(Copyable):
    var host: String
    var port: Int
    var is_ipv6: Bool


def parse_host_port(hostport: String, default_port: Int) raises HttpError -> HostPort:
    """Parses host[:port] or [ipv6][:port] into (lowercase bare host, port, is_ipv6)."""
    if hostport.byte_length() == 0:
        raise HttpError.invalid_url("URL host must not be empty")
    if hostport.as_bytes()[0] == 91:
        var after_open = sub_from(hostport, 1)
        var close = find_byte(after_open, 93)
        if close < 0:
            raise HttpError.invalid_url("unclosed IPv6 literal in URL")
        var addr_str = sub(after_open, 0, close)
        var rest = sub_from(after_open, close + 1)
        if not is_ipv6(addr_str):
            raise HttpError.invalid_url(String("invalid IPv6 literal: [", addr_str, "]"))
        var port: Int
        if rest.byte_length() == 0:
            port = default_port
        elif rest.as_bytes()[0] == 58:
            port = parse_port(sub_from(rest, 1), default_port)
        else:
            raise HttpError.invalid_url("unexpected characters after IPv6 literal in URL")
        return HostPort(to_ascii_lowercase(addr_str), port, True)
    var host_str = hostport
    var port2 = default_port
    var colon = rfind_byte(hostport, 58)
    if colon >= 0:
        var h = sub(hostport, 0, colon)
        if find_byte(h, 58) >= 0:
            raise HttpError.invalid_url("IPv6 literal in URL must be enclosed in brackets")
        host_str = h^
        port2 = parse_port(sub_from(hostport, colon + 1), default_port)
    if host_str.byte_length() == 0:
        raise HttpError.invalid_url("URL host must not be empty")
    for c in host_str.as_bytes():
        if not (is_alnum(c) or c == 45 or c == 46 or c == 95):
            raise HttpError.invalid_url(String("URL host contains disallowed character: ", host_str))
    return HostPort(to_ascii_lowercase(host_str), port2, False)


struct Url(Copyable, Equatable, Writable):
    var scheme: Scheme
    var host: String
    var port: Int
    var is_ipv6: Bool
    var path_and_query: String

    def __init__(out self, scheme: Scheme, host: String, port: Int, is_ipv6: Bool, path_and_query: String):
        self.scheme = scheme
        self.host = host
        self.port = port
        self.is_ipv6 = is_ipv6
        self.path_and_query = path_and_query

    @staticmethod
    def parse(raw: String) raises HttpError -> Self:
        """Parses an absolute http:// or https:// URL (fragment stripped)."""
        if raw.byte_length() == 0:
            raise HttpError.invalid_url("URL must not be empty")
        for b in raw.as_bytes():
            if b <= 0x20 or b >= 0x7F:
                raise HttpError.invalid_url("URL contains disallowed whitespace, control, or non-ASCII byte")
        var sep = -1
        var rb = raw.as_bytes()
        for i in range(len(rb) - 2):
            if rb[i] == 58 and rb[i + 1] == 47 and rb[i + 2] == 47:
                sep = i
                break
        if sep < 0:
            raise HttpError.invalid_url("URL must include http:// or https:// scheme")
        var scheme_raw = sub(raw, 0, sep)
        var rest = sub_from(raw, sep + 3)
        var scheme: Scheme
        if eq_ignore_ascii_case(scheme_raw, "http"):
            scheme = Scheme.Http
        elif eq_ignore_ascii_case(scheme_raw, "https"):
            scheme = Scheme.Https
        else:
            raise HttpError.invalid_url(String("unsupported URL scheme: ", scheme_raw))
        var hash = find_byte(rest, 35)
        var without_frag = rest if hash < 0 else sub(rest, 0, hash)
        var wb = without_frag.as_bytes()
        var idx = -1
        for i in range(len(wb)):
            if wb[i] == 47 or wb[i] == 63:
                idx = i
                break
        var authority: String
        var path_and_query: String
        if idx >= 0 and wb[idx] == 47:
            authority = sub(without_frag, 0, idx)
            path_and_query = sub_from(without_frag, idx)
        elif idx >= 0:
            authority = sub(without_frag, 0, idx)
            path_and_query = String("/", sub_from(without_frag, idx))
        else:
            authority = without_frag
            path_and_query = "/"
        if find_byte(authority, 92) >= 0:
            raise HttpError.invalid_url("URL authority must not contain backslash")
        if find_byte(authority, 64) >= 0:
            raise HttpError.invalid_url("userinfo in request URL is not supported")
        var hp = parse_host_port(authority, scheme.default_port())
        return Self(scheme, hp.host, hp.port, hp.is_ipv6, path_and_query)

    def host_header(self) -> String:
        var include_port = self.port != self.scheme.default_port()
        if self.is_ipv6:
            if include_port:
                return String("[", self.host, "]:", self.port)
            return String("[", self.host, "]")
        if include_port:
            return String(self.host, ":", self.port)
        return self.host

    def authority_with_port(self) -> String:
        if self.is_ipv6:
            return String("[", self.host, "]:", self.port)
        return String(self.host, ":", self.port)

    def absolute_form(self) -> String:
        return String(self.scheme.as_str(), "://", self.host_header(), self.path_and_query)

    def __eq__(self, other: Self) -> Bool:
        return (
            self.scheme == other.scheme
            and self.host == other.host
            and self.port == other.port
            and self.is_ipv6 == other.is_ipv6
            and self.path_and_query == other.path_and_query
        )

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.scheme.as_str(), "://", self.host_header(), self.path_and_query)
