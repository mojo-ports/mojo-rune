# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/lib.rs (Url struct and accessors)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The parsed URL value and its read-only accessors.

Deviations (recorded here because Mojo cannot attach methods from another module, and the
parser, builders and mutators need `Url` without importing back into this file):
- Parsing, joining, setters, query/path mutation and file paths are free functions in `lib.mojo`,
  `mutate.mojo` and `file_path.mojo` (`parse(s)`, `join(base, s)`, `set_port(mut url, p)`, ...).
- Offsets are `Int` (checked against u32::MAX when serialized) instead of `u32`.
- `HostInternal::None` is `NoHost`. `Option<&str>` results are `Optional[String]`.
- `default_port` and `is_special_scheme` live here (builder imports this file, so they cannot
  live in builder).
- `Origin::new_opaque()` returns `Opaque(0)`: all opaque origins compare equal (the sentinel
  used on targets without atomics). There is no global counter.
"""

from rune_url.host import Host, HostInternal, host_display, host_internal_is_domain, host_internal_is_none


def default_port(scheme: String) -> Optional[UInt16]:
    if scheme == "http" or scheme == "ws":
        return UInt16(80)
    if scheme == "https" or scheme == "wss":
        return UInt16(443)
    if scheme == "ftp":
        return UInt16(21)
    return None


def is_special_scheme(scheme: String) -> Bool:
    return (
        scheme == "http" or scheme == "https" or scheme == "ws" or scheme == "wss"
        or scheme == "ftp" or scheme == "file"
    )


def substr(s: String, start: Int, end: Int) -> String:
    """Byte range [start, end) of `s`. Callers only pass ASCII-delimited boundaries."""
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


union Origin(Copyable):
    case Opaque(UInt64)
    case Tuple(String, Host, UInt16)


def origin_ascii(o: Origin) -> String:
    """Rust `Origin::ascii_serialization`."""
    match o:
        case Origin.Opaque(_):
            return "null"
        case Origin.Tuple(scheme, host, port):
            var out = scheme + "://" + host_display(host)
            var dp = default_port(scheme)
            if not dp or dp.value() != port:
                out += ":" + String(Int(port))
            return out^


def origin_is_tuple(o: Origin) -> Bool:
    match o:
        case Origin.Tuple(_, _, _):
            return True
        case _:
            return False



struct Url(Copyable, Movable):
    var serialization: String
    var scheme_end: Int
    var username_end: Int
    var host_start: Int
    var host_end: Int
    var host: HostInternal
    var port: Optional[UInt16]
    var path_start: Int
    var query_start: Optional[Int]
    var fragment_start: Optional[Int]
    var has_opaque_path: Bool

    def __init__(
        out self,
        var serialization: String,
        scheme_end: Int,
        username_end: Int,
        host_start: Int,
        host_end: Int,
        host: HostInternal,
        port: Optional[UInt16],
        path_start: Int,
        query_start: Optional[Int],
        fragment_start: Optional[Int],
        has_opaque_path: Bool,
    ):
        self.serialization = serialization^
        self.scheme_end = scheme_end
        self.username_end = username_end
        self.host_start = host_start
        self.host_end = host_end
        self.host = host
        self.port = port
        self.path_start = path_start
        self.query_start = query_start
        self.fragment_start = fragment_start
        self.has_opaque_path = has_opaque_path

    @staticmethod
    def empty() -> Url:
        """Placeholder used where Rust has no base (never observable)."""
        return Url(String(), 0, 0, 0, 0, HostInternal.NoHost(), None, 0, None, None, False)

    def as_str(self) -> String:
        return self.serialization.copy()

    def scheme(self) -> String:
        return substr(self.serialization, 0, self.scheme_end)

    def cannot_be_a_base(self) -> Bool:
        return self.has_opaque_path

    def has_authority(self) -> Bool:
        return self.host_start > self.scheme_end + 1

    def has_host(self) -> Bool:
        return not host_internal_is_none(self.host)

    def username(self) -> String:
        if self.has_authority() and self.username_end > self.scheme_end + 3:
            return substr(self.serialization, self.scheme_end + 3, self.username_end)
        return String()

    def password(self) -> Optional[String]:
        if self.has_authority() and self.host_start > self.username_end + 1:
            return substr(self.serialization, self.username_end + 1, self.host_start - 1)
        return None

    def authority(self) -> String:
        if self.has_authority():
            return substr(self.serialization, self.scheme_end + 3, self.path_start)
        return String()

    def host_str(self) -> Optional[String]:
        if self.has_host():
            return substr(self.serialization, self.host_start, self.host_end)
        return None

    def host_value(self) -> Optional[Host]:
        """Rust `Url::host()`: the parsed host, or None."""
        match self.host:
            case HostInternal.NoHost():
                return None
            case HostInternal.Domain():
                return Host.Domain(substr(self.serialization, self.host_start, self.host_end))
            case HostInternal.Ipv4(addr):
                return Host.Ipv4(addr)
            case HostInternal.Ipv6(addr):
                return Host.Ipv6(addr)

    def domain(self) -> Optional[String]:
        if host_internal_is_domain(self.host):
            return substr(self.serialization, self.host_start, self.host_end)
        return None

    def port_or_known_default(self) -> Optional[UInt16]:
        if self.port:
            return self.port
        return default_port(self.scheme())

    def path(self) -> String:
        var end = self.serialization.byte_length()
        if self.query_start:
            end = self.query_start.value()
        elif self.fragment_start:
            end = self.fragment_start.value()
        return substr(self.serialization, self.path_start, end)

    def first_path_segment(self) -> Optional[String]:
        if self.has_opaque_path:
            return None
        var p = self.path()
        if not p.startswith("/"):
            return None
        return split_on_slash(substr(p, 1, p.byte_length()))[0].copy()

    def path_segments(self) -> Optional[List[String]]:
        if self.has_opaque_path:
            return None
        var p = self.path()
        if not p.startswith("/"):
            return None
        return split_on_slash(substr(p, 1, p.byte_length()))

    def query(self) -> Optional[String]:
        if self.query_start:
            var start = self.query_start.value() + 1
            var end = self.serialization.byte_length()
            if self.fragment_start:
                end = self.fragment_start.value()
            return substr(self.serialization, start, end)
        return None

    def fragment(self) -> Optional[String]:
        if self.fragment_start:
            return substr(self.serialization, self.fragment_start.value() + 1, self.serialization.byte_length())
        return None

    def origin(self) -> Origin:
        var sch = self.scheme()
        if sch == "http" or sch == "https" or sch == "ws" or sch == "wss" or sch == "ftp":
            var pp = self.port_or_known_default()
            var h = self.host_value()
            if h and pp:
                return Origin.Tuple(sch, h.value().copy(), pp.value())
        return Origin.Opaque(UInt64(0))


def split_on_slash(s: String) -> List[String]:
    """Rust `str::split('/')`: keeps empty pieces; "" yields one empty piece."""
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == 47:
            out.append(substr(s, start, i))
            start = i + 1
    out.append(substr(s, start, len(b)))
    return out^
