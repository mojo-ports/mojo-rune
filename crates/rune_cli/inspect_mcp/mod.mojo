# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect_mcp.rs and inspect_mcp/catalog.rs (deferred in 144.10, partial)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure part of the `rune inspect mcp` stdio JSON-RPC 2.0 adapter: path and pipe-name checks, RPC
timeouts, `input` event pacing, the MCP request handler and the MCP tool catalog.

Deviations from Rust:
- `forward: impl FnMut(&Value)` closures are not allowed in Mojo 1.3. `handle_mcp_request` and
  `forward_input_rpc` take a compile-time, non-capturing `forward[..](socket, request)` function
  parameter and the socket path as an argument instead of capturing it.
- `Duration` is `Float64` seconds. `Instant` is `perf_counter_ns`.
- `json!` objects are key-sorted (`sorted_object`), as serde_json's default map is.
- `normalize_windows_pipe_name` checks control characters on ASCII bytes only (C1 controls
  U+0080..U+009F are not rejected).
- `UNIX_SUN_PATH_MAX` is 103 on macOS and 107 elsewhere: Mojo 1.3 has no FreeBSD or OpenBSD target
  check, so those BSDs get 107 instead of 103.
- Deferred (needs `send_inspect_rpc`, which needs the unix socket connect FFI from inspect/unix_socket
  (144.13) and the TCP loopback path): `send_inspect_rpc`, `send_inspect_rpc_loopback_tcp`,
  `read_line_bounded`, `wait_named_pipe`, `write_json_line`, `run` (stdin loop). `run` also needs
  `ClientVersionInfo` checks, which are on disk.
