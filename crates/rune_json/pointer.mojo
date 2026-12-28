# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/pointer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6901 JSON Pointer evaluation for `Value` and for tape nodes.

Deviation: `pointer_mut` (a `&mut Value` return) is not ported; use `Value.set` on the
parent instead. Results are copies / tape indices.
"""

from rune_json.cursor import node_get, node_index, node_is_array, node_is_object
from rune_json.tape import Tape
from rune_json.value import Value
from rune_json.tape import Kind


def decode_token(token: String) -> Optional[String]:
    """Unescapes ~1 to '/' and ~0 to '~'; None for any other '~' sequence."""
    var b = token.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i < len(b):
        if b[i] == 126:  # ~
            if i + 1 >= len(b):
                return None
            if b[i + 1] == 48:
                out.append(126)
            elif b[i + 1] == 49:
                out.append(47)
            else:
                return None
            i += 2
        else:
            out.append(b[i])
            i += 1
    return Optional[String](String(unsafe_from_utf8=out))


def parse_array_index(token: String) -> Optional[Int]:
    """RFC 6901 array index: digits only, no leading zero unless the token is "0"."""
    var b = token.as_bytes()
    if len(b) == 0 or (len(b) > 1 and b[0] == 48):
        return None
    var acc = 0
    for k in range(len(b)):
        if b[k] < 48 or b[k] > 57:
            return None
        var d = Int(b[k]) - 48
        if acc > (9223372036854775807 - d) // 10:
            return None
        acc = acc * 10 + d
    return Optional[Int](acc)


def split_pointer(rest: String) -> List[String]:
    """Splits on '/' keeping empty tokens (Rust str::split)."""
    var out = List[String]()
    var b = rest.as_bytes()
    var start = 0
    for k in range(len(b)):
        if b[k] == 47:
            out.append(String(unsafe_from_utf8=b[start:k]))
            start = k + 1
    out.append(String(unsafe_from_utf8=b[start:len(b)]))
    return out^


def value_pointer(v: Value, pointer: String) -> Optional[Value]:
    if pointer == "":
        return Optional[Value](v.copy())
    var pb = pointer.as_bytes()
    if len(pb) == 0 or pb[0] != 47:
        return None
    var tokens = split_pointer(String(unsafe_from_utf8=pb[1:len(pb)]))
    var current = v.copy()
    for raw in tokens:
        var token = decode_token(raw)
        if not token:
            return None
        var t = token.value()
        if current.kind() == Kind.Object:
            var next = current.get(t)
            if not next:
                return None
            current = next.value().copy()
        elif current.kind() == Kind.Array:
            var idx = parse_array_index(t)
            if not idx:
                return None
            var next = current.index(idx.value())
            if not next:
                return None
            current = next.value().copy()
        else:
            return None
    return Optional[Value](current.copy())


def node_pointer(tape: Tape, root: Int, pointer: String) -> Optional[Int]:
    """Pointer lookup on a tape node; the result is a tape index."""
    if pointer == "":
        return Optional[Int](root)
    var pb = pointer.as_bytes()
    if len(pb) == 0 or pb[0] != 47:
        return None
    var tokens = split_pointer(String(unsafe_from_utf8=pb[1:len(pb)]))
    var current = root
    for raw in tokens:
        var token = decode_token(raw)
        if not token:
            return None
        var t = token.value()
        if node_is_object(tape, current):
            var next = node_get(tape, current, t)
            if not next:
                return None
            current = next.value().copy()
        elif node_is_array(tape, current):
            var idx = parse_array_index(t)
            if not idx:
                return None
            var next = node_index(tape, current, idx.value())
            if not next:
                return None
            current = next.value().copy()
        else:
            return None
    return Optional[Int](current)
