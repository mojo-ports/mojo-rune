# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned, insertion-order-preserving TOML value type.

Rust's enum payloads become one struct: `kind` selects which field is live.
Table entries are the parallel lists `keys` / `items`; Array elements are `items`.
Accessors that return `&Value` in Rust return an Optional copy here (find()/items[i] give
direct access). Drop/Clone/PartialEq/Debug are recursive (default Mojo) instead of the
iterative stack versions; depth is bounded by ParseOptions.max_depth."""

from std.memory import bitcast
from rune_toml.toml_datetime import Datetime


enum ValueKind(Copyable, ImplicitlyCopyable, Equatable):
    case String
    case Integer
    case Float
    case Bool
    case Datetime
    case Array
    case Table


struct Value(Copyable, Defaultable):
    var kind: ValueKind
    var s: String
    var i: Int64
    var f: Float64
    var b: Bool
    var dt: Datetime
    var items: List[Value]
    var keys: List[String]

    def __init__(out self):
        """Default is an empty Table."""
        self.kind = ValueKind.Table
        self.s = String()
        self.i = 0
        self.f = 0.0
        self.b = False
        self.dt = Datetime(None, None, None)
        self.items = List[Value]()
        self.keys = List[String]()

    @staticmethod
    def string(var v: String) -> Value:
        var r = Value()
        r.kind = ValueKind.String
        r.s = v^
        return r^

    @staticmethod
    def integer(v: Int64) -> Value:
        var r = Value()
        r.kind = ValueKind.Integer
        r.i = v
        return r^

    @staticmethod
    def float(v: Float64) -> Value:
        var r = Value()
        r.kind = ValueKind.Float
        r.f = v
        return r^

    @staticmethod
    def boolean(v: Bool) -> Value:
        var r = Value()
        r.kind = ValueKind.Bool
        r.b = v
        return r^

    @staticmethod
    def datetime(v: Datetime) -> Value:
        var r = Value()
        r.kind = ValueKind.Datetime
        r.dt = v.copy()
        return r^

    @staticmethod
    def array(var items: List[Value]) -> Value:
        var r = Value()
        r.kind = ValueKind.Array
        r.items = items^
        return r^

    @staticmethod
    def table(var keys: List[String], var items: List[Value]) -> Value:
        var r = Value()
        r.kind = ValueKind.Table
        r.keys = keys^
        r.items = items^
        return r^

    def is_str(self) -> Bool:
        return self.kind == ValueKind.String

    def is_integer(self) -> Bool:
        return self.kind == ValueKind.Integer

    def is_float(self) -> Bool:
        return self.kind == ValueKind.Float

    def is_bool(self) -> Bool:
        return self.kind == ValueKind.Bool

    def is_datetime(self) -> Bool:
        return self.kind == ValueKind.Datetime

    def is_array(self) -> Bool:
        return self.kind == ValueKind.Array

    def is_table(self) -> Bool:
        return self.kind == ValueKind.Table

    def as_str(self) -> Optional[String]:
        if self.kind == ValueKind.String:
            return self.s
        return None

    def as_integer(self) -> Optional[Int64]:
        if self.kind == ValueKind.Integer:
            return self.i
        return None

    def as_float(self) -> Optional[Float64]:
        if self.kind == ValueKind.Float:
            return self.f
        return None

    def as_bool(self) -> Optional[Bool]:
        if self.kind == ValueKind.Bool:
            return self.b
        return None

    def as_datetime(self) -> Optional[Datetime]:
        if self.kind == ValueKind.Datetime:
            return self.dt.copy()
        return None

    def len(self) -> Int:
        if self.kind == ValueKind.Array or self.kind == ValueKind.Table:
            return len(self.items)
        return 0

    def is_empty(self) -> Bool:
        return self.len() == 0

    def find(self, key: String) -> Int:
        """Index of the last table entry named `key` (lookup scans in reverse), or -1."""
        if self.kind != ValueKind.Table:
            return -1
        var i = len(self.keys) - 1
        while i >= 0:
            if self.keys[i] == key:
                return i
            i -= 1
        return -1

    def get(self, key: String) -> Optional[Value]:
        var i = self.find(key)
        if i < 0:
            return None
        return self.items[i].copy()

    def contains_key(self, key: String) -> Bool:
        return self.find(key) >= 0

    def get_path(self, path: List[String]) -> Optional[Value]:
        var cur = self.copy()
        for k in path:
            var next = cur.get(k)
            if not next:
                return None
            cur = next.take()
        return cur^

    def index(self, i: Int) -> Optional[Value]:
        if self.kind != ValueKind.Array or i < 0 or i >= len(self.items):
            return None
        return self.items[i].copy()

    def insert(mut self, key: String, var value: Value) -> Optional[Value]:
        """Inserts or replaces `key` in a Table, returning the previous value if present.
        On a non-table, returns None and drops `value` (Rust: None)."""
        if self.kind != ValueKind.Table:
            return None
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                var prev = self.items[i].copy()
                self.items[i] = value^
                return prev^
        self.keys.append(key)
        self.items.append(value^)
        return None

    def remove(mut self, key: String) -> Optional[Value]:
        if self.kind != ValueKind.Table:
            return None
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                var prev = self.items[i].copy()
                _ = self.keys.pop(i)
                _ = self.items.pop(i)
                return prev^
        return None


def values_eq(a: Value, b: Value, exact_float_bits: Bool) -> Bool:
    if a.kind != b.kind:
        return False
    match a.kind:
        case ValueKind.String:
            return a.s == b.s
        case ValueKind.Integer:
            return a.i == b.i
        case ValueKind.Float:
            if exact_float_bits:
                return bitcast[DType.uint64](a.f) == bitcast[DType.uint64](b.f)
            return a.f == b.f
        case ValueKind.Bool:
            return a.b == b.b
        case ValueKind.Datetime:
            return a.dt == b.dt
        case ValueKind.Array:
            if len(a.items) != len(b.items):
                return False
            for i in range(len(a.items)):
                if not values_eq(a.items[i], b.items[i], exact_float_bits):
                    return False
            return True
        case ValueKind.Table:
            if len(a.items) != len(b.items):
                return False
            for i in range(len(a.items)):
                if a.keys[i] != b.keys[i]:
                    return False
                if not values_eq(a.items[i], b.items[i], exact_float_bits):
                    return False
            return True


def values_identical(a: Value, b: Value) -> Bool:
    """Bit-exact structural equality used by DocumentMut to skip no-op edits."""
    return values_eq(a, b, True)


def value_eq(a: Value, b: Value) -> Bool:
    """PartialEq: floats compare with == (NaN != NaN)."""
    return values_eq(a, b, False)
