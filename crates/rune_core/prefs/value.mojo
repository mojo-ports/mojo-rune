# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed JSON conversions for Prefs, and the sorted entry list that backs a Prefs store.

Upstream uses ToPrefsValue / FromPrefsValue traits. Mojo 1.3 cannot add trait conformance to builtin
types, so scalar conversions are explicit functions. Container adapters use rune_json.Value and
cover optional values, string lists, String-to-u8 maps, JSON values and the audited nested Placement
tuple. A new arbitrary builtin type still needs an explicit adapter; generic trait dispatch is not
available.
"""

from std.collections import Optional
from std.math import isfinite
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_json.tape import Kind
from rune_json.value import Value
from rune_json.writer import to_string, to_string_pretty


def _in_i64_range(v: Int64, lo: Int64, hi: Int64) -> Bool:
    return v >= lo and v <= hi


def _in_u64_range(v: UInt64, hi: UInt64) -> Bool:
    return v <= hi


# Encoding. Non-finite floats are an error (upstream `ToPrefsValue` for f32/f64).

def encode_bool(v: Bool) -> Value:
    return Value.boolean(v)


def encode_i64(v: Int64) -> Value:
    return Value.int(v)


def encode_u64(v: UInt64) -> Value:
    """Int when it fits in i64, else Uint (rune_json's `From<u64>`)."""
    return Value.from_u64(v)


def encode_f64(v: Float64) raises -> Value:
    if not isfinite(v):
        raise Error("JSON number is not finite (NaN or infinity)")
    return Value.float(v)


def encode_f32(v: Float32) raises -> Value:
    return encode_f64(Float64(v))


def encode_string(v: String) -> Value:
    return Value.string(v)


def contains_non_finite(root: Value) -> Bool:
    """True when `root` (or a nested value) is a non-finite float (upstream `ensure_finite`)."""
    if root.vkind == Kind.Float and not isfinite(root.f):
        return True
    for i in range(len(root.items)):
        if contains_non_finite(root.items[i]):
            return True
    return False


# Decoding. Each returns None for a different shape or an out-of-range value.

def decode_bool(value: Value) -> Optional[Bool]:
    return value.as_bool()


def decode_i8(value: Value) -> Optional[Int8]:
    var v = value.as_i64()
    if not v or not _in_i64_range(v.value(), -128, 127):
        return None
    return Optional[Int8](Int8(v.value()))


def decode_i16(value: Value) -> Optional[Int16]:
    var v = value.as_i64()
    if not v or not _in_i64_range(v.value(), -32768, 32767):
        return None
    return Optional[Int16](Int16(v.value()))


def decode_i32(value: Value) -> Optional[Int32]:
    var v = value.as_i64()
    if not v or not _in_i64_range(v.value(), -2147483648, 2147483647):
        return None
    return Optional[Int32](Int32(v.value()))


def decode_i64(value: Value) -> Optional[Int64]:
    return value.as_i64()


def decode_u8(value: Value) -> Optional[UInt8]:
    var v = value.as_u64()
    if not v or not _in_u64_range(v.value(), 255):
        return None
    return Optional[UInt8](UInt8(v.value()))


def decode_u16(value: Value) -> Optional[UInt16]:
    var v = value.as_u64()
    if not v or not _in_u64_range(v.value(), 65535):
        return None
    return Optional[UInt16](UInt16(v.value()))


def decode_u32(value: Value) -> Optional[UInt32]:
    var v = value.as_u64()
    if not v or not _in_u64_range(v.value(), 4294967295):
        return None
    return Optional[UInt32](UInt32(v.value()))


def decode_u64(value: Value) -> Optional[UInt64]:
    return value.as_u64()


def decode_f64(value: Value) -> Optional[Float64]:
    var v = value.as_f64()
    if not v or not isfinite(v.value()):
        return None
    return v


def decode_f32(value: Value) -> Optional[Float32]:
    var v = value.as_f64()
    if not v:
        return None
    var f = Float32(v.value())
    if not isfinite(f):
        return None
    return Optional[Float32](f)


def decode_string(value: Value) -> Optional[String]:
    return value.as_str()


struct PrefsEntries(Copyable, Defaultable):
    """Sorted, unique-key entries backing `Prefs`. Keys stay strictly ordered, so equality is
    key-value equality and writing visits sorted keys in order."""

    var keys: List[String]
    var vals: List[Value]

    def __init__(out self):
        self.keys = List[String]()
        self.vals = List[Value]()

    @staticmethod
    def from_entries(keys: List[String], vals: List[Value]) -> PrefsEntries:
        """Entries sorted by key; for a duplicated key the last value wins."""
        var out = PrefsEntries()
        for i in range(len(keys)):
            out.insert(keys[i], vals[i].copy())
        return out^

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def len(self) -> Int:
        return len(self.keys)

    def _index_of(self, key: String) -> Int:
        """Index of `key` when present, else -(insertion point) - 1 (binary search)."""
        var lo = 0
        var hi = len(self.keys)
        while lo < hi:
            var mid = (lo + hi) // 2
            if self.keys[mid] == key:
                return mid
            if self.keys[mid] < key:
                lo = mid + 1
            else:
                hi = mid
        return -lo - 1

    def get(self, key: String) -> Optional[Value]:
        var i = self._index_of(key)
        if i < 0:
            return None
        return Optional[Value](self.vals[i].copy())

    def contains_key(self, key: String) -> Bool:
        return self._index_of(key) >= 0

    def insert(mut self, key: String, var value: Value):
        """Sets `key`, replacing an existing entry in place."""
        var i = self._index_of(key)
        if i >= 0:
            self.vals[i] = value^
        else:
            var at = -i - 1
            self.keys.insert(at, key)
            self.vals.insert(at, value^)

    def remove(mut self, key: String) -> Optional[Value]:
        var i = self._index_of(key)
        if i < 0:
            return None
        var old = self.vals[i].copy()
        _ = self.keys.pop(i)
        _ = self.vals.pop(i)
        return Optional[Value](old^)

    def clear(mut self):
        self.keys = List[String]()
        self.vals = List[Value]()


def parse_map_bytes(bytes: List[UInt8]) -> Optional[PrefsEntries]:
    """Parses UTF-8 JSON object bytes into sorted unique entries (last duplicate wins). None when
    the bytes are not valid JSON or the root is not an object."""
    try:
        var tape = parse_with(bytes, ParseOptions())
        var root = node_to_value(tape, 0)
        if not root.is_object():
            return None
        return Optional[PrefsEntries](PrefsEntries.from_entries(root.keys, root.items))
    except:
        return None


def parse_map_str(text: String) -> Optional[PrefsEntries]:
    var bytes = List[UInt8]()
    for b in text.as_bytes():
        bytes.append(b)
    return parse_map_bytes(bytes)


def write_map_compact(values: PrefsEntries) raises -> String:
    """A compact JSON object in sorted key order."""
    return to_string(Value.object(values.keys.copy(), values.vals.copy()))


def write_map_pretty(values: PrefsEntries) raises -> String:
    """A pretty-printed JSON object in sorted key order."""
    return to_string_pretty(Value.object(values.keys.copy(), values.vals.copy()))


def encode_optional_value(value: Optional[Value]) -> Value:
    """Encodes an optional JSON value; None is JSON null."""
    if not value:
        return Value.null()
    return value.value().copy()


def decode_optional_value(value: Value) -> Optional[Value]:
    """Decodes a JSON value as optional; JSON null maps to None."""
    if value.is_null():
        return None
    return Optional[Value](value.copy())


def encode_values(values: List[Value]) -> Value:
    """Encodes a list of arbitrary JSON values as a JSON array."""
    var items = List[Value]()
    for item in values:
        items.append(item.copy())
    return Value.array(items^)


def decode_values(value: Value) -> Optional[List[Value]]:
    """Decodes only a JSON array, copying its elements into a list."""
    if not value.is_array():
        return None
    var out = List[Value]()
    for item in value.items:
        out.append(item.copy())
    return Optional[List[Value]](out^)


def encode_entries(values: PrefsEntries) -> Value:
    """Encodes sorted unique Prefs entries as a JSON object."""
    return Value.object(values.keys.copy(), values.vals.copy())


def decode_entries(value: Value) -> Optional[PrefsEntries]:
    """Decodes a JSON object into sorted unique entries; duplicate keys keep the last value."""
    if not value.is_object():
        return None
    return Optional[PrefsEntries](PrefsEntries.from_entries(value.keys, value.items))


def encode_pair(first: Value, second: Value) -> Value:
    """Encodes a two-item tuple as the JSON array used by the upstream conversion."""
    var items = List[Value]()
    items.append(first.copy())
    items.append(second.copy())
    return Value.array(items^)


def decode_pair(value: Value) -> Optional[Tuple[Value, Value]]:
    """Decodes a JSON array of exactly two items as a tuple."""
    if not value.is_array() or len(value.items) != 2:
        return None
    return Optional[Tuple[Value, Value]]((value.items[0].copy(), value.items[1].copy()))


def encode_strings(values: List[String]) -> Value:
    """Encodes Vec<String> as a JSON array."""
    var items = List[Value]()
    for value in values:
        items.append(Value.string(value))
    return Value.array(items^)


def decode_strings(value: Value) -> Optional[List[String]]:
    """Decodes a JSON array only when every element is a string."""
    if not value.is_array():
        return None
    var out = List[String]()
    for item in value.items:
        var text = decode_string(item)
        if not text:
            return None
        out.append(text.value())
    return Optional[List[String]](out^)


def encode_string_u8_map(values: Dict[String, UInt8]) -> Value:
    """Encodes a String-to-u8 map in sorted key order."""
    var entries = PrefsEntries()
    for item in values.items():
        entries.insert(item.key, Value.int(Int64(item.value)))
    return encode_entries(entries)


def decode_string_u8_map(value: Value) -> Optional[Dict[String, UInt8]]:
    """Decodes a String-to-u8 map; wrong shapes and values outside 0..255 fail."""
    var entries = decode_entries(value)
    if not entries:
        return None
    var out = Dict[String, UInt8]()
    for i in range(len(entries.value().keys)):
        var decoded = decode_u8(entries.value().vals[i])
        if not decoded:
            return None
        out[entries.value().keys[i]] = decoded.value()
    return Optional[Dict[String, UInt8]](out^)


def encode_optional_u32(value: Optional[UInt32]) -> Value:
    """Encodes Option<u32> as a JSON integer or null."""
    if not value:
        return Value.null()
    return Value.int(Int64(value.value()))


def decode_optional_u32(value: Value) -> Tuple[Bool, Optional[UInt32]]:
    """Returns (valid, value); JSON null is valid None and a bad number is invalid."""
    if value.is_null():
        return (True, None)
    var decoded = decode_u32(value)
    if not decoded:
        return (False, None)
    return (True, decoded)


def encode_placement(
    value: Tuple[
        Tuple[Int32, Int32],
        Tuple[UInt32, UInt32],
        Float64,
        Bool,
        Bool,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
    ]
) raises -> Value:
    """Encodes the nested Placement tuple used by prefs conversion parity tests."""
    var fields = List[Value]()
    fields.append(encode_pair(Value.int(Int64(value[0][0])), Value.int(Int64(value[0][1]))))
    fields.append(encode_pair(encode_u64(UInt64(value[1][0])), encode_u64(UInt64(value[1][1]))))
    fields.append(encode_f64(value[2]))
    fields.append(Value.boolean(value[3]))
    fields.append(Value.boolean(value[4]))
    if value[5]:
        var rect = value[5].value()
        var rect_fields = List[Value]()
        rect_fields.append(encode_pair(Value.int(Int64(rect[0][0])), Value.int(Int64(rect[0][1]))))
        rect_fields.append(encode_pair(encode_u64(UInt64(rect[1][0])), encode_u64(UInt64(rect[1][1]))))
        fields.append(Value.array(rect_fields^))
    else:
        fields.append(Value.null())
    return Value.array(fields^)


def decode_placement(
    value: Value,
) -> Optional[
    Tuple[
        Tuple[Int32, Int32],
        Tuple[UInt32, UInt32],
        Float64,
        Bool,
        Bool,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
    ]
]:
    """Decodes the nested Placement tuple, rejecting any shape or numeric range mismatch."""
    if not value.is_array() or len(value.items) != 6:
        return None
    var pos = decode_pair(value.items[0])
    var size = decode_pair(value.items[1])
    var scale = decode_f64(value.items[2])
    var required = decode_bool(value.items[3])
    var enabled = decode_bool(value.items[4])
    if not pos or not size or not scale or not required or not enabled:
        return None
    var x = decode_i32(pos.value()[0])
    var y = decode_i32(pos.value()[1])
    var width = decode_u32(size.value()[0])
    var height = decode_u32(size.value()[1])
    if not x or not y or not width or not height:
        return None
    var rect: Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]] = None
    var rect_value = value.items[5].copy()
    if not rect_value.is_null():
        if not rect_value.is_array() or len(rect_value.items) != 2:
            return None
        var rect_pos = decode_pair(rect_value.items[0])
        var rect_size = decode_pair(rect_value.items[1])
        if not rect_pos or not rect_size:
            return None
        var rx = decode_i32(rect_pos.value()[0])
        var ry = decode_i32(rect_pos.value()[1])
        var rw = decode_u32(rect_size.value()[0])
        var rh = decode_u32(rect_size.value()[1])
        if not rx or not ry or not rw or not rh:
            return None
        rect = Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]](
            ((rx.value(), ry.value()), (rw.value(), rh.value()))
        )
    return Optional[
        Tuple[
            Tuple[Int32, Int32],
            Tuple[UInt32, UInt32],
            Float64,
            Bool,
            Bool,
            Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
        ]
    ](
        (
            (x.value(), y.value()),
            (width.value(), height.value()),
            scale.value(),
            required.value(),
            enabled.value(),
            rect,
        )
    )
