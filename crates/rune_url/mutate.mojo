# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/mutate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-place URL component setters, the query serializer and the path-segment editor.

Deviations:
- Setters are free functions taking `mut url: Url` (`set_port(mut url, p)`). Rust `Result<(), ()>`
  errors raise `Error("()")`. Rust `Result<(), ParseError>` errors raise the variant name.
- `UrlQuery` and `PathSegmentsMut` had a Drop that wrote back into the URL. Mojo has no borrow
  held across calls here, so the write-back is explicit: `commit_query(mut url, ser)` and
  `seg.commit(mut url)`. Call it once; nothing is written if it is not called.
- Method chaining is replaced by separate calls.
"""

from rune_url.error import ParseError, parse_error
from rune_url.form import Serializer
from rune_url.host import HostInternal, host_internal_is_domain, parse_host_into
from rune_url.parser.builder import (
    SerializedPath,
    UrlParts,
    parse_flat_path_override,
    path_segments_of,
    serialize_url,
    strip_tab_and_newline,
)
from rune_url.percent import (
    AsciiSet,
    FRAGMENT,
    PATH_SEGMENT,
    QUERY,
    SPECIAL_PATH_SEGMENT,
    SPECIAL_QUERY,
    USERINFO,
    append_percent_encoded,
    find_encoded,
)
from rune_url.url import Url, default_port, is_special_scheme, substr


def _unit_error() -> Error:
    return Error("()")


def encode_stripped(input: String, set: AsciiSet) -> String:
    var clean = strip_tab_and_newline(input)
    var out = String()
    append_percent_encoded(out, clean.as_bytes(), set)
    return out^


def _to_ascii_lower_string(s: String) -> String:
    var b = s.as_bytes()
    var out = List[UInt8]()
    for i in range(len(b)):
        var c = b[i]
        if c >= 65 and c <= 90:
            c += 32
        out.append(c)
    return String(unsafe_from_utf8=Span(out))


def set_scheme(mut url: Url, scheme: String) raises:
    """Changes the scheme; raises `()` for invalid or incompatible transitions."""
    var b = scheme.as_bytes()
    if len(b) == 0:
        raise _unit_error()
    var first = b[0]
    if not ((first >= 65 and first <= 90) or (first >= 97 and first <= 122)):
        raise _unit_error()
    for i in range(1, len(b)):
        var c = b[i]
        var ok = (
            (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
            or c == 43 or c == 45 or c == 46
        )
        if not ok:
            raise _unit_error()
    var has_upper = False
    for i in range(len(b)):
        if b[i] >= 65 and b[i] <= 90:
            has_upper = True
    var next = _to_ascii_lower_string(scheme) if has_upper else scheme.copy()
    var was_special = is_special_scheme(url.scheme())
    var now_special = is_special_scheme(next)
    if was_special != now_special:
        raise _unit_error()
    var pw = url.password()
    var has_creds = url.username().byte_length() > 0 or pw.__bool__()
    if next == "file" and (has_creds or url.port.__bool__()):
        raise _unit_error()
    if now_special and next != "file" and not url.has_host():
        raise _unit_error()
    var parts = UrlParts.from_url(url)
    parts.scheme = next.copy()
    if parts.scheme == "file" and parts.host_str == "localhost":
        parts.clear_host(True)
    if parts.port:
        var dp = default_port(parts.scheme)
        if dp and dp.value() == parts.port.value():
            parts.port = None
    try:
        url = serialize_url(parts)
    except:
        raise _unit_error()


def set_username(mut url: Url, username: String) raises:
    if not url.has_host() or url.scheme() == "file":
        raise _unit_error()
    var parts = UrlParts.from_url(url)
    parts.username = encode_stripped_plain(username, USERINFO)
    try:
        url = serialize_url(parts)
    except:
        raise _unit_error()


def encode_stripped_plain(input: String, set: AsciiSet) -> String:
    var out = String()
    append_percent_encoded(out, input.as_bytes(), set)
    return out^


def set_password(mut url: Url, password: Optional[String]) raises:
    if not url.has_host() or url.scheme() == "file":
        raise _unit_error()
    var parts = UrlParts.from_url(url)
    if password:
        parts.password = encode_stripped_plain(password.value(), USERINFO)
    else:
        parts.password = String()
    try:
        url = serialize_url(parts)
    except:
        raise _unit_error()


def set_host(mut url: Url, host: Optional[String]) raises:
    """Changes the host; raises the Rust ParseError variant on failure."""
    if url.has_opaque_path:
        raise parse_error(ParseError.SetHostOnCannotBeABaseUrl)
    var special = is_special_scheme(url.scheme())
    var is_file = url.scheme() == "file"
    var pw = url.password()
    var has_creds_or_port = url.port.__bool__() or url.username().byte_length() > 0 or pw.__bool__()
    var host_buf = String()
    var parts = UrlParts.from_url(url)
    if not host:
        if (special and not is_file) or has_creds_or_port:
            raise parse_error(ParseError.EmptyHost)
        parts.clear_host(is_file)
    else:
        var cleaned = strip_tab_and_newline(host.value())
        if cleaned.byte_length() == 0:
            if (special and not is_file) or ((not is_file) and has_creds_or_port):
                raise parse_error(ParseError.EmptyHost)
            parts.clear_host(True)
        else:
            var internal = parse_host_into(cleaned, not special, host_buf)
            if is_file and host_internal_is_domain(internal) and host_buf == "localhost":
                parts.clear_host(True)
            else:
                parts.has_authority = True
                parts.host_str = host_buf.copy()
                parts.host_internal = internal
    url = serialize_url(parts)


def set_port(mut url: Url, port: Optional[UInt16]) raises:
    if not url.has_host() or url.scheme() == "file":
        raise _unit_error()
    var parts = UrlParts.from_url(url)
    var dp = default_port(parts.scheme)
    if port and dp and port.value() == dp.value():
        parts.port = None
    else:
        parts.port = port
    try:
        url = serialize_url(parts)
    except:
        raise _unit_error()


def set_path(mut url: Url, path: String):
    """Replaces the path; a no-op on cannot-be-a-base URLs. Errors are ignored (as in Rust)."""
    if url.has_opaque_path:
        return
    var flat = parse_flat_path_override(url.scheme(), url.has_authority(), path)
    var parts = UrlParts.from_url(url)
    parts.path = SerializedPath.Flat(flat)
    try:
        url = serialize_url(parts)
    except:
        pass


def set_query(mut url: Url, query: Optional[String]):
    var set = SPECIAL_QUERY if is_special_scheme(url.scheme()) else QUERY
    var parts = UrlParts.from_url(url)
    if query:
        parts.query = encode_stripped(query.value(), set)
    else:
        parts.query = None
    try:
        url = serialize_url(parts)
    except:
        pass


def set_fragment(mut url: Url, fragment: Optional[String]):
    var parts = UrlParts.from_url(url)
    if fragment:
        parts.fragment = encode_stripped(fragment.value(), FRAGMENT)
    else:
        parts.fragment = None
    try:
        url = serialize_url(parts)
    except:
        pass


def query_pairs_mut(url: Url) raises -> Serializer:
    """Serializer over the current query (Rust `query_pairs_mut`). Call `commit_query` to store it."""
    var q = url.query()
    var buffer = q.value().copy() if q else String()
    return Serializer(buffer^, 0)


def commit_query(mut url: Url, ser: Serializer):
    """Writes the serialized query back into `url` (Rust UrlQuery drop / finish)."""
    var buffer = ser.target.copy()
    if buffer.byte_length() == 0:
        set_query(url, None)
    else:
        set_query(url, buffer)


@fieldwise_init
struct PathSegmentsMut(Movable):
    var segments: List[String]
    var had_leading_slash: Bool
    var dirty: Bool
    var url_scheme: String

    def clear(mut self):
        self.segments = List[String]()
        self.dirty = True

    def pop(mut self):
        if len(self.segments) > 0:
            _ = self.segments.pop()
            self.dirty = True

    def pop_if_empty(mut self):
        if len(self.segments) > 0 and self.segments[len(self.segments) - 1].byte_length() == 0:
            _ = self.segments.pop()
            self.dirty = True

    def push(mut self, segment: String):
        """Appends one encoded segment. `.` and `..` are ignored (url 2.5 semantics)."""
        if segment == "." or segment == "..":
            return
        var set = SPECIAL_PATH_SEGMENT if is_special_scheme(self.url_scheme) else PATH_SEGMENT
        var out = String()
        append_percent_encoded(out, segment.as_bytes(), set)
        self.segments.append(out^)
        self.dirty = True

    def extend(mut self, segments: List[String]):
        for i in range(len(segments)):
            self.push(segments[i])

    def commit(self, mut url: Url):
        """Writes the segments back into `url` (Rust PathSegmentsMut drop)."""
        if not self.dirty:
            return
        var segments = self.segments.copy()
        if (is_special_scheme(url.scheme()) or self.had_leading_slash) and len(segments) == 0:
            segments.append(String())
        var parts = UrlParts.from_url(url)
        parts.path = SerializedPath.Segments(segments^)
        try:
            url = serialize_url(parts)
        except:
            pass


def path_segments_mut(url: Url) raises -> PathSegmentsMut:
    if url.has_opaque_path:
        raise _unit_error()
    var had_leading_slash = url.path().startswith("/")
    var segments = path_segments_of(url)
    if len(segments) == 1 and segments[0].byte_length() == 0:
        segments = List[String]()
    return PathSegmentsMut(segments^, had_leading_slash, False, url.scheme())
