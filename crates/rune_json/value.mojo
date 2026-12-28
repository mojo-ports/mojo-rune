# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned, insertion-order-preserving JSON value.

Rust's enum payloads become one struct: `vkind` selects the live fields (`b`, `i`, `u`,
`f`, `s`, `items`, `keys`). Object members are the parallel lists `keys` / `items`; array
elements are `items`. Deviations:
- accessors that return `&Value` return a copy as `Optional[Value]`; mutation goes through
  `set`, `remove` and `take` (no `&mut` returns); `IndexMut` becomes `set`.
- `Drop`, `Clone` and `PartialEq` are Mojo defaults or recursive functions here; depth is
  bounded by ParseOptions.max_depth (upstream made them iterative).
- `Debug` and `Display` are in writer.mojo (`display_value`), not on this type.
- `json!`-style construction is in macros.mojo.
- value_impls.rs is folded in: `Display` is writer.mojo `display_value`, `PartialEq` is `Value.__eq__`,
  and the `From` conversions are the `Value.null/boolean/int/uint/from_u64/float/string` constructors.
- lib.rs has no counterpart: the module names are the crate's public surface.
"""

from std.os import abort

from rune_json.tape import Kind


struct Value(Copyable, Defaultable):
    var vkind: Kind
    var b: Bool
    var i: Int64
    var u: UInt64
    var f: Float64
    var s: String
    var items: List[Value]
    var keys: List[String]

    def __init__(out self):
        self.vkind = Kind.Null
        self.b = False
        self.i = 0
        self.u = 0
        self.f = 0.0
        self.s = String()
        self.items = List[Value]()
        self.keys = List[String]()

    @staticmethod
    def null() -> Value:
        return Value()

    @staticmethod
    def boolean(v: Bool) -> Value:
        var out = Value()
        out.vkind = Kind.Bool
        out.b = v
        return out^

    @staticmethod
    def int(v: Int64) -> Value:
        var out = Value()
        out.vkind = Kind.Int
        out.i = v
        return out^

    @staticmethod
    def uint(v: UInt64) -> Value:
        """Raw Uint variant; use `from_u64` for the normalised constructor."""
        var out = Value()
        out.vkind = Kind.Uint
        out.u = v
        return out^

    @staticmethod
    def from_u64(v: UInt64) -> Value:
        """Rust `From<u64>`: Int when it fits in i64, else Uint."""
        if v <= UInt64(9223372036854775807):
            return Value.int(Int64(v))
        return Value.uint(v)

    @staticmethod
    def float(v: Float64) -> Value:
        var out = Value()
        out.vkind = Kind.Float
        out.f = v
        return out^

    @staticmethod
    def string(v: String) -> Value:
        var out = Value()
        out.vkind = Kind.String
        out.s = v
        return out^

    @staticmethod
    def array(var items: List[Value]) -> Value:
        var out = Value()
        out.vkind = Kind.Array
        out.items = items^
        return out^

    @staticmethod
    def object(var keys: List[String], var items: List[Value]) -> Value:
        """Object from parallel key and value lists (insertion order kept, duplicates allowed)."""
        var out = Value()
        out.vkind = Kind.Object
        out.keys = keys^
        out.items = items^
        return out^

    def kind(self) -> Kind:
        return self.vkind

    def is_null(self) -> Bool:
        return self.vkind == Kind.Null

    def is_bool(self) -> Bool:
        return self.vkind == Kind.Bool

    def is_number(self) -> Bool:
        return self.vkind == Kind.Int or self.vkind == Kind.Uint or self.vkind == Kind.Float

    def is_i64(self) -> Bool:
        var o = self.as_i64()
        return o.__bool__()

    def is_u64(self) -> Bool:
        var o = self.as_u64()
        return o.__bool__()

    def is_f64(self) -> Bool:
        return self.vkind == Kind.Float

    def is_str(self) -> Bool:
        return self.vkind == Kind.String

    def is_array(self) -> Bool:
        return self.vkind == Kind.Array

    def is_object(self) -> Bool:
        return self.vkind == Kind.Object

    def as_bool(self) -> Optional[Bool]:
        if self.vkind == Kind.Bool:
            return Optional[Bool](self.b)
        return None

    def as_i64(self) -> Optional[Int64]:
        if self.vkind == Kind.Int:
            return Optional[Int64](self.i)
        if self.vkind == Kind.Uint and self.u <= UInt64(9223372036854775807):
            return Optional[Int64](Int64(self.u))
        return None

    def as_u64(self) -> Optional[UInt64]:
        if self.vkind == Kind.Uint:
            return Optional[UInt64](self.u)
        if self.vkind == Kind.Int and self.i >= 0:
            return Optional[UInt64](UInt64(self.i))
        return None

    def as_f64(self) -> Optional[Float64]:
        if self.vkind == Kind.Int:
            return Optional[Float64](Float64(self.i))
        if self.vkind == Kind.Uint:
            return Optional[Float64](Float64(self.u))
        if self.vkind == Kind.Float:
            return Optional[Float64](self.f)
        return None

    def as_str(self) -> Optional[String]:
        if self.vkind == Kind.String:
            return Optional[String](self.s)
        return None

    def len(self) -> Int:
        """Elements of an Array or members of an Object; 0 for scalars."""
        if self.vkind == Kind.Array or self.vkind == Kind.Object:
            return len(self.items)
        return 0

    def is_empty(self) -> Bool:
        return self.len() == 0

    def get(self, key: String) -> Optional[Value]:
        """Member for `key` (last matching key wins)."""
        if self.vkind != Kind.Object:
            return None
        var k = len(self.keys) - 1
        while k >= 0:
            if self.keys[k] == key:
                return Optional[Value](self.items[k].copy())
            k -= 1
        return None

    def index(self, i: Int) -> Optional[Value]:
        if self.vkind != Kind.Array or i < 0 or i >= len(self.items):
            return None
        return Optional[Value](self.items[i].copy())

    def set(mut self, key: String, var value: Value):
        """IndexMut semantics: a Null value becomes an empty object; replaces the last matching
        member, or appends a new one. Panics for non-object, non-null values (as upstream)."""
        if self.vkind == Kind.Null:
            self.vkind = Kind.Object
        if self.vkind != Kind.Object:
            abort("cannot set key on non-object JSON value")
        var k = len(self.keys) - 1
        while k >= 0:
            if self.keys[k] == key:
                self.items[k] = value^
                return
            k -= 1
        self.keys.append(key)
        self.items.append(value^)

    def remove(mut self, key: String) -> Optional[Value]:
        """Removes every member named `key` (order of the rest kept); returns the last removed."""
        if self.vkind != Kind.Object:
            return None
        var out_keys = List[String]()
        var out_items = List[Value]()
        var removed = Optional[Value](None)
        for k in range(len(self.keys)):
            if self.keys[k] == key:
                removed = Optional[Value](self.items[k].copy())
            else:
                out_keys.append(self.keys[k])
                out_items.append(self.items[k].copy())
        self.keys = out_keys^
        self.items = out_items^
        return removed^

    def take(mut self) -> Value:
        """Returns the value and leaves Null behind."""
        var out = self.copy()
        self = Value()
        return out^

    def __eq__(self, other: Self) -> Bool:
        """Rust PartialEq: Int and Uint compare by value; Float never equals an integer;
        objects compare pairwise in order (keys and values)."""
        if self.vkind == Kind.Null:
            return other.vkind == Kind.Null
        if self.vkind == Kind.Bool:
            return other.vkind == Kind.Bool and self.b == other.b
        if self.vkind == Kind.Int:
            if other.vkind == Kind.Int:
                return self.i == other.i
            if other.vkind == Kind.Uint:
                return self.i >= 0 and UInt64(self.i) == other.u
            return False
        if self.vkind == Kind.Uint:
            if other.vkind == Kind.Uint:
                return self.u == other.u
            if other.vkind == Kind.Int:
                return other.i >= 0 and UInt64(other.i) == self.u
            return False
        if self.vkind == Kind.Float:
            return other.vkind == Kind.Float and self.f == other.f
        if self.vkind == Kind.String:
            return other.vkind == Kind.String and self.s == other.s
        if self.vkind == Kind.Array:
            if other.vkind != Kind.Array or len(self.items) != len(other.items):
                return False
            for k in range(len(self.items)):
                if not (self.items[k] == other.items[k]):
                    return False
            return True
        # Object
        if other.vkind != Kind.Object or len(self.keys) != len(other.keys):
            return False
        for k in range(len(self.keys)):
            if self.keys[k] != other.keys[k]:
                return False
            if not (self.items[k] == other.items[k]):
                return False
        return True


def value_eq(a: Value, b: Value) -> Bool:
    return a == b
