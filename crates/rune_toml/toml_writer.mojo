# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/writer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TOML v1.0 formatter for documents and inline values.

Recursive (depth bounded by the parser limit) instead of the explicit-stack iterative form;
SWAR scanners are plain byte loops. Float text reproduces Rust's `{}` (no exponent)."""

from std.math import isnan, isinf
from std.memory import bitcast
from rune_toml.toml_datetime import pad_int
from rune_toml.toml_error import TomlError, TomlErrorKind
from rune_toml.toml_lex import is_bare_key_byte
from rune_toml.toml_value import Value, ValueKind


def is_bare_key(key: String) -> Bool:
    var b = key.as_bytes()
    if len(b) == 0:
        return False
    for c in b:
        if not is_bare_key_byte(c):
            return False
    return True


def write_string(mut out: String, s: String):
    comptime HEX = "0123456789ABCDEF"
    out += "\""
    for c in s.as_bytes():
        if c == 8:
            out += "\\b"
        elif c == 9:
            out += "\\t"
        elif c == 10:
            out += "\\n"
        elif c == 12:
            out += "\\f"
        elif c == 13:
            out += "\\r"
        elif c == 34:
            out += "\\\""
        elif c == 92:
            out += "\\\\"
        elif c < 0x20 or c == 0x7F:
            var h = HEX.as_bytes()
            out += "\\u00"
            out += String(unsafe_from_utf8=[h[Int(c >> 4)], h[Int(c & 15)]])
        else:
            out += String(unsafe_from_utf8=[c])
    out += "\""


def write_key(mut out: String, key: String):
    if is_bare_key(key):
        out += key
    else:
        write_string(out, key)


def write_dotted_key(mut out: String, keys: List[String]):
    for i in range(len(keys)):
        if i > 0:
            out += "."
        write_key(out, keys[i])


def rust_f64_display(v: Float64) -> String:
    """Rust `{}` for a finite nonzero f64: shortest round-trip digits, positional notation."""
    var r = String(v)
    var neg = False
    var rb = List[UInt8](r.as_bytes())
    var pos = 0
    if rb[0] == 45:
        neg = True
        pos = 1
    var digits = List[UInt8]()
    var point = -1  # digits before the decimal point
    var exp = 0
    var i = pos
    while i < len(rb):
        var c = rb[i]
        if c == 46:
            point = len(digits)
        elif c == 101 or c == 69:
            var j = i + 1
            var eneg = False
            if j < len(rb) and (rb[j] == 43 or rb[j] == 45):
                eneg = rb[j] == 45
                j += 1
            while j < len(rb):
                exp = exp * 10 + Int(rb[j] - 48)
                j += 1
            if eneg:
                exp = -exp
            break
        else:
            digits.append(c)
        i += 1
    if point < 0:
        point = len(digits)
    point += exp
    # strip leading zeros
    var lead = 0
    while lead < len(digits) - 1 and digits[lead] == 48:
        lead += 1
        point -= 1
    var ds = List[UInt8](Span(digits)[lead:])
    while len(ds) > 1 and ds[len(ds) - 1] == 48:
        _ = ds.pop()
    var out = List[UInt8]()
    if neg:
        out.append(45)
    if point <= 0:
        out.append(48)
        out.append(46)
        for _ in range(-point):
            out.append(48)
        for d in ds:
            out.append(d)
    elif point >= len(ds):
        for d in ds:
            out.append(d)
        for _ in range(point - len(ds)):
            out.append(48)
    else:
        for k in range(point):
            out.append(ds[k])
        out.append(46)
        for k in range(point, len(ds)):
            out.append(ds[k])
    return String(unsafe_from_utf8=out)


def write_float(mut out: String, v: Float64):
    if isnan(v):
        var neg = (bitcast[DType.uint64](v) >> 63) != 0
        out += "-nan" if neg else "nan"
        return
    if isinf(v):
        out += "-inf" if v < 0 else "inf"
        return
    if v == 0.0:
        var neg = (bitcast[DType.uint64](v) >> 63) != 0
        out += "-0.0" if neg else "0.0"
        return
    var s = rust_f64_display(v)
    var has = False
    for c in s.as_bytes():
        if c == 46 or c == 101 or c == 69:
            has = True
    out += s
    if not has:
        out += ".0"


