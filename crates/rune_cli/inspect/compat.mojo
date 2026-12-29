# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect/compat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Client/server compatibility diagnostics for `rune inspect`: the RPC error formatter.

The rest of compat.rs is already ported in shared_types_144_8.mojo (144.8): the protocol constants,
`ClientVersionInfo`, `CompatSeverity`, `CompatDiagnostic`, `revs_match`, `short_rev` and
`check_hello_compatibility`. They are imported from there, not copied, so this module adds only
`format_rpc_error_with_compat` and the small helpers it needs.

Deviations from Rust:
- `format_rpc_error_with_compat` returns `CliError` (Rust returns `CliError` too); `hello` is
  `Optional[Value]` and `client` is `ClientVersionInfo`.
- Rust's `DisplayValue` is `display_value` from rune_json.writer.
- `Value::get` / `as_str` / `as_u64` are the Optional-returning methods of rune_json.value.
- No test is ported: compat.rs has 0 test lines. The golden diff needs a driver that runs upstream.
"""

from rune_json.value import Value
from rune_json.writer import display_value
from rune_cli.json import get_or_null
from rune_cli.lib import CliError
from rune_cli.shared_types_144_8 import ClientVersionInfo, check_hello_compatibility, short_rev


def _opt_version(v: Optional[UInt32]) -> String:
    """Rust `OptVersion` Display: `v<n>` or `unknown`."""
    if v:
        return "v" + String(v.value())
    return "unknown"


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 11 or b == 12


def _trim(s: String) -> String:
    """Rust `str::trim` for ASCII whitespace."""
    var bytes = s.as_bytes()
    var lo = 0
    var hi = len(bytes)
    while lo < hi and _is_ws(bytes[lo]):
        lo += 1
    while hi > lo and _is_ws(bytes[hi - 1]):
        hi -= 1
    return String(s[byte=lo:hi])


def _u32_field(val: Value, key: String) -> Optional[UInt32]:
    """Rust `parse_u32_field`: a JSON unsigned number that fits in u32."""
    var found = val.get(key)
    if not found:
        return None
    var n = found.value().as_u64()
    if not n:
        return None
    if n.value() > 4294967295:
        return None
    return UInt32(n.value())


def _str_field(val: Value, key: String) -> Optional[String]:
    var found = val.get(key)
    if not found:
        return None
    return found.value().as_str()


def format_rpc_error_with_compat(
    method: String,
    err: Value,
    hello: Optional[Value],
    client: ClientVersionInfo,
) -> CliError:
    """Rust `format_rpc_error_with_compat`: formats a JSON-RPC error object. Protocol, method and
    parameter errors (-32600, -32601, -32602) gain a compatibility hint when `hello` is known."""
    var code = get_or_null(err, "code")
    var code_disp = display_value(code)
    var message = String("unknown error")
    var msg_field = _str_field(err, "message")
    if msg_field:
        message = msg_field.value()

    var text: String
    var data = err.get("data")
    if data and not data.value().is_null():
        text = method + " failed (" + code_disp + "): " + message + " (" + display_value(data.value()) + ")"
    else:
        text = method + " failed (" + code_disp + "): " + message

    var code_num = code.as_i64()
    var is_compat_error = False
    if code_num:
        var c = code_num.value()
        is_compat_error = c >= -32602 and c <= -32600

    if is_compat_error and hello:
        var h = hello.value().copy()
        var diag = check_hello_compatibility(h, client, Optional[String](method))
        if diag:
            text += "; hint: " + diag.value().message
        elif code_num.value() == -32601 and not _str_field(h, "runeRev") and _trim(client.rune_rev).byte_length() > 0:
            var ver = _opt_version(_u32_field(h, "version"))
            text += "; hint: server did not report runeRev (older Rune pin; protocol " + ver + ", client rev " + short_rev(client.rune_rev) + ")"

    return CliError.new(text)
