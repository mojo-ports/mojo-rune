# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/cursor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed read access to a parsed `Tape`.

Deviation: upstream `Node<'a>` is a (tape, input, index) cursor. Here a node is an `Int`
tape index and each accessor takes the tape as its first argument, e.g.
`node_kind(tape, idx)`. Accessors that return `Option<T>` return `Optional[T]`.
Iterators are materialised: `node_array_items` and `node_object_entries` return lists.
"""

from std.memory import bitcast
from std.os import abort

from rune_json.tape import (
    Kind,
    TAG_F64,
    TAG_FALSE,
    TAG_I64,
    TAG_NULL,
    TAG_OPEN_ARRAY,
    TAG_OPEN_OBJECT,
    TAG_STR_BORROWED_INLINE,
    TAG_STR_BORROWED_WIDE,
    TAG_STR_ESCAPED_INLINE,
    TAG_STR_ESCAPED_WIDE,
    TAG_TRUE,
    TAG_U64,
    Tape,
    bitcast_u64_to_f64,
)
from rune_json.value import Value


struct ObjectEntry(Copyable, Defaultable):
    """One member of an object node: its decoded key and the tape index of its value."""

    var key: String
    var idx: Int

    def __init__(out self):
        self.key = String()
        self.idx = 0


def bitcast_i64(value: UInt64) -> Int64:
    return bitcast[DType.int64](value)


def node_kind(tape: Tape, idx: Int) -> Kind:
    var t = tape.tag(idx)
    if t == TAG_NULL:
        return Kind.Null
    if t == TAG_FALSE or t == TAG_TRUE:
        return Kind.Bool
    if t == TAG_I64:
        return Kind.Int
    if t == TAG_U64:
        return Kind.Uint
    if t == TAG_F64:
        return Kind.Float
    if node_is_str(tape, idx):
        return Kind.String
    if t == TAG_OPEN_ARRAY:
        return Kind.Array
    if t == TAG_OPEN_OBJECT:
        return Kind.Object
    abort("invalid node tape tag")


def node_is_null(tape: Tape, idx: Int) -> Bool:
    return tape.tag(idx) == TAG_NULL


def node_is_bool(tape: Tape, idx: Int) -> Bool:
    var t = tape.tag(idx)
    return t == TAG_FALSE or t == TAG_TRUE


def node_is_number(tape: Tape, idx: Int) -> Bool:
    var t = tape.tag(idx)
    return t == TAG_I64 or t == TAG_U64 or t == TAG_F64


def node_is_str(tape: Tape, idx: Int) -> Bool:
    var t = tape.tag(idx)
    return t == TAG_STR_BORROWED_INLINE or t == TAG_STR_BORROWED_WIDE or t == TAG_STR_ESCAPED_INLINE or t == TAG_STR_ESCAPED_WIDE


def node_is_borrowed_str(tape: Tape, idx: Int) -> Bool:
    var t = tape.tag(idx)
    return t == TAG_STR_BORROWED_INLINE or t == TAG_STR_BORROWED_WIDE


def node_is_array(tape: Tape, idx: Int) -> Bool:
    return tape.tag(idx) == TAG_OPEN_ARRAY


def node_is_object(tape: Tape, idx: Int) -> Bool:
    return tape.tag(idx) == TAG_OPEN_OBJECT


def node_as_bool(tape: Tape, idx: Int) -> Optional[Bool]:
    var t = tape.tag(idx)
    if t == TAG_FALSE:
        return Optional[Bool](False)
    if t == TAG_TRUE:
        return Optional[Bool](True)
    return None


def node_as_i64(tape: Tape, idx: Int) -> Optional[Int64]:
    var t = tape.tag(idx)
    if t == TAG_I64:
        return Optional[Int64](bitcast_i64(tape.words[idx + 1]))
    if t == TAG_U64:
        var v = tape.words[idx + 1]
        if v <= UInt64(9223372036854775807):
            return Optional[Int64](Int64(v))
    return None


def node_as_u64(tape: Tape, idx: Int) -> Optional[UInt64]:
    var t = tape.tag(idx)
    if t == TAG_U64:
        return Optional[UInt64](tape.words[idx + 1])
    if t == TAG_I64:
        var v = bitcast_i64(tape.words[idx + 1])
        if v >= 0:
            return Optional[UInt64](UInt64(v))
    return None


def node_as_f64(tape: Tape, idx: Int) -> Optional[Float64]:
    var t = tape.tag(idx)
    if t == TAG_I64:
        return Optional[Float64](Float64(bitcast_i64(tape.words[idx + 1])))
    if t == TAG_U64:
        return Optional[Float64](Float64(tape.words[idx + 1]))
    if t == TAG_F64:
        return Optional[Float64](bitcast_u64_to_f64(tape.words[idx + 1]))
    return None


def node_as_str(tape: Tape, idx: Int) -> Optional[String]:
    if node_is_str(tape, idx):
        return Optional[String](tape.str_at(idx))
    return None


def node_len(tape: Tape, idx: Int) -> Int:
    var t = tape.tag(idx)
    if t == TAG_OPEN_ARRAY or t == TAG_OPEN_OBJECT:
        return tape.container_count(idx)
    return 0


def node_get(tape: Tape, idx: Int, key: String) -> Optional[Int]:
    """Member value index for `key`: the last match, or the first when the tape was parsed
    with duplicate-key rejection (upstream `unique_keys`)."""
    if not node_is_object(tape, idx):
        return None
    var found = Optional[Int](None)
    var cursor = idx + 2
    var remaining = tape.container_count(idx)
    while remaining > 0:
        var key_idx = cursor
        var val_idx = tape.next_index(key_idx)
        cursor = tape.next_index(val_idx)
        remaining -= 1
        if tape.str_at(key_idx) == key:
            if tape.unique_keys:
                return Optional[Int](val_idx)
            found = Optional[Int](val_idx)
    return found


def node_index(tape: Tape, idx: Int, i: Int) -> Optional[Int]:
    if not node_is_array(tape, idx):
        return None
    var items = node_array_items(tape, idx)
    if i < 0 or i >= len(items):
        return None
    return Optional[Int](items[i])


def node_array_items(tape: Tape, idx: Int) -> List[Int]:
    var out = List[Int]()
    if not node_is_array(tape, idx):
        return out^
    var cursor = idx + 2
    for _ in range(tape.container_count(idx)):
        out.append(cursor)
        cursor = tape.next_index(cursor)
    return out^


def node_object_entries(tape: Tape, idx: Int) -> List[ObjectEntry]:
    var out = List[ObjectEntry]()
    if not node_is_object(tape, idx):
        return out^
    var cursor = idx + 2
    for _ in range(tape.container_count(idx)):
        var e = ObjectEntry()
        e.key = tape.str_at(cursor)
        e.idx = tape.next_index(cursor)
        cursor = tape.next_index(e.idx)
        out.append(e^)
    return out^


def node_to_value(tape: Tape, root: Int) -> Value:
    """Materialises the subtree at `root` as an owned Value (recursive; depth is bounded by
    ParseOptions.max_depth)."""
    var kind = node_kind(tape, root)
    if kind == Kind.Null:
        return Value.null()
    if kind == Kind.Bool:
        return Value.boolean(node_as_bool(tape, root).value())
    if kind == Kind.Int:
        return Value.int(node_as_i64(tape, root).value())
    if kind == Kind.Uint:
        return Value.uint(node_as_u64(tape, root).value())
    if kind == Kind.Float:
        return Value.float(node_as_f64(tape, root).value())
    if kind == Kind.String:
        return Value.string(tape.str_at(root))
    if kind == Kind.Array:
        var items = List[Value]()
        for child in node_array_items(tape, root):
            items.append(node_to_value(tape, child))
        return Value.array(items^)
    var keys = List[String]()
    var vals = List[Value]()
    for e in node_object_entries(tape, root):
        keys.append(e.key)
        vals.append(node_to_value(tape, e.idx))
    return Value.object(keys^, vals^)
