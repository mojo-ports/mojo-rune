# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""D-Bus v1 binary wire decoder for little-endian and big-endian frames.

Deviations from Rust:
- `Decoder<'a>` borrows the buffer in Rust; here it owns a copy (`List[UInt8]`), so no lifetimes.
- The SWAR word scan (`first_non_ascii_or_nul`) is a plain byte loop. Same result; no speed work.
- Typed `DbusDecode` / `DecodeBody` trait impls become `Value`-producing readers. A typed
  `read_*` method exists per wire type; containers return `Value`.
- Rust closure-based `read_struct` / `read_variant` become explicit enter/leave pairs.
- Rust `read_fd` duplicates the descriptor (`try_clone`). Here it returns the raw fd number from
  the attached list (caller owns it).
- Rust `Result` becomes `raises`."""

from std.memory import bitcast
from rune_dbus.names import (
    MAX_DEPTH, ObjectPath, Signature, bytes_of, parse_complete_type, protocol_error,
    string_from_bytes, type_alignment, validate_signature, validate_single_complete_type,
    is_utf8,
)
from rune_dbus.encode import MAX_ARRAY_LEN
from rune_dbus.value import Value, ValueKind


def first_non_ascii_or_nul(bytes: List[UInt8]) -> Int:
    """Offset of the first byte outside 0x01..=0x7f (NUL or non-ASCII), else `len(bytes)`."""
    for i in range(len(bytes)):
        var b = bytes[i]
        if b == 0 or b >= 0x80:
            return i
    return len(bytes)


def single_byte_signature_ok(b: UInt8) -> Bool:
    var c = chr(Int(b))
    return (
        c == "y" or c == "b" or c == "n" or c == "q" or c == "i" or c == "u" or c == "x"
        or c == "t" or c == "d" or c == "s" or c == "o" or c == "g" or c == "h" or c == "v"
    )


def sub(s: String, start: Int, end: Int) -> String:
    """Byte slice of an ASCII signature string."""
    return String(s[byte=start:end])


struct Decoder(Movable):
    var bytes: List[UInt8]
    var pos: Int
    var big_endian: Bool
    var fds: List[Int32]
    var depth: Int

    def __init__(out self, var bytes: List[UInt8], big_endian: Bool, var fds: List[Int32]):
        self.bytes = bytes^
        self.pos = 0
        self.big_endian = big_endian
        self.fds = fds^
        self.depth = 0

    def remaining(self) -> Int:
        return len(self.bytes) - self.pos if len(self.bytes) >= self.pos else 0

    def align(mut self, align: Int) raises:
        if align != 1 and align != 2 and align != 4 and align != 8:
            raise protocol_error("invalid D-Bus alignment: " + String(align))
        var rem = self.pos & (align - 1)
        if rem != 0:
            var nxt = self.pos + (align - rem)
            if nxt > len(self.bytes):
                raise protocol_error("unexpected EOF while reading D-Bus alignment padding")
            self.pos = nxt

    def take_bytes(mut self, n: Int) raises -> List[UInt8]:
        var end = self.pos + n
        if n < 0 or end > len(self.bytes):
            raise protocol_error("unexpected EOF in D-Bus wire frame")
        var out = List[UInt8]()
        for k in range(self.pos, end):
            out.append(self.bytes[k])
        self.pos = end
        return out^

    def skip_bytes(mut self, n: Int) raises:
        _ = self.take_bytes(n)

    def _uint(mut self, n: Int) raises -> UInt64:
        var raw = self.take_bytes(n)
        var v: UInt64 = 0
        if self.big_endian:
            for k in range(n):
                v = (v << 8) | UInt64(raw[k])
        else:
            var k = n - 1
            while k >= 0:
                v = (v << 8) | UInt64(raw[k])
                k -= 1
        return v

    def read_u8(mut self) raises -> UInt8:
        return self.take_bytes(1)[0]

    def read_bool(mut self) raises -> Bool:
        var v = self.read_u32()
        if v == 0:
            return False
        if v == 1:
            return True
        raise protocol_error("invalid D-Bus boolean value: " + String(v))

    def read_i16(mut self) raises -> Int16:
        self.align(2)
        return bitcast[DType.int16](UInt16(self._uint(2)))

    def read_u16(mut self) raises -> UInt16:
        self.align(2)
        return UInt16(self._uint(2))

    def read_i32(mut self) raises -> Int32:
        self.align(4)
        return bitcast[DType.int32](UInt32(self._uint(4)))

    def read_u32(mut self) raises -> UInt32:
        self.align(4)
        return UInt32(self._uint(4))

    def read_i64(mut self) raises -> Int64:
        self.align(8)
        return bitcast[DType.int64](self._uint(8))

    def read_u64(mut self) raises -> UInt64:
        self.align(8)
        return self._uint(8)

    def read_f64(mut self) raises -> Float64:
        self.align(8)
        return bitcast[DType.float64](self._uint(8))

    def read_str(mut self) raises -> String:
        var n = Int(self.read_u32())
        var data = self.take_bytes(n)
        var nul = self.read_u8()
        if nul != 0:
            raise protocol_error("D-Bus string missing trailing NUL byte")
        if len(data) == 0:
            return String()
        for b in data:
            if b == 0:
                raise protocol_error("D-Bus string contains interior NUL byte")
        if not is_utf8(data):
            raise protocol_error("invalid UTF-8 in D-Bus string")
        return string_from_bytes(data)

    def read_object_path(mut self) raises -> ObjectPath:
        var s = self.read_str()
        return ObjectPath.new(s)

    def read_signature_str(mut self) raises -> String:
        var n = Int(self.read_u8())
        var data = self.take_bytes(n)
        var nul = self.read_u8()
        if nul != 0:
            raise protocol_error("D-Bus signature missing trailing NUL byte")
        if len(data) == 0:
            return String()
        if not is_utf8(data):
            raise protocol_error("invalid UTF-8 in D-Bus signature")
        var s = string_from_bytes(data)
        validate_signature(s)
        return s^

    def read_signature(mut self) raises -> Signature:
        var s = self.read_signature_str()
        return Signature.new(s)

    def read_fd(mut self) raises -> Int32:
        var idx = Int(self.read_u32())
        if idx >= len(self.fds):
            raise protocol_error(
                "D-Bus FD index " + String(idx) + " out of range (" + String(len(self.fds)) + ")"
            )
        return self.fds[idx]

    def enter_depth(mut self) raises:
        if self.depth >= MAX_DEPTH:
            raise protocol_error("D-Bus wire nesting exceeds maximum depth")
        self.depth += 1

    def leave_depth(mut self):
        self.depth -= 1

    def read_byte_slice(mut self) raises -> List[UInt8]:
        self.enter_depth()
        try:
            var n = Int(self.read_u32())
            if n > MAX_ARRAY_LEN:
                raise protocol_error("D-Bus byte array exceeds 64 MiB limit")
            var out = self.take_bytes(n)
            self.leave_depth()
            return out^
        except e:
            self.leave_depth()
            raise e^

    def read_array_end(mut self, elem_align: Int) raises -> Int:
        if elem_align != 1 and elem_align != 2 and elem_align != 4 and elem_align != 8:
            raise protocol_error("invalid D-Bus array alignment: " + String(elem_align))
        var byte_len = Int(self.read_u32())
        if byte_len > MAX_ARRAY_LEN:
            raise protocol_error("D-Bus array exceeds 64 MiB limit")
        self.align(elem_align)
        var end = self.pos + byte_len
        if end > len(self.bytes):
            raise protocol_error("D-Bus array exceeds message bounds")
        return end

    def begin_struct(mut self) raises:
        self.align(8)
        self.enter_depth()

    def end_struct(mut self):
        self.leave_depth()

    def read_value(mut self) raises -> Value:
        """Decodes a D-Bus variant (`v`) into an owned Value."""
        self.enter_depth()
        try:
            var sig = self.read_signature_str()
            validate_single_complete_type(sig)
            var out = self.decode_variant_body(sig)
            self.leave_depth()
            return out^
        except e:
            self.leave_depth()
            raise e^

    def decode_variant_body(mut self, sig: String) raises -> Value:
        if sig == "v":
            var inner = self.read_value()
            return Value.of_variant(inner^)
        return self.decode_value_with_validated_sig(sig)

    def decode_value_with_sig(mut self, sig: String) raises -> Value:
        validate_single_complete_type(sig)
        return self.decode_value_with_validated_sig(sig)

    def decode_value_with_validated_sig(mut self, sig: String) raises -> Value:
        var bytes = bytes_of(sig)
        if len(bytes) == 0:
            raise protocol_error("empty D-Bus type signature")
        var c = chr(Int(bytes[0]))
        if c == "y":
            return Value.of_u8(self.read_u8())
        if c == "b":
            return Value.of_bool(self.read_bool())
        if c == "n":
            return Value.of_i16(self.read_i16())
        if c == "q":
            return Value.of_u16(self.read_u16())
        if c == "i":
            return Value.of_i32(self.read_i32())
        if c == "u":
            return Value.of_u32(self.read_u32())
        if c == "x":
            return Value.of_i64(self.read_i64())
        if c == "t":
            return Value.of_u64(self.read_u64())
        if c == "d":
            return Value.of_f64(self.read_f64())
        if c == "s":
            return Value.of_str(self.read_str())
        if c == "o":
            return Value.of_object_path(self.read_object_path().as_str())
        if c == "g":
            return Value.of_signature(self.read_signature().as_str())
        if c == "v":
            return self.read_value()
        if c == "h":
            return Value.of_fd(self.read_fd())
        if c == "a":
            return self.decode_array_or_dict(sub(sig, 1, len(bytes)))
        if c == "(":
            return self.decode_struct_value(sub(sig, 1, len(bytes) - 1))
        raise protocol_error("unexpected D-Bus type byte: 0x" + String(Int(bytes[0])))

    def decode_array_or_dict(mut self, elem_sig: String) raises -> Value:
        var eb = bytes_of(elem_sig)
        if elem_sig == "y":
            return Value.of_bytes(self.read_byte_slice())
        self.enter_depth()
        try:
            if len(eb) > 0 and eb[0] == UInt8(ord("{")):
                var inner = sub(elem_sig, 1, len(eb) - 1)
                var k_sig = sub(inner, 0, 1)
                var v_sig = sub(inner, 1, len(bytes_of(inner)))
                var end = self.read_array_end(8)
                var keys = List[Value]()
                var vals = List[Value]()
                while self.pos < end:
                    self.begin_struct()
                    try:
                        keys.append(self.decode_value_with_validated_sig(k_sig))
                        vals.append(self.decode_value_with_validated_sig(v_sig))
                    except e:
                        self.leave_depth()
                        raise e^
                    self.end_struct()
                if self.pos != end:
                    raise protocol_error("D-Bus dict entry overran array boundary")
                var out = Value.of_dict(
                    Signature.new_single(k_sig).as_str(),
                    Signature.new_single(v_sig).as_str(),
                    keys^,
                    vals^,
                )
                self.leave_depth()
                return out^
            if len(eb) == 0:
                raise protocol_error("empty array element signature")
            var elem_align = type_alignment(eb[0])
            var end = self.read_array_end(elem_align)
            var items = List[Value]()
            while self.pos < end:
                items.append(self.decode_value_with_validated_sig(elem_sig))
            if self.pos != end:
                raise protocol_error("D-Bus array element overran array boundary")
            var out = Value.of_array(Signature.new_single(elem_sig).as_str(), items^)
            self.leave_depth()
            return out^
        except e:
            self.leave_depth()
            raise e^

    def decode_struct_value(mut self, fields_sig: String) raises -> Value:
        self.begin_struct()
        try:
            var fields = List[Value]()
            var bytes = bytes_of(fields_sig)
            var off = 0
            while off < len(bytes):
                var nxt = parse_complete_type(bytes, off, 0)
                fields.append(self.decode_value_with_validated_sig(sub(fields_sig, off, nxt)))
                off = nxt
            self.end_struct()
            return Value.of_struct(fields^)
        except e:
            self.leave_depth()
            raise e^
