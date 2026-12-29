# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Argument parsers for `rune inspect <subcommand>`.

Deviations from Rust:
- `parse_inspect` returns `Optional[InspectCommand]`: `None` stands for Rust's
  `Command::Help(Some("inspect"))`. `Command` has no `Inspect` variant until part 144.22, so the
  wrap into `Command` is left to that part's dispatch.
- The subcommand loops take no closures (Mojo 1.3). Each parser runs its own `while` loop: it calls
  `CommonFlags.try_consume` first, then matches its own flags in the `TRY_NOT_COMMON` branch. The
  `i += 1` at the end of the loop is the same as Rust's `parse_loop`.
- `parse_simple` takes the subcommand name instead of a `build` closure.
- `Option<PathBuf>` is `Optional[String]`; `u32` and `usize` values are parsed with the digit
  parser in flags.mojo (Rust `str::parse` rules: ASCII digits, no sign, overflow rejected).
"""

from rune_cli.args.mod import usage_fmt
from rune_cli.inspect.args import (
    InspectA11yAuditArgs,
    InspectActionArgs,
    InspectActionTarget,
    InspectCallArgs,
    InspectCaptureSaveArgs,
    InspectClockArgs,
    InspectCommand,
    InspectHelloArgs,
    InspectInputArgs,
    InspectJsonSource,
    InspectMcpArgs,
    InspectSnapArgs,
    InspectTreeArgs,
    InspectTreeDiffArgs,
    InspectWaitArgs,
    InspectWindowsArgs,
)
from rune_cli.args.flags import parse_bool_flag, split_flag, value_or_next
from rune_cli.lib import CliError
from rune_cli.inspect.parse.flags import (
    TRY_CONSUMED,
    TRY_HELP,
    TRY_NOT_COMMON,
    CommonFlags,
    FlagSpec,
    invalid_value,
    next_non_empty,
    parse_digits_u64,
    parse_file_source,
    parse_range_f64,
    parse_rect_flag,
    parse_u64_flag,
    push_allow_keys,
    reject_inline,
    set_json_source,
    set_positional_path,
    spec_all,
    spec_none,
    spec_window,
    spec_window_timeout,
    unknown_arg,
)

comptime MAX_CLOCK_ADVANCE_S: Float64 = 60.0


def _valid_semantic_actions() -> List[String]:
    return ["click", "focus", "expand", "collapse", "increment", "decrement", "scrollIntoView", "contextMenu", "custom"]


def _valid_a11y_audit_rules() -> List[String]:
    return [
        "unnamed-control",
        "focus-role-mismatch",
        "small-target",
        "unnamed-image",
        "label-in-name-mismatch",
        "duplicate-sibling-name",
        "low-text-contrast",
    ]


def _contains(items: List[String], s: String) -> Bool:
    for k in range(len(items)):
        if items[k] == s:
            return True
    return False


def _join(items: List[String], sep: String) -> String:
    var out = String("")
    for k in range(len(items)):
        if k > 0:
            out += sep
        out += items[k]
    return out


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


def _tail_from(args: List[String], start: Int) -> List[String]:
    var out = List[String]()
    for k in range(start, len(args)):
        out.append(args[k])
    return out^


def _some(var c: InspectCommand) -> Optional[InspectCommand]:
    return Optional[InspectCommand](c^)


def _trim_ws(s: String) -> String:
    var bytes = s.as_bytes()
    var lo = 0
    var hi = len(bytes)
    while lo < hi and (bytes[lo] == 32 or bytes[lo] == 9):
        lo += 1
    while hi > lo and (bytes[hi - 1] == 32 or bytes[hi - 1] == 9):
        hi -= 1
    return String(s[byte=lo:hi])


def parse_inspect(args: List[String]) raises CliError -> Optional[InspectCommand]:
    """Rust `parse_inspect`. `None` means help."""
    var pre_socket: Optional[String] = None
    var pre_compact = False
    var i = 0
    while i < len(args):
        var sp = split_flag(args[i])
        var flag = sp[0]
        var inline = sp[1]
        if flag == "-h" or flag == "--help":
            return None
        elif flag == "--socket":
            pre_socket = _val(args, i, "--socket", inline)
        elif flag == "--compact":
            reject_inline("--compact", inline)
            pre_compact = True
        elif flag.startswith("-"):
            raise usage_fmt("unknown flag for `rune inspect`: " + flag)
        else:
            break
        i += 1

    if i >= len(args):
        return None
    var sub = args[i]
    var tail = _tail_from(args, i + 1)

    if sub == "-h" or sub == "--help":
        return None
    elif sub == "mcp":
        return parse_mcp(tail, pre_socket, pre_compact)
    elif sub == "hello":
        return parse_simple(tail, pre_socket, pre_compact, "hello")
    elif sub == "windows":
        return parse_simple(tail, pre_socket, pre_compact, "windows")
    elif sub == "tree":
        return parse_tree(tail, pre_socket, pre_compact)
    elif sub == "tree-diff":
        return parse_tree_diff(tail, pre_socket, pre_compact)
    elif sub == "a11y-audit":
        return parse_a11y_audit(tail, pre_socket, pre_compact)
    elif sub == "action":
        return parse_action(tail, pre_socket, pre_compact)
    elif sub == "input":
        return parse_input(tail, pre_socket, pre_compact)
    elif sub == "snap":
        return parse_snap(tail, pre_socket, pre_compact)
    elif sub == "capture-save":
        return parse_capture_save(tail, pre_socket, pre_compact)
    elif sub == "wait":
        return parse_wait(tail, pre_socket, pre_compact)
    elif sub == "clock":
        return parse_clock(tail, pre_socket, pre_compact)
    elif sub == "call":
        return parse_call(tail, pre_socket, pre_compact)
    raise usage_fmt(
        "unknown `rune inspect` subcommand '"
        + sub
        + "'; expected: mcp, hello, windows, tree, tree-diff, a11y-audit, action, input, snap, capture-save, wait, clock, call"
    )


def parse_mcp(tail: List[String], socket: Optional[String], pre_compact: Bool) raises CliError -> Optional[InspectCommand]:
    if pre_compact:
        raise CliError.usage("--compact is not supported by `rune inspect mcp`")
    var sock = socket
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        if flag == "-h" or flag == "--help":
            return None
        elif flag == "--socket":
            sock = _val(tail, i, "--socket", inline)
        else:
            raise unknown_arg("mcp", flag)
        i += 1
    if not sock:
        raise CliError.usage("`rune inspect mcp` requires --socket <path>")
    return _some(InspectCommand.Mcp(InspectMcpArgs(sock.value())))


def parse_simple(tail: List[String], socket: Optional[String], compact: Bool, sub: String) raises CliError -> Optional[InspectCommand]:
    """`hello` and `windows`: common flags only."""
    var common = CommonFlags(socket, compact)
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_none())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            raise unknown_arg(sub, flag)
        i += 1
    var sock = common.require_socket(sub)
    if sub == "hello":
        return _some(InspectCommand.Hello(InspectHelloArgs(sock, common.compact)))
    return _some(InspectCommand.Windows(InspectWindowsArgs(sock, common.compact)))


def parse_tree(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_window())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            raise unknown_arg("tree", flag)
        i += 1
    return _some(
        InspectCommand.Tree(
            InspectTreeArgs(common.require_socket("tree"), common.window, common.compact)
        )
    )


def parse_tree_diff(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var since_revision: Optional[UInt64] = None
    var allow_keys = List[String]()
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_window())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--since-revision" or flag == "--since":
                since_revision = parse_u64_flag(flag, _val(tail, i, flag, inline))
            elif flag == "--allow-key":
                push_allow_keys(allow_keys, _val(tail, i, flag, inline))
            else:
                raise unknown_arg("tree-diff", flag)
        i += 1
    return _some(
        InspectCommand.TreeDiff(
            InspectTreeDiffArgs(
                common.require_socket("tree-diff"), common.window, since_revision, allow_keys^, common.compact
            )
        )
    )


def push_audit_rules(mut out: List[String], flag: String, raw: String) raises CliError:
    """Rust `push_audit_rules`: comma-separated rule names, each checked against the known set."""
    var before = len(out)
    var valid = _valid_a11y_audit_rules()
    for piece in raw.split(","):
        var part = _trim_ws(String(piece))
        if part.byte_length() == 0:
            continue
        if not _contains(valid, part):
            raise usage_fmt("invalid " + flag + " '" + part + "'; expected one of: " + _join(valid, ", "))
        out.append(part)
    if len(out) == before:
        raise usage_fmt(flag + " requires at least one rule name")


def parse_a11y_audit(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var contrast = False
    var min_target_size: Optional[Float32] = None
    var disable = List[String]()
    var allow_keys = List[String]()
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_window())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--contrast":
                reject_inline("--contrast", inline)
                contrast = True
            elif flag == "--min-target" or flag == "--min-target-size":
                var raw = _val(tail, i, flag, inline)
                var val: Float64
                try:
                    val = Float64(raw)
                except:
                    raise invalid_value(flag, raw, "expected finite non-negative number in points")
                if not (val == val and val - val == 0.0) or val < 0.0:
                    raise invalid_value(flag, raw, "expected finite non-negative number in points")
                min_target_size = Optional[Float32](Float32(val))
            elif flag == "--disable":
                push_audit_rules(disable, flag, _val(tail, i, flag, inline))
            elif flag == "--allow-key":
                push_allow_keys(allow_keys, _val(tail, i, flag, inline))
            else:
                raise unknown_arg("a11y-audit", flag)
        i += 1
    return _some(
        InspectCommand.A11yAudit(
            InspectA11yAuditArgs(
                common.require_socket("a11y-audit"),
                common.window,
                contrast,
                min_target_size,
                disable^,
                allow_keys^,
                common.compact,
            )
        )
    )


def parse_action(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var revision: Optional[UInt64] = None
    var node_id: Optional[UInt32] = None
    var key: Optional[String] = None
    var action: Optional[String] = None
    var custom_id: Optional[String] = None
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_all())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--revision":
                revision = parse_u64_flag(flag, _val(tail, i, flag, inline))
            elif flag == "--node-id":
                var v = _val(tail, i, flag, inline)
                var parsed = parse_digits_u64(v)
                if not parsed or parsed.value() > 4294967295:
                    raise invalid_value("--node-id", v, "expected positive integer")
                if parsed.value() == 0:
                    raise CliError.usage("invalid --node-id '0': expected positive integer >= 1")
                node_id = Optional[UInt32](UInt32(parsed.value()))
            elif flag == "--key":
                key = next_non_empty(tail, i, flag, inline)
            elif flag == "--action":
                action = _val(tail, i, flag, inline)
            elif flag == "--custom-id":
                custom_id = next_non_empty(tail, i, flag, inline)
            elif flag.startswith("-"):
                raise unknown_arg("action", flag)
            else:
                if action:
                    raise usage_fmt("unexpected extra argument for `rune inspect action`: " + flag)
                action = flag
        i += 1

    var sock = common.require_socket("action")
    if not revision:
        raise CliError.usage("`rune inspect action` requires --revision <n>")
    var target: InspectActionTarget
    if node_id and not key:
        target = InspectActionTarget.NodeId(node_id.value())
    elif key and not node_id:
        target = InspectActionTarget.Key(key.value())
    elif node_id and key:
        raise CliError.usage("`rune inspect action` accepts either --node-id or --key, not both")
    else:
        raise CliError.usage("`rune inspect action` requires either --node-id <id> or --key <key>")
    var valid = _valid_semantic_actions()
    if not action:
        raise usage_fmt("`rune inspect action` requires an action name (" + _join(valid, ", ") + ")")
    var act = action.value()
    if not _contains(valid, act):
        raise usage_fmt("unknown action '" + act + "'; expected one of: " + _join(valid, ", "))
    if act == "custom" and not custom_id:
        raise CliError.usage("`rune inspect action custom` requires --custom-id <id>")

    return _some(
        InspectCommand.Action(
            InspectActionArgs(
                sock,
                common.window,
                revision.value(),
                target^,
                act,
                custom_id,
                common.await_frame,
                common.timeout,
                common.compact,
            )
        )
    )


def parse_input(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var source: Optional[InspectJsonSource] = None
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_all())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "-f" or flag == "--file":
                set_json_source(source, parse_file_source(_val(tail, i, flag, inline)), "input")
            elif flag == "--stdin":
                reject_inline("--stdin", inline)
                set_json_source(source, InspectJsonSource.Stdin(), "input")
            elif flag.startswith("-"):
                raise unknown_arg("input", flag)
            else:
                set_json_source(source, InspectJsonSource.Inline(flag), "input")
        i += 1

    var sock = common.require_socket("input")
    if not source:
        raise CliError.usage("`rune inspect input` requires <events-json>, --file <path>, or --stdin")
    return _some(
        InspectCommand.Input(
            InspectInputArgs(sock, common.window, source.value().copy(), common.await_frame, common.timeout, common.compact)
        )
    )


def parse_snap(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var out: Optional[String] = None
    var rect: Optional[SIMD[DType.float32, 4]] = None
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_window())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--out":
                out = next_non_empty(tail, i, flag, inline)
            elif flag == "--rect":
                rect = Optional[SIMD[DType.float32, 4]](parse_rect_flag(_val(tail, i, flag, inline)))
            elif flag.startswith("-"):
                raise unknown_arg("snap", flag)
            else:
                set_positional_path(out, flag, "snap")
        i += 1

    var sock = common.require_socket("snap")
    if not out:
        raise CliError.usage("`rune inspect snap` requires an output path (<out.png> or --out <path>)")
    return _some(InspectCommand.Snap(InspectSnapArgs(sock, out.value(), common.window, rect, common.compact)))


def parse_capture_save(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var out: Optional[String] = None
    var max_bytes: Optional[Int] = None
    var build_id: Optional[String] = None
    var allow_keys = List[String]()
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_window())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--out":
                out = next_non_empty(tail, i, flag, inline)
            elif flag == "--max-bytes":
                var v = _val(tail, i, flag, inline)
                var parsed = parse_digits_u64(v)
                if not parsed:
                    raise invalid_value("--max-bytes", v, "expected integer")
                max_bytes = Optional[Int](Int(parsed.value()))
            elif flag == "--build-id":
                build_id = next_non_empty(tail, i, flag, inline)
            elif flag == "--allow-key":
                push_allow_keys(allow_keys, _val(tail, i, flag, inline))
            elif flag.startswith("-"):
                raise unknown_arg("capture-save", flag)
            else:
                set_positional_path(out, flag, "capture-save")
        i += 1

    var sock = common.require_socket("capture-save")
    if not out:
        raise CliError.usage("`rune inspect capture-save` requires an output path (<out.runecap> or --out <path>)")
    return _some(
        InspectCommand.CaptureSave(
            InspectCaptureSaveArgs(
                sock, out.value(), common.window, max_bytes, build_id, allow_keys^, common.compact
            )
        )
    )


def parse_wait(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var key: Optional[String] = None
    var text: Optional[String] = None
    var idle = False
    var frame: Optional[UInt64] = None
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_window_timeout())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--key":
                key = next_non_empty(tail, i, flag, inline)
            elif flag == "--text":
                text = next_non_empty(tail, i, flag, inline)
            elif flag == "--idle":
                if inline:
                    idle = _bool("--idle", inline.value())
                else:
                    idle = True
            elif flag == "--frame":
                frame = parse_u64_flag(flag, _val(tail, i, flag, inline))
            else:
                raise unknown_arg("wait", flag)
        i += 1

    var sock = common.require_socket("wait")
    if not key and not text and not idle and not frame:
        raise CliError.usage(
            "`rune inspect wait` requires at least one condition: --key, --text, --idle, or --frame"
        )
    return _some(
        InspectCommand.Wait(
            InspectWaitArgs(sock, common.window, key, text, idle, frame, common.timeout, common.compact)
        )
    )


def parse_clock(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var mode: Optional[String] = None
    var advance: Optional[Float64] = None
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_all())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--mode":
                var v = _val(tail, i, flag, inline)
                if not (v == "wall" or v == "virtual"):
                    raise invalid_value("--mode", v, "expected 'wall' or 'virtual'")
                mode = v
            elif flag == "--advance":
                advance = parse_range_f64("--advance", _val(tail, i, flag, inline), MAX_CLOCK_ADVANCE_S)
            else:
                raise unknown_arg("clock", flag)
        i += 1

    var sock = common.require_socket("clock")
    if mode and mode.value() == "wall" and advance:
        raise CliError.usage("`rune inspect clock` cannot combine --mode wall with --advance")
    return _some(
        InspectCommand.Clock(
            InspectClockArgs(
                sock, common.window, mode, advance, common.await_frame, common.timeout, common.compact
            )
        )
    )


def parse_call(tail: List[String], socket: Optional[String], compact: Bool) raises CliError -> Optional[InspectCommand]:
    var common = CommonFlags(socket, compact)
    var method: Optional[String] = None
    var params: Optional[InspectJsonSource] = None
    var i = 0
    while i < len(tail):
        var sp = split_flag(tail[i])
        var flag = sp[0]
        var inline = sp[1]
        var c = common.try_consume(tail, i, flag, inline, spec_none())
        if c == TRY_HELP:
            return None
        if c == TRY_NOT_COMMON:
            if flag == "--params":
                var v = _val(tail, i, flag, inline)
                set_json_source(params, InspectJsonSource.Inline(v), "call")
            elif flag == "-f" or flag == "--file":
                set_json_source(params, parse_file_source(_val(tail, i, flag, inline)), "call")
            elif flag == "--stdin":
                reject_inline("--stdin", inline)
                set_json_source(params, InspectJsonSource.Stdin(), "call")
            elif flag.startswith("-"):
                raise unknown_arg("call", flag)
            else:
                if not method:
                    if flag.byte_length() == 0:
                        raise CliError.usage("`rune inspect call` method name must not be empty")
                    method = flag
                else:
                    set_json_source(params, InspectJsonSource.Inline(flag), "call")
        i += 1

    var sock = common.require_socket("call")
    if not method:
        raise CliError.usage("`rune inspect call` requires a <method> name")
    return _some(InspectCommand.Call(InspectCallArgs(sock, method.value(), params^, common.compact)))
