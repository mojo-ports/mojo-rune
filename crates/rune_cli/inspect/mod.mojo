# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Thin cross-platform CLI client for `--inspect-socket` v2 (`rune inspect <subcommand>`): builds the
JSON-RPC request for each subcommand, checks the reply and formats the result.

Deviations from Rust:
- `Result<_, CliError>` is `raises CliError`. `PathBuf` is `String`; relative output paths are joined
  with `$PWD` (Mojo 1.3 has no getcwd).
- `build_rpc_call` returns `Tuple[String, Value, Bool]` (method, params, compact).
- The request forwarder is not a closure: `execute_rpc_command` takes the already-built reply
  (`unwrap_rpc_reply`), and `run` is a marker because the transport `send_inspect_rpc` is deferred
  (144.10). `run` raises a clear error for every subcommand except `mcp`, which is also a marker.
- `--stdin` JSON payloads are a marker (a live stdin read): `load_json_source` raises for them.
- The `hello` pre-flight in `execute_rpc_command_checked` runs through the same reply unwrapping.
- Rust's `json!` is `Value.object` / `Value.array` built with `sorted_object`.
"""

from std.os import getenv

from rune_json.value import Value
from rune_json.writer import to_string, to_string_pretty
from rune_cli.args.mod import error_fmt, usage_fmt
from rune_cli.capture.mod import read_file_bounded
from rune_cli.inspect.args import (
    InspectActionTarget,
    InspectCommand,
    InspectJsonSource,
    InspectInputArgs,
)
from rune_cli.inspect.compat import format_rpc_error_with_compat
from rune_cli.json import get_or_null, parse_slice, sorted_object
from rune_cli.lib import CliError
from rune_cli.shared_types_144_8 import ClientVersionInfo


comptime MAX_JSON_PAYLOAD_BYTES: Int = 4 * 1024 * 1024


def inspect_socket(cmd: InspectCommand) -> String:
    """Rust `InspectCommand::socket`: target Unix socket path or Windows named pipe."""
    match cmd:
        case InspectCommand.Mcp(a):
            return a.socket
        case InspectCommand.Hello(a):
            return a.socket
        case InspectCommand.Windows(a):
            return a.socket
        case InspectCommand.Tree(a):
            return a.socket
        case InspectCommand.TreeDiff(a):
            return a.socket
        case InspectCommand.A11yAudit(a):
            return a.socket
        case InspectCommand.Action(a):
            return a.socket
        case InspectCommand.Input(a):
            return a.socket
        case InspectCommand.Snap(a):
            return a.socket
        case InspectCommand.CaptureSave(a):
            return a.socket
        case InspectCommand.Wait(a):
            return a.socket
        case InspectCommand.Clock(a):
            return a.socket
        case InspectCommand.Call(a):
            return a.socket


def _cwd() -> String:
    return getenv("PWD", "")


def _ascii_lower(s: String) -> String:
    var out = String()
    for ch in s.codepoint_slices():
        var c = String(ch)
        var b = c.as_bytes()[0] if c.byte_length() == 1 else UInt8(0)
        if b >= UInt8(65) and b <= UInt8(90):
            out += String(unsafe_from_utf8=Span([b + UInt8(32)]))
        else:
            out += c
    return out


def resolve_output_path(path: String, required_ext: String) raises CliError -> String:
    """Rust `resolve_output_path`: non-empty, no NUL, optional case-insensitive extension, absolute."""
    if path.byte_length() == 0 or "\0" in path:
        raise CliError.usage("output path must be non-empty without NUL bytes")
    if required_ext.byte_length() > 0:
        var lower = _ascii_lower(path)
        var suffix = "." + _ascii_lower(required_ext)
        if not lower.endswith(suffix):
            raise usage_fmt("output path must end with the ." + required_ext + " extension")
    if path.startswith("/"):
        return path
    return _cwd() + "/" + path


def _utf8_or_err(bytes: List[UInt8], what: String) raises CliError -> String:
    try:
        return String(from_utf8=Span(bytes))
    except:
        raise usage_fmt(what + " is not valid UTF-8")


def load_json_source(source: InspectJsonSource) raises CliError -> Value:
    """Rust `load_json_source` for inline and file payloads. `--stdin` is a marker (live stdin read)."""
    var raw: String
    match source:
        case InspectJsonSource.Inline(text):
            raw = text
        case InspectJsonSource.File(path):
            var bytes: List[UInt8]
            try:
                bytes = read_file_bounded(path, MAX_JSON_PAYLOAD_BYTES)
            except e:
                raise CliError.new(String(e))
            raw = _utf8_or_err(bytes, path)
        case InspectJsonSource.Stdin():
            # MARKER: reading the payload from stdin is not ported (see the module note).
            raise CliError.new("rune inspect: --stdin payloads are not supported by this port")
    var raw_bytes = List[UInt8]()
    for b in raw.as_bytes():
        raw_bytes.append(b)
    try:
        return parse_slice(raw_bytes)
    except e:
        raise usage_fmt("invalid JSON payload: " + String(e))


def build_input_params(opts: InspectInputArgs, var payload: Value) raises CliError -> Value:
    """Rust `build_input_params`: wraps a bare array or object into `events`, then adds window/awaitFrame/timeout."""
    var params: Value
    if payload.is_array():
        params = Value.object(["events"], [payload^])
    elif payload.is_object():
        if payload.get("events").__bool__() or payload.get("event").__bool__():
            params = payload^
        else:
            var events = List[Value]()
            events.append(payload^)
            params = Value.object(["events"], [Value.array(events^)])
    else:
        raise CliError.usage(
            "`rune inspect input` JSON payload must be an array of script events or a JSON object"
        )
    if opts.window:
        params.set("window", Value.string(opts.window.value()))
    if opts.await_frame:
        params.set("awaitFrame", Value.boolean(opts.await_frame.value()))
    if opts.timeout:
        params.set("timeout", Value.float(opts.timeout.value()))
    return params^


def _str_array(values: List[String]) -> Value:
    var items = List[Value]()
    for v in values:
        items.append(Value.string(v))
    return Value.array(items^)


def _push(mut keys: List[String], mut items: List[Value], key: String, var value: Value):
    keys.append(key)
    items.append(value^)


def build_rpc_call(cmd: InspectCommand) raises CliError -> Tuple[String, Value, Bool]:
    """Rust `build_rpc_call_with_reader`: the JSON-RPC method, sorted params and `--compact` flag."""
    match cmd:
        case InspectCommand.Mcp(_):
            raise CliError.new("`rune inspect mcp` runs the stdio MCP adapter, not a single RPC call")
        case InspectCommand.Hello(opts):
            return (String("hello"), Value.object(List[String](), List[Value]()), opts.compact)
        case InspectCommand.Windows(opts):
            return (String("windows"), Value.object(List[String](), List[Value]()), opts.compact)
        case InspectCommand.Tree(opts):
            var keys = List[String]()
            var items = List[Value]()
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            return (String("tree"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.TreeDiff(opts):
            var keys = List[String]()
            var items = List[Value]()
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            if opts.since_revision:
                _push(keys, items, "sinceRevision", Value.uint(opts.since_revision.value()))
            if len(opts.allow_keys) > 0:
                _push(keys, items, "allowKeys", _str_array(opts.allow_keys))
            return (String("tree.diff"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.A11yAudit(opts):
            var keys = List[String]()
            var items = List[Value]()
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            if opts.contrast:
                _push(keys, items, "contrast", Value.boolean(True))
            if opts.min_target_size:
                _push(keys, items, "minTargetSize", Value.float(Float64(opts.min_target_size.value())))
            if len(opts.disable) > 0:
                _push(keys, items, "disable", _str_array(opts.disable))
            if len(opts.allow_keys) > 0:
                _push(keys, items, "allowKeys", _str_array(opts.allow_keys))
            return (String("a11y.audit"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.Action(opts):
            var keys = List[String]()
            var items = List[Value]()
            _push(keys, items, "revision", Value.uint(opts.revision))
            _push(keys, items, "action", Value.string(opts.action))
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            match opts.target:
                case InspectActionTarget.NodeId(id):
                    _push(keys, items, "nodeId", Value.uint(UInt64(id)))
                case InspectActionTarget.Key(k):
                    _push(keys, items, "key", Value.string(k))
            if opts.custom_id:
                _push(keys, items, "customId", Value.string(opts.custom_id.value()))
            if opts.await_frame:
                _push(keys, items, "awaitFrame", Value.boolean(opts.await_frame.value()))
            if opts.timeout:
                _push(keys, items, "timeout", Value.float(opts.timeout.value()))
            return (String("action"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.Input(opts):
            var payload = load_json_source(opts.source)
            var params = build_input_params(opts, payload^)
            return (String("input"), params^, opts.compact)
        case InspectCommand.Snap(opts):
            var abs_out = resolve_output_path(opts.out, "")
            var keys = List[String]()
            var items = List[Value]()
            _push(keys, items, "path", Value.string(abs_out))
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            if opts.rect:
                var r = opts.rect.value()
                var lanes = List[Value]()
                for i in range(4):
                    lanes.append(Value.float(Float64(r[i])))
                _push(keys, items, "rect", Value.array(lanes^))
            return (String("snap"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.CaptureSave(opts):
            var abs_out = resolve_output_path(opts.out, "runecap")
            var keys = List[String]()
            var items = List[Value]()
            _push(keys, items, "path", Value.string(abs_out))
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            if opts.max_bytes:
                _push(keys, items, "maxBytes", Value.int(Int64(opts.max_bytes.value())))
            if opts.build_id:
                _push(keys, items, "buildId", Value.string(opts.build_id.value()))
            if len(opts.allow_keys) > 0:
                _push(keys, items, "allowKeys", _str_array(opts.allow_keys))
            return (String("capture.save"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.Wait(opts):
            var keys = List[String]()
            var items = List[Value]()
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            if opts.key:
                _push(keys, items, "key", Value.string(opts.key.value()))
            if opts.text:
                _push(keys, items, "text", Value.string(opts.text.value()))
            if opts.idle:
                _push(keys, items, "idle", Value.boolean(True))
            if opts.frame:
                _push(keys, items, "frame", Value.uint(opts.frame.value()))
            if opts.timeout:
                _push(keys, items, "timeout", Value.float(opts.timeout.value()))
            return (String("wait"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.Clock(opts):
            var keys = List[String]()
            var items = List[Value]()
            if opts.window:
                _push(keys, items, "window", Value.string(opts.window.value()))
            if opts.mode:
                _push(keys, items, "mode", Value.string(opts.mode.value()))
            if opts.advance:
                _push(keys, items, "advance", Value.float(opts.advance.value()))
            if opts.await_frame:
                _push(keys, items, "awaitFrame", Value.boolean(opts.await_frame.value()))
            if opts.timeout:
                _push(keys, items, "timeout", Value.float(opts.timeout.value()))
            return (String("clock"), sorted_object(keys^, items^), opts.compact)
        case InspectCommand.Call(opts):
            var params = Value.object(List[String](), List[Value]())
            if opts.params:
                var loaded = load_json_source(opts.params.value())
                if loaded.is_null():
                    pass
                elif loaded.is_object():
                    params = loaded^
                else:
                    raise CliError.usage("`rune inspect call` params must be a JSON object or null")
            return (opts.method, params^, opts.compact)


def format_rpc_error(method: String, err: Value) -> CliError:
    """Rust `format_rpc_error`: the JSON-RPC error object without compatibility hints."""
    var code = get_or_null(err, "code").as_i64()
    var code_text = String(code.value()) if code else "null"
    var message = String("unknown error")
    var msg = err.get("message")
    if msg:
        var text = msg.value().as_str()
        if text:
            message = text.value()
    var data = err.get("data")
    if data and not data.value().is_null():
        return CliError.new(method + " failed (" + code_text + "): " + message + " (" + _display(data.value()) + ")")
    return CliError.new(method + " failed (" + code_text + "): " + message)


def _display(v: Value) -> String:
    try:
        return to_string(v)
    except:
        return "?"


def unwrap_rpc_reply(
    method: String,
    resp: Value,
    hello: Optional[Value],
    client: ClientVersionInfo,
) raises CliError -> Value:
    """Rust `execute_rpc_command_checked`, reply part: the `result`, or the compat-enriched error."""
    var err = resp.get("error")
    if err:
        raise format_rpc_error_with_compat(method, err.value(), hello, client)
    var result = resp.get("result")
    if not result:
        raise CliError.new('invalid JSON-RPC reply: missing both "result" and "error"')
    return result.value().copy()


def rpc_envelope(method: String, var params: Value) -> Value:
    """The JSON-RPC 2.0 request envelope with `id` 1 that Rust builds for every non-`hello` call."""
    var keys = List[String]()
    keys.append("jsonrpc")
    keys.append("id")
    keys.append("method")
    keys.append("params")
    var items = List[Value]()
    items.append(Value.string("2.0"))
    items.append(Value.int(1))
    items.append(Value.string(method))
    items.append(params^)
    return Value.object(keys^, items^)


def format_json_output(value: Value, compact: Bool) raises CliError -> String:
    """Rust `format_json_output`: compact or pretty JSON text."""
    try:
        if compact:
            return to_string(value)
        return to_string_pretty(value)
    except e:
        raise CliError.new("failed to serialize JSON reply: " + String(e))


def run(cmd: InspectCommand) raises CliError:
    """Rust `run`. MARKER: the socket transport (`send_inspect_rpc`, 144.10) and `mcp` (inspect_mcp run) are
    not ported, so a live call is refused with a clear error after the request is built."""
    var built = build_rpc_call(cmd)
    var method = built[0]
    raise CliError.new(
        "rune inspect " + method + ": live transport is not ported in this build (send_inspect_rpc, part 144.10)"
    )
