# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/writer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact and pretty JSON serializer into a `String`.

Non-finite floats (NaN, +inf, -inf) are rejected with NonFiniteFloat, never written as null.
Deviations: the sink is always a `String` (no `Vec<u8>` sink); `JsonWriter` owns its output
and `finish()` returns it; `value` and `node` recurse (depth is bounded by ParseOptions);
the Rust `Display` impl is `display_value` (non-finite floats print as null there, as upstream).
`WriterState` is an enum here.
"""

from std.math import isfinite
from std.memory import bitcast
from std.os import abort

from rune_json.cursor import (
    node_array_items,
    node_as_bool,
    node_as_f64,
    node_as_i64,
    node_as_str,
    node_as_u64,
    node_kind,
    node_object_entries,
)
from rune_json.encode import ContainerStack, write_escaped_str, write_finite_f64, write_u64_digits
from rune_json.error import JsonError, JsonErrorKind
from rune_json.tape import Kind, Tape
from rune_json.value import Value


enum WriterState(Copyable, ImplicitlyCopyable, Equatable):
    case Root
    case ArrayFirst
    case ArrayNext
    case ObjectFirst
    case ObjectNext
    case ObjectValue
    case Done


def validate_indent(indent: String):
    for c in indent.as_bytes():
        if not (c == 32 or c == 9 or c == 13 or c == 10):
            abort("JSON indent must contain only RFC 8259 whitespace (' ', '\\t', '\\r', '\\n')")


struct JsonWriter(Movable):
    var out: String
    var indent: String
    var pretty: Bool
    var state: WriterState
    var stack: ContainerStack

    def __init__(out self, indent: String, pretty: Bool):
        validate_indent(indent)
        self.out = String()
        self.indent = indent
        self.pretty = pretty
        self.state = WriterState.Root
        self.stack = ContainerStack()

    @staticmethod
    def compact() -> JsonWriter:
        return JsonWriter("", False)

    @staticmethod
    def pretty_printer() -> JsonWriter:
        return JsonWriter("  ", True)

    def write_newline_indent(mut self):
        if self.pretty:
            self.out += "\n"
            for _ in range(self.stack.depth()):
                self.out += self.indent

    def before_value(mut self) raises JsonError:
        if self.state == WriterState.Root or self.state == WriterState.ObjectValue:
            return
        if self.state == WriterState.ArrayFirst:
            self.write_newline_indent()
            return
        if self.state == WriterState.ArrayNext:
            self.out += ","
            self.write_newline_indent()
            return
        raise JsonError.writer(JsonErrorKind.InvalidWriterState)

    def finish_value(mut self):
        var top = self.stack.top()
        if top < 0:
            self.state = WriterState.Done
        elif top == 0:
            self.state = WriterState.ArrayNext
        else:
            self.state = WriterState.ObjectNext

    def null(mut self) raises JsonError:
        self.before_value()
        self.out += "null"
        self.finish_value()

    def bool(mut self, value: Bool) raises JsonError:
        self.before_value()
        self.out += "true" if value else "false"
        self.finish_value()

    def i64(mut self, value: Int64) raises JsonError:
        self.before_value()
        if value < 0:
            self.out += "-"
        write_u64_digits(self.out, magnitude(value))
        self.finish_value()

    def u64(mut self, value: UInt64) raises JsonError:
        self.before_value()
        write_u64_digits(self.out, value)
        self.finish_value()

    def f64(mut self, value: Float64) raises JsonError:
        if not is_finite(value):
            raise JsonError.writer(JsonErrorKind.NonFiniteFloat)
        self.before_value()
        write_finite_f64(self.out, value)
        self.finish_value()

    def str(mut self, value: String) raises JsonError:
        self.before_value()
        write_escaped_str(self.out, value)
        self.finish_value()

    def begin_array(mut self) raises JsonError:
        self.before_value()
        self.out += "["
        self.stack.push(False)
        self.state = WriterState.ArrayFirst

    def end_array(mut self) raises JsonError:
        var nonempty: Bool
        if self.state == WriterState.ArrayFirst:
            nonempty = False
        elif self.state == WriterState.ArrayNext:
            nonempty = True
        else:
            raise JsonError.writer(JsonErrorKind.InvalidWriterState)
        _ = self.stack.pop()
        if nonempty:
            self.write_newline_indent()
        self.out += "]"
        self.finish_value()

    def begin_object(mut self) raises JsonError:
        self.before_value()
        self.out += "{"
        self.stack.push(True)
        self.state = WriterState.ObjectFirst

    def key(mut self, key: String) raises JsonError:
        if self.state == WriterState.ObjectFirst:
            pass
        elif self.state == WriterState.ObjectNext:
            self.out += ","
        else:
            raise JsonError.writer(JsonErrorKind.InvalidWriterState)
        self.write_newline_indent()
        write_escaped_str(self.out, key)
        if self.pretty:
            self.out += ": "
        else:
            self.out += ":"
        self.state = WriterState.ObjectValue

    def end_object(mut self) raises JsonError:
        var nonempty: Bool
        if self.state == WriterState.ObjectFirst:
            nonempty = False
        elif self.state == WriterState.ObjectNext:
            nonempty = True
        else:
            raise JsonError.writer(JsonErrorKind.InvalidWriterState)
        _ = self.stack.pop()
        if nonempty:
            self.write_newline_indent()
        self.out += "}"
        self.finish_value()

    def field_null(mut self, key: String) raises JsonError:
        self.key(key)
        self.null()

    def field_bool(mut self, key: String, value: Bool) raises JsonError:
        self.key(key)
        self.bool(value)

    def field_i64(mut self, key: String, value: Int64) raises JsonError:
        self.key(key)
        self.i64(value)

    def field_u64(mut self, key: String, value: UInt64) raises JsonError:
        self.key(key)
        self.u64(value)

    def field_f64(mut self, key: String, value: Float64) raises JsonError:
        if not (self.state == WriterState.ObjectFirst or self.state == WriterState.ObjectNext):
            raise JsonError.writer(JsonErrorKind.InvalidWriterState)
        if not is_finite(value):
            raise JsonError.writer(JsonErrorKind.NonFiniteFloat)
        self.key(key)
        self.f64(value)

    def field_str(mut self, key: String, value: String) raises JsonError:
        self.key(key)
        self.str(value)

    def value(mut self, root: Value) raises JsonError:
        """Writes a Value tree (recursive)."""
        var kind = root.kind()
        if kind == Kind.Null:
            self.null()
        elif kind == Kind.Bool:
            self.bool(root.b)
        elif kind == Kind.Int:
            self.i64(root.i)
        elif kind == Kind.Uint:
            self.u64(root.u)
        elif kind == Kind.Float:
            self.f64(root.f)
        elif kind == Kind.String:
            self.str(root.s)
        elif kind == Kind.Array:
            self.begin_array()
            for k in range(len(root.items)):
                self.value(root.items[k])
            self.end_array()
        else:
            self.begin_object()
            for k in range(len(root.items)):
                self.key(root.keys[k])
                self.value(root.items[k])
            self.end_object()

    def node(mut self, tape: Tape, root: Int) raises JsonError:
        """Writes the tape subtree at `root` (recursive)."""
        var kind = node_kind(tape, root)
        if kind == Kind.Null:
            self.null()
        elif kind == Kind.Bool:
            self.bool(node_as_bool(tape, root).value())
        elif kind == Kind.Int:
            self.i64(node_as_i64(tape, root).value())
        elif kind == Kind.Uint:
            self.u64(node_as_u64(tape, root).value())
        elif kind == Kind.Float:
            self.f64(node_as_f64(tape, root).value())
        elif kind == Kind.String:
            self.str(node_as_str(tape, root).value())
        elif kind == Kind.Array:
            self.begin_array()
            for child in node_array_items(tape, root):
                self.node(tape, child)
            self.end_array()
        else:
            self.begin_object()
            for e in node_object_entries(tape, root):
                self.key(e.key)
                self.node(tape, e.idx)
            self.end_object()

    def finish(self) raises JsonError -> String:
        if self.state != WriterState.Done:
            raise JsonError.writer(JsonErrorKind.InvalidWriterState)
        return self.out.copy()


def magnitude(value: Int64) -> UInt64:
    """|value| as UInt64 (exact for Int64.MIN)."""
    if value < 0:
        return UInt64(0) - UInt64(bitcast_i64_to_u64(value))
    return UInt64(value)


def bitcast_i64_to_u64(value: Int64) -> UInt64:
    return bitcast[DType.uint64](value)


def is_finite(value: Float64) -> Bool:
    return isfinite(value)


def to_string(value: Value) raises JsonError -> String:
    var w = JsonWriter.compact()
    w.value(value)
    return w.finish()


def to_string_pretty(value: Value) raises JsonError -> String:
    var w = JsonWriter.pretty_printer()
    w.value(value)
    return w.finish()


def node_to_string(tape: Tape, root: Int) raises JsonError -> String:
    var w = JsonWriter.compact()
    w.node(tape, root)
    return w.finish()


def node_to_string_pretty(tape: Tape, root: Int) raises JsonError -> String:
    var w = JsonWriter.pretty_printer()
    w.node(tape, root)
    return w.finish()


def display_value(value: Value) -> String:
    """Rust `Display` for Value: compact JSON; non-finite floats print as null."""
    var out = String()
    write_display(out, value)
    return out


def write_display(mut out: String, value: Value):
    var kind = value.kind()
    if kind == Kind.Null:
        out += "null"
    elif kind == Kind.Bool:
        out += "true" if value.b else "false"
    elif kind == Kind.Int:
        if value.i < 0:
            out += "-"
        write_u64_digits(out, magnitude(value.i))
    elif kind == Kind.Uint:
        write_u64_digits(out, value.u)
    elif kind == Kind.Float:
        if is_finite(value.f):
            write_finite_f64(out, value.f)
        else:
            out += "null"
    elif kind == Kind.String:
        write_escaped_str(out, value.s)
    elif kind == Kind.Array:
        out += "["
        for k in range(len(value.items)):
            if k > 0:
                out += ","
            write_display(out, value.items[k])
        out += "]"
    else:
        out += "{"
        for k in range(len(value.items)):
            if k > 0:
                out += ","
            write_escaped_str(out, value.keys[k])
            out += ":"
            write_display(out, value.items[k])
        out += "}"
