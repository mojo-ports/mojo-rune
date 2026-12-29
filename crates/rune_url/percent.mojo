# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/percent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bytewise WHATWG percent encoding and forgiving percent decoding.

Deviations (step 54): the find_* helpers, from_hex_digit and decode_hex_pair are plain loops
(no SWAR fast paths; same results). Find functions return -1 where Rust returns None, and
len(bytes) where Rust returns the length. Decode helpers return Optional lists or raise instead of
Cow/Utf8Error. utf8_lossy and utf8_strict implement from_utf8_lossy and from_utf8 for Span[UInt8].
"""


@fieldwise_init
struct AsciiSet(Copyable, ImplicitlyCopyable):
    var mask: SIMD[DType.uint32, 4]

    def add(self, byte: UInt8) -> AsciiSet:
        var result = self.mask
        if byte < 128:
            result[Int(byte >> 5)] |= UInt32(1) << UInt32(byte & 31)
        return AsciiSet(result)

    def remove(self, byte: UInt8) -> AsciiSet:
        var result = self.mask
        if byte < 128:
            result[Int(byte >> 5)] &= ~(UInt32(1) << UInt32(byte & 31))
        return AsciiSet(result)

    def should_percent_encode(self, byte: UInt8) -> Bool:
        if byte >= 128:
            return True
        return (self.mask[Int(byte >> 5)] & (UInt32(1) << UInt32(byte & 31))) != 0


comptime CONTROLS = AsciiSet(SIMD[DType.uint32, 4](0xFFFF_FFFF, 0, 0, 0x8000_0000))
comptime FRAGMENT = CONTROLS.add(32).add(34).add(60).add(62).add(96)
comptime QUERY = CONTROLS.add(32).add(34).add(35).add(60).add(62)
comptime SPECIAL_QUERY = QUERY.add(39)
comptime PATH = QUERY.add(63).add(94).add(96).add(123).add(125)
comptime PATH_SEGMENT = PATH.add(47).add(37)
comptime SPECIAL_PATH_SEGMENT = PATH_SEGMENT.add(92)
comptime USERINFO = PATH.add(47).add(58).add(59).add(61).add(64).add(91).add(92).add(93).add(124)
comptime COMPONENT = USERINFO.add(36).add(37).add(38).add(43).add(44)
comptime APPLICATION_WWW_FORM_URLENCODED = COMPONENT.add(33).add(39).add(40).add(41).add(126)
comptime NON_ALPHANUMERIC = AsciiSet(SIMD[DType.uint32, 4](0xFFFF_FFFF, 0xFC00_FFFF, 0xF800_0001, 0xF800_0001))
comptime UNRESERVED = NON_ALPHANUMERIC.remove(45).remove(46).remove(95).remove(126)


def _append_byte(mut output: String, byte: UInt8):
    output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(byte)))


def _append_encoded(mut output: String, byte: UInt8):
    var hex = "0123456789ABCDEF".as_bytes()
    output += "%"
    _append_byte(output, hex[Int(byte >> 4)])
    _append_byte(output, hex[Int(byte & 15)])


def percent_encode_byte(byte: UInt8) -> String:
    var output = String()
    _append_encoded(output, byte)
    return output^


def percent_encode[o: ImmOrigin](input: Span[UInt8, o], ascii_set: AsciiSet) -> String:
    var output = String()
    for i in range(len(input)):
        var byte = input[i]
        if ascii_set.should_percent_encode(byte):
            _append_encoded(output, byte)
        else:
            _append_byte(output, byte)
    return output^


def utf8_percent_encode(input: String, ascii_set: AsciiSet) -> String:
    return percent_encode(input.as_bytes(), ascii_set)


def _hex(byte: UInt8) -> Int:
    if 48 <= byte and byte <= 57:
        return Int(byte) - 48
    var lower = byte | 32
    if 97 <= lower and lower <= 102:
        return Int(lower) - 97 + 10
    return -1


def percent_decode[o: ImmOrigin](input: Span[UInt8, o]) -> List[UInt8]:
    var output = List[UInt8]()
    var i = 0
    while i < len(input):
        if input[i] == 37 and len(input) - i >= 3:
            var high = _hex(input[i + 1])
            var low = _hex(input[i + 2])
            if high >= 0 and low >= 0:
                output.append(UInt8(high * 16 + low))
                i += 3
                continue
        output.append(input[i])
        i += 1
    return output^


def percent_decode_str(input: String) -> List[UInt8]:
    return percent_decode(input.as_bytes())


# ---- helpers used by the parser, host, form and mutate modules (percent.rs internals) ----
# Deviation: no SWAR fast paths; the scans are plain byte loops with the same results.
# Find functions return -1 for "not found" where Rust returns Option::None.


def find_byte[o: ImmOrigin](bytes: Span[UInt8, o], needle: UInt8) -> Int:
    for i in range(len(bytes)):
        if bytes[i] == needle:
            return i
    return -1


def find_either[o: ImmOrigin](bytes: Span[UInt8, o], a: UInt8, b: UInt8) -> Int:
    for i in range(len(bytes)):
        if bytes[i] == a or bytes[i] == b:
            return i
    return -1


def find_encoded[o: ImmOrigin](bytes: Span[UInt8, o], ascii_set: AsciiSet) -> Int:
    """Index of the first byte the set encodes, or len(bytes) if none (Rust `find_encoded`)."""
    for i in range(len(bytes)):
        if ascii_set.should_percent_encode(bytes[i]):
            return i
    return len(bytes)


def find_form_encoded[o: ImmOrigin](bytes: Span[UInt8, o]) -> Int:
    return find_encoded(bytes, APPLICATION_WWW_FORM_URLENCODED)


def from_hex_digit(byte: UInt8) -> Int:
    """0..15 for an ASCII hex digit, -1 otherwise."""
    return _hex(byte)


def decode_hex_pair(hi: UInt8, lo: UInt8) -> Int:
    var h = _hex(hi)
    var l = _hex(lo)
    if h < 0 or l < 0:
        return -1
    return h * 16 + l


def _append_cp(mut output: String, cp: Int):
    output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(cp)))


def append_percent_encoded[o: ImmOrigin](mut out: String, input: Span[UInt8, o], ascii_set: AsciiSet):
    for i in range(len(input)):
        var byte = input[i]
        if ascii_set.should_percent_encode(byte):
            _append_encoded(out, byte)
        else:
            _append_byte(out, byte)


def percent_decode_if_any[o: ImmOrigin](input: Span[UInt8, o]) -> Optional[List[UInt8]]:
    """Rust `PercentDecode::if_any`: Some(decoded) if at least one valid %XX, else None."""
    var n = len(input)
    var first: Int
    var first_byte: UInt8
    var scan = 0
    while True:
        var off = find_byte(input[scan:], UInt8(37))
        if off < 0:
            return None
        var pos = scan + off
        if pos + 2 >= n:
            return None
        var decoded = decode_hex_pair(input[pos + 1], input[pos + 2])
        if decoded >= 0:
            first = pos
            first_byte = UInt8(decoded)
            break
        scan = pos + 1
    var out = List[UInt8]()
    for i in range(first):
        out.append(input[i])
    out.append(first_byte)
    var cursor = first + 3
    while True:
        var off = find_byte(input[cursor:], UInt8(37))
        if off < 0:
            break
        var pos = cursor + off
        for i in range(cursor, pos):
            out.append(input[i])
        if pos + 2 < n and decode_hex_pair(input[pos + 1], input[pos + 2]) >= 0:
            out.append(UInt8(decode_hex_pair(input[pos + 1], input[pos + 2])))
            cursor = pos + 3
        else:
            out.append(UInt8(37))
            cursor = pos + 1
    for i in range(cursor, n):
        out.append(input[i])
    return out^


def percent_decode_strict[o: ImmOrigin](input: Span[UInt8, o]) -> Optional[List[UInt8]]:
    """Rust `decode_strict`: None if any % is not followed by two hex digits."""
    var n = len(input)
    var first = find_byte(input, UInt8(37))
    if first < 0:
        var same = List[UInt8]()
        for i in range(n):
            same.append(input[i])
        return same^
    if first + 2 >= n:
        return None
    var first_dec = decode_hex_pair(input[first + 1], input[first + 2])
    if first_dec < 0:
        return None
    var out = List[UInt8]()
    for i in range(first):
        out.append(input[i])
    out.append(UInt8(first_dec))
    var cursor = first + 3
    while True:
        var off = find_byte(input[cursor:], UInt8(37))
        if off < 0:
            break
        var pos = cursor + off
        if pos + 2 >= n:
            return None
        var dec = decode_hex_pair(input[pos + 1], input[pos + 2])
        if dec < 0:
            return None
        for i in range(cursor, pos):
            out.append(input[i])
        out.append(UInt8(dec))
        cursor = pos + 3
    for i in range(cursor, n):
        out.append(input[i])
    return out^


def _utf8_next[o: ImmOrigin](bytes: Span[UInt8, o], i: Int) -> Tuple[Int, Int]:
    """Decodes one UTF-8 unit at i. Returns (bytes consumed, code point), code point -1 when
    invalid. An invalid unit consumes its maximal valid prefix (Rust from_utf8_lossy rules)."""
    var n = len(bytes)
    var b0 = Int(bytes[i])
    if b0 < 0x80:
        return (1, b0)
    var need: Int
    var lo = 0x80
    var hi = 0xBF
    var cp: Int
    if 0xC2 <= b0 and b0 <= 0xDF:
        need = 1
        cp = b0 & 0x1F
    elif 0xE0 <= b0 and b0 <= 0xEF:
        need = 2
        cp = b0 & 0x0F
        if b0 == 0xE0:
            lo = 0xA0
        elif b0 == 0xED:
            hi = 0x9F
    elif 0xF0 <= b0 and b0 <= 0xF4:
        need = 3
        cp = b0 & 0x07
        if b0 == 0xF0:
            lo = 0x90
        elif b0 == 0xF4:
            hi = 0x8F
    else:
        return (1, -1)
    var consumed = 1
    for k in range(need):
        if i + consumed >= n:
            return (consumed, -1)
        var b = Int(bytes[i + consumed])
        var l = lo if k == 0 else 0x80
        var h = hi if k == 0 else 0xBF
        if b < l or b > h:
            return (consumed, -1)
        cp = (cp << 6) | (b & 0x3F)
        consumed += 1
    return (consumed, cp)


def utf8_is_valid[o: ImmOrigin](bytes: Span[UInt8, o]) -> Bool:
    var i = 0
    while i < len(bytes):
        var step = _utf8_next(bytes, i)
        if step[1] < 0:
            return False
        i += step[0]
    return True


def utf8_lossy[o: ImmOrigin](bytes: Span[UInt8, o]) -> String:
    """Rust `String::from_utf8_lossy`: each maximal invalid subpart becomes one U+FFFD."""
    var out = String()
    var i = 0
    while i < len(bytes):
        var step = _utf8_next(bytes, i)
        if step[1] < 0:
            _append_cp(out, 0xFFFD)
        else:
            _append_cp(out, step[1])
        i += step[0]
    return out^


def utf8_strict[o: ImmOrigin](bytes: Span[UInt8, o]) raises -> String:
    """Rust `str::from_utf8` followed by owning the text; raises when the bytes are not UTF-8."""
    if not utf8_is_valid(bytes):
        raise Error("Utf8Error")
    return String(unsafe_from_utf8=bytes)


def percent_decode_utf8[o: ImmOrigin](input: Span[UInt8, o]) raises -> String:
    """Rust `PercentDecode::decode_utf8` returning an owned String (raises on invalid UTF-8)."""
    var decoded = percent_decode_if_any(input)
    if decoded:
        var owned = decoded.value().copy()
        return utf8_strict(Span(owned))
    return utf8_strict(input)


def percent_decode_lossy[o: ImmOrigin](input: Span[UInt8, o]) -> String:
    var decoded = percent_decode_if_any(input)
    if decoded:
        var owned = decoded.value().copy()
        return utf8_lossy(Span(owned))
    return utf8_lossy(input)
