# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/host.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WHATWG host parsing and serialization (domains, IPv4, IPv6, opaque hosts).

Deviations: `Host<S>` is `Host` with a String domain. `HostInternal::None` is `NoHost`
(`None` is a Mojo keyword). `Ipv4Addr` and `Ipv6Addr` are small structs (bits, 8 segments).
`Host::parse` and `Host::parse_opaque` are `parse_host(s, False)` and `parse_host(s, True)`.
`write_ipv6` (Formatter) becomes `format_ipv6` returning a String.
"""

from rune_url.error import ParseError, parse_error
from rune_url.percent import CONTROLS, append_percent_encoded, from_hex_digit, percent_decode_utf8, percent_decode_lossy


struct Ipv4Addr(Copyable, ImplicitlyCopyable, Equatable):
    var bits: UInt32

    def __init__(out self, bits: UInt32):
        self.bits = bits

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits


struct Ipv6Addr(Copyable, ImplicitlyCopyable, Equatable):
    var seg: SIMD[DType.uint16, 8]

    def __init__(out self, seg: SIMD[DType.uint16, 8]):
        self.seg = seg

    def __eq__(self, other: Self) -> Bool:
        for i in range(8):
            if self.seg[i] != other.seg[i]:
                return False
        return True


union Host(Copyable):
    case Domain(String)
    case Ipv4(Ipv4Addr)
    case Ipv6(Ipv6Addr)


union HostInternal(Copyable, ImplicitlyCopyable):
    case NoHost()
    case Domain()
    case Ipv4(Ipv4Addr)
    case Ipv6(Ipv6Addr)


def host_internal_is_domain(h: HostInternal) -> Bool:
    match h:
        case HostInternal.Domain():
            return True
        case _:
            return False


def host_internal_is_none(h: HostInternal) -> Bool:
    match h:
        case HostInternal.NoHost():
            return True
        case _:
            return False


def host_display(h: Host) -> String:
    """Rust `Display for Host`: domain text, dotted IPv4, or bracketed IPv6."""
    match h:
        case Host.Domain(s):
            return s.copy()
        case Host.Ipv4(addr):
            return format_ipv4(addr)
        case Host.Ipv6(addr):
            return "[" + format_ipv6(addr) + "]"


def _is_forbidden_host_byte(b: UInt8) -> Bool:
    return (
        b == 0 or b == 9 or b == 10 or b == 13 or b == 32 or b == 35 or b == 47 or b == 58
        or b == 60 or b == 62 or b == 63 or b == 64 or b == 91 or b == 92 or b == 93
        or b == 94 or b == 124
    )


def is_forbidden_host_byte(b: UInt8) -> Bool:
    return _is_forbidden_host_byte(b)


def _is_forbidden_domain_byte(b: UInt8) -> Bool:
    return b <= 0x1F or b == 37 or b == 0x7F or _is_forbidden_host_byte(b)


def _ascii_string(bytes: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(bytes))


def parse_host(input: String, is_opaque: Bool) raises -> Host:
    """WHATWG host parser; `is_opaque` selects the non-special (opaque host) rules."""
    var b = input.as_bytes()
    if len(b) > 0 and b[0] == 91:  # '['
        if len(b) < 2 or b[len(b) - 1] != 93:
            raise parse_error(ParseError.InvalidIpv6Address)
        return Host.Ipv6(parse_ipv6(b[1 : len(b) - 1]))
    if is_opaque:
        return Host.Domain(parse_opaque_host(input))
    if len(b) == 0:
        raise parse_error(ParseError.EmptyHost)
    var decoded: String
    try:
        decoded = percent_decode_utf8(b)
    except:
        raise parse_error(ParseError.InvalidDomainCharacter)
    var db = decoded.as_bytes()
    for i in range(len(db)):
        if db[i] >= 0x80:
            raise parse_error(ParseError.IdnaError)
    var lower = List[UInt8]()
    for i in range(len(db)):
        lower.append(_to_ascii_lower(db[i]))
    if len(lower) == 0:
        raise parse_error(ParseError.EmptyHost)
    for i in range(len(lower)):
        if _is_forbidden_domain_byte(lower[i]):
            raise parse_error(ParseError.InvalidDomainCharacter)
    if ends_in_a_number(Span(lower)):
        return Host.Ipv4(parse_ipv4(Span(lower)))
    return Host.Domain(_ascii_string(lower))


def _to_ascii_lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def parse_host_into(input: String, is_opaque: Bool, mut host_str: String) raises -> HostInternal:
    """Parses a host directly into `host_str` and returns the matching HostInternal.
    Leaves `host_str` unchanged on error (same as Rust)."""
    var b = input.as_bytes()
    if len(b) > 0 and b[0] == 91:  # '['
        if len(b) < 2 or b[len(b) - 1] != 93:
            raise parse_error(ParseError.InvalidIpv6Address)
        var addr = parse_ipv6(b[1 : len(b) - 1])
        host_str = "[" + format_ipv6(addr) + "]"
        return HostInternal.Ipv6(addr)
    if is_opaque:
        for i in range(len(b)):
            if _is_forbidden_host_byte(b[i]):
                raise parse_error(ParseError.InvalidDomainCharacter)
        if len(b) == 0:
            host_str = String()
            return HostInternal.NoHost()
        var out = String()
        append_percent_encoded(out, b, CONTROLS)
        host_str = out^
        return HostInternal.Domain()
    if len(b) == 0:
        raise parse_error(ParseError.EmptyHost)
    var needs_decode = False
    for i in range(len(b)):
        if b[i] == 37 or b[i] >= 0x80:
            needs_decode = True
            break
    if not needs_decode:
        for i in range(len(b)):
            if _is_forbidden_domain_byte(b[i]):
                raise parse_error(ParseError.InvalidDomainCharacter)
        var lowered = List[UInt8]()
        for i in range(len(b)):
            lowered.append(_to_ascii_lower(b[i]))
        return _finish_ascii_host_into(Span(lowered), host_str)
    var decoded: String
    try:
        decoded = percent_decode_utf8(b)
    except:
        raise parse_error(ParseError.InvalidDomainCharacter)
    var db = decoded.as_bytes()
    for i in range(len(db)):
        if db[i] >= 0x80:
            raise parse_error(ParseError.IdnaError)
    for i in range(len(db)):
        if _is_forbidden_domain_byte(db[i]):
            raise parse_error(ParseError.InvalidDomainCharacter)
    var lowered = List[UInt8]()
    for i in range(len(db)):
        lowered.append(_to_ascii_lower(db[i]))
    return _finish_ascii_host_into(Span(lowered), host_str)


def _finish_ascii_host_into[o: ImmOrigin](ascii: Span[UInt8, o], mut host_str: String) raises -> HostInternal:
    if ends_in_a_number(ascii):
        var addr = parse_ipv4(ascii)
        host_str = format_ipv4(addr)
        return HostInternal.Ipv4(addr)
    var copy = List[UInt8]()
    for i in range(len(ascii)):
        copy.append(ascii[i])
    host_str = _ascii_string(copy)
    return HostInternal.Domain()


def parse_opaque_host(input: String) raises -> String:
    var b = input.as_bytes()
    for i in range(len(b)):
        if _is_forbidden_host_byte(b[i]):
            raise parse_error(ParseError.InvalidDomainCharacter)
    var out = String()
    append_percent_encoded(out, b, CONTROLS)
    return out^


def _parse_ipv4_number[o: ImmOrigin](input: Span[UInt8, o]) -> Optional[UInt64]:
    """One WHATWG IPv4 number. Saturates above u32::MAX to u64::MAX; None on error."""
    var n = len(input)
    if n == 0:
        return None
    var radix: UInt64 = 10
    var start = 0
    if n >= 2 and input[0] == 48 and (input[1] == 120 or input[1] == 88):  # "0x" / "0X"
        radix = 16
        start = 2
    elif input[0] == 48:  # leading '0'
        if n == 1:
            return UInt64(0)
        radix = 8
        start = 1
    if start == n:
        return UInt64(0)
    var value: UInt64 = 0
    var overflow = False
    for i in range(start, n):
        var digit = from_hex_digit(input[i])
        if digit < 0:
            return None
        if UInt64(digit) >= radix:
            return None
        if not overflow:
            value = value * radix + UInt64(digit)
            if value > UInt64(0xFFFF_FFFF):
                overflow = True
    if overflow:
        return UInt64(0xFFFF_FFFF_FFFF_FFFF)
    return value


def ends_in_a_number[o: ImmOrigin](input: Span[UInt8, o]) -> Bool:
    var end = len(input)
    if end > 0 and input[end - 1] == 46:  # '.'
        if end - 1 == 0:
            return False
        end -= 1
    var last_start = 0
    for i in range(end):
        if input[i] == 46:
            last_start = i + 1
    if last_start >= end:
        return False
    var all_digits = True
    for i in range(last_start, end):
        if input[i] < 48 or input[i] > 57:
            all_digits = False
            break
    if all_digits:
        return True
    return Bool(_parse_ipv4_number(input[last_start:end]))


def parse_ipv4[o: ImmOrigin](input: Span[UInt8, o]) raises -> Ipv4Addr:
    var end = len(input)
    if end > 0 and input[end - 1] == 46:
        if end - 1 == 0:
            raise parse_error(ParseError.InvalidIpv4Address)
        end -= 1
    var numbers = List[UInt64]()
    var part_start = 0
    for i in range(end + 1):
        if i == end or input[i] == 46:
            if len(numbers) == 4:
                raise parse_error(ParseError.InvalidIpv4Address)
            var num = _parse_ipv4_number(input[part_start:i])
            if not num:
                raise parse_error(ParseError.InvalidIpv4Address)
            numbers.append(num.value())
            part_start = i + 1
    var count = len(numbers)
    if count == 0:
        raise parse_error(ParseError.InvalidIpv4Address)
    for i in range(count - 1):
        if numbers[i] > 255:
            raise parse_error(ParseError.InvalidIpv4Address)
    var last = numbers[count - 1]
    var limit = UInt64(1) << UInt64(8 * (5 - count))
    if last >= limit:
        raise parse_error(ParseError.InvalidIpv4Address)
    var ipv4 = last
    for i in range(count - 1):
        ipv4 += numbers[i] << UInt64(8 * (3 - i))
    return Ipv4Addr(UInt32(ipv4 & 0xFFFF_FFFF))


def parse_ipv6[o: ImmOrigin](input: Span[UInt8, o]) raises -> Ipv6Addr:
    """WHATWG IPv6 parser (input without the surrounding brackets)."""
    var address = SIMD[DType.uint16, 8](0)
    var piece_index = 0
    var compress = -1
    var n = len(input)
    var pointer = 0
    if n > 0 and input[0] == 58:
        if n < 2 or input[1] != 58:
            raise parse_error(ParseError.InvalidIpv6Address)
        pointer = 2
        piece_index = 1
        compress = 1
    while pointer < n:
        if piece_index == 8:
            raise parse_error(ParseError.InvalidIpv6Address)
        if input[pointer] == 58:
            if compress >= 0:
                raise parse_error(ParseError.InvalidIpv6Address)
            pointer += 1
            piece_index += 1
            compress = piece_index
            continue
        var value: UInt16 = 0
        var length = 0
        while length < 4 and pointer < n:
            var digit = from_hex_digit(input[pointer])
            if digit < 0:
                break
            value = value * 16 + UInt16(digit)
            pointer += 1
            length += 1
        if pointer < n and input[pointer] == 46:  # '.'
            if length == 0 or piece_index > 6:
                raise parse_error(ParseError.InvalidIpv6Address)
            pointer -= length
            piece_index = _parse_ipv6_embedded_ipv4(input, pointer, address, piece_index)
            break
        elif pointer < n and input[pointer] == 58:
            pointer += 1
            if pointer == n:
                raise parse_error(ParseError.InvalidIpv6Address)
        elif pointer < n:
            raise parse_error(ParseError.InvalidIpv6Address)
        address[piece_index] = value
        piece_index += 1
    if compress >= 0:
        var swaps = piece_index - compress
        var dst = 7
        while dst != 0 and swaps > 0:
            var other = compress + swaps - 1
            var tmp = address[dst]
            address[dst] = address[other]
            address[other] = tmp
            dst -= 1
            swaps -= 1
    elif piece_index != 8:
        raise parse_error(ParseError.InvalidIpv6Address)
    return Ipv6Addr(address)


def _parse_ipv6_embedded_ipv4[o: ImmOrigin](
    input: Span[UInt8, o], start: Int, mut address: SIMD[DType.uint16, 8], piece_start: Int
) raises -> Int:
    var n = len(input)
    var pointer = start
    var piece = piece_start
    var numbers_seen = 0
    while pointer < n:
        var ipv4_piece = -1  # -1 is Rust None
        if numbers_seen > 0:
            if input[pointer] == 46 and numbers_seen < 4:
                pointer += 1
            else:
                raise parse_error(ParseError.InvalidIpv6Address)
        if pointer >= n or input[pointer] < 48 or input[pointer] > 57:
            raise parse_error(ParseError.InvalidIpv6Address)
        while pointer < n and input[pointer] >= 48 and input[pointer] <= 57:
            var number = Int(input[pointer]) - 48
            if ipv4_piece < 0:
                ipv4_piece = number
            elif ipv4_piece == 0:
                raise parse_error(ParseError.InvalidIpv6Address)
            else:
                ipv4_piece = ipv4_piece * 10 + number
            if ipv4_piece > 255:
                raise parse_error(ParseError.InvalidIpv6Address)
            pointer += 1
        var add = ipv4_piece if ipv4_piece >= 0 else 0
        address[piece] = address[piece] * 256 + UInt16(add)
        numbers_seen += 1
        if numbers_seen == 2 or numbers_seen == 4:
            piece += 1
    if numbers_seen != 4:
        raise parse_error(ParseError.InvalidIpv6Address)
    return piece


def _push_ascii(mut out: String, b: UInt8):
    out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))


def format_ipv4(addr: Ipv4Addr) -> String:
    var bits = addr.bits
    var out = String()
    for i in range(4):
        if i != 0:
            out += "."
        var octet = Int((bits >> UInt32(24 - 8 * i)) & 0xFF)
        out += String(octet)
    return out^


def format_ipv6(addr: Ipv6Addr) -> String:
    """WHATWG IPv6 serializer: lowercase hex, leftmost longest zero run (length >= 2) as `::`."""
    var segs = addr.seg
    var best_start = 0
    var best_len = 0
    var cur_start = 0
    var cur_len = 0
    for i in range(8):
        if segs[i] == 0:
            if cur_len == 0:
                cur_start = i
            cur_len += 1
            if cur_len > best_len:
                best_start = cur_start
                best_len = cur_len
        else:
            cur_len = 0
    var compress = best_start if best_len > 1 else -1
    var ignore_zero = False
    var out = String()
    var hex = "0123456789abcdef".as_bytes()
    for i in range(8):
        var seg = Int(segs[i])
        if ignore_zero and seg == 0:
            continue
        ignore_zero = False
        if compress == i:
            out += ":"
            if i == 0:
                out += ":"
            ignore_zero = True
            continue
        var nibbles = List[UInt8]()
        nibbles.append(hex[(seg >> 12) & 0xF])
        nibbles.append(hex[(seg >> 8) & 0xF])
        nibbles.append(hex[(seg >> 4) & 0xF])
        nibbles.append(hex[seg & 0xF])
        var start: Int
        if seg >= 0x1000:
            start = 0
        elif seg >= 0x100:
            start = 1
        elif seg >= 0x10:
            start = 2
        else:
            start = 3
        for k in range(start, 4):
            _push_ascii(out, nibbles[k])
        if i != 7:
            out += ":"
    return out^
