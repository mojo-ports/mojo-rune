# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/parser/builder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Structured URL builders and path-normalization helpers shared by the parser and setters.

Deviations:
- `SmallScheme` (inline scheme buffer) is a plain String.
- `BuilderPath::{Opaque, List}` is `FlatUrlBuilder.has_opaque_path` plus one String
  (the opaque path, or the flat slash-prefixed list path). `SerializedPath` keeps its three cases.
- Offsets are checked against u32::MAX only once, at the end (same result as Rust's per-offset
  checks: Rust fails iff the total serialized length exceeds u32::MAX).
- `Cow` results are Strings.
"""

from rune_url.error import ParseError, parse_error
from rune_url.host import HostInternal, parse_host_into
from rune_url.percent import AsciiSet, PATH, USERINFO, append_percent_encoded, find_byte, find_either, find_encoded
from rune_url.url import Url, default_port, is_special_scheme, substr, split_on_slash


def _is_ascii_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_ascii_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _eq_ignore_ascii_case(s: String, lit: String) -> Bool:
    var a = s.as_bytes()
    var b = lit.as_bytes()
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        var x = a[i]
        var y = b[i]
        if x >= 65 and x <= 90:
            x += 32
        if y >= 65 and y <= 90:
            y += 32
        if x != y:
            return False
    return True


def preprocess_input(input: String) -> String:
    """Strips leading/trailing C0 controls and spaces, plus all embedded ASCII tab/LF/CR."""
    var b = input.as_bytes()
    var start = 0
    var end = len(b)
    while start < end and b[start] <= 0x20:
        start += 1
    while end > start and b[end - 1] <= 0x20:
        end -= 1
    return strip_tab_and_newline(substr(input, start, end))


def strip_tab_and_newline(input: String) -> String:
    var b = input.as_bytes()
    var has = False
    for i in range(len(b)):
        if b[i] == 9 or b[i] == 10 or b[i] == 13:
            has = True
            break
    if not has:
        return input.copy()
    var out = List[UInt8]()
    for i in range(len(b)):
        if not (b[i] == 9 or b[i] == 10 or b[i] == 13):
            out.append(b[i])
    return String(unsafe_from_utf8=Span(out))


def utf8_encode(cp: Int) -> List[UInt8]:
    var out = List[UInt8]()
    if cp < 0x80:
        out.append(UInt8(cp))
    elif cp < 0x800:
        out.append(UInt8(0xC0 | (cp >> 6)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        out.append(UInt8(0xE0 | (cp >> 12)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        out.append(UInt8(0xF0 | (cp >> 18)))
        out.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    return out^


def push_cp(mut out: String, cp: Int):
    out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(cp)))


def encode_char(mut out: String, cp: Int, set: AsciiSet):
    var bytes = utf8_encode(cp)
    append_percent_encoded(out, Span(bytes), set)


def is_windows_drive_letter(segment: String) -> Bool:
    var b = segment.as_bytes()
    return len(b) == 2 and _is_ascii_alpha(b[0]) and (b[1] == 58 or b[1] == 124)


def is_normalized_windows_drive_letter(segment: String) -> Bool:
    var b = segment.as_bytes()
    return len(b) == 2 and _is_ascii_alpha(b[0]) and b[1] == 58


def starts_with_windows_drive_letter[o: ImmOrigin](rest: Span[UInt8, o]) -> Bool:
    var n = len(rest)
    if n < 2:
        return False
    if not _is_ascii_alpha(rest[0]) or not (rest[1] == 58 or rest[1] == 124):
        return False
    if n == 2:
        return True
    var c = rest[2]
    return c == 47 or c == 92 or c == 63 or c == 35


def _is_single_dot(segment: String) -> Bool:
    return segment == "." or _eq_ignore_ascii_case(segment, "%2e")


def _is_double_dot(segment: String) -> Bool:
    return (
        segment == ".." or _eq_ignore_ascii_case(segment, ".%2e")
        or _eq_ignore_ascii_case(segment, "%2e.") or _eq_ignore_ascii_case(segment, "%2e%2e")
    )


def shorten_flat_path(scheme: String, mut flat: String):
    """Pops the final segment from a flat slash-prefixed path, keeping a file: drive root."""
    var b = flat.as_bytes()
    if scheme == "file" and len(b) > 0 and b[0] == 47:
        if is_normalized_windows_drive_letter(substr(flat, 1, len(b))):
            return
    var slash = -1
    for i in range(len(b)):
        if b[i] == 47:
            slash = i
    if slash >= 0:
        flat = substr(flat, 0, slash)


def _push_flat_path_segment_str(scheme: String, mut flat: String, segment: String, is_sep: Bool):
    if _is_double_dot(segment):
        shorten_flat_path(scheme, flat)
        if not is_sep:
            flat += "/"
    elif _is_single_dot(segment):
        if not is_sep:
            flat += "/"
    elif scheme == "file" and len(flat.as_bytes()) == 0 and is_windows_drive_letter(segment):
        flat += "/"
        flat += substr(segment, 0, 1)
        flat += ":"
    else:
        flat += "/"
        flat += segment


def push_flat_path_segment(scheme: String, mut flat: String, mut buffer: String, is_sep: Bool):
    _push_flat_path_segment_str(scheme, flat, buffer, is_sep)
    buffer = String()


def parse_flat_path_override(scheme: String, has_authority: Bool, input: String) -> String:
    """Parses and normalizes a replacement path into a flat slash-prefixed buffer (Url::set_path)."""
    var cleaned = strip_tab_and_newline(input)
    var special = is_special_scheme(scheme)
    var cb = cleaned.as_bytes()
    if not special and len(cb) == 0:
        if has_authority:
            return String()
        return String("/")
    var start = 0
    if len(cb) > 0 and (cb[0] == 47 or (special and cb[0] == 92)):
        start = 1
    var rest = substr(cleaned, start, len(cb))
    var bytes = rest.as_bytes()
    var flat = String()
    var buffer = String()
    var cursor = 0
    while True:
        var tail = bytes[cursor:]
        var off: Int
        if special:
            off = find_either(tail, 47, 92)
        else:
            off = find_byte(tail, 47)
        var seg_end: Int
        var is_sep: Bool
        if off >= 0:
            seg_end = cursor + off
            is_sep = True
        else:
            seg_end = len(bytes)
            is_sep = False
        var raw_span = bytes[cursor:seg_end]
        var raw = substr(rest, cursor, seg_end)
        var first_enc = find_encoded(raw_span, PATH)
        if first_enc == len(raw_span):
            _push_flat_path_segment_str(scheme, flat, raw, is_sep)
        else:
            buffer += substr(raw, 0, first_enc)
            append_percent_encoded(buffer, raw_span[first_enc:], PATH)
            push_flat_path_segment(scheme, flat, buffer, is_sep)
        if not is_sep:
            break
        cursor = seg_end + 1
    return flat^


def path_segments_of(url: Url) -> List[String]:
    """Rust `path_from_url` for the list case: segments of the path without its leading slash."""
    var path = url.path()
    if len(path.as_bytes()) == 0:
        return List[String]()
    var trimmed = path
    if path.startswith("/"):
        trimmed = substr(path, 1, len(path.as_bytes()))
    return split_on_slash(trimmed)


struct FlatUrlBuilder(Copyable, Movable):
    var scheme: String
    var username: String
    var password: String
    var has_authority: Bool
    var host_str: String
    var host_internal: HostInternal
    var port: Optional[UInt16]
    var has_opaque_path: Bool
    var path: String
    var query: Optional[String]
    var fragment: Optional[String]

    def __init__(out self):
        self.scheme = String()
        self.username = String()
        self.password = String()
        self.has_authority = False
        self.host_str = String()
        self.host_internal = HostInternal.NoHost()
        self.port = None
        self.has_opaque_path = False
        self.path = String()
        self.query = None
        self.fragment = None

    def is_special(self) -> Bool:
        return is_special_scheme(self.scheme)

    def clear_host(mut self, keep_authority: Bool):
        self.has_authority = keep_authority
        self.host_str = String()
        self.host_internal = HostInternal.NoHost()

    def parse_host(mut self, input: String, is_opaque: Bool) raises:
        self.host_internal = parse_host_into(input, is_opaque, self.host_str)
        self.has_authority = True

    def copy_authority_from(mut self, base: Url):
        self.username = base.username()
        var pw = base.password()
        self.password = pw.value().copy() if pw else String()
        self.has_authority = base.has_authority()
        self.copy_host_from(base)
        self.port = base.port

    def copy_host_from(mut self, base: Url):
        var hs = base.host_str()
        self.host_str = hs.value().copy() if hs else String()
        self.host_internal = base.host

    def finish(self) raises -> Url:
        return serialize_url(
            UrlParts(
                self.scheme.copy(),
                self.username.copy(),
                self.password.copy(),
                self.has_authority,
                self.host_str.copy(),
                self.host_internal,
                self.port,
                SerializedPath.Opaque(self.path.copy()) if self.has_opaque_path
                else SerializedPath.Flat(self.path.copy()),
                self.query.copy(),
                self.fragment.copy(),
            )
        )


union SerializedPath(Copyable):
    case Opaque(String)
    case Flat(String)
    case Segments(List[String])


struct UrlParts(Copyable, Movable):
    var scheme: String
    var username: String
    var password: String
    var has_authority: Bool
    var host_str: String
    var host_internal: HostInternal
    var port: Optional[UInt16]
    var path: SerializedPath
    var query: Optional[String]
    var fragment: Optional[String]

    def __init__(
        out self,
        var scheme: String,
        var username: String,
        var password: String,
        has_authority: Bool,
        var host_str: String,
        host_internal: HostInternal,
        port: Optional[UInt16],
        var path: SerializedPath,
        var query: Optional[String],
        var fragment: Optional[String],
    ):
        self.scheme = scheme^
        self.username = username^
        self.password = password^
        self.has_authority = has_authority
        self.host_str = host_str^
        self.host_internal = host_internal
        self.port = port
        self.path = path^
        self.query = query^
        self.fragment = fragment^

    @staticmethod
    def from_url(url: Url) -> UrlParts:
        var pw = url.password()
        var hs = url.host_str()
        var path: SerializedPath
        if url.has_opaque_path:
            path = SerializedPath.Opaque(url.path())
        else:
            path = SerializedPath.Flat(url.path())
        return UrlParts(
            url.scheme(),
            url.username(),
            pw.value().copy() if pw else String(),
            url.has_authority(),
            hs.value().copy() if hs else String(),
            url.host,
            url.port,
            path^,
            url.query(),
            url.fragment(),
        )

    def clear_host(mut self, keep_authority: Bool):
        self.has_authority = keep_authority
        self.host_str = String()
        self.host_internal = HostInternal.NoHost()


def _path_needs_dot_prefix(has_authority: Bool, path: SerializedPath) -> Bool:
    if has_authority:
        return False
    match path:
        case SerializedPath.Opaque(_):
            return False
        case SerializedPath.Flat(flat):
            var b = flat.as_bytes()
            return len(b) >= 2 and b[0] == 47 and b[1] == 47
        case SerializedPath.Segments(segs):
            return len(segs) > 1 and len(segs[0].as_bytes()) == 0


def serialize_url(parts: UrlParts) raises -> Url:
    """Serializes the parts into a Url, failing with Overflow when the result exceeds u32::MAX."""
    var needs_dot = _path_needs_dot_prefix(parts.has_authority, parts.path)
    var s = parts.scheme.copy()
    var scheme_end = len(s.as_bytes())
    s += ":"
    var username_end: Int
    var host_start: Int
    var host_end: Int
    if parts.has_authority:
        s += "//"
        if len(parts.username.as_bytes()) > 0 or len(parts.password.as_bytes()) > 0:
            s += parts.username
            username_end = len(s.as_bytes())
            if len(parts.password.as_bytes()) > 0:
                s += ":"
                s += parts.password
            s += "@"
            host_start = len(s.as_bytes())
        else:
            var pos = len(s.as_bytes())
            username_end = pos
            host_start = pos
        s += parts.host_str
        host_end = len(s.as_bytes())
        if parts.port:
            s += ":"
            s += String(Int(parts.port.value()))
    else:
        var pos = len(s.as_bytes())
        username_end = pos
        host_start = pos
        host_end = pos
    var path_start: Int
    var has_opaque_path: Bool
    match parts.path:
        case SerializedPath.Opaque(opaque):
            path_start = len(s.as_bytes())
            s += opaque
            has_opaque_path = True
        case SerializedPath.Flat(flat):
            if needs_dot:
                s += "/."
            path_start = len(s.as_bytes())
            s += flat
            has_opaque_path = (not parts.has_authority) and len(flat.as_bytes()) == 0
        case SerializedPath.Segments(segs):
            if needs_dot:
                s += "/."
            path_start = len(s.as_bytes())
            for i in range(len(segs)):
                s += "/"
                s += segs[i]
            has_opaque_path = (not parts.has_authority) and len(segs) == 0
    var query_start: Optional[Int] = None
    if parts.query:
        query_start = len(s.as_bytes())
        s += "?"
        s += parts.query.value()
    var fragment_start: Optional[Int] = None
    if parts.fragment:
        fragment_start = len(s.as_bytes())
        s += "#"
        s += parts.fragment.value()
    if len(s.as_bytes()) > 0xFFFF_FFFF:
        raise parse_error(ParseError.Overflow)
    return Url(
        s^,
        scheme_end,
        username_end,
        host_start,
        host_end,
        parts.host_internal,
        parts.port,
        path_start,
        query_start,
        fragment_start,
        has_opaque_path,
    )
