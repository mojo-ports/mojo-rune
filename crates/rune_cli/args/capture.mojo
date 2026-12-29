# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/args/capture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parser for `rune capture` and its `inspect`, `diff`, `save` and `view` subcommands.

Deviations from Rust:
- `parse_view` returns `ParsedView` (capture/view.mojo); this module maps it to `Command.Help("capture")` or
  `Command.Capture(CaptureCommand.View(..))`, as Rust's `parse_view` returns `Command` directly.
- `PathBuf` is `String`; `Option<usize>` is `Optional[Int]`.
- `value_or_next` / `split_flag` come from args/flags.mojo; their `Error`s are rewrapped as usage errors.
- Dispatch (`parse`) is in args/commands.mojo; this module does not import it (no cycle).
"""

from rune_cli.args.flags import split_flag
from rune_cli.args.mod import (
    CaptureCommand,
    CaptureDiffArgs,
    CaptureInspectArgs,
    CaptureSaveArgs,
    Command,
    usage_fmt,
)
from rune_cli.capture.view import parse_view
from rune_cli.lib import CliError
from rune_cli.args.flags import value_or_next


def _value(args: List[String], mut i: Int, flag: String, inline: Optional[String]) raises CliError -> String:
    try:
        return value_or_next(args, i, flag, inline)
    except e:
        raise CliError.usage(String(e))


def _help_capture() -> Command:
    return Command.Help(Optional[String]("capture"))


def _parse_usize(value: String) -> Optional[Int]:
    """Rust `str::parse::<usize>`: optional `+`, digits only, no overflow of Int."""
    var bytes = value.as_bytes()
    var start = 0
    if len(bytes) > 0 and bytes[0] == 43:
        start = 1
    if start >= len(bytes):
        return None
    var v = 0
    var max_value = 9223372036854775807
    for k in range(start, len(bytes)):
        var b = bytes[k]
        if b < 48 or b > 57:
            return None
        var d = Int(b - 48)
        if v > (max_value - d) // 10:
            return None
        v = v * 10 + d
    return Optional[Int](v)


def parse_capture(args: List[String]) raises CliError -> Command:
    if len(args) == 0:
        return _help_capture()
    var sub = args[0]
    var tail = List[String]()
    for k in range(1, len(args)):
        tail.append(args[k])

    if sub == "-h" or sub == "--help":
        return _help_capture()
    elif sub == "inspect":
        var path = Optional[String]()
        var json = False
        for raw in tail:
            if raw == "-h" or raw == "--help":
                return _help_capture()
            elif raw == "--json":
                json = True
            elif raw.startswith("-"):
                raise usage_fmt("unknown flag for `rune capture inspect`: " + raw)
            else:
                if path:
                    raise usage_fmt(
                        "unexpected extra argument for `rune capture inspect`: " + raw
                    )
                path = Optional[String](raw)
        if not path:
            raise CliError.usage("`rune capture inspect` requires a <file.runecap> path")
        return Command.Capture(
            CaptureCommand.Inspect(CaptureInspectArgs(path.value(), json))
        )
    elif sub == "diff":
        var base = Optional[String]()
        var other = Optional[String]()
        var json = False
        for raw in tail:
            if raw == "-h" or raw == "--help":
                return _help_capture()
            elif raw == "--json":
                json = True
            elif raw.startswith("-"):
                raise usage_fmt("unknown flag for `rune capture diff`: " + raw)
            else:
                if not base:
                    base = Optional[String](raw)
                elif not other:
                    other = Optional[String](raw)
                else:
                    raise usage_fmt(
                        "unexpected extra argument for `rune capture diff`: " + raw
                    )
        if not base or not other:
            raise CliError.usage(
                "`rune capture diff` requires <base.runecap> <other.runecap>"
            )
        return Command.Capture(
            CaptureCommand.Diff(CaptureDiffArgs(base.value(), other.value(), json))
        )
    elif sub == "save":
        var socket = Optional[String]()
        var out = Optional[String]()
        var window = Optional[String]()
        var max_bytes = Optional[Int]()
        var build_id = Optional[String]()
        var json = False
        var i = 0
        while i < len(tail):
            var parts = split_flag(tail[i])
            var flag = parts[0]
            var inline = parts[1]
            if flag == "-h" or flag == "--help":
                return _help_capture()
            elif flag == "--socket":
                socket = Optional[String](_value(tail, i, "--socket", inline))
            elif flag == "--out":
                out = Optional[String](_value(tail, i, "--out", inline))
            elif flag == "--window":
                window = Optional[String](_value(tail, i, "--window", inline))
            elif flag == "--max-bytes":
                var v = _value(tail, i, "--max-bytes", inline)
                var parsed = _parse_usize(v)
                if not parsed:
                    raise usage_fmt("invalid --max-bytes '" + v + "': expected integer")
                max_bytes = Optional[Int](parsed.value())
            elif flag == "--build-id":
                build_id = Optional[String](_value(tail, i, "--build-id", inline))
            elif flag == "--json":
                json = True
            else:
                raise usage_fmt("unknown argument for `rune capture save`: " + flag)
            i += 1
        if not socket:
            raise CliError.usage("`rune capture save` requires --socket <path>")
        if not out:
            raise CliError.usage("`rune capture save` requires --out <file.runecap>")
        return Command.Capture(
            CaptureCommand.Save(
                CaptureSaveArgs(
                    socket.value(), out.value(), window^, max_bytes^, build_id^, json
                )
            )
        )
    elif sub == "view":
        var parsed_view = parse_view(tail)
        if parsed_view.is_help:
            return _help_capture()
        return Command.Capture(CaptureCommand.View(parsed_view.view.value().copy()))
    raise usage_fmt(
        "unknown `rune capture` subcommand '"
        + sub
        + "'; expected: inspect, diff, save, view"
    )
