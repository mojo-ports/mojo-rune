# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/url/host.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""URL host parsing and SSRF address classification (step 154.15 scope).

Deviations: Rust `IpAddr` becomes `IpLiteral` (`is_v6` flag plus 4 or 16 octets). Rust
`Ipv4Addr::from_str` / `Ipv6Addr::from_str` become `parse_ipv4` / `parse_ipv6`: strict dotted
decimal without leading zeros, at most one `::`, an optional embedded IPv4 tail in the last
32 bits of IPv6, and no zone ids. Rust `Ipv6Addr` `Display` becomes `format_ip` (RFC 5952 style:
longest run of two or more zero groups compressed, lowercase hex, `::ffff:a.b.c.d` for IPv4-mapped).
The `UrlPolicy` struct and its `impl` methods live in `url/mod.mojo` (Mojo cannot split a struct's
methods across modules); its `validate_host` / `validate_ip` call the helpers here.
"""

from rune_media_av.remote.mod import RemoteError, blocked_host, invalid_url
from rune_media_av.remote.protocol import trim


struct IpLiteral(Copyable, Movable):
    """Rust `IpAddr`. `octets` holds 4 bytes for IPv4 and 16 bytes for IPv6."""

    var is_v6: Bool
    var octets: List[UInt8]

    def __init__(out self, is_v6: Bool, var octets: List[UInt8]):
        self.is_v6 = is_v6
        self.octets = octets^


# ---------------------------------------------------------------------------
# Byte helpers
# ---------------------------------------------------------------------------


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _str(bs: List[UInt8], start: Int, end: Int) -> String:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(bs[i])
    return String(unsafe_from_utf8=out)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _hex_val(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    return -1


def _find_sub(s: String, pat: String) -> Int:
    """Byte index of the first `pat` in `s`, or -1."""
    var a = _bytes(s)
    var b = _bytes(pat)
    if len(b) == 0:
        return 0
    if len(a) < len(b):
        return -1
    for i in range(len(a) - len(b) + 1):
        var ok = True
        for j in range(len(b)):
            if a[i + j] != b[j]:
                ok = False
                break
        if ok:
            return i
    return -1


def _split_bytes(s: String, sep: UInt8) -> List[String]:
    var bs = _bytes(s)
    var out = List[String]()
    var start = 0
    for i in range(len(bs)):
        if bs[i] == sep:
            out.append(_str(bs, start, i))
            start = i + 1
    out.append(_str(bs, start, len(bs)))
    return out^


def _has_byte(bs: List[UInt8], sep: UInt8) -> Bool:
    for b in bs:
        if b == sep:
            return True
    return False


def _ends_with(s: String, suffix: String) -> Bool:
    var a = _bytes(s)
    var b = _bytes(suffix)
    if len(b) > len(a):
        return False
    for j in range(len(b)):
        if a[len(a) - len(b) + j] != b[j]:
            return False
    return True


# ---------------------------------------------------------------------------
# IPv4 / IPv6 literal parsing and formatting
# ---------------------------------------------------------------------------


def parse_ipv4(s: String) -> Optional[List[UInt8]]:
    """Rust `Ipv4Addr::from_str`: four decimal parts 0-255, no leading zeros."""
    var parts = _split_bytes(s, 46)
    if len(parts) != 4:
        return None
    var out = List[UInt8]()
    for p in parts:
        var pb = _bytes(p)
        if len(pb) == 0 or len(pb) > 3:
            return None
        if len(pb) > 1 and pb[0] == 48:
            return None
        var v = 0
        for b in pb:
            if not _is_digit(b):
                return None
            v = v * 10 + (Int(b) - 48)
        if v > 255:
            return None
        out.append(UInt8(v))
    return out^


def _parse_v6_groups(side: String, allow_v4_tail: Bool) -> Optional[List[UInt16]]:
    """Colon-separated groups of one side of `::` (empty side gives no groups)."""
    var out = List[UInt16]()
    if len(_bytes(side)) == 0:
        return out^
    var parts = _split_bytes(side, 58)
    var n = len(parts)
    for i in range(n):
        var pb = _bytes(parts[i])
        if allow_v4_tail and i == n - 1 and _has_byte(pb, 46):
            var v4 = parse_ipv4(parts[i])
            if not v4:
                return None
            var o = v4.value().copy()
            out.append(UInt16(Int(o[0]) * 256 + Int(o[1])))
            out.append(UInt16(Int(o[2]) * 256 + Int(o[3])))
            continue
        if len(pb) == 0 or len(pb) > 4:
            return None
        var v = 0
        for b in pb:
            var h = _hex_val(b)
            if h < 0:
                return None
            v = v * 16 + h
        out.append(UInt16(v))
    return out^


def parse_ipv6(s: String) -> Optional[List[UInt8]]:
    """Rust `Ipv6Addr::from_str`: 16 octets, big-endian."""
    var bs = _bytes(s)
    var dbl = _find_sub(s, "::")
    var full = List[UInt16]()
    if dbl < 0:
        var g = _parse_v6_groups(s, True)
        if not g:
            return None
        full = g.value().copy()
        if len(full) != 8:
            return None
    else:
        var left = _str(bs, 0, dbl)
        var right = _str(bs, dbl + 2, len(bs))
        if _find_sub(right, "::") >= 0:
            return None
        var lg = _parse_v6_groups(left, False)
        var rg = _parse_v6_groups(right, True)
        if not lg or not rg:
            return None
        var l = lg.value().copy()
        var r = rg.value().copy()
        if len(l) + len(r) > 7:
            return None
        for x in l:
            full.append(x)
        for _ in range(8 - len(l) - len(r)):
            full.append(0)
        for x in r:
            full.append(x)
    var out = List[UInt8]()
    for x in full:
        out.append(UInt8(Int(x) >> 8))
        out.append(UInt8(Int(x) & 0xFF))
    return out^


def _hex_str(v: Int) -> String:
    var digits = "0123456789abcdef"
    var db = _bytes(digits)
    var out = List[UInt8]()
    if v == 0:
        out.append(48)
    var n = v
    var rev = List[UInt8]()
    while n > 0:
        rev.append(db[n % 16])
        n = n // 16
    for i in range(len(rev)):
        out.append(rev[len(rev) - 1 - i])
    return String(unsafe_from_utf8=out)


def _dotted(o: List[UInt8], start: Int) -> String:
    return (
        String(Int(o[start]))
        + "."
        + String(Int(o[start + 1]))
        + "."
        + String(Int(o[start + 2]))
        + "."
        + String(Int(o[start + 3]))
    )


def _segment(o: List[UInt8], i: Int) -> Int:
    return Int(o[2 * i]) * 256 + Int(o[2 * i + 1])


def format_ip(ip: IpLiteral) -> String:
    """Rust `IpAddr` `Display`."""
    if not ip.is_v6:
        return _dotted(ip.octets, 0)
    var seg = List[Int]()
    for i in range(8):
        seg.append(_segment(ip.octets, i))
    var mapped = True
    for i in range(5):
        if seg[i] != 0:
            mapped = False
    if mapped and seg[5] == 0xFFFF:
        return "::ffff:" + _dotted(ip.octets, 12)
    # Longest run of zero groups (length >= 2), first one on ties.
    var best_start = -1
    var best_len = 0
    var i = 0
    while i < 8:
        if seg[i] == 0:
            var j = i
            while j < 8 and seg[j] == 0:
                j += 1
            if j - i > best_len and j - i >= 2:
                best_start = i
                best_len = j - i
            i = j
        else:
            i += 1
    var out = String()
    i = 0
    while i < 8:
        if i == best_start:
            out += "::"
            i += best_len
            continue
        if i > 0 and i != best_start + best_len:
            out += ":"
        out += _hex_str(seg[i])
        i += 1
    return out


def parse_literal_ip(host: String) raises RemoteError -> Optional[IpLiteral]:
    """Literal IPv4 or IPv6 host, or `None` for a DNS name. Rejects obfuscated IPv4 encodings."""
    var v4 = parse_ipv4(host)
    if v4:
        return IpLiteral(False, v4.value().copy())
    var v6 = parse_ipv6(host)
    if v6:
        return IpLiteral(True, v6.value().copy())
    if looks_like_obfuscated_ipv4(host):
        raise blocked_host(
            "host '" + host + "' uses an ambiguous numeric IP encoding"
        )
    return None


def looks_like_obfuscated_ipv4(host: String) -> Bool:
    """Single decimal integer, hex `0x...`, or octal-looking labels: ambiguous to some resolvers."""
    if len(_bytes(host)) == 0:
        return False
    var parts = _split_bytes(host, 46)
    if len(parts) > 4:
        return False
    for p in parts:
        var pb = _bytes(p)
        if len(pb) == 0:
            return False
        var hexform = len(pb) > 2 and pb[0] == 48 and (pb[1] == 120 or pb[1] == 88)
        if hexform:
            for k in range(2, len(pb)):
                if _hex_val(pb[k]) < 0:
                    return False
        else:
            for b in pb:
                if not _is_digit(b):
                    return False
    return True


# ---------------------------------------------------------------------------
# Hosts and authorities
# ---------------------------------------------------------------------------


def normalize_host_for_match(host: String) -> String:
    """Trimmed, trailing dots removed, ASCII lowercase (Rust `normalize_host_for_match`)."""
    var t = trim(host)
    var bs = _bytes(t)
    var end = len(bs)
    while end > 0 and bs[end - 1] == 46:
        end -= 1
    var out = List[UInt8]()
    for i in range(end):
        var b = bs[i]
        if b >= 65 and b <= 90:
            b += 32
        out.append(b)
    return String(unsafe_from_utf8=out)


def parse_optional_port(suffix: String) raises RemoteError -> Optional[UInt16]:
    if len(_bytes(suffix)) == 0:
        return None
    var sb = _bytes(suffix)
    if sb[0] != 58:
        raise invalid_url("unexpected authority suffix '" + suffix + "'")
    var digits = _str(sb, 1, len(sb))
    var db = _bytes(digits)
    if len(db) == 0:
        raise invalid_url("invalid port '" + digits + "'")
    var v = 0
    for b in db:
        if not _is_digit(b):
            raise invalid_url("invalid port '" + digits + "'")
        v = v * 10 + (Int(b) - 48)
        if v > 65535:
            raise invalid_url("port '" + digits + "' out of range")
    if v == 0:
        raise invalid_url("port 0 is not allowed")
    return UInt16(v)


def parse_authority(authority: String) raises RemoteError -> Tuple[String, Optional[UInt16]]:
    """Splits `host[:port]` or `[ipv6][:port]` into a normalized host and an optional port."""
    if len(_bytes(authority)) == 0:
        raise invalid_url("empty authority")
    var ab = _bytes(authority)
    if ab[0] == 91:  # '['
        var rest = _str(ab, 1, len(ab))
        var close = _find_sub(rest, "]")
        if close < 0:
            raise invalid_url("unterminated IPv6 host literal")
        var rb = _bytes(rest)
        var ip_str = _str(rb, 0, close)
        var v6 = parse_ipv6(ip_str)
        if not v6:
            raise invalid_url("invalid IPv6 host literal '" + ip_str + "'")
        var lit = IpLiteral(True, v6.value().copy())
        var port = parse_optional_port(_str(rb, close + 1, len(rb)))
        return (format_ip(lit), port)

    var colon = -1
    for i in range(len(ab)):
        if ab[i] == 58:
            colon = i
            break
    var raw_host: String
    var port_part: String
    if colon >= 0:
        var tail_part = _str(ab, colon + 1, len(ab))
        if _find_sub(tail_part, ":") >= 0:
            raise invalid_url("unbracketed IPv6 literal or duplicate port separator")
        raw_host = _str(ab, 0, colon)
        port_part = _str(ab, colon, len(ab))
    else:
        raw_host = authority
        port_part = ""
    if len(_bytes(raw_host)) == 0:
        raise invalid_url("missing host")
    for b in _bytes(raw_host):
        var ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        ok = ok or b == 45 or b == 46 or b == 95
        if not ok:
            raise invalid_url("host '" + raw_host + "' contains invalid characters")
    var port = parse_optional_port(port_part)
    var lowered = List[UInt8]()
    for b in _bytes(raw_host):
        var c = b
        if c >= 65 and c <= 90:
            c += 32
        lowered.append(c)
    return (String(unsafe_from_utf8=lowered), port)


# ---------------------------------------------------------------------------
# SSRF classification
# ---------------------------------------------------------------------------


def is_blocked_hostname(host: String) -> Bool:
    return (
        host == "localhost"
        or _ends_with(host, ".localhost")
        or _ends_with(host, ".local")
        or _ends_with(host, ".internal")
        or host == "metadata.google.internal"
        or host == "metadata.goog"
        or host == "instance-data"
    )


def is_blocked_ip(ip: IpLiteral) -> Bool:
    if ip.is_v6:
        return is_blocked_ipv6(ip.octets)
    return is_blocked_ipv4(ip.octets)


def is_blocked_ipv4(o: List[UInt8]) -> Bool:
    var a = Int(o[0])
    var b = Int(o[1])
    var c = Int(o[2])
    if a == 0 or a == 10 or a == 127 or a >= 224:  # "this network", private, loopback, multicast, reserved, broadcast
        return True
    if a == 169 and b == 254:  # link-local
        return True
    if a == 172 and b >= 16 and b <= 31:
        return True
    if a == 192 and b == 168:
        return True
    if a == 100 and (b & 0xC0) == 64:  # 100.64.0.0/10 CGNAT
        return True
    if a == 198 and (b & 0xFE) == 18:  # 198.18.0.0/15 benchmarking
        return True
    if a == 192 and b == 0 and c == 2:  # documentation
        return True
    if a == 198 and b == 51 and c == 100:
        return True
    if a == 203 and b == 0 and c == 113:
        return True
    return False


def _v4_from_segments(hi: Int, lo: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(hi >> 8))
    out.append(UInt8(hi & 0xFF))
    out.append(UInt8(lo >> 8))
    out.append(UInt8(lo & 0xFF))
    return out^


def is_blocked_ipv6(o: List[UInt8]) -> Bool:
    var s = List[Int]()
    for i in range(8):
        s.append(_segment(o, i))
    # IPv4-mapped ::ffff:a.b.c.d
    var zero_head = True
    for i in range(5):
        if s[i] != 0:
            zero_head = False
    if zero_head and s[5] == 0xFFFF:
        return is_blocked_ipv4(_v4_from_segments(s[6], s[7]))
    # IPv4-compatible ::a.b.c.d (deprecated), including unspecified and loopback
    var zero_six = zero_head and s[5] == 0
    if zero_six:
        if s[6] == 0 and s[7] <= 1:
            return True
        return is_blocked_ipv4(_v4_from_segments(s[6], s[7]))
    # NAT64 well-known prefix 64:ff9b::/96
    if s[0] == 0x0064 and s[1] == 0xFF9B and s[2] == 0 and s[3] == 0 and s[4] == 0 and s[5] == 0:
        return is_blocked_ipv4(_v4_from_segments(s[6], s[7]))
    # 6to4 prefix 2002::/16
    if s[0] == 0x2002:
        return is_blocked_ipv4(_v4_from_segments(s[1], s[2]))
    var rest_zero = True
    for i in range(7):
        if s[i] != 0:
            rest_zero = False
    if rest_zero and s[7] == 1:  # loopback ::1
        return True
    if (s[0] & 0xFF00) == 0xFF00:  # multicast ff00::/8
        return True
    if (s[0] & 0xFE00) == 0xFC00:  # fc00::/7 unique local
        return True
    if (s[0] & 0xFFC0) == 0xFE80:  # fe80::/10 link-local
        return True
    if (s[0] & 0xFFC0) == 0xFEC0:  # fec0::/10 deprecated site-local
        return True
    if s[0] == 0x2001 and s[1] == 0x0000:  # Teredo 2001::/32
        return True
    if s[0] == 0x2001 and s[1] == 0x0DB8:  # documentation 2001:db8::/32
        return True
    return rest_zero and s[7] == 0  # unspecified ::
