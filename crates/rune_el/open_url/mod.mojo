# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/open_url.rs (the
# `redact_url_for_log` and `format_failure_log` helpers and the authority and character checks they
# use). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Log redaction for open_url: `redact_url_for_log` and `format_failure_log`.

Only the part the failure log needs is ported: the URL trim, the authority check (`valid_authority`),
the refused-character check and the redaction itself. The link checks (`check_link` and its
wrappers), the link queue and the platform openers are not ported yet; `rune_shell/open_url` still
carries its own copy of these helpers until it imports this module."""


comptime MAX_LEN = 8192


def _is_ws_cp(c: Int) -> Bool:
    # Rust's `char::is_whitespace` (the Unicode White_Space property).
    if c == 32 or (c >= 9 and c <= 13) or c == 0x85 or c == 0xA0 or c == 0x1680:
        return True
    if c >= 0x2000 and c <= 0x200A:
        return True
    return c == 0x2028 or c == 0x2029 or c == 0x202F or c == 0x205F or c == 0x3000


def _is_control_cp(c: Int) -> Bool:
    # Rust's `char::is_control` (general category Cc).
    return c < 32 or (c >= 127 and c <= 159)


def _cp_width(lead: Int) -> Int:
    # Byte length of the UTF-8 sequence that starts with `lead`.
    if lead < 0xE0:
        return 1 if lead < 0x80 else 2
    if lead < 0xF0:
        return 3
    return 4


def _cp_at(s: String, i: Int) -> Int:
    # The code point that starts at byte `i` of valid UTF-8 `s`.
    var bs = s.as_bytes()
    var b = Int(bs[i])
    var w = _cp_width(b)
    if w == 1 or i + w > len(bs):
        return b
    var v = b & (0x7F >> w)
    for k in range(1, w):
        v = (v << 6) | (Int(bs[i + k]) & 0x3F)
    return v


def _is_hex(b: Int) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)


def _is_alpha(b: Int) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_alnum(b: Int) -> Bool:
    return _is_alpha(b) or (b >= 48 and b <= 57)


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        var v = Int(b)
        if v >= 65 and v <= 90:
            v += 32
        out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(v)))
    return out^


def _index_of_any(s: String, chars: String) -> Int:
    # Smallest byte index in `s` holding any byte of `chars`, or -1.
    var bs = s.as_bytes()
    var cs = chars.as_bytes()
    for i in range(len(bs)):
        for j in range(len(cs)):
            if bs[i] == cs[j]:
                return i
    return -1


def _last_index_of(s: String, ch: String) -> Int:
    var bs = s.as_bytes()
    var c = ch.as_bytes()[0]
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == c:
            return i
        i -= 1
    return -1


def _contains_any(s: String, chars: String) -> Bool:
    return _index_of_any(s, chars) >= 0


def _has_sub(s: String, needle: String) -> Bool:
    var found = s.find(needle)
    if found:
        return found.value() >= 0
    return False


def _trim(s: String) -> String:
    # Trims Unicode whitespace at both ends (upstream `str::trim`).
    var n = s.byte_length()
    var start = 0
    while start < n and _is_ws_cp(_cp_at(s, start)):
        start += _cp_width(Int(s.as_bytes()[start]))
    var end = n
    while end > start:
        var j = end - 1
        while j > start and (Int(s.as_bytes()[j]) & 0xC0) == 0x80:
            j -= 1
        if not _is_ws_cp(_cp_at(s, j)):
            break
        end = j
    return String(s[byte=start:end])


def _sub(s: String, start: Int, end: Int) -> String:
    return String(s[byte=start:end])


def _port_ok(p: String) -> Bool:
    # Upstream `p.parse::<u16>()` on a non-empty string (an optional leading '+' is accepted).
    var bs = p.as_bytes()
    var n = len(bs)
    var i = 0
    if n > 0 and bs[0] == 43:
        i = 1
    if i >= n:
        return False
    var value = 0
    while i < n:
        var b = Int(bs[i])
        if b < 48 or b > 57:
            return False
        value = value * 10 + (b - 48)
        if value > 65535:
            return False
        i += 1
    return True


def _valid_authority(authority: String) -> Bool:
    # Upstream `valid_authority`: userinfo (before the last '@') is checked, then the host/port.
    var host_port = authority
    var at = _last_index_of(authority, "@")
    if at >= 0:
        var userinfo = _sub(authority, 0, at)
        if userinfo.byte_length() == 0 or _contains_any(userinfo, "[]@"):
            return False
        host_port = _sub(authority, at + 1, authority.byte_length())
    var hp = host_port.as_bytes()
    if len(hp) > 0 and hp[0] == 91:
        # IPv6 literal: `[ipv6]` then an optional `:port`.
        var rest = _sub(host_port, 1, host_port.byte_length())
        var close = _index_of_any(rest, "]")
        if close < 0:
            return False
        var ipv6 = _sub(rest, 0, close)
        var port = _sub(rest, close + 1, rest.byte_length())
        if ipv6.byte_length() < 2 or not _contains_any(ipv6, ":") or ipv6.startswith(".") or _has_sub(ipv6, ".."):
            return False
        for b in ipv6.as_bytes():
            var v = Int(b)
            if not (_is_hex(v) or v == 58 or v == 46):
                return False
        if port.byte_length() > 0 and not port.startswith(":"):
            return False
        if port.byte_length() == 0:
            return True
        return _port_ok(_sub(port, 1, port.byte_length()))
    if _contains_any(host_port, "[]"):
        return False
    var colon = _index_of_any(host_port, ":")
    var host = host_port
    var has_port = False
    var port_text = String()
    if colon >= 0:
        host = _sub(host_port, 0, colon)
        has_port = True
        port_text = _sub(host_port, colon + 1, host_port.byte_length())
    if host.byte_length() == 0 or host.startswith(".") or _has_sub(host, "..") or _contains_any(host, "%:"):
        return False
    return not has_port or _port_ok(port_text)


def _has_bad_link_char(s: String) -> Bool:
    # Upstream `check_link` refusals: whitespace, control characters, and `\ " < > ` ^ { | }`.
    var n = s.byte_length()
    var i = 0
    while i < n:
        var v = _cp_at(s, i)
        if _is_ws_cp(v) or _is_control_cp(v):
            return True
        if v == 92 or v == 34 or v == 60 or v == 62 or v == 96 or v == 94 or v == 123 or v == 124 or v == 125:
            return True
        i += _cp_width(Int(s.as_bytes()[i]))
    return False


def redact_url_for_log(url: String) -> String:
    """Upstream `redact_url_for_log`: a log-safe form of `url` with credentials, non-root paths,
    queries, fragments and `mailto:`/`tel:`/`sms:` recipients removed.

    http(s) keeps `scheme://host[:port]` (plus `/` for a bare root without userinfo), with
    `/<redacted>` replacing any other tail or userinfo. `mailto:`, `tel:` and `sms:` become
    `<scheme>:<redacted>`. Anything else becomes `<redacted>`."""
    var u = _trim(url)
    var colon = _index_of_any(u, ":")
    if colon >= 0:
        var scheme = _ascii_lower(_sub(u, 0, colon))
        var rest = _sub(u, colon + 1, u.byte_length())
        if scheme == "http" or scheme == "https":
            if rest.startswith("//"):
                var after = _sub(rest, 2, rest.byte_length())
                var tail_start = _index_of_any(after, "/?#\\")
                if tail_start < 0:
                    tail_start = after.byte_length()
                var authority = _sub(after, 0, tail_start)
                var tail = _sub(after, tail_start, after.byte_length())
                var at = _last_index_of(authority, "@")
                var has_userinfo = at >= 0
                var host_port = authority
                if has_userinfo:
                    host_port = _sub(authority, at + 1, authority.byte_length())
                if _valid_authority(host_port) and not _has_bad_link_char(host_port):
                    var has_sensitive_tail = tail.byte_length() > 0 and tail != "/"
                    if has_userinfo or has_sensitive_tail:
                        return scheme + "://" + host_port + "/<redacted>"
                    return scheme + "://" + host_port + tail
        elif scheme == "mailto":
            return "mailto:<redacted>"
        elif scheme == "tel":
            return "tel:<redacted>"
        elif scheme == "sms":
            return "sms:<redacted>"
    return "<redacted>"


def format_failure_log(url: String, redact_logs: Bool, error_text: String) -> String:
    """Upstream `format_failure_log`: the stderr line for a failed launch. With `redact_logs`
    the URL is omitted completely. `error_text` is the error's display text."""
    if redact_logs:
        return "rune: open_url(<redacted>): " + error_text
    return "rune: open_url(" + redact_url_for_log(url) + "): " + error_text
