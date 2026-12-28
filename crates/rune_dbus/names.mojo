# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validated D-Bus object paths, type signatures, and alignment/nesting rules.

Deviations from Rust:
- Rust `Result<T>` with `Error::Protocol(String)` becomes a raised `Error` whose text is the
  Rust `Display` form, "D-Bus protocol error: <msg>" (tests match on substrings as in Rust).
- Rust `Deref`/`AsRef` impls become `as_str()`.
- Rust `CompleteTypes` iterator becomes `complete_types()` returning a `List[String]`.
- Rust `Signature`/`ObjectPath` wrap a String; `Signature` byte slices are copied into `List[UInt8]`
  for parsing (no lifetimes)."""

comptime MAX_SIGNATURE_LEN = 255
comptime MAX_DEPTH = 64
comptime MAX_NAME_LEN = 255


def protocol_error(msg: String) -> Error:
    return Error("D-Bus protocol error: " + msg)


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def is_utf8(data: List[UInt8]) -> Bool:
    """Strict UTF-8 validation (rejects overlong forms, surrogates, and code points above U+10FFFF)."""
    var i = 0
    var n = len(data)
    while i < n:
        var c = Int(data[i])
        if c < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if c >= 0xC2 and c <= 0xDF:
            need = 1
        elif c == 0xE0:
            need = 2
            lo = 0xA0
        elif c >= 0xE1 and c <= 0xEC:
            need = 2
        elif c == 0xED:
            need = 2
            hi = 0x9F
        elif c >= 0xEE and c <= 0xEF:
            need = 2
        elif c == 0xF0:
            need = 3
            lo = 0x90
        elif c >= 0xF1 and c <= 0xF3:
            need = 3
        elif c == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        for k in range(1, need + 1):
            var cc = Int(data[i + k])
            var l = 0x80
            var h = 0xBF
            if k == 1:
                l = lo
                h = hi
            if cc < l or cc > h:
                return False
        i += need + 1
    return True


def string_from_bytes(data: List[UInt8]) raises -> String:
    """Validates UTF-8 and returns the string (Rust `from_utf8` plus `to_owned`)."""
    if not is_utf8(data):
        raise protocol_error("invalid UTF-8 in D-Bus string")
    return String(StringSpan(unsafe_from_utf8=data))


def is_basic_type(b: UInt8) -> Bool:
    """True if `b` is a D-Bus basic type code (valid as a dict entry key)."""
    var c = Int(b)
    return (
        c == Int(UInt8(ord("y")))
        or c == Int(UInt8(ord("b")))
        or c == Int(UInt8(ord("n")))
        or c == Int(UInt8(ord("q")))
        or c == Int(UInt8(ord("i")))
        or c == Int(UInt8(ord("u")))
        or c == Int(UInt8(ord("x")))
        or c == Int(UInt8(ord("t")))
        or c == Int(UInt8(ord("d")))
        or c == Int(UInt8(ord("s")))
        or c == Int(UInt8(ord("o")))
        or c == Int(UInt8(ord("g")))
        or c == Int(UInt8(ord("h")))
    )


def type_alignment(first_byte: UInt8) raises -> Int:
    """Wire alignment (1, 2, 4, or 8) for a type starting with `first_byte`."""
    var c = chr(Int(first_byte))
    if c == "y" or c == "g" or c == "v":
        return 1
    if c == "n" or c == "q":
        return 2
    if c == "b" or c == "i" or c == "u" or c == "h" or c == "s" or c == "o" or c == "a":
        return 4
    if c == "x" or c == "t" or c == "d" or c == "(" or c == "{":
        return 8
    raise protocol_error("invalid D-Bus type byte: 0x" + hex2(Int(first_byte)))


def hex2(v: Int) -> String:
    var digits = "0123456789abcdef"
    var hi = (v >> 4) & 15
    var lo = v & 15
    return String(digits[byte=hi]) + String(digits[byte=lo])


def parse_dict_entry(bytes: List[UInt8], pos: Int, depth: Int) raises -> Int:
    if depth > MAX_DEPTH:
        raise protocol_error("D-Bus dict entry exceeds maximum nesting depth")
    if pos + 1 >= len(bytes):
        raise protocol_error("unterminated dict entry in D-Bus signature")
    var key = bytes[pos + 1]
    if not is_basic_type(key):
        raise protocol_error("D-Bus dict entry key must be a basic type")
    var after_val = parse_complete_type(bytes, pos + 2, depth + 1)
    if after_val >= len(bytes) or bytes[after_val] != UInt8(ord("}")):
        raise protocol_error("unterminated dict entry in D-Bus signature")
    return after_val + 1


def parse_complete_type(bytes: List[UInt8], pos: Int, depth: Int) raises -> Int:
    """Parses one complete type starting at `pos`; returns the offset just after it."""
    if depth > MAX_DEPTH:
        raise protocol_error("D-Bus signature exceeds maximum nesting depth")
    if pos >= len(bytes):
        raise protocol_error("unexpected end of D-Bus signature")
    var b = bytes[pos]
    if is_basic_type(b) or b == UInt8(ord("v")):
        return pos + 1
    var c = chr(Int(b))
    if c == "a":
        if pos + 1 < len(bytes) and bytes[pos + 1] == UInt8(ord("{")):
            return parse_dict_entry(bytes, pos + 1, depth + 1)
        return parse_complete_type(bytes, pos + 1, depth + 1)
    if c == "(":
        var cur = pos + 1
        if cur < len(bytes) and bytes[cur] == UInt8(ord(")")):
            raise protocol_error("empty struct `()` is invalid in D-Bus")
        while cur < len(bytes) and bytes[cur] != UInt8(ord(")")):
            cur = parse_complete_type(bytes, cur, depth + 1)
        if cur >= len(bytes) or bytes[cur] != UInt8(ord(")")):
            raise protocol_error("unterminated struct in D-Bus signature")
        return cur + 1
    if c == "{":
        raise protocol_error("dict entry `{...}` only allowed inside an array `a{...}`")
    raise protocol_error("unexpected D-Bus signature byte: 0x" + hex2(Int(b)))


def validate_signature(sig: String) raises:
    """Zero or more complete types, length <= 255, depth <= 64."""
    var bytes = bytes_of(sig)
    if len(bytes) > MAX_SIGNATURE_LEN:
        raise protocol_error("D-Bus signature exceeds " + String(MAX_SIGNATURE_LEN) + " bytes")
    var pos = 0
    while pos < len(bytes):
        pos = parse_complete_type(bytes, pos, 0)


def validate_single_complete_type(sig: String) raises:
    var bytes = bytes_of(sig)
    if len(bytes) == 0 or len(bytes) > MAX_SIGNATURE_LEN:
        raise protocol_error("invalid single D-Bus signature: \"" + sig + "\"")
    var end = parse_complete_type(bytes, 0, 0)
    if end != len(bytes):
        raise protocol_error("expected single complete D-Bus type, got \"" + sig + "\"")


def validate_object_path(path: String) raises:
    var bytes = bytes_of(path)
    if len(bytes) == 0 or bytes[0] != UInt8(ord("/")):
        raise protocol_error("invalid D-Bus object path: \"" + path + "\"")
    if len(bytes) == 1:
        return
    if bytes[len(bytes) - 1] == UInt8(ord("/")):
        raise protocol_error("trailing slash in D-Bus object path: \"" + path + "\"")
    var prev_slash = False
    for b in bytes:
        if b == UInt8(ord("/")):
            if prev_slash:
                raise protocol_error("empty segment in D-Bus object path: \"" + path + "\"")
            prev_slash = True
        elif is_alnum_or_underscore(b):
            prev_slash = False
        else:
            raise protocol_error("invalid character in D-Bus object path: \"" + path + "\"")


def is_alnum_or_underscore(b: UInt8) -> Bool:
    var c = Int(b)
    return (
        (c >= 48 and c <= 57)
        or (c >= 65 and c <= 90)
        or (c >= 97 and c <= 122)
        or c == 95
    )


def validate_member_name(name: String) raises:
    var bytes = bytes_of(name)
    if len(bytes) == 0 or len(bytes) > MAX_NAME_LEN:
        raise protocol_error("invalid D-Bus member name: \"" + name + "\"")
    if bytes[0] >= UInt8(ord("0")) and bytes[0] <= UInt8(ord("9")):
        raise protocol_error("D-Bus member name starts with digit: \"" + name + "\"")
    for b in bytes:
        if not is_alnum_or_underscore(b):
            raise protocol_error("invalid char in D-Bus member name: \"" + name + "\"")


def validate_interface_name(name: String) raises:
    var bytes = bytes_of(name)
    if len(bytes) == 0 or len(bytes) > MAX_NAME_LEN:
        raise protocol_error("invalid D-Bus interface name: \"" + name + "\"")
    var parts = 0
    var start = 0
    for i in range(len(bytes) + 1):
        if i == len(bytes) or bytes[i] == UInt8(ord(".")):
            var part = String()
            for k in range(start, i):
                part += chr(Int(bytes[k]))
            validate_member_name(part)
            parts += 1
            start = i + 1
    if parts < 2:
        raise protocol_error("D-Bus interface name needs a dot: \"" + name + "\"")


struct ObjectPath(Copyable, Equatable):
    """Validated owned D-Bus object path."""

    var s: String

    @staticmethod
    def new(path: String) raises -> ObjectPath:
        validate_object_path(path)
        return ObjectPath(path)

    def __init__(out self, var s: String):
        self.s = s^

    def as_str(self) -> String:
        return self.s.copy()

    def __eq__(self, other: Self) -> Bool:
        return self.s == other.s

    def __ne__(self, other: Self) -> Bool:
        return self.s != other.s


struct Signature(Copyable, Equatable):
    """Validated D-Bus type signature (zero or more complete types)."""

    var s: String

    def __init__(out self, var s: String):
        self.s = s^

    @staticmethod
    def empty() -> Signature:
        return Signature(String())

    @staticmethod
    def new(sig: String) raises -> Signature:
        validate_signature(sig)
        return Signature(sig)

    @staticmethod
    def new_single(sig: String) raises -> Signature:
        validate_single_complete_type(sig)
        return Signature(sig)

    def as_str(self) -> String:
        return self.s.copy()

    def is_empty(self) -> Bool:
        return len(self.s) == 0

    def alignment(self) -> Int:
        var b = bytes_of(self.s)
        if len(b) == 0:
            return 1
        try:
            return type_alignment(b[0])
        except:
            return 1

    def complete_types(self) raises -> List[String]:
        var out = List[String]()
        var bytes = bytes_of(self.s)
        var pos = 0
        while pos < len(bytes):
            var end = parse_complete_type(bytes, pos, 0)
            out.append(String(self.s[byte=pos:end]))
            pos = end
        return out^

    def __eq__(self, other: Self) -> Bool:
        return self.s == other.s

    def __ne__(self, other: Self) -> Bool:
        return self.s != other.s