- `CARGO_PKG_VERSION` is the rune-cli crate version `0.0.1`.
"""

from std.math import isfinite
from std.sys import CompilationTarget
from std.time import perf_counter_ns

from rune_json.macros import json_array
from rune_json.value import Value
from rune_json.writer import to_string_pretty
from rune_cli.json import get_or_null, sorted_object
from rune_cli.lib import CliError


comptime MAX_RPC_REPLY_BYTES: Int = 8 * 1024 * 1024
comptime MAX_MCP_LINE_BYTES: Int = 1024 * 1024
comptime MAX_WINDOWS_PIPE_UNITS: Int = 256
comptime MAX_SCRIPT_SECS: Float64 = 86400.0
comptime MAX_WAIT_TIMEOUT_S: Float64 = 300.0
comptime CRATE_VERSION: String = "0.0.1"
comptime UNIX_SUN_PATH_MAX: Int = 103 if CompilationTarget.is_macos() else 107


# ---- JSON builders (json! macro stand-ins) -------------------------------------------------

def _s(s: String) -> Value:
    return Value.string(s)


def _obj(var keys: List[String], var items: List[Value]) -> Value:
    return sorted_object(keys^, items^)


def _str_array(values: List[String]) -> Value:
    var items = List[Value]()
    for v in values:
        items.append(_s(v))
    return json_array(items^)


def _type(name: String) -> Value:
    return _obj(["type"], [_s(name)])


def _inspect_rpc(method: String, var params: Value) -> Value:
    """A `rune-inspect` JSON-RPC 2.0 request envelope (`id` 1) calling `method` with `params`."""
    return _obj(["jsonrpc", "id", "method", "params"], [_s("2.0"), Value.int(1), _s(method), params^])


def _mcp_result(var id: Value, var result: Value) -> Value:
    return _obj(["jsonrpc", "id", "result"], [_s("2.0"), id^, result^])


def _mcp_error(var id: Value, code: Int64, message: String) -> Value:
    var err = _obj(["code", "message"], [Value.int(code), _s(message)])
    return _obj(["jsonrpc", "id", "error"], [_s("2.0"), id^, err^])


def _quoted(s: String) -> String:
    return '"' + s + '"'


# ---- Socket path and pipe-name validation --------------------------------------------------

def validate_unix_socket_path_bytes(bytes: List[UInt8], max_len: Int) raises:
    """Rust `validate_unix_socket_path_bytes`: empty, NUL and `max_len` checks on a socket path."""
    if len(bytes) == 0:
        raise Error("Unix inspect socket path must not be empty")
    for b in bytes:
        if b == 0:
            raise Error("Unix inspect socket path must not contain NUL bytes")
    if len(bytes) > max_len:
        raise Error(
            "Unix inspect socket path is "
            + String(len(bytes))
            + " bytes, exceeding SUN_PATH_MAX limit of "
            + String(max_len)
            + " bytes (use a shorter path such as /tmp/rune.sock)"
        )


def _is_control_ascii(b: UInt8) -> Bool:
    return b < 0x20 or b == 0x7F


def _utf16_units(s: String) -> Int:
    var units = 0
    for cp in s.codepoints():
        if Int(cp.to_u32()) > 0xFFFF:
            units += 2
        else:
            units += 1
    return units


def _pipe_err(what: String, raw: String) -> Error:
    return Error(what + " (got " + _quoted(raw) + ")")


def normalize_windows_pipe_name(raw: String) raises -> String:
    """Rust `normalize_windows_pipe_name`: validate and canonicalize `\\\\.\\pipe\\<name>`."""
    if raw.byte_length() == 0:
        raise Error("Windows named pipe path must not be empty")
    for b in raw.as_bytes():
        if b == 0:
            raise Error("Windows named pipe path must not contain NUL bytes")
        if _is_control_ascii(b):
            raise Error("Windows named pipe path must not contain control characters")
    var normalized = raw.replace("/", "\\")
    var prefix = "\\\\.\\pipe\\"
    var nb = normalized.as_bytes()
    var has_prefix = len(nb) >= 9
    if has_prefix:
        for i in range(9):
            var a = nb[i]
            var p = prefix.as_bytes()[i]
            if a >= 0x41 and a <= 0x5A:
                a += 0x20
            if p >= 0x41 and p <= 0x5A:
                p += 0x20
            if a != p:
                has_prefix = False
                break
    if not has_prefix:
        raise _pipe_err(
            "Windows inspect transport requires a local named pipe path starting with \\\\.\\pipe\\",
            raw,
        )
    var rest = String(normalized[byte=9:])
    var rb = rest.as_bytes()
    if len(rb) == 0 or rb[0] == 0x5C or rb[len(rb) - 1] == 0x5C:
        raise _pipe_err(
            "Windows pipe name after \\\\.\\pipe\\ must be non-empty without leading/trailing backslashes",
            raw,
        )
    for seg in rest.split("\\"):
        var sv = String(seg)
        if sv.byte_length() == 0 or sv == "." or sv == "..":
            raise _pipe_err("Windows pipe path contains invalid relative or empty segment", raw)
    var canonical = prefix + rest
    var units = _utf16_units(canonical)
    if units > MAX_WINDOWS_PIPE_UNITS:
        raise Error(
            "Windows pipe path is "
            + String(units)
            + " UTF-16 units, exceeding limit of "
            + String(MAX_WINDOWS_PIPE_UNITS)
        )
    return canonical^


# ---- RPC timeouts and `input` pacing -------------------------------------------------------

def rpc_read_timeout(request: Value) -> Float64:
    """Rust `rpc_read_timeout`: socket read timeout in seconds for one JSON-RPC request."""
    comptime MIN_TIMEOUT_SECS: Float64 = 30.0
    comptime MARGIN_SECS: Float64 = 5.0
    comptime MAX_TIMEOUT_SECS: Float64 = MAX_WAIT_TIMEOUT_S + 10.0
    var requested: Float64 = 0.0
    var params = request.get("params")
    if params:
        var t = params.value().get("timeout")
        if t:
            var f = t.value().as_f64()
            if f and isfinite(f.value()) and f.value() >= 0.0:
                requested = f.value()
    var secs = requested + MARGIN_SECS
    if secs < MIN_TIMEOUT_SECS:
        secs = MIN_TIMEOUT_SECS
    if secs > MAX_TIMEOUT_SECS:
        secs = MAX_TIMEOUT_SECS
    return secs


def _opt_f64(v: Optional[Value]) -> Optional[Float64]:
    if v:
        return v.value().as_f64()
    return None


def split_paced_input_buckets(params: Value) -> List[List[Value]]:
    """Rust `split_paced_input_buckets`. Returns the ordered timestamp buckets, or an empty list
    when the request should be forwarded as one atomic `input` call."""
    var empty = List[List[Value]]()
    var aw = params.get("awaitFrame")
    if aw:
        var a = aw.value().copy()
        if not a.is_null():
            if not (a.is_bool() and a.as_bool().value()):
                return empty^
    var tm = params.get("timeout")
    if tm:
        var tv = tm.value().copy()
        if not tv.is_null():
            var f = tv.as_f64()
            if not (f and isfinite(f.value()) and f.value() >= 0.0 and f.value() <= MAX_WAIT_TIMEOUT_S):
                return empty^
    var evs = params.get("events")
    if not evs:
        return empty^
    var events = evs.value().copy()
    if not events.is_array():
        return empty^
    var n = events.len()
    if n < 2:
        return empty^

    var ts = List[Float64]()
    var evals = List[Value]()
    for idx in range(n):
        var ev = events.index(idx).value().copy()
        if not ev.is_object():
            return empty^
        var t: Float64 = 0.0
        var tv = ev.get("t")
        if tv:
            var tval = tv.value().copy()
            if not tval.is_null():
                var f = tval.as_f64()
                if not f:
                    return empty^
                var x = f.value()
                if not (isfinite(x) and x >= 0.0 and x <= MAX_SCRIPT_SECS):
                    return empty^
                t = x
                if t == 0.0:
                    t = 0.0
        ts.append(t)
        evals.append(ev^)

    var all_same = True
    for i in range(1, n):
        if ts[i] != ts[0]:
            all_same = False
            break
    if all_same:
        return empty^

    # Stable insertion sort by (t, original index); the index is unique, so the order is total.
    var order = List[Int]()
    for i in range(n):
        var j = len(order)
        order.append(i)
        while j > 0:
            var prev = order[j - 1]
            if ts[prev] > ts[i]:
                order[j] = prev
                j -= 1
            else:
                break
        order[j] = i

    var buckets = List[List[Value]]()
    var last_t: Float64 = -1.0
    for k in range(n):
        var idx = order[k]
        if k == 0 or ts[idx] != last_t:
            buckets.append(List[Value]())
            last_t = ts[idx]
        buckets[len(buckets) - 1].append(evals[idx].copy())
    if len(buckets) < 2:
        return empty^
    return buckets^


def forward_input_rpc[
    forward: def(String, Value) thin raises CliError -> Value,
](params: Value, socket: String) raises CliError -> Value:
    """Rust `forward_input_rpc`: forwards an `input` call, pacing multi-step `events` across frames
    when they carry distinct `t` timestamps and `awaitFrame` is not false."""
    var buckets = split_paced_input_buckets(params)
    if len(buckets) == 0:
        return forward(socket, _inspect_rpc("input", params.copy()))

    var window = params.get("window")
    var total_timeout = _opt_f64(params.get("timeout"))
    var started = perf_counter_ns()
    var step_count = len(buckets)
    var total_dispatched: UInt64 = 0
    var last_resp = Value.null()
    var has_last = False

    for bi in range(step_count):
        var keys = List[String]()
        var items = List[Value]()
        keys.append("events")
        items.append(json_array(buckets[bi].copy()))
        keys.append("awaitFrame")
        items.append(Value.boolean(True))
        if window:
            keys.append("window")
            items.append(window.value().copy())
        if total_timeout:
            var elapsed = Float64(perf_counter_ns() - started) / 1_000_000_000.0
            var remaining = total_timeout.value() - elapsed
            if remaining < 0.0:
                remaining = 0.0
            keys.append("timeout")
            items.append(Value.float(remaining))
        var resp = forward(socket, _inspect_rpc("input", sorted_object(keys^, items^)))
        if resp.get("error"):
            return resp^
        var dispatched: UInt64 = 0
        var res = resp.get("result")
        if res:
            var d = res.value().get("dispatched")
            if d:
                var du = d.value().as_u64()
                if du:
                    dispatched = du.value()
        total_dispatched += dispatched
        last_resp = resp^
        has_last = True

    var final_resp: Value
    if has_last:
        final_resp = last_resp^
    else:
        final_resp = _obj(["jsonrpc", "id", "result"], [_s("2.0"), Value.int(1), _obj([], [])])
    var res_opt = final_resp.get("result")
    if res_opt:
        var res = res_opt.value().copy()
        if res.is_object():
            res.set("dispatched", Value.uint(total_dispatched))
            res.set("steps", Value.int(Int64(step_count)))
            final_resp.set("result", res^)
    return final_resp^


# ---- MCP request handling ------------------------------------------------------------------

@fieldwise_init
struct _Outcome(Copyable, Movable):
    """The text and error flag of one forwarded `tools/call`."""

    var text: String
    var is_err: Bool


def _forward_outcome[
    forward: def(String, Value) thin raises CliError -> Value,
](rpc_method: String, var args: Value, socket: String) -> _Outcome:
    """Rust `tools/call` body: forwards one call and renders its result or error as MCP text."""
    try:
        var resp: Value
        if rpc_method == "input":
            resp = forward_input_rpc[forward](args, socket)
        else:
            resp = forward(socket, _inspect_rpc(rpc_method, args^))
        var is_err = resp.get("error").__bool__()
        var body: Value
        if is_err:
            body = get_or_null(resp, "error")
        else:
            body = get_or_null(resp, "result")
        var text: String
        try:
            text = to_string_pretty(body)
        except _:
            text = "{}"
        return _Outcome(text, is_err)
    except e:
        return _Outcome(e.message, True)


def handle_mcp_request[
    forward: def(String, Value) thin raises CliError -> Value,
](req: Value, socket: String) -> Optional[Value]:
    """Rust `handle_mcp_request`: one parsed MCP JSON-RPC request. `forward` is used for
    `tools/call`. Returns None for notifications that need no reply."""
    if not req.is_object():
        return _mcp_error(Value.null(), -32600, "request must be a JSON object")
    var id_opt = req.get("id")
    var method = String("")
    var m = req.get("method")
    if m:
        var ms = m.value().as_str()
        if ms:
            method = ms.value()
    if method.startswith("notifications/") or not id_opt:
        return None
    var id_val = id_opt.value().copy()

    if method == "initialize":
        var caps = _obj(["tools"], [_obj([], [])])
        var info = _obj(["name", "version"], [_s("rune-inspect-mcp"), _s(CRATE_VERSION)])
        var result = _obj(
            ["protocolVersion", "capabilities", "serverInfo"],
            [_s("2024-11-05"), caps^, info^],
        )
        return _mcp_result(id_val^, result^)
    if method == "ping":
        return _mcp_result(id_val^, _obj([], []))
    if method == "tools/list":
        return _mcp_result(id_val^, mcp_tool_catalog())
    if method == "tools/call":
        var params = get_or_null(req, "params")
        var name_opt = params.get("name")
        var name_str = String("")
        if name_opt:
            var ns = name_opt.value().as_str()
            if ns:
                name_str = ns.value()
        if not name_opt or not name_opt.value().is_str():
            return _mcp_error(id_val^, -32602, "tools/call requires string \"name\"")
        var rpc_method_opt = map_mcp_tool_to_method(name_str)
        if not rpc_method_opt:
            return _mcp_error(id_val^, -32602, "unknown tool " + _quoted(name_str))
        var rpc_method = rpc_method_opt.value()
        var args_opt = params.get("arguments")
        var args: Value
        if not args_opt or args_opt.value().is_null():
            args = _obj([], [])
        elif args_opt.value().is_object():
            args = args_opt.value().copy()
        else:
            return _mcp_error(
                id_val^, -32602, "tools/call \"arguments\" must be a JSON object or null"
            )

        var outcome = _forward_outcome[forward](rpc_method, args^, socket)
        var text = outcome.text
        var is_err = outcome.is_err

        var content = json_array([_obj(["type", "text"], [_s("text"), _s(text)])])
        var result = _obj(["content", "isError"], [content^, Value.boolean(is_err)])
        return _mcp_result(id_val^, result^)

    return _mcp_error(id_val^, -32601, "unsupported MCP method " + _quoted(method))


# ---- MCP tool catalog ----------------------------------------------------------------------

def _input_event_item_schema() -> Value:
    var event_types: List[String] = [
        "move", "down", "up", "tap", "click", "double-click", "double-tap", "triple-click",
        "secondary-down", "secondary-up", "secondary-click", "drag", "type", "key", "key-up",
        "shortcut", "wheel", "scroll", "fling", "magnify", "rotate", "smart-magnify",
        "pointer-motion", "clipboard", "paste", "ime", "resize", "menu-pick", "menu-cancel",
        "file-dialog", "file-dialog-cancel", "mark",
    ]
    var buttons: List[String] = ["primary", "secondary", "middle", "back", "forward"]
    var phases: List[String] = ["began", "moved", "ended"]
    var keys = List[String]()
    var items = List[Value]()

    keys.append("t")
    items.append(_obj(["minimum", "type"], [Value.int(0), _s("number")]))
    keys.append("type")
    items.append(_obj(["enum", "type"], [_str_array(event_types), _s("string")]))
    keys.append("button")
    items.append(_obj(["enum", "type"], [_str_array(buttons), _s("string")]))
    keys.append("phase")
    items.append(_obj(["enum", "type"], [_str_array(phases), _s("string")]))
    keys.append("hold")
    items.append(_obj(["type"], [json_array([_s("number"), _s("string")])]))
    keys.append("clipboard")
    items.append(_obj(["type"], [json_array([_s("string"), _s("object")])]))
    keys.append("paste")
    items.append(_obj(["type"], [json_array([_s("string"), _s("object")])]))
    keys.append("formats")
    items.append(_type("object"))
    keys.append("drag_files")
    items.append(_obj(["type"], [json_array([_s("string"), _s("object")])]))
    keys.append("drop_files")
    items.append(_type("object"))

    for num in ["x", "y", "dx", "dy", "delta", "degrees"]:
        keys.append(String(num))
        items.append(_type("number"))
    for nn in ["dur", "gap", "every"]:
        keys.append(String(nn))
        items.append(_obj(["minimum", "type"], [Value.int(0), _s("number")]))
    for st in [
        "key", "to", "text", "name", "code", "chord", "mods", "shortcut", "physical",
        "modifier", "focus_key", "preedit", "commit",
    ]:
        keys.append(String(st))
        items.append(_type("string"))
    for bo in [
        "repeat", "shift", "ctrl", "alt", "cmd", "logo", "precise", "notch", "momentum", "down",
        "focus", "ring",
    ]:
        keys.append(String(bo))
        items.append(_type("boolean"))

    return _obj(
        ["additionalProperties", "properties", "type"],
        [Value.boolean(True), sorted_object(keys^, items^), _s("object")],
    )


def _rune_input_tool_decl() -> Value:
    var item_schema = _input_event_item_schema()
    var window = _obj(
        ["description", "type"],
        [_s("Target window key (defaults to primary window)."), _s("string")],
    )
    var events = _obj(
        ["description", "items", "type"],
        [
            _s(
                'Ordered array of Rune script event objects (up to 4096 expanded events). Supports pointer (move, down, up, tap, click, double-click, triple-click, secondary-down, secondary-up, secondary-click, drag, wheel, scroll, fling, magnify, rotate, smart-magnify, pointer-motion), keyboard/text/clipboard (type, key, key-up, shortcut, clipboard, paste with optional "formats", ime), and shorthand keys (shortcut, physical, modifier, hold, clipboard, paste, focus, focus_key, drag_files, drop_files, prefer, text_scale). Optional "t" (seconds) paces multi-step gestures across frames.'
            ),
            item_schema^,
            _s("array"),
        ],
    )
    var event = _obj(
        ["description", "type"],
        [_s('Single script event object (alternative to "events").'), _s("object")],
    )
    var await_frame = _obj(
        ["description", "type"],
        [_s("Wait until the next presented frame after dispatching (default: true)."), _s("boolean")],
    )
    var timeout = _obj(
        ["description", "maximum", "minimum", "type"],
        [
            _s("Frame-wait timeout in seconds (0..=300, default: 10)."),
            Value.int(300),
            Value.int(0),
            _s("number"),
        ],
    )
    var props = _obj(
        ["awaitFrame", "event", "events", "timeout", "window"],
        [await_frame^, event^, events^, timeout^, window^],
    )
    var schema = _obj(["properties", "type"], [props^, _s("object")])
    return _obj(
        ["description", "inputSchema", "name"],
        [
            _s(
                'Inject synthetic pointer, wheel, keyboard, text, clipboard, IME, modifier, or file-drop script events into a window. Use {"clipboard": "..." | {"text", "html", "rtf", "formats": {"<mime>": "<utf8>" | [<u8>] | {"text"|"bytes"}}}} (or {"type": "clipboard", ...}) to seed an isolated in-memory clipboard for app-driven reads (Tx::read_clipboard, Tx::clipboard_formats, Tx::read_clipboard_format), and optional "formats" on "paste" events for custom MIME payloads. When multiple events in "events" carry distinct increasing "t" timestamps and awaitFrame is true, each timestamp step is dispatched across its own presented frame.'
            ),
            schema^,
            _s("rune_input"),
        ],
    )


def _tool(
    name: String,
    description: String,
    var input_schema: Value,
) -> Value:
    return _obj(
        ["description", "inputSchema", "name"],
        [_s(description), input_schema^, _s(name)],
    )


def _props_schema(
    var names: List[String],
    var schemas: List[Value],
    var required: List[String],
) -> Value:
    var keys = List[String]()
    keys.append("type")
    var items = List[Value]()
    items.append(_s("object"))
    if len(names) > 0:
        keys.append("properties")
        items.append(_obj(names^, schemas^))
    if len(required) > 0:
        keys.append("required")
        items.append(_str_array(required))
    return _obj(keys^, items^)


def _bare_object() -> Value:
    return _type("object")


def _string_arr() -> Value:
    return _obj(["items", "type"], [_type("string"), _s("array")])


def mcp_tool_catalog() -> Value:
    """Rust `mcp_tool_catalog`: the MCP `tools/list` result for the `rune-inspect` v2 socket."""
    var tools = List[Value]()
    tools.append(
        _tool(
            "rune_windows",
            "List open windows with their frame count and semantic tree revision.",
            _props_schema([], [], []),
        )
    )
    tools.append(
        _tool(
            "rune_tree",
            "Inspect a window's full element tree and record its semantic revision.",
            _props_schema(["window"], [_type("string")], []),
        )
    )
    tools.append(
        _tool(
            "rune_tree_diff",
            "Return a privacy-safe incremental semantic tree delta from sinceRevision.",
            _props_schema(
                ["window", "sinceRevision", "allowKeys"],
                [
                    _type("string"),
                    _obj(["minimum", "type"], [Value.int(0), _s("integer")]),
                    _string_arr(),
                ],
                [],
            ),
        )
    )
    tools.append(
        _tool(
            "rune_action",
            "Dispatch a revision-fenced semantic accessibility action; rejects stale revisions.",
            _props_schema(
                [
                    "window", "revision", "nodeId", "key", "action", "customId", "awaitFrame",
                    "timeout",
                ],
                [
                    _type("string"),
                    _obj(["minimum", "type"], [Value.int(0), _s("integer")]),
                    _obj(["minimum", "type"], [Value.int(1), _s("integer")]),
                    _type("string"),
                    _type("string"),
                    _type("string"),
                    _type("boolean"),
                    _type("number"),
                ],
                ["revision", "action"],
            ),
        )
    )
    tools.append(_rune_input_tool_decl())
    tools.append(
        _tool(
            "rune_capture_save",
            "Save a bounded, privacy-safe observed diagnostic .runecap bundle off the UI thread.",
            _props_schema(
                ["window", "path", "maxBytes", "buildId", "allowKeys"],
                [
                    _type("string"),
                    _type("string"),
                    _type("integer"),
                    _type("string"),
                    _string_arr(),
                ],
                ["path"],
            ),
        )
    )
    tools.append(
        _tool(
            "rune_snap",
            "Capture a window PNG screenshot off the UI thread.",
            _props_schema(
                ["window", "path", "rect"],
                [
                    _type("string"),
                    _type("string"),
                    _obj(
                        ["items", "maxItems", "minItems", "type"],
                        [_type("number"), Value.int(4), Value.int(4), _s("array")],
                    ),
                ],
                ["path"],
            ),
        )
    )
    tools.append(
        _tool(
            "rune_wait",
            "Wait for a deterministic element/text/idle/frame condition.",
            _bare_object(),
        )
    )
    tools.append(
        _tool(
            "rune_clock",
            "Switch or advance a window's virtual frame clock.",
            _bare_object(),
        )
    )
    tools.append(
        _tool(
            "rune_a11y_audit",
            "Audit a window's accessibility tree for WCAG 2.2 AA structural issues and optional text contrast.",
            _props_schema(
                ["window", "contrast", "minTargetSize", "disable", "enable", "allowKeys"],
                [
                    _type("string"),
                    _type("boolean"),
                    _type("number"),
                    _string_arr(),
                    _string_arr(),
                    _string_arr(),
                ],
                [],
            ),
        )
    )
    return _obj(["tools"], [json_array(tools^)])


def map_mcp_tool_to_method(tool: String) -> Optional[String]:
    """Rust `map_mcp_tool_to_method`: MCP tool name to `rune-inspect` JSON-RPC method name."""
    if tool == "rune_windows":
        return String("windows")
    if tool == "rune_tree":
        return String("tree")
    if tool == "rune_tree_diff":
        return String("tree.diff")
    if tool == "rune_a11y_audit":
        return String("a11y.audit")
    if tool == "rune_action":
        return String("action")
    if tool == "rune_input":
        return String("input")
    if tool == "rune_capture_save":
        return String("capture.save")
    if tool == "rune_snap":
        return String("snap")
    if tool == "rune_wait":
        return String("wait")
    if tool == "rune_clock":
        return String("clock")
    return None
