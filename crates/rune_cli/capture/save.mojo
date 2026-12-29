# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/mod.rs (run_save)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rune capture save`: builds the `capture.save` JSON-RPC request and formats its reply.

The socket send itself is not ported here: it needs `send_inspect_rpc` (part 144.10, transport).
`run_save` is therefore a marker; `save_request_for`, `save_error_message`, `save_success_line` and
`handle_save_response` cover everything around the send.
"""

from rune_json.value import Value

from rune_cli.args.mod import CaptureSaveArgs
from rune_cli.capture.mod import resolve_save_path
from rune_cli.json import get_or_null, sorted_object, to_compact_lossy, write_pretty_stdout
from rune_cli.lib import CliError


def save_request(
    abs_out: String,
    window: Optional[String],
    max_bytes: Optional[Int],
    build_id: Optional[String],
) -> Value:
    """JSON-RPC 2.0 `capture.save` request with id 1; optional params are omitted when unset."""
    var pkeys = List[String]()
    var pitems = List[Value]()
    pkeys.append("path")
    pitems.append(Value.string(abs_out))
    if window:
        pkeys.append("window")
        pitems.append(Value.string(window.value()))
    if max_bytes:
        pkeys.append("maxBytes")
        pitems.append(Value.int(Int64(max_bytes.value())))
    if build_id:
        pkeys.append("buildId")
        pitems.append(Value.string(build_id.value()))
    var keys = List[String]()
    var items = List[Value]()
    keys.append("jsonrpc")
    items.append(Value.string("2.0"))
    keys.append("id")
    items.append(Value.int(Int64(1)))
    keys.append("method")
    items.append(Value.string("capture.save"))
    keys.append("params")
    items.append(sorted_object(pkeys^, pitems^))
    return sorted_object(keys^, items^)


def save_request_for(opts: CaptureSaveArgs) raises CliError -> Value:
    """Resolves `--out` (must end in `.runecap`; relative paths join the cwd) and builds the request."""
    try:
        var abs_out = resolve_save_path(opts.out)
        return save_request(abs_out, opts.window.copy(), opts.max_bytes.copy(), opts.build_id.copy())
    except e:
        raise CliError.usage(String(e))


def save_error_message(resp: Value) -> Optional[String]:
    """`capture.save failed (<code>): <message>` when the reply carries an `error`, else `None`."""
    var err = resp.get("error")
    if not err:
        return None
    var e = err.value().copy()
    var text = String("unknown error")
    var m = e.get("message")
    if m:
        var s = m.value().as_str()
        if s:
            text = s.value()
    return "capture.save failed (" + to_compact_lossy(get_or_null(e, "code")) + "): " + text


def save_success_line(result: Value) -> String:
    """`Saved .runecap to <path> (<bytes> bytes, truncated=<t>, frames=<n>)`."""
    var path = String("")
    var p = result.get("path")
    if p:
        var s = p.value().as_str()
        if s:
            path = s.value()
    return (
        "Saved .runecap to "
        + path
        + " ("
        + to_compact_lossy(get_or_null(result, "bytes"))
        + " bytes, truncated="
        + to_compact_lossy(get_or_null(result, "truncated"))
        + ", frames="
        + to_compact_lossy(get_or_null(result, "retainedFrames"))
        + ")"
    )


def handle_save_response(resp: Value, json: Bool) raises CliError:
    """Prints the `capture.save` result (pretty JSON with `--json`, else one line) or raises its error."""
    var failure = save_error_message(resp)
    if failure:
        raise CliError.new(failure.value())
    var result = get_or_null(resp, "result")
    if json:
        try:
            write_pretty_stdout(result, "serialize error")
        except e:
            raise CliError.new(String(e))
    else:
        print(save_success_line(result))


# DEFERRED (part 144.10, transport): run_save(opts) = save_request_for(opts), then
#   send_inspect_rpc(opts.socket, request), then handle_save_response(reply, opts.json).
