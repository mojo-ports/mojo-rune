# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""JSON sink helpers: string escaping, integer and float text, and the container stack.

Deviation: the Rust `JsonSink` trait is replaced by a concrete `String` sink (no `Vec<u8>`
sink); `write_escaped_str`, `write_u64_digits` and `write_finite_f64` append to a `String`.
The SWAR byte scanner of upstream is not ported (plain byte loops, same result).
The inline 128-bit container stack is a `List[Bool]` (True = object)."""

from std.memory import bitcast




def write_escaped_str(mut output: String, value: String):
    var bytes = value.as_bytes()
    var digits = "0123456789abcdef".as_bytes()
    output += '"'
    var start = 0
    for i in range(len(bytes)):
        var byte = bytes[i]
        if byte >= 32 and byte != 34 and byte != 92:
            continue
        if start < i:
            output += String(unsafe_from_utf8=bytes[start:i])
        if byte == 34:
            output += '\\"'
        elif byte == 92:
            output += "\\\\"
        elif byte == 8:
            output += "\\b"
        elif byte == 12:
            output += "\\f"
        elif byte == 10:
            output += "\\n"
        elif byte == 13:
            output += "\\r"
        elif byte == 9:
            output += "\\t"
        else:
            output += "\\u00"
            output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte >> 4)])))
            output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte & 15)])))
        start = i + 1
    if start < len(bytes):
        output += String(unsafe_from_utf8=bytes[start:len(bytes)])
    output += '"'


def write_u64_digits(mut output: String, value: UInt64):
    """Decimal digits of `value` (Rust write_u64_digits)."""
    output += String(value)


def push_utf8(mut output: List[UInt8], cp: UInt32):
    """Appends the UTF-8 encoding of scalar value `cp` (no surrogates)."""
    if cp < 0x80:
        output.append(UInt8(cp))
    elif cp < 0x800:
        output.append(UInt8(0xC0 | (cp >> 6)))
        output.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        output.append(UInt8(0xE0 | (cp >> 12)))
        output.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        output.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        output.append(UInt8(0xF0 | (cp >> 18)))
        output.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        output.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        output.append(UInt8(0x80 | (cp & 0x3F)))


def shortest_digits(abs_value: Float64) -> Tuple[List[UInt8], Int]:
    """Shortest round-trip decimal digits of a finite positive f64 and its scientific
    exponent e, so that value = d0.d1d2... * 10^e (digits have no leading or trailing zeros)."""
    var rb = List[UInt8](String(abs_value).as_bytes())
    var digits = List[UInt8]()
    var point = -1
    var exp = 0
    var i = 0
    while i < len(rb):
        var c = rb[i]
        if c == 46:
            point = len(digits)
        elif c == 101 or c == 69:
            var j = i + 1
            var eneg = False
            if j < len(rb) and (rb[j] == 43 or rb[j] == 45):
                eneg = rb[j] == 45
                j += 1
            while j < len(rb):
                exp = exp * 10 + Int(rb[j]) - 48
                j += 1
            if eneg:
                exp = -exp
            break
        else:
            digits.append(c)
        i += 1
    if point < 0:
        point = len(digits)
    point += exp
    var lead = 0
    while lead < len(digits) - 1 and digits[lead] == 48:
        lead += 1
        point -= 1
    var ds = List[UInt8]()
    for k in range(lead, len(digits)):
        ds.append(digits[k])
    while len(ds) > 1 and ds[len(ds) - 1] == 48:
        _ = ds.pop()
    return (ds^, point - 1)


def write_finite_f64(mut output: String, value: Float64):
    """Rust `{}` (positional, shortest digits) for 1e-4 <= |v| < 1e20, else Rust `{:e}`;
    positional output gets ".0" when it has no fraction. Signed zero prints "-0.0"."""
    if value == 0.0:
        if (bitcast[DType.uint64](value) >> 63) != 0:
            output += "-0.0"
        else:
            output += "0.0"
        return
    var neg = value < 0.0
    var abs_value = -value if neg else value
    var shortest = shortest_digits(abs_value)
    var ds = shortest[0].copy()
    var e = shortest[1]
    var text = List[UInt8]()
    if neg:
        text.append(45)
    if abs_value < 1e-4 or abs_value >= 1e20:
        text.append(ds[0])
        if len(ds) > 1:
            text.append(46)
            for k in range(1, len(ds)):
                text.append(ds[k])
        text.append(101)
        if e < 0:
            text.append(45)
        for c in String(abs(e)).as_bytes():
            text.append(c)
        output += String(unsafe_from_utf8=text)
        return
    var point = e + 1
    if point <= 0:
        text.append(48)
        text.append(46)
        for _ in range(-point):
            text.append(48)
        for d in ds:
            text.append(d)
    elif point >= len(ds):
        for d in ds:
            text.append(d)
        for _ in range(point - len(ds)):
            text.append(48)
        text.append(46)
        text.append(48)
    else:
        for k in range(point):
            text.append(ds[k])
        text.append(46)
        for k in range(point, len(ds)):
            text.append(ds[k])
    output += String(unsafe_from_utf8=text)


struct ContainerStack(Copyable, Defaultable):
    """Open containers, innermost last. True = object, False = array."""

    var kinds: List[Bool]

    def __init__(out self):
        self.kinds = List[Bool]()

    def depth(self) -> Int:
        return len(self.kinds)

    def push(mut self, is_object: Bool):
        self.kinds.append(is_object)

    def pop(mut self) -> Bool:
        """Pops the innermost container; the caller checks depth() > 0 first."""
        return self.kinds.pop()

    def top(self) -> Int:
        """-1 when empty, 0 for array, 1 for object (Rust Option<ContainerKind>)."""
        if len(self.kinds) == 0:
            return -1
        return 1 if self.kinds[len(self.kinds) - 1] else 0
