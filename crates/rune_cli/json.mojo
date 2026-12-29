# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/json.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Internal JSON helpers shared across `rune-cli`, built on the `rune_json` port.

Keeps deterministic lexicographic object-key ordering (last key wins on duplicates) and maps
non-finite floats to `null`.

Deviations from Rust:
- Object helpers take parallel `keys` / `items` lists (the layout of `rune_json.Value`) instead of
  `Vec<(String, Value)>`.
- `parse_doc_slice` returns the flat `Tape` (the tape is the document in `rune_json`); `parse_slice`
  returns an owned `Value` through `rune_json.parse_with`.
- Streaming writes (`IoJsonSink`, `write_line` into a `Write`) are not ported: `rune_json`'s writer
  only targets a `String` (no sink trait in Mojo 1.3), so `json_line` builds the whole text and the
  caller prints it. The bytes are the same.
- The `json!` macro and the `ToJson` trait are not ported: callers use `rune_json.json_object` /
  `json_array` and `Value.string`, `Value.int`, `Value.float`, `Value.boolean`, `Value.null`.
- `DisplayValue` is `rune_json.display_value`.
- `opt_values_eq` delegates to `rune_json.value_eq`.
"""

from rune_json.parser import ParseOptions, parse_with
from rune_json.cursor import node_to_value
from rune_json.tape import Tape
from rune_json.value import Value, value_eq
from rune_json.writer import to_string, to_string_pretty


def get_or_null(value: Value, key: String) -> Value:
    """Returns `value[key]`, or `Value.null()` when absent or `value` is not an object."""
    var found = value.get(key)
    if found:
        return found.value().copy()
    return Value.null()


def obj_get(keys: List[String], items: List[Value], key: String) -> Optional[Value]:
    """Looks up `key` (last matching entry wins)."""
    var i = len(keys) - 1
    while i >= 0:
        if keys[i] == key:
            return items[i].copy()
        i -= 1
    return None


def normalize_entries(mut keys: List[String], mut items: List[Value]):
    """Sorts entries by key (stable on equal keys), then keeps one entry per key with the value of
    the last duplicate. Insertion sort: object sizes here are small."""
    var n = len(keys)
    var order = List[Int]()
    for i in range(n):
        order.append(i)
    # Stable insertion sort of `order` by (key, original index).
    for i in range(1, n):
        var cur = order[i]
        var j = i - 1
        while j >= 0 and keys[order[j]] > keys[cur]:
            order[j + 1] = order[j]
            j -= 1
        order[j + 1] = cur
    var out_keys = List[String]()
    var out_items = List[Value]()
    for k in range(n):
        var idx = order[k]
        var m = len(out_keys)
        if m > 0 and out_keys[m - 1] == keys[idx]:
            out_items[m - 1] = items[idx].copy()
        else:
            out_keys.append(keys[idx])
            out_items.append(items[idx].copy())
    keys = out_keys^
    items = out_items^


def sorted_object(var keys: List[String], var items: List[Value]) -> Value:
    """Builds a key-sorted `Value` object (last entry wins on duplicate keys)."""
    normalize_entries(keys, items)
    return Value.object(keys^, items^)


def obj_set(mut keys: List[String], mut items: List[Value], key: String, var value: Value):
    """Replaces `key` in place or inserts it at its sorted index, normalizing first."""
    normalize_entries(keys, items)
    var lo = 0
    var hi = len(keys)
    while lo < hi:
        var mid = (lo + hi) // 2
        if keys[mid] < key:
            lo = mid + 1
        else:
            hi = mid
    if lo < len(keys) and keys[lo] == key:
        items[lo] = value^
    else:
        keys.insert(lo, key)
        items.insert(lo, value^)


def obj_remove(
    mut keys: List[String], mut items: List[Value], key: String
) -> Optional[Value]:
    """Removes every entry matching `key` and returns the last removed value, if any."""
    var removed: Optional[Value] = None
    var out_keys = List[String]()
    var out_items = List[Value]()
    for i in range(len(keys)):
        if keys[i] == key:
            removed = items[i].copy()
        else:
            out_keys.append(keys[i])
            out_items.append(items[i].copy())
    keys = out_keys^
    items = out_items^
    return removed^


def opt_values_eq(a: Optional[Value], b: Optional[Value]) -> Bool:
    """Two absent values are equal; present values compare with `rune_json.value_eq`."""
    if not a:
        return not b
    if not b:
        return False
    return value_eq(a.value(), b.value())


def to_compact_lossy(value: Value) -> String:
    """Compact JSON text, or `"null"` when serialization fails (non-finite floats)."""
    try:
        return to_string(value)
    except:
        return "null"


def json_line(value: Value, pretty: Bool) raises -> String:
    """Pretty or compact JSON followed by a newline."""
    if pretty:
        return to_string_pretty(value) + "\n"
    return to_string(value) + "\n"


def write_pretty_stdout(value: Value, err_prefix: String) raises:
    """Prints `value` as pretty JSON with a trailing newline, prefixing any failure."""
    try:
        print(json_line(value, True), end="")
    except e:
        raise Error(err_prefix + ": " + String(e))


def normalize_value(mut value: Value):
    """Recursively sorts every object's keys (last key wins on duplicates)."""
    if value.is_object():
        normalize_entries(value.keys, value.items)
        for i in range(len(value.items)):
            normalize_value(value.items[i])
    elif value.is_array():
        for i in range(len(value.items)):
            normalize_value(value.items[i])


def parse_doc_slice(bytes: List[UInt8]) raises -> Tape:
    """Parses a UTF-8 JSON byte buffer into a flat `Tape` (the zero-copy `Document`). Invalid UTF-8
    is rejected before parsing, as upstream's `std::str::from_utf8` does."""
    try:
        _ = String(from_utf8=Span(bytes))
    except e:
        raise Error(String(e))
    return parse_with(bytes, ParseOptions())


def parse_slice(bytes: List[UInt8]) raises -> Value:
    """Parses a JSON byte buffer into an owned, key-normalized `Value`."""
    var tape = parse_with(bytes, ParseOptions())
    var value = node_to_value(tape, 0)
    normalize_value(value)
    return value^
