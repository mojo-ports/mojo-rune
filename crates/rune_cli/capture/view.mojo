# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/view.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rune capture view <file.runecap>` argument parsing and the viewer launch plan (capture/view.rs).

Deviations from Rust:
- `parse_view` returns `ParsedView`, not `CliCommand`: the `Command` enum lives in args/mod.rs and
  is ported with the dispatch part (144.11). `is_help` maps `CliCommand::Help(Some("capture"))`
  and `view` maps `CliCommand::Capture(CaptureCommand::View(..))`.
- `Result<_, CliError>` is `raises CliError -> T`; `usage_fmt` / `error_fmt` are `CliError.usage` /
  `CliError.new` inline, and `value_or_next`'s `Error` is rewrapped as a usage error.
- `PathBuf` is `String`. `canonicalize` is `realpath` when the path exists; otherwise the path is
  made absolute against `$PWD` (Mojo 1.3 has no getcwd), as in `absolutize_path`.
- `current_exe` comes from external.mojo; the sibling-binary and ancestor-manifest lookups use it.
- `run_view` spawns with inherited stdio through `external.run_inherit`. The `--json` dry run uses
  `rune_json` builders in key-sorted order.
"""

from std.os import getenv
from std.os.path import exists, isdir, isfile, realpath

from rune_json.value import Value

from rune_cli.args.flags import split_flag, value_or_next
from rune_cli.args.mod import CaptureViewArgs
from rune_cli.capture.analyze import find_first_bad_frame
from rune_cli.capture.mod import DecodedRunecap, read_file
from rune_cli.external import current_exe, run_inherit, status_exit_code
from rune_cli.json import sorted_object, write_pretty_stdout
from rune_cli.lib import CliError


struct ParsedView(Copyable, Movable):
    """Result of `parse_view`: either the `capture` help request or the parsed view arguments."""

    var is_help: Bool
    var view: Optional[CaptureViewArgs]

    def __init__(out self, is_help: Bool, var view: Optional[CaptureViewArgs]):
        self.is_help = is_help
        self.view = view^


struct ViewerLaunchPlan(Copyable, Movable):
    """Rust `ViewerLaunchPlan`: resolved program, arguments, capture path and optional cwd."""

    var program: String
    var args: List[String]
    var capture_path: String
    var current_dir: Optional[String]

    def __init__(
        out self,
        var program: String,
        var args: List[String],
        var capture_path: String,
        var current_dir: Optional[String],
    ):
        self.program = program^
        self.args = args^
        self.capture_path = capture_path^
        self.current_dir = current_dir^


def _usage(message: String) -> CliError:
    return CliError.usage(message)


def _no_value(flag: String, inline: Optional[String]) raises CliError:
    """Rust `no_value`: a boolean flag must not carry an inline `=value`."""
    if inline:
        raise _usage("`" + flag + "` does not take a value")


def _set_path(mut path: Optional[String], raw: String) raises CliError:
    """Rust `set_path`: the single positional `<file.runecap>` argument."""
    if path:
        raise _usage("unexpected extra argument for `rune capture view`: " + raw)
    path = Optional[String](raw)


def parse_view(args: List[String]) raises CliError -> ParsedView:
    """Rust `parse_view`: parses `rune capture view <file.runecap> [options]`."""
    var path = Optional[String]()
    var viewer_bin = Optional[String]()
    var manifest_path = Optional[String]()
    var dry_run = False
    var json = False
    var after_double_dash = False

    var i = 0
    while i < len(args):
        var raw = args[i]
        if after_double_dash:
            _set_path(path, raw)
        elif raw == "--":
            after_double_dash = True
        else:
            var split = split_flag(raw)
            var flag = split[0]
            var inline = split[1]
            if flag == "-h" or flag == "--help":
                _no_value("--help", inline)
                return ParsedView(True, None)
            elif flag == "--viewer-bin":
                viewer_bin = Optional[String](_take_value(args, i, flag, inline))
            elif flag == "--manifest-path":
                manifest_path = Optional[String](_take_value(args, i, flag, inline))
            elif flag == "--dry-run":
                _no_value(flag, inline)
                dry_run = True
            elif flag == "--json":
                _no_value(flag, inline)
                json = True
            elif flag.startswith("-"):
                raise _usage("unknown flag for `rune capture view`: " + flag)
            else:
                _set_path(path, raw)
        i += 1

    if not path:
        raise CliError.usage("`rune capture view` requires a <file.runecap> path")
    return ParsedView(
        False,
        Optional[CaptureViewArgs](
            CaptureViewArgs(path.value(), viewer_bin^, manifest_path^, dry_run, json)
        ),
    )


def _take_value(
    args: List[String], mut i: Int, flag: String, inline: Optional[String]
) raises CliError -> String:
    """Rust `value_or_next` for `view`: the inline value or the next argument, advancing `i`."""
    try:
        return value_or_next(args, i, flag, inline)
    except e:
        raise _usage(String(e))


def _parent_dir(path: String) -> Optional[String]:
    """Rust `Path::parent` for a string path: `None` for the root or a bare file name."""
    var b = path.as_bytes()
    var last = -1
    for k in range(len(b)):
        if b[k] == 47:
            last = k
    if last < 0:
        return None
    if last == 0:
        return Optional[String]("/")
    return Optional[String](String(path[byte=0:last]))


def _realpath_or(path: String) -> String:
    """`realpath`, or the input unchanged when it cannot be resolved."""
    try:
        return realpath(path)
    except:
        return path


def _absolutize(path: String) -> String:
    """Rust `absolutize_path`: canonical path when it exists, else joined to `$PWD` when relative."""
    if exists(path):
        return _realpath_or(path)
    if path.startswith("/"):
        return path
    return getenv("PWD", "") + "/" + path


def _direct_plan(var program: String, capture_path: String) -> ViewerLaunchPlan:
    """Rust `direct_plan`: launch `program` directly with `-- <capture_path>`."""
    var args = List[String]()
    args.append("--")
    args.append(capture_path)
    return ViewerLaunchPlan(program^, args^, capture_path, None)


comptime SIBLING_VIEWER_NAMES_0: String = "rune-capture-viewer"
comptime SIBLING_VIEWER_NAMES_1: String = "runecap_viewer"
comptime VIEWER_EXAMPLE_REL: String = "crates/rune/examples/runecap_viewer.rs"


def _join(dir: String, name: String) -> String:
    if dir.endswith("/"):
        return dir + name
    return dir + "/" + name


def _sibling_viewer(exe: Optional[String]) -> Optional[String]:
    """Rust sibling lookup: `rune-capture-viewer` then `runecap_viewer` next to the running `rune`."""
    if not exe:
        return None
    var dir = _parent_dir(exe.value())
    if not dir:
        return None
    var c0 = _join(dir.value(), SIBLING_VIEWER_NAMES_0)
    if isfile(c0):
        return Optional[String](c0)
    var c1 = _join(dir.value(), SIBLING_VIEWER_NAMES_1)
    if isfile(c1):
        return Optional[String](c1)
    return None


def _ws_manifest_from_exe(exe: Optional[String]) -> Optional[String]:
    """Rust `find_rune_workspace_manifest_from_exe`: walks the ancestors of the canonical `rune`
    executable (never the working directory) for a Cargo.toml next to the viewer example."""
    if not exe:
        return None
    var canon = _realpath_or(exe.value())
    var dir_opt = _parent_dir(canon)
    if not dir_opt:
        return None
    var dir = dir_opt.value()
    while True:
        var manifest = _join(dir, "Cargo.toml")
        if isfile(manifest) and isfile(_join(dir, VIEWER_EXAMPLE_REL)):
            return Optional[String](manifest)
        if dir == "/":
            break
        var up = _parent_dir(dir)
        if not up:
            break
        dir = up.value()
    return None


def resolve_launch_plan(
    capture_path: String,
    explicit_bin: Optional[String],
    explicit_manifest: Optional[String],
) raises CliError -> ViewerLaunchPlan:
    """Rust `resolve_launch_plan`: explicit viewer binary, then `RUNE_CAPTURE_VIEWER`, then the
    sibling viewer of the running `rune`, then `cargo run` on a trusted manifest."""
    var abs_capture = _absolutize(capture_path)
    if explicit_bin:
        return _direct_plan(explicit_bin.value(), abs_capture)
    var env_bin = getenv("RUNE_CAPTURE_VIEWER", "")
    if env_bin != "":
        return _direct_plan(env_bin, abs_capture)
    var exe = current_exe()
    var sibling = _sibling_viewer(exe)
    if sibling:
        return _direct_plan(sibling.value(), abs_capture)

    var manifest: String
    if explicit_manifest:
        manifest = _absolutize(explicit_manifest.value())
        if isdir(manifest):
            raise _usage(
                "`--manifest-path` must point to a Cargo.toml file, not a directory: " + manifest
            )
    else:
        var found = _ws_manifest_from_exe(exe)
        if not found:
            raise CliError.new(
                "could not locate `rune-capture-viewer` or a trusted Rune workspace Cargo.toml; pass --viewer-bin <path>, set RUNE_CAPTURE_VIEWER, or pass --manifest-path <Cargo.toml>"
            )
        manifest = found.value()
    var manifest_dir = _parent_dir(manifest)
    if not manifest_dir:
        raise CliError.new(
            "could not determine workspace directory for manifest " + manifest
        )

    var args = List[String]()
    args.append("run")
    args.append("--manifest-path")
    args.append(manifest)
    args.append("-p")
    args.append("rune")
    args.append("--example")
    args.append("runecap_viewer")
    args.append("--")
    args.append("--")
    args.append(abs_capture)
    return ViewerLaunchPlan(
        String("cargo"), args^, abs_capture, Optional[String](manifest_dir.value())
    )


def _launch_json(plan: ViewerLaunchPlan) -> Value:
    """The `launch` object of the `--json` dry run: program, args and currentDir."""
    var ak = List[Value]()
    for a in plan.args:
        ak.append(Value.string(a))
    var keys = List[String]()
    var items = List[Value]()
    keys.append("program")
    items.append(Value.string(plan.program))
    keys.append("args")
    items.append(Value.array(ak^))
    keys.append("currentDir")
    if plan.current_dir:
        items.append(Value.string(plan.current_dir.value()))
    else:
        items.append(Value.null())
    return sorted_object(keys^, items^)


def _joined(args: List[String]) -> String:
    var out = String()
    for k in range(len(args)):
        if k > 0:
            out += " "
        out += args[k]
    return out


def run_view(opts: CaptureViewArgs) raises CliError:
    """Rust `run_view`: validates the `.runecap` file, resolves the viewer, and launches it
    (or prints the validated launch plan with `--dry-run`, as JSON with `--json`)."""
    var decoded: DecodedRunecap
    try:
        decoded = read_file(opts.path)
    except e:
        raise CliError.new(String(e))
    var abs_capture = _absolutize(opts.path)
    var plan = resolve_launch_plan(abs_capture, opts.viewer_bin, opts.manifest_path)
    var first_bad = find_first_bad_frame(decoded.payload)

    if opts.dry_run:
        if opts.json:
            var keys = List[String]()
            var items = List[Value]()
            keys.append("capturePath")
            items.append(Value.string(plan.capture_path))
            keys.append("version")
            items.append(Value.from_u64(UInt64(decoded.header.version)))
            keys.append("bytes")
            items.append(Value.from_u64(UInt64(decoded.total_bytes)))
            keys.append("retainedFrames")
            items.append(Value.from_u64(UInt64(decoded.header.frame_count)))
            keys.append("privacyStrict")
            items.append(Value.boolean(decoded.header.is_privacy_strict()))
            keys.append("truncated")
            items.append(Value.boolean(decoded.header.is_truncated()))
            keys.append("firstBadFrame")
            if first_bad:
                items.append(first_bad.value().copy())
            else:
                items.append(Value.null())
            keys.append("launch")
            items.append(_launch_json(plan))
            try:
                write_pretty_stdout(sorted_object(keys^, items^), "failed to serialize launch plan")
            except e:
                raise CliError.new(String(e))
        else:
            print(plan.program + " " + _joined(plan.args))
        return

    var argv = List[String]()
    argv.append(plan.program)
    for a in plan.args:
        argv.append(a)
    var status: Int32
    try:
        status = run_inherit(argv, List[String](), List[Tuple[String, String]](), plan.current_dir)
    except e:
        raise CliError.new("failed to launch capture viewer (" + plan.program + "): " + String(e))
    var code = status_exit_code(status)
    if code:
        if code.value() != 0:
            raise CliError.with_code(
                "capture viewer exited with status " + String(Int(code.value())), code.value()
            )
        return
    raise CliError.with_code("capture viewer exited with status 1", 1)
