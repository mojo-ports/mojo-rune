# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/args/commands.rs (and the dispatch of args/mod.rs: parse_os_impl_with_extras)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parsers for `rune new`, `dev`, `check`, `pins`, `doctor`, and `replay`, plus the top-level dispatch.

Deviations from Rust:
- Dispatch lives here, not in args/mod.mojo: it imports the parsers, which import args/mod.mojo for `Command`.
  `parse_with_extras` is Rust `parse_os_impl_with_extras` (it returns the AppImage and MSIX sidecars);
  `parse` is Rust `parse` without them. `argv` is a `List[String]` that includes argv[0].
- `Result<_, CliError>` is `raises CliError`. `value_or_next` / `parse_bool_flag` raise `Error` in flags.mojo;
  `_value` and `_bool_flag` rewrap them as usage errors.
- `parse_split` is not ported: the `split` subcommand is out of the rune-cli port (plan line 11673).
- `preview` dispatches to parse_preview (144.14). External `rune-<name>` plugins dispatch to
  `Command.External` after the builtins, as Rust `other =>` does (search dirs from `search_dirs()`; the
  explicit-dirs form of Rust is not ported). `inspect` dispatches to parse_inspect (144.13); `None` (help)
  becomes `Command.Help("inspect")`, as Rust `help_inspect` does. Not ported (unknown-command usage error):
  `android` and `split` (out of the rune-cli port).
