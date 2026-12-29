# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/file_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Conversion between `file://` URLs and filesystem paths (Unix, Windows drive letters, UNC).

Deviations: `std::path::Path` arguments are `String`. Unix byte paths are `Span[UInt8]` where Rust
takes bytes. `to_file_path` returns a String (raises when the bytes are not UTF-8), not a PathBuf.
The `cfg(unix)` / `cfg(windows)` split is not ported: `from_file_path` and `to_file_path` are the
Unix forms, which is the target here (macOS, Linux). Windows-only file APIs are the explicit
`from_windows_str` and `to_windows_string`. Errors raise `Error("()")` like Rust `Err(())`.
"""

from rune_url.host import Host, HostInternal, host_display, host_internal_is_domain, host_internal_is_none, parse_host
from rune_url.parser.builder import SerializedPath, UrlParts, serialize_url
from rune_url.mutate import set_path
from rune_url.percent import AsciiSet, SPECIAL_PATH_SEGMENT, append_percent_encoded, percent_decode_strict, utf8_strict
from rune_url.url import Url, substr


def _unit_error() -> Error:
    return Error("()")


comptime FILE_PATH_SEGMENT = SPECIAL_PATH_SEGMENT.add(124)


def encode_file_segment[o: ImmOrigin](bytes: Span[UInt8, o]) -> String:
    var out = String()
    append_percent_encoded(out, bytes, FILE_PATH_SEGMENT)
    return out^


def _assign_parsed_host(mut parts: UrlParts, host: Host):
    parts.has_authority = True
    match host:
        case Host.Domain(domain):
            if domain.byte_length() == 0:
                parts.host_str = String()
                parts.host_internal = HostInternal.NoHost()
            else:
                parts.host_str = domain.copy()
                parts.host_internal = HostInternal.Domain()
        case Host.Ipv4(addr):
            parts.host_str = host_display(host)
            parts.host_internal = HostInternal.Ipv4(addr)
        case Host.Ipv6(addr):
            parts.host_str = host_display(host)
            parts.host_internal = HostInternal.Ipv6(addr)


def finish_file_url(has_host: Bool, host: Host, var segments: List[String]) raises -> Url:
    var parts = UrlParts(
        String("file"),
        String(),
        String(),
        True,
        String(),
        HostInternal.NoHost(),
        None,
        SerializedPath.Segments(segments^),
        None,
        None,
    )
    if has_host:
        _assign_parsed_host(parts, host)
    return serialize_url(parts)


def from_unix_bytes[o: ImmOrigin](bytes: Span[UInt8, o]) raises -> Url:
    """Converts an absolute POSIX path (`/...`) into a `file:///` URL."""
    if len(bytes) == 0 or bytes[0] != 47:
        raise _unit_error()
    for i in range(len(bytes)):
        if bytes[i] == 0:
            raise _unit_error()
    var segments = List[String]()
    var n = len(bytes)
    var start = 1
    for i in range(1, n + 1):
        if i == n or bytes[i] == 47:
            var segment = bytes[start:i]
            var is_last = i == n
            if len(segment) == 1 and segment[0] == 46:  # "."
                if is_last:
                    segments.append(String())
            elif len(segment) == 2 and segment[0] == 46 and segment[1] == 46:  # ".."
                if len(segments) > 0:
                    _ = segments.pop()
                if is_last:
                    segments.append(String())
            else:
                segments.append(encode_file_segment(segment))
            start = i + 1
    if len(segments) == 0:
        segments.append(String())
    return finish_file_url(False, Host.Domain(String()), segments^)


def from_unix_file_path(path: String) raises -> Url:
    return from_unix_bytes(path.as_bytes())


def from_file_path(path: String) raises -> Url:
    """Unix form of Rust `Url::from_file_path` (see the header)."""
    return from_unix_bytes(path.as_bytes())


def from_directory_path(path: String) raises -> Url:
    var url = from_file_path(path)
    var p = url.path()
    if not p.endswith("/"):
        var next = p + "/"
        set_path(url, next)
    return url^


def to_unix_bytes(url: Url) raises -> List[UInt8]:
    if url.scheme() != "file" or not host_internal_is_none(url.host):
        raise _unit_error()
    var path = url.path()
    var pb = path.as_bytes()
    if len(pb) == 0 or pb[0] != 47:
        raise _unit_error()
    var out = List[UInt8]()
    var n = len(pb)
    var start = 1
    for i in range(1, n + 1):
        if i == n or pb[i] == 47:
            var decoded = percent_decode_strict(pb[start:i])
            if not decoded:
                raise _unit_error()
            var bytes = decoded.value().copy()
            for k in range(len(bytes)):
                if bytes[k] == 0 or bytes[k] == 47:
                    raise _unit_error()
            out.append(47)
            for k in range(len(bytes)):
                out.append(bytes[k])
            start = i + 1
    return out^


def to_unix_file_path(url: Url) raises -> String:
    var bytes = to_unix_bytes(url)
    return utf8_strict(Span(bytes))


def to_file_path(url: Url) raises -> String:
    """Unix form of Rune `Url::to_file_path` (see the header)."""
    return to_unix_file_path(url)


def _is_dot_only(host: String) -> Bool:
    var b = host.as_bytes()
    if len(b) == 0:
        return False
    for i in range(len(b)):
        if b[i] != 46:
            return False
    return True


def _split_once_sep(s: String) -> Optional[Tuple[String, String]]:
    """Rust `split_once(['\\', '/'])`."""
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == 92 or b[i] == 47:
            return (substr(s, 0, i), substr(s, i + 1, len(b)))
    return None


def _split_all_sep(s: String) -> List[String]:
    """Rust `split(['\\', '/'])`: keeps empty pieces."""
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == 92 or b[i] == 47:
            out.append(substr(s, start, i))
            start = i + 1
    out.append(substr(s, start, len(b)))
    return out^


def _push_normalized_windows_tail(mut segments: List[String], tail: String) raises:
    var root = len(segments)
    var parts = _split_all_sep(tail)
    for i in range(len(parts)):
        var seg = parts[i].copy()
        if _contains_byte(seg, 58):
            raise _unit_error()
        var is_last = i == len(parts) - 1
        if seg == ".":
            if is_last:
                segments.append(String())
        elif seg == "..":
            if len(segments) > root:
                _ = segments.pop()
            if is_last:
                segments.append(String())
        else:
            segments.append(encode_file_segment(seg.as_bytes()))


def _contains_byte(s: String, needle: UInt8) -> Bool:
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == needle:
            return True
    return False


def _from_windows_unc(unc_body: String) raises -> Url:
    var split = _split_once_sep(unc_body)
    if not split:
        raise _unit_error()
    var raw_host = split.value()[0].copy()
    var rest = split.value()[1].copy()
    var rb = rest.as_bytes()
    if (
        raw_host == ""
        or raw_host == "?"
        or _is_dot_only(raw_host)
        or _contains_byte(raw_host, 37)
        or len(rb) == 0
        or rb[0] == 92
        or rb[0] == 47
    ):
        raise _unit_error()
    var host: Host
    try:
        host = parse_host(raw_host, False)
    except:
        raise _unit_error()
    match host:
        case Host.Ipv6(_):
            raise _unit_error()
        case Host.Domain(domain):
            if domain == "localhost":
                raise _unit_error()
        case Host.Ipv4(_):
            pass
    var share_split = _split_once_sep(rest)
    var share: String
    var tail: Optional[String] = None
    if share_split:
        share = share_split.value()[0].copy()
        tail = share_split.value()[1].copy()
    else:
        share = rest.copy()
    if share == "" or share == "." or share == ".." or _contains_byte(share, 58):
        raise _unit_error()
    var segments = List[String]()
    segments.append(encode_file_segment(share.as_bytes()))
    if tail:
        _push_normalized_windows_tail(segments, tail.value())
    return finish_file_url(True, host, segments^)


def from_windows_str(path: String) raises -> Url:
    """Converts an absolute Windows path (drive letter or UNC, with verbatim prefixes)."""
    var pb = path.as_bytes()
    if len(pb) == 0 or _contains_byte(path, 0):
        raise _unit_error()
    var normalized = path.copy()
    var is_verbatim = False
    if path.startswith("\\\\?\\"):
        var rest = substr(path, 4, len(pb))
        var rb = rest.as_bytes()
        if (
            len(rb) >= 4
            and (rb[0] | 32) == 117 and (rb[1] | 32) == 110 and (rb[2] | 32) == 99
            and (rb[3] == 92 or rb[3] == 47)
        ):
            return _from_windows_unc(substr(rest, 4, len(rb)))
        normalized = rest.copy()
        is_verbatim = True
    if not is_verbatim:
        if normalized.startswith("\\\\"):
            return _from_windows_unc(substr(normalized, 2, normalized.byte_length()))
        if normalized.startswith("//"):
            return _from_windows_unc(substr(normalized, 2, normalized.byte_length()))
    var nb = normalized.as_bytes()
    if len(nb) >= 3 and ((nb[0] >= 65 and nb[0] <= 90) or (nb[0] >= 97 and nb[0] <= 122)) and nb[1] == 58 and (nb[2] == 92 or nb[2] == 47):
        var drive = substr(normalized, 0, 1) + ":"
        var segments = List[String]()
        segments.append(drive^)
        var rest = substr(normalized, 3, len(nb))
        if len(rest.as_bytes()) > 0:
            _push_normalized_windows_tail(segments, rest)
        if len(segments) == 1:
            segments.append(String())
        return finish_file_url(False, Host.Domain(String()), segments^)
    raise _unit_error()


def _push_windows_segment(mut out: String, segment: String) raises:
    var decoded = percent_decode_strict(segment.as_bytes())
    if not decoded:
        raise _unit_error()
    var bytes = decoded.value().copy()
    for i in range(len(bytes)):
        if bytes[i] == 0 or bytes[i] == 47 or bytes[i] == 92 or bytes[i] == 58:
            raise _unit_error()
    var text: String
    try:
        text = utf8_strict(Span(bytes))
    except:
        raise _unit_error()
    out += "\\"
    out += text


def to_windows_string(url: Url) raises -> String:
    """Converts a file:// URL into a Windows drive-letter or UNC path string."""
    if url.scheme() != "file":
        raise _unit_error()
    var path = url.path()
    var pb = path.as_bytes()
    if len(pb) == 0 or pb[0] != 47:
        raise _unit_error()
    var rest = substr(path, 1, len(pb))
    var segs = _split_all_slash(rest)
    if host_internal_is_domain(url.host) or _is_ipv4(url.host):
        var hs = url.host_str()
        if not hs or hs.value().byte_length() == 0:
            raise _unit_error()
        var host = hs.value().copy()
        if _is_dot_only(host):
            raise _unit_error()
        var share = segs[0].copy()
        if share == "" or share == "." or share == "..":
            raise _unit_error()
        var out = String("\\\\") + host
        _push_windows_segment(out, share)
        for i in range(1, len(segs)):
            _push_windows_segment(out, segs[i])
        return out^
    if not host_internal_is_none(url.host):
        raise _unit_error()
    var drive = segs[0].copy()
    var b = drive.as_bytes()
    if len(b) != 2 or not ((b[0] >= 65 and b[0] <= 90) or (b[0] >= 97 and b[0] <= 122)) or not (b[1] == 58 or b[1] == 124):
        raise _unit_error()
    var out = substr(drive, 0, 1) + ":"
    var has_tail = False
    for i in range(1, len(segs)):
        has_tail = True
        _push_windows_segment(out, segs[i])
    if not has_tail:
        out += "\\"
    return out^


def _is_ipv4(h: HostInternal) -> Bool:
    match h:
        case HostInternal.Ipv4(_):
            return True
        case _:
            return False


def _split_all_slash(s: String) -> List[String]:
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == 47:
            out.append(substr(s, start, i))
            start = i + 1
    out.append(substr(s, start, len(b)))
    return out^


def from_windows_file_path(path: String) raises -> Url:
    return from_windows_str(path)


def to_windows_file_path(url: Url) raises -> String:
    return to_windows_string(url)