def write_inline_value(mut out: String, v: Value):
    if v.kind == ValueKind.String:
        write_string(out, v.s)
    elif v.kind == ValueKind.Integer:
        out += String(v.i)
    elif v.kind == ValueKind.Float:
        write_float(out, v.f)
    elif v.kind == ValueKind.Bool:
        out += "true" if v.b else "false"
    elif v.kind == ValueKind.Datetime:
        out += String(v.dt)
    elif v.kind == ValueKind.Array:
        if len(v.items) == 0:
            out += "[]"
            return
        out += "["
        for i in range(len(v.items)):
            if i > 0:
                out += ", "
            write_inline_value(out, v.items[i])
        out += "]"
    else:
        if len(v.items) == 0:
            out += "{}"
            return
        out += "{ "
        for i in range(len(v.items)):
            if i > 0:
                out += ", "
            write_key(out, v.keys[i])
            out += " = "
            write_inline_value(out, v.items[i])
        out += " }"


def format_value(value: Value) -> String:
    """Formats any Value in inline TOML syntax."""
    var out = String()
    write_inline_value(out, value)
    return out^


def is_array_of_tables(v: Value) -> Bool:
    if v.kind != ValueKind.Array or len(v.items) == 0:
        return False
    for it in v.items:
        if it.kind != ValueKind.Table:
            return False
    return True


def is_section_value(v: Value) -> Bool:
    return v.kind == ValueKind.Table or is_array_of_tables(v)


def validate_value(root: Value) raises TomlError:
    """No duplicate table keys and no invalid Datetime values anywhere."""
    if root.kind == ValueKind.Datetime and not root.dt.is_valid():
        raise TomlError.synthetic(TomlErrorKind.InvalidDatetime)
    if root.kind == ValueKind.Array:
        for it in root.items:
            validate_value(it)
    elif root.kind == ValueKind.Table:
        for i in range(len(root.keys)):
            for j in range(i):
                if root.keys[j] == root.keys[i]:
                    raise TomlError.synthetic(TomlErrorKind.DuplicateKey)
        for it in root.items:
            validate_value(it)


def write_section(
    mut out: String,
    mut path: List[String],
    keys: List[String],
    items: List[Value],
    header: Int,  # 0 none, 1 table, 2 array element
    eol: String,
    mut wrote_any: Bool,
):
    var first_section = 0
    var li = len(items) - 1
    while li >= 0:
        if not is_section_value(items[li]):
            first_section = li + 1
            break
        li -= 1
    var print_header = False
    if header == 1:
        print_header = len(items) == 0 or first_section > 0
    elif header == 2:
        print_header = True
    if print_header:
        if wrote_any:
            out += eol
        if header == 1:
            out += "["
            write_dotted_key(out, path)
            out += "]"
            out += eol
        elif header == 2:
            out += "[["
            write_dotted_key(out, path)
            out += "]]"
            out += eol
        wrote_any = True
    for i in range(first_section):
        write_key(out, keys[i])
        out += " = "
        write_inline_value(out, items[i])
        out += eol
        wrote_any = True
    for i in range(first_section, len(items)):
        ref v = items[i]
        if v.kind == ValueKind.Table:
            path.append(keys[i])
            write_section(out, path, v.keys, v.items, 1, eol, wrote_any)
            _ = path.pop()
        elif v.kind == ValueKind.Array:
            for it in v.items:
                if it.kind == ValueKind.Table:
                    path.append(keys[i])
                    write_section(out, path, it.keys, it.items, 2, eol, wrote_any)
                    _ = path.pop()


def format_table_section(prefix: List[String], entries: Value, eol: String) -> String:
    var out = String()
    var wrote_any = False
    var path = prefix.copy()
    write_section(out, path, entries.keys, entries.items, 1 if len(prefix) > 0 else 0, eol, wrote_any)
    return out^


def format_kv_line(keys: List[String], value: Value, eol: String) -> String:
    var out = String()
    write_dotted_key(out, keys)
    out += " = "
    write_inline_value(out, value)
    out += eol
    return out^


def try_to_string(value: Value) raises TomlError -> String:
    """Rejects non-table roots, duplicate keys and invalid datetimes."""
    if value.kind != ValueKind.Table:
        raise TomlError.synthetic(TomlErrorKind.InvalidRootValue)
    validate_value(value)
    var out = String()
    var wrote_any = False
    var path = List[String]()
    write_section(out, path, value.keys, value.items, 0, "\n", wrote_any)
    return out^


def to_string(value: Value) raises TomlError -> String:
    return try_to_string(value)
