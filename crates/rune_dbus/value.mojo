# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned dynamic D-Bus `Value` (`"v"`) representation and accessors.

Deviations from Rust:
- Rust `enum Value` becomes one struct with a `ValueKind` tag and parallel fields (same layout
  as rune_toml's Value). Field use per kind:
    U8/Bool/U16/U32/U64: `u`; I16/I32/I64: `i`; F64: `f`; Str/ObjectPath/Signature: `s`;
    Bytes: `bytes`; Array: `sig_a` (element signature), `items`; Struct: `items`;
    Dict: `sig_a` (key), `sig_b` (value), `items` (keys), `vals` (values, parallel);
    Variant: `items[0]`; Fd: `fd` (raw file descriptor number, not duplicated or owned).
- Rust `HashMap<String, Value>` (`VarDict`) is represented by `Value.Dict` with key signature "s"
  and value signature "v". Entry order is the order given, not hash order.
- Rust `Arc<OwnedFd>` becomes a raw Int32 fd. Ownership and close-on-drop are not modelled.
- Rust `Option<&T>` accessors return `Optional[T]` copies."""

from rune_dbus.names import MAX_DEPTH, MAX_SIGNATURE_LEN, Signature, is_basic_type, protocol_error, validate_single_complete_type, bytes_of


def enter_depth(depth: Int) raises -> Int:
    if depth >= MAX_DEPTH:
        raise protocol_error("D-Bus value exceeds maximum nesting depth")
    return depth + 1


def validate_basic_dict_key(sig: String) raises:
    var bytes = bytes_of(sig)
    if len(bytes) != 1 or not is_basic_type(bytes[0]):
        raise protocol_error("D-Bus dict entry key must be a basic type, got \"" + sig + "\"")


enum ValueKind(Copyable, ImplicitlyCopyable, Equatable):
    case U8
    case Bool
    case I16
    case U16
    case I32
    case U32
    case I64
    case U64
    case F64
    case Str
    case ObjectPath
    case Signature
    case Bytes
    case Array
    case Struct
    case Dict
    case Variant
    case Fd


struct Value(Copyable, Equatable):
    var kind: ValueKind
    var u: UInt64
    var i: Int64
    var f: Float64
    var s: String
    var bytes: List[UInt8]
    var sig_a: String
    var sig_b: String
    var items: List[Value]
    var vals: List[Value]
    var fd: Int32

    def __init__(out self, kind: ValueKind):
        self.kind = kind
        self.u = 0
        self.i = 0
        self.f = 0.0
        self.s = String()
        self.bytes = List[UInt8]()
        self.sig_a = String()
        self.sig_b = String()
        self.items = List[Value]()
        self.vals = List[Value]()
        self.fd = -1

    # ---- constructors (Rust `From` impls and enum variants) ----

    @staticmethod
    def of_u8(v: UInt8) -> Value:
        var r = Value(ValueKind.U8)
        r.u = UInt64(v)
        return r^

    @staticmethod
    def of_bool(v: Bool) -> Value:
        var r = Value(ValueKind.Bool)
        r.u = 1 if v else 0
        return r^

    @staticmethod
    def of_i16(v: Int16) -> Value:
        var r = Value(ValueKind.I16)
        r.i = Int64(v)
        return r^

    @staticmethod
    def of_u16(v: UInt16) -> Value:
        var r = Value(ValueKind.U16)
        r.u = UInt64(v)
        return r^

    @staticmethod
    def of_i32(v: Int32) -> Value:
        var r = Value(ValueKind.I32)
        r.i = Int64(v)
        return r^

    @staticmethod
    def of_u32(v: UInt32) -> Value:
        var r = Value(ValueKind.U32)
        r.u = UInt64(v)
        return r^

    @staticmethod
    def of_i64(v: Int64) -> Value:
        var r = Value(ValueKind.I64)
        r.i = v
        return r^

    @staticmethod
    def of_u64(v: UInt64) -> Value:
        var r = Value(ValueKind.U64)
        r.u = v
        return r^

    @staticmethod
    def of_f64(v: Float64) -> Value:
        var r = Value(ValueKind.F64)
        r.f = v
        return r^

    @staticmethod
    def of_str(var v: String) -> Value:
        var r = Value(ValueKind.Str)
        r.s = v^
        return r^

    @staticmethod
    def of_object_path(var v: String) -> Value:
        """Caller must have validated `v` (use ObjectPath.new)."""
        var r = Value(ValueKind.ObjectPath)
        r.s = v^
        return r^

    @staticmethod
    def of_signature(var v: String) -> Value:
        """Caller must have validated `v` (use Signature.new)."""
        var r = Value(ValueKind.Signature)
        r.s = v^
        return r^

    @staticmethod
    def of_bytes(var v: List[UInt8]) -> Value:
        var r = Value(ValueKind.Bytes)
        r.bytes = v^
        return r^

    @staticmethod
    def of_array(var elem_sig: String, var items: List[Value]) -> Value:
        var r = Value(ValueKind.Array)
        r.sig_a = elem_sig^
        r.items = items^
        return r^

    @staticmethod
    def of_struct(var fields: List[Value]) -> Value:
        var r = Value(ValueKind.Struct)
        r.items = fields^
        return r^

    @staticmethod
    def of_dict(var key_sig: String, var val_sig: String, var keys: List[Value], var vals: List[Value]) -> Value:
        var r = Value(ValueKind.Dict)
        r.sig_a = key_sig^
        r.sig_b = val_sig^
        r.items = keys^
        r.vals = vals^
        return r^

    @staticmethod
    def of_variant(var inner: Value) -> Value:
        var r = Value(ValueKind.Variant)
        r.items.append(inner^)
        return r^

    @staticmethod
    def of_fd(fd: Int32) -> Value:
        var r = Value(ValueKind.Fd)
        r.fd = fd
        return r^

    def kind_name(self) -> String:
        var k = self.kind
        if k == ValueKind.U8:
            return "u8"
        if k == ValueKind.Bool:
            return "bool"
        if k == ValueKind.I16:
            return "i16"
        if k == ValueKind.U16:
            return "u16"
        if k == ValueKind.I32:
            return "i32"
        if k == ValueKind.U32:
            return "u32"
        if k == ValueKind.I64:
            return "i64"
        if k == ValueKind.U64:
            return "u64"
        if k == ValueKind.F64:
            return "f64"
        if k == ValueKind.Str:
            return "str"
        if k == ValueKind.ObjectPath:
            return "object_path"
        if k == ValueKind.Signature:
            return "signature"
        if k == ValueKind.Bytes:
            return "bytes"
        if k == ValueKind.Array:
            return "array"
        if k == ValueKind.Struct:
            return "struct"
        if k == ValueKind.Dict:
            return "dict"
        if k == ValueKind.Variant:
            return "variant"
        return "fd"

    # ---- equality (Rust PartialEq) ----

    def __eq__(self, other: Self) -> Bool:
        if self.kind != other.kind:
            return False
        var k = self.kind
        if k == ValueKind.U8 or k == ValueKind.Bool or k == ValueKind.U16 or k == ValueKind.U32 or k == ValueKind.U64:
            return self.u == other.u
        if k == ValueKind.I16 or k == ValueKind.I32 or k == ValueKind.I64:
            return self.i == other.i
        if k == ValueKind.F64:
            return self.f == other.f
        if k == ValueKind.Str or k == ValueKind.ObjectPath or k == ValueKind.Signature:
            return self.s == other.s
        if k == ValueKind.Bytes:
            return self.bytes == other.bytes
        if k == ValueKind.Array:
            return self.sig_a == other.sig_a and self.items == other.items
        if k == ValueKind.Struct:
            return self.items == other.items
        if k == ValueKind.Dict:
            return (
                self.sig_a == other.sig_a
                and self.sig_b == other.sig_b
                and self.items == other.items
                and self.vals == other.vals
            )
        if k == ValueKind.Variant:
            return self.items[0] == other.items[0]
        return self.fd == other.fd

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)

    # ---- signatures ----

    def value_signature(self) raises -> Signature:
        var out = String()
        self.write_value_signature_checked(out, 0)
        return Signature.new_single(out)

    def write_value_signature_checked(self, mut out: String, depth: Int) raises:
        if depth > MAX_DEPTH:
            raise protocol_error("D-Bus value exceeds maximum nesting depth")
        var k = self.kind
        if k == ValueKind.U8:
            out += "y"
        elif k == ValueKind.Bool:
            out += "b"
        elif k == ValueKind.I16:
            out += "n"
        elif k == ValueKind.U16:
            out += "q"
        elif k == ValueKind.I32:
            out += "i"
        elif k == ValueKind.U32:
            out += "u"
        elif k == ValueKind.I64:
            out += "x"
        elif k == ValueKind.U64:
            out += "t"
        elif k == ValueKind.F64:
            out += "d"
        elif k == ValueKind.Str:
            out += "s"
        elif k == ValueKind.ObjectPath:
            out += "o"
        elif k == ValueKind.Signature:
            out += "g"
        elif k == ValueKind.Bytes:
            _ = enter_depth(depth)
            out += "ay"
        elif k == ValueKind.Array:
            validate_single_complete_type(self.sig_a)
            var elem_depth = enter_depth(depth)
            for item in self.items:
                item.check_matches_signature(self.sig_a, elem_depth)
            out += "a"
            out += self.sig_a
        elif k == ValueKind.Struct:
            if len(self.items) == 0:
                raise protocol_error("cannot encode empty D-Bus struct")
            var field_depth = enter_depth(depth)
            out += "("
            for field in self.items:
                field.write_value_signature_checked(out, field_depth)
                if out.byte_length() > MAX_SIGNATURE_LEN:
                    raise protocol_error("D-Bus signature exceeds " + String(MAX_SIGNATURE_LEN) + " bytes")
            out += ")"
        elif k == ValueKind.Dict:
            validate_basic_dict_key(self.sig_a)
            validate_single_complete_type(self.sig_b)
            var array_depth = enter_depth(depth)
            for idx in range(len(self.items)):
                var entry_depth = enter_depth(array_depth)
                self.items[idx].check_matches_signature(self.sig_a, entry_depth)
                self.vals[idx].check_matches_signature(self.sig_b, entry_depth)
            out += "a{"
            out += self.sig_a
            out += self.sig_b
            out += "}"
        elif k == ValueKind.Variant:
            var inner_depth = enter_depth(depth)
            var inner_sig = String()
            self.items[0].write_value_signature_checked(inner_sig, inner_depth)
            out += "v"
        else:
            out += "h"
        if out.byte_length() > MAX_SIGNATURE_LEN:
            raise protocol_error("D-Bus signature exceeds " + String(MAX_SIGNATURE_LEN) + " bytes")

    def check_matches_signature(self, expected: String, depth: Int) raises:
        """Variant slots (`v`) add an implicit outer variant wrapper during wire coding."""
        var inner_depth = depth
        if expected == "v":
            inner_depth = enter_depth(depth)
        if inner_depth > MAX_DEPTH:
            raise protocol_error("D-Bus value exceeds maximum nesting depth")
        var actual = String()
        self.write_value_signature_checked(actual, inner_depth)
        if expected != "v" and actual != expected:
            raise protocol_error(
                "D-Bus value signature mismatch: expected \"" + expected + "\", got \"" + actual + "\""
            )

    # ---- variant unwrapping and accessors ----

    def unwrap_variants(self) -> Value:
        var cur = self.copy()
        while cur.kind == ValueKind.Variant:
            var nxt = cur.items[0].copy()
            cur = nxt^
        return cur^

    def as_bool(self) -> Optional[Bool]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.Bool:
            return v.u != 0
        return None

    def as_u8(self) -> Optional[UInt8]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.U8:
            return UInt8(v.u)
        return None

    def as_i16(self) -> Optional[Int16]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.I16:
            return Int16(v.i)
        return None

    def as_u16(self) -> Optional[UInt16]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.U16:
            return UInt16(v.u)
        return None

    def as_i32(self) -> Optional[Int32]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.I32:
            return Int32(v.i)
        return None

    def as_u32(self) -> Optional[UInt32]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.U32:
            return UInt32(v.u)
        return None

    def as_i64(self) -> Optional[Int64]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.I64:
            return v.i
        return None

    def as_u64(self) -> Optional[UInt64]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.U64:
            return v.u
        return None

    def as_f64(self) -> Optional[Float64]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.F64:
            return v.f
        return None

    def as_str(self) -> Optional[String]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.Str:
            return v.s.copy()
        return None

    def as_object_path(self) -> Optional[String]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.ObjectPath:
            return v.s.copy()
        return None

    def as_bytes(self) -> Optional[List[UInt8]]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.Bytes:
            return v.bytes.copy()
        return None

    def as_struct(self) -> Optional[List[Value]]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.Struct:
            return v.items.copy()
        return None

    def as_array(self) -> Optional[List[Value]]:
        var v = self.unwrap_variants()
        if v.kind == ValueKind.Array:
            return v.items.copy()
        return None


def as_string_array(value: Value) raises -> List[String]:
    """Rust `TryFrom<Value> for Vec<String>`: an `as` array of strings."""
    var v = value.unwrap_variants()
    if v.kind != ValueKind.Array or v.sig_a != "s":
        raise protocol_error("expected D-Bus as value, got " + v.kind_name())
    var out = List[String]()
    for item in v.items:
        var s = item.as_str()
        if not s:
            raise protocol_error("expected D-Bus s value")
        out.append(s.value())
    return out^

