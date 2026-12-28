# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed JSON conversions for `Prefs`, and the sorted entry list that backs a `Prefs` store.

Upstream uses the traits `ToPrefsValue` / `FromPrefsValue`. Mojo 1.3 cannot add trait conformance to
builtin types (Int64, Bool, String), so the conversions are plain functions: `encode_*` returns a
`rune_json.Value`, `decode_*` returns `None` on a shape or range mismatch. `prefs/mod.mojo` exposes
one typed `set_*` / `get_*` pair per type. Not ported: `Option`, lists, maps, tuples and `char`
(generic containers); their upstream tests are named in the part's State.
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