- `cargo-rune` stripping compares the argv[0] file stem (text after the last `/`), as Rust `file_stem` does.
- `usize` / `u16` parsing (`str::parse`) accepts an optional `+` and digits only, with overflow rejected.
"""

from rune_cli.args.capture import parse_capture
from rune_cli.args.flags import parse_bool_flag, split_flag, value_or_next
from rune_cli.args.mod import (
    CheckArgs,
    Command,
    DevArgs,
    DevMode,
    DoctorArgs,
    NewArgs,
    ReplayArgs,
    SyncArgs,
    dev_mode_parse,
    usage_fmt,
)
from rune_cli.bundle.cli import parse_bundle_with_extras
from rune_cli.external import ExternalArgs
from rune_cli.lib import CliError
from rune_cli.inspect.parse.mod import parse_inspect
from rune_cli.preview.parse import parse_preview
from rune_cli.shared_types_144_8 import (
    AppImageArgs,
    MsixArgs,
    find_in_dirs,
    is_valid_external_name,
    search_dirs,
)


def _value(args: List[String], mut i: Int, flag: String, inline: Optional[String]) raises CliError -> String:
    """Rust `value_or_next`, with the CliError usage error."""
    try:
        return value_or_next(args, i, flag, inline)
    except e:
        raise CliError.usage(String(e))


def _bool_flag(flag: String, value: String) raises CliError -> Bool:
    """Rust `parse_bool_flag`, with the CliError usage error."""
    try:
        return parse_bool_flag(flag, value)
    except e:
        raise CliError.usage(String(e))


def _parse_decimal(value: String, max_value: UInt64) -> Optional[UInt64]:
    """Rust `str::parse::<uN>`: an optional `+`, then digits only, no larger than `max_value`."""
    var bytes = value.as_bytes()
    var start = 0
    if len(bytes) > 0 and bytes[0] == 43:
        start = 1
    if start >= len(bytes):
        return None
    var v = UInt64(0)
    for k in range(start, len(bytes)):
        var b = bytes[k]
        if b < 48 or b > 57:
            return None
        var d = UInt64(b - 48)
        if v > (max_value - d) // 10:
            return None
        v = v * 10 + d
    return Optional[UInt64](v)


def _split_csv(raw: String) -> List[String]:
    """`split(',').map(str::trim).filter(|s| !s.is_empty())`."""
    var out = List[String]()
    for part in raw.split(","):
        var s = String(part.strip())
        if s.byte_length() > 0:
            out.append(s)
    return out^


def _tail(args: List[String]) -> List[String]:
    var out = List[String]()
    for k in range(1, len(args)):
        out.append(args[k])
    return out^


def parse_new(args: List[String]) raises CliError -> Command:
    var target = Optional[String]()
    var name = Optional[String]()
    var rev = Optional[String]()
    var git = Optional[String]()
    var rune_path = Optional[String]()
    var android = False
    var force = False
    var no_git = False
    var no_lockfile = False

    var i = 0
    while i < len(args):
        var raw = args[i]
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("new"))
        elif flag == "--name":
            name = Optional[String](_value(args, i, "--name", inline))
        elif flag == "--rev":
            rev = Optional[String](_value(args, i, "--rev", inline))
        elif flag == "--git":
            git = Optional[String](_value(args, i, "--git", inline))
        elif flag == "--path":
            rune_path = Optional[String](_value(args, i, "--path", inline))
        elif flag == "--android":
            if inline:
                raise CliError.usage("--android does not take a value")
            android = True
        elif flag == "--force":
            force = True
        elif flag == "--no-git":
            no_git = True
        elif flag == "--no-lockfile":
            no_lockfile = True
        elif flag.startswith("-"):
            raise usage_fmt("unknown flag for `rune new`: " + flag)
        else:
            if target:
                raise usage_fmt("unexpected extra argument for `rune new`: " + raw)
            target = Optional[String](raw)
        i += 1

    var has_rev_or_git = rev.__bool__() or git.__bool__()
    if rune_path.__bool__() and has_rev_or_git:
        raise CliError.usage("--path cannot be combined with --rev or --git")

    if not target:
        raise CliError.usage(
            "`rune new` requires a project path or name (for example: `rune new my-app`)"
        )

    var opts = NewArgs(target.value())
    opts.name = name^
    opts.rev = rev^
    opts.git = git^
    opts.rune_path = rune_path^
    opts.android = android
    opts.force = force
    opts.no_git = no_git
    opts.no_lockfile = no_lockfile
    return Command.New(opts^)


def parse_dev(args: List[String]) raises CliError -> Command:
    var opts = DevArgs()

    var i = 0
    while i < len(args):
        var raw = args[i]
        if raw == "--":
            for k in range(i + 1, len(args)):
                opts.app_args.append(args[k])
            break
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("dev"))
        elif flag == "--manifest-path":
            opts.manifest_path = Optional[String](_value(args, i, "--manifest-path", inline))
        elif flag == "-p" or flag == "--package":
            opts.package = Optional[String](_value(args, i, "--package", inline))
        elif flag == "--bin":
            opts.bin = Optional[String](_value(args, i, "--bin", inline))
        elif flag == "-F" or flag == "--features":
            var v = _value(args, i, "--features", inline)
            for feat in _split_csv(v):
                opts.features.append(feat)
        elif flag == "--patch":
            opts.patch.append(_value(args, i, "--patch", inline))
        elif flag == "--port":
            var v = _value(args, i, "--port", inline)
            var port = _parse_decimal(v, UInt64(65535))
            if not port:
                raise usage_fmt("invalid --port '" + v + "': expected 1..=65535")
            if port.value() == 0:
                raise CliError.usage("invalid --port '0': expected 1..=65535")
            opts.port = Optional[UInt16](UInt16(port.value()))
        elif flag == "--mode":
            var v = _value(args, i, "--mode", inline)
            try:
                opts.mode = Optional[DevMode](dev_mode_parse(v))
            except e:
                raise CliError.usage(String(e))
        elif flag == "--cdylib":
            if inline:
                raise CliError.usage("--cdylib does not take a value")
            opts.mode = Optional[DevMode](DevMode.Cdylib)
        elif flag == "--interactive":
            if inline:
                opts.interactive = Optional[Bool](_bool_flag("--interactive", inline.value()))
            elif i + 1 < len(args) and (args[i + 1] == "true" or args[i + 1] == "false"):
                i += 1
                opts.interactive = Optional[Bool](args[i] == "true")
            else:
                opts.interactive = Optional[Bool](True)
        elif flag == "--no-interactive":
            if inline:
                raise CliError.usage("--no-interactive does not take a value")
            opts.interactive = Optional[Bool](False)
        elif flag == "-j" or flag == "--jobs":
            var v = _value(args, i, "--jobs", inline)
            var jobs = _parse_decimal(v, UInt64(9223372036854775807))
            if not jobs:
                raise usage_fmt("invalid --jobs '" + v + "': expected positive integer")
            if jobs.value() == 0:
                raise CliError.usage("invalid --jobs '0': expected positive integer")
            opts.jobs = Optional[Int](Int(jobs.value()))
        elif flag == "--target-dir":
            opts.target_dir = Optional[String](_value(args, i, "--target-dir", inline))
        else:
            raise usage_fmt(
                "unknown argument for `rune dev`: " + raw + " (pass app arguments after `--`)"
            )
        i += 1

    return Command.Dev(opts^)


def _check_command(args: List[String], pins_only: Bool) raises CliError -> Command:
    """Rust `parse_check`; `rune pins check` calls it with `pins_only` set (the Rust post-edit)."""
    var opts = CheckArgs()
    opts.pins_only = pins_only

    var i = 0
    while i < len(args):
        var raw = args[i]
        if raw == "--":
            for k in range(i + 1, len(args)):
                opts.cargo_args.append(args[k])
            break
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("check"))
        elif flag == "--manifest-path":
            opts.manifest_path = Optional[String](_value(args, i, "--manifest-path", inline))
        elif flag == "--lock":
            opts.lock_path = Optional[String](_value(args, i, "--lock", inline))
        elif flag == "--rune-manifest":
            opts.rune_manifest = Optional[String](_value(args, i, "--rune-manifest", inline))
        elif flag == "--wasm-bindgen-cli":
            opts.wasm_bindgen_cli = Optional[String](_value(args, i, "--wasm-bindgen-cli", inline))
        elif flag == "--pins-only":
            opts.pins_only = True
        else:
            raise usage_fmt(
                "unknown argument for `rune check`: "
                + raw
                + " (pass extra cargo flags after `--`)"
            )
        i += 1

    return Command.Check(opts^)


def parse_check(args: List[String]) raises CliError -> Command:
    return _check_command(args, False)


def _parse_sync(args: List[String]) raises CliError -> Command:
    var opts = SyncArgs()

    var i = 0
    while i < len(args):
        var raw = args[i]
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("pins"))
        elif flag == "--manifest-path":
            opts.manifest_path = Optional[String](_value(args, i, "--manifest-path", inline))
        elif flag == "--rev":
            opts.rev = Optional[String](_value(args, i, "--rev", inline))
        elif flag == "--rune-manifest":
            opts.rune_manifest = Optional[String](_value(args, i, "--rune-manifest", inline))
        elif flag == "--from-peer":
            opts.from_peer = Optional[String](_value(args, i, "--from-peer", inline))
        elif flag == "--peer-rev":
            opts.peer_rev = Optional[String](_value(args, i, "--peer-rev", inline))
        elif flag == "--dry-run":
            opts.dry_run = True
        elif flag == "--no-lock":
            opts.no_lock = True
        else:
            raise usage_fmt("unknown argument for `rune pins sync`: " + raw)
        i += 1

    if opts.rev.__bool__() and opts.from_peer.__bool__():
        raise CliError.usage(
            "--rev and --from-peer both choose a target revision; pass only one"
        )
    if opts.peer_rev.__bool__() and not opts.from_peer.__bool__():
        raise CliError.usage(
            "--peer-rev names a revision for the peer repository and requires --from-peer"
        )

    return Command.PinsSync(opts^)


def parse_pins(args: List[String]) raises CliError -> Command:
    if len(args) == 0:
        return Command.Help(Optional[String]("pins"))
    var sub = args[0]
    if sub == "-h" or sub == "--help":
        return Command.Help(Optional[String]("pins"))
    elif sub == "sync":
        return _parse_sync(_tail(args))
    elif sub == "check":
        return _check_command(_tail(args), True)
    raise usage_fmt(
        "unknown `rune pins` subcommand '" + sub + "'; expected `sync` or `check`"
    )


def parse_doctor(args: List[String]) raises CliError -> Command:
    var opts = DoctorArgs()

    var i = 0
    while i < len(args):
        var raw = args[i]
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("doctor"))
        elif flag == "--manifest-path":
            opts.manifest_path = Optional[String](_value(args, i, "--manifest-path", inline))
        elif flag == "--rune-manifest":
            opts.rune_manifest = Optional[String](_value(args, i, "--rune-manifest", inline))
        else:
            raise usage_fmt("unknown argument for `rune doctor`: " + raw)
        i += 1

    return Command.Doctor(opts^)


def parse_replay(args: List[String]) raises CliError -> Command:
    var plan = Optional[String]()
    var actual_revisions = Optional[String]()
    var validate_only = False
    var json = False
    var i = 0
    while i < len(args):
        var raw = args[i]
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return Command.Help(Optional[String]("replay"))
        elif flag == "--actual-revisions":
            actual_revisions = Optional[String](_value(args, i, "--actual-revisions", inline))
        elif flag == "--validate-only":
            validate_only = True
        elif flag == "--json":
            json = True
        elif flag.startswith("-"):
            raise usage_fmt("unknown flag for `rune replay`: " + flag)
        else:
            if plan:
                raise usage_fmt("unexpected extra argument for `rune replay`: " + raw)
            plan = Optional[String](raw)
        i += 1
    if not plan:
        raise CliError.usage("`rune replay` requires a fixture <plan.json> path")
    return Command.Replay(ReplayArgs(plan.value(), actual_revisions^, validate_only, json))


def _file_stem(path: String) -> String:
    """Rust `Path::file_stem` for argv[0]: the text after the last `/`."""
    var bytes = path.as_bytes()
    var i = len(bytes) - 1
    while i >= 0:
        if bytes[i] == 47:
            return String(path[byte=i + 1 :])
        i -= 1
    return path


def parse_with_extras(argv: List[String]) raises CliError -> Tuple[Command, AppImageArgs, MsixArgs]:
    """Rust `parse_os_impl_with_extras`: parses argv including argv[0]; a leading `rune` is stripped when
    the binary is `cargo-rune`. Returns the bundle sidecar flags alongside the command."""
    var start = 1
    if len(argv) > 0 and _file_stem(argv[0]) == "cargo-rune":
        if len(argv) > 1 and argv[1] == "rune":
            start = 2
    var slice = List[String]()
    for k in range(start, len(argv)):
        slice.append(argv[k])

    if len(slice) == 0:
        return (Command.Help(None), AppImageArgs(), MsixArgs())

    var first = slice[0]
    var rest = _tail(slice)

    if first == "-h" or first == "--help":
        return (Command.Help(None), AppImageArgs(), MsixArgs())
    elif first == "help":
        if len(rest) > 0:
            return (Command.Help(Optional[String](rest[0])), AppImageArgs(), MsixArgs())
        return (Command.Help(None), AppImageArgs(), MsixArgs())
    elif first == "-V" or first == "--version" or first == "version":
        return (Command.Version(), AppImageArgs(), MsixArgs())
    elif first == "--list":
        if len(rest) == 0:
            return (Command.List(), AppImageArgs(), MsixArgs())
        if rest[0] == "-h" or rest[0] == "--help":
            return (Command.Help(None), AppImageArgs(), MsixArgs())
        raise usage_fmt("unexpected argument for `rune --list`: " + rest[0])
    elif first == "new":
        return (parse_new(rest), AppImageArgs(), MsixArgs())
    elif first == "dev":
        return (parse_dev(rest), AppImageArgs(), MsixArgs())
    elif first == "check":
        return (parse_check(rest), AppImageArgs(), MsixArgs())
    elif first == "pins":
        return (parse_pins(rest), AppImageArgs(), MsixArgs())
    elif first == "doctor":
        return (parse_doctor(rest), AppImageArgs(), MsixArgs())
    elif first == "capture":
        return (parse_capture(rest), AppImageArgs(), MsixArgs())
    elif first == "replay":
        return (parse_replay(rest), AppImageArgs(), MsixArgs())
    elif first == "bundle":
        return parse_bundle_with_extras(rest)
    elif first == "preview":
        return (parse_preview(rest), AppImageArgs(), MsixArgs())
    elif first == "inspect":
        var inspect_cmd = parse_inspect(rest)
        if inspect_cmd:
            return (Command.Inspect(inspect_cmd.value().copy()), AppImageArgs(), MsixArgs())
        return (Command.Help(Optional[String]("inspect")), AppImageArgs(), MsixArgs())
    # Deferred (see the module docstring): android/split fall through to the unknown-command error below.
    if is_valid_external_name(first):
        var program = find_in_dirs(first, search_dirs())
        if program:
            return (
                Command.External(ExternalArgs(first, program.value(), rest^)),
                AppImageArgs(),
                MsixArgs(),
            )
    raise usage_fmt(
        "unknown command '" + first + "'. Run `rune --help` to see available commands."
    )


def parse(argv: List[String]) raises CliError -> Command:
    """Rust `parse`: the command alone, without the bundle sidecar flags."""
    var parsed = parse_with_extras(argv)
    return parsed[0].copy()
