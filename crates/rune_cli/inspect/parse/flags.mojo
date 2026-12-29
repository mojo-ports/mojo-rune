# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect/parse/flags.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared flag handling for the `rune inspect <subcommand>` parsers.

Deviations from Rust:
- `parse_loop` took a closure for the subcommand's own flags. Mojo 1.3 has no closures, so each
  subcommand parser in parse/mod.mojo runs its own `while` loop and calls `CommonFlags.try_consume`
  first; `TRY_HELP`, `TRY_CONSUMED` and `TRY_NOT_COMMON` are its return codes.
- `PathBuf` is `String`; `Option<T>` is `Optional[T]`; `Vec<T>` is `List[T]`.
- Rust `Result<_, CliError>` is `raises CliError`; `value_or_next` and `parse_bool_flag` raise
  `Error` in args/flags.mojo, so they are wrapped here into `CliError.usage`.
- `[f32; 4]` for `--rect` is a SIMD lane, as in inspect/args.mojo.
- `Command::Help(Some("inspect"))` is not built here: the parsers return `None` for help, and the
  dispatch layer maps it (see parse/mod.mojo).
"""

from rune_cli.args.flags import parse_bool_flag, split_flag, value_or_next
from rune_cli.args.mod import usage_fmt
from rune_cli.inspect.args import InspectJsonSource
from rune_cli.inspect_mcp.mod import MAX_WAIT_TIMEOUT_S
from rune_cli.lib import CliError

comptime TRY_NOT_COMMON: Int = 0
comptime TRY_CONSUMED: Int = 1
comptime TRY_HELP: Int = 2


struct FlagSpec(Copyable, ImplicitlyCopyable, Movable):
    """Rust `FlagSpec`: which common flags a subcommand accepts."""

    var window: Bool
    var await_frame: Bool
    var timeout: Bool

    def __init__(out self, window: Bool, await_frame: Bool, timeout: Bool):
        self.window = window
        self.await_frame = await_frame
        self.timeout = timeout


def spec_none() -> FlagSpec:
    return FlagSpec(False, False, False)


def spec_window() -> FlagSpec:
    return FlagSpec(True, False, False)


def spec_window_timeout() -> FlagSpec:
    return FlagSpec(True, False, True)


def spec_all() -> FlagSpec:
    return FlagSpec(True, True, True)


def _val(args: List[String], mut i: Int, flag: String, inline: Optional[String]) raises CliError -> String:
    """`value_or_next` with its `Error` turned into a usage `CliError`."""
    try:
        return value_or_next(args, i, flag, inline)
    except e:
        raise CliError.usage(String(e))


def _bool(flag: String, value: String) raises CliError -> Bool:
    """`parse_bool_flag` with its `Error` turned into a usage `CliError`."""
    try:
        return parse_bool_flag(flag, value)
    except e:
        raise CliError.usage(String(e))


struct CommonFlags(Copyable, Movable):
    """Rust `CommonFlags`: the flags every `rune inspect` subcommand shares."""

    var socket: Optional[String]
    var window: Optional[String]
    var compact: Bool
    var await_frame: Optional[Bool]
    var timeout: Optional[Float64]

    def __init__(out self, socket: Optional[String], compact: Bool):
        self.socket = socket
        self.window = None
        self.compact = compact
        self.await_frame = None
        self.timeout = None

    def require_socket(self, sub: String) raises CliError -> String:
        if self.socket:
            return self.socket.value()
        raise usage_fmt("`rune inspect " + sub + "` requires --socket <path>")

    def try_consume(
        mut self,
        args: List[String],
        mut i: Int,
        flag: String,
        inline: Optional[String],
        spec: FlagSpec,
    ) raises CliError -> Int:
        """Rust `CommonFlags::try_consume`. Returns `TRY_HELP` for -h/--help, `TRY_CONSUMED` when the
        flag was a common one (and `i` now points at its last argument), else `TRY_NOT_COMMON`."""
        if flag == "-h" or flag == "--help":
            return TRY_HELP
        if flag == "--socket":
            self.socket = _val(args, i, "--socket", inline)
            return TRY_CONSUMED
        if flag == "--compact":
            reject_inline("--compact", inline)
            self.compact = True
            return TRY_CONSUMED
        if flag == "--window" and spec.window:
            self.window = next_non_empty(args, i, "--window", inline)
            return TRY_CONSUMED
        if flag == "--await-frame" and spec.await_frame:
            self.await_frame = parse_await_frame_flag(args, i, inline)
            return TRY_CONSUMED
        if flag == "--no-await-frame" and spec.await_frame:
            reject_inline("--no-await-frame", inline)
            self.await_frame = False
            return TRY_CONSUMED
        if flag == "--timeout" and spec.timeout:
            self.timeout = parse_range_f64("--timeout", _val(args, i, "--timeout", inline), MAX_WAIT_TIMEOUT_S)
            return TRY_CONSUMED
        return TRY_NOT_COMMON


def reject_inline(flag: String, inline: Optional[String]) raises CliError:
    if inline:
        raise usage_fmt(flag + " does not take a value")


def unknown_arg(sub: String, arg: String) -> CliError:
    return usage_fmt("unknown argument for `rune inspect " + sub + "`: " + arg)


def next_non_empty(args: List[String], mut i: Int, flag: String, inline: Optional[String]) raises CliError -> String:
    var raw = _val(args, i, flag, inline)
    if raw.byte_length() == 0:
        raise CliError.usage(flag + " must not be empty")
    return raw


def parse_digits_u64(raw: String) -> Optional[UInt64]:
    """Rust `str::parse::<u64>`: ASCII digits only (no sign, no spaces), rejecting overflow."""
    var bytes = raw.as_bytes()
    if len(bytes) == 0:
        return None
    var n: UInt64 = 0
    for k in range(len(bytes)):
        var b = bytes[k]
        if b < 48 or b > 57:
            return None
        var digit = UInt64(b - 48)
        if n > (UInt64(18446744073709551615) - digit) // 10:
            return None
        n = n * 10 + digit
    return n


def parse_u64_flag(flag: String, raw: String) raises CliError -> UInt64:
    var parsed = parse_digits_u64(raw)
    if not parsed:
        raise invalid_value(flag, raw, "expected non-negative integer")
    return parsed.value()


def parse_range_f64(flag: String, raw: String, max: Float64) raises CliError -> Float64:
    var val: Float64
    try:
        val = Float64(raw)
    except:
        raise usage_fmt("invalid " + flag + " '" + raw + "': expected number in 0..=" + String(max))
    if not (isfinite_f64(val) and val >= 0.0 and val <= max):
        raise usage_fmt("invalid " + flag + " '" + raw + "': expected finite number in 0..=" + String(max))
    return val


def isfinite_f64(v: Float64) -> Bool:
    return v == v and v - v == 0.0


def parse_await_frame_flag(args: List[String], mut i: Int, inline: Optional[String]) raises CliError -> Bool:
    """Rust `parse_await_frame_flag`: `--await-frame[=bool]`, or a following `true`/`false` argument."""
    if inline:
        return _bool("--await-frame", inline.value())
    if i + 1 < len(args) and (args[i + 1] == "true" or args[i + 1] == "false"):
        i += 1
        return args[i] == "true"
    return True


def invalid_value(flag: String, raw: String, why: String) -> CliError:
    """`invalid <flag> '<raw>': <why>`, built off the flag-parsing path."""
    return usage_fmt("invalid " + flag + " '" + raw + "': " + why)


def parse_rect_flag(raw: String) raises CliError -> SIMD[DType.float32, 4]:
    """Rust `parse_rect_flag`: `X,Y,W,H` with finite values and a positive width and height."""
    var fields = raw.split(",")
    if len(fields) != 4:
        raise invalid_value("--rect", raw, "expected X,Y,W,H (4 comma-separated numbers)")
    var out = SIMD[DType.float32, 4](0.0)
    for k in range(4):
        var part = _trim_ws(String(fields[k]))
        var n: Float64
        try:
            n = Float64(part)
        except:
            raise usage_fmt("invalid --rect '" + raw + "': '" + part + "' is not a valid finite number")
        if not isfinite_f64(n):
            raise invalid_value("--rect", raw, "values must be finite numbers")
        out[k] = Float32(n)
    if out[2] <= 0.0 or out[3] <= 0.0:
        raise invalid_value("--rect", raw, "width and height must be positive")
    return out


def _trim_ws(s: String) -> String:
    var bytes = s.as_bytes()
    var lo = 0
    var hi = len(bytes)
    while lo < hi and (bytes[lo] == 32 or bytes[lo] == 9):
        lo += 1
    while hi > lo and (bytes[hi - 1] == 32 or bytes[hi - 1] == 9):
        hi -= 1
    return String(s[byte=lo:hi])


def push_allow_keys(mut out: List[String], raw: String) raises CliError:
    """Rust `push_allow_keys`: comma-separated keys, trimmed; empty entries are skipped."""
    var before = len(out)
    for part in raw.split(","):
        var t = _trim_ws(String(part))
        if t.byte_length() > 0:
            out.append(t)
    if len(out) == before:
        raise CliError.usage("--allow-key requires at least one non-empty key")


def set_json_source(mut slot: Optional[InspectJsonSource], var next: InspectJsonSource, sub: String) raises CliError:
    if slot:
        raise usage_fmt(
            "`rune inspect " + sub + "` accepts only one JSON payload source (inline JSON, --file, or --stdin)"
        )
    slot = next^


def set_positional_path(mut slot: Optional[String], pos: String, sub: String) raises CliError:
    if slot:
        raise usage_fmt("unexpected extra argument for `rune inspect " + sub + "`: " + pos)
    slot = pos


def parse_file_source(v: String) -> InspectJsonSource:
    if v == "-":
        return InspectJsonSource.Stdin()
    return InspectJsonSource.File(v)
