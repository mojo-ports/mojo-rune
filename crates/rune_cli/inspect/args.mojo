# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect/args.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed CLI argument structures and help text for `rune inspect`.

Deviations from Rust:
- `PathBuf` is `String`; `Option<T>` is `Optional[T]`; `Vec<T>` is `List[T]`; `[f32; 4]` is a SIMD lane.
- Rust `#[derive(Debug)]` is ported as a `debug()` method per type that prints the same text as the
  Rust Debug output for the values used in the golden test (strings are quoted, not escaped).
- Payload enums are `union`s with positional payloads (see PORTING.md).
"""


def _q(s: String) -> String:
    return '"' + s + '"'


def _opt_str(o: Optional[String]) -> String:
    if o:
        return "Some(" + _q(o.value()) + ")"
    return "None"


def _opt_f32(o: Optional[Float32]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def _opt_f64(o: Optional[Float64]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def _opt_u64(o: Optional[UInt64]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def _opt_int(o: Optional[Int]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def _opt_bool(o: Optional[Bool]) -> String:
    if o:
        return "Some(" + _b(o.value()) + ")"
    return "None"


def _opt_rect(o: Optional[SIMD[DType.float32, 4]]) -> String:
    if o:
        return "Some(" + _rect(o.value()) + ")"
    return "None"


def _opt_src(o: Optional[InspectJsonSource]) -> String:
    if o:
        return "Some(" + o.value().debug() + ")"
    return "None"


def _list_str(l: List[String]) -> String:
    var out = String("[")
    for i in range(len(l)):
        if i > 0:
            out += ", "
        out += _q(l[i])
    return out + "]"


def _rect(r: SIMD[DType.float32, 4]) -> String:
    return "[" + String(r[0]) + ", " + String(r[1]) + ", " + String(r[2]) + ", " + String(r[3]) + "]"


def _b(v: Bool) -> String:
    return "true" if v else "false"


@fieldwise_init
struct InspectMcpArgs(Copyable, Movable):
    var socket: String

    def debug(self) -> String:
        return "InspectMcpArgs { socket: " + _q(self.socket) + " }"


@fieldwise_init
struct InspectHelloArgs(Copyable, Movable):
    var socket: String
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectHelloArgs { socket: " + _q(self.socket) + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectWindowsArgs(Copyable, Movable):
    var socket: String
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectWindowsArgs { socket: " + _q(self.socket) + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectTreeArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectTreeArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectTreeDiffArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var since_revision: Optional[UInt64]
    var allow_keys: List[String]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectTreeDiffArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", since_revision: " + _opt_u64(self.since_revision)
            + ", allow_keys: " + _list_str(self.allow_keys)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectA11yAuditArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var contrast: Bool
    var min_target_size: Optional[Float32]
    var disable: List[String]
    var allow_keys: List[String]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectA11yAuditArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", contrast: " + _b(self.contrast)
            + ", min_target_size: " + _opt_f32(self.min_target_size)
            + ", disable: " + _list_str(self.disable)
            + ", allow_keys: " + _list_str(self.allow_keys)
            + ", compact: " + _b(self.compact) + " }"
        )


union InspectActionTarget(Copyable):
    case NodeId(UInt32)
    case Key(String)

    def debug(self) -> String:
        match self:
            case InspectActionTarget.NodeId(id):
                return "NodeId(" + String(id) + ")"
            case InspectActionTarget.Key(k):
                return "Key(" + _q(k) + ")"


@fieldwise_init
struct InspectActionArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var revision: UInt64
    var target: InspectActionTarget
    var action: String
    var custom_id: Optional[String]
    var await_frame: Optional[Bool]
    var timeout: Optional[Float64]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectActionArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", revision: " + String(self.revision)
            + ", target: " + self.target.debug()
            + ", action: " + _q(self.action)
            + ", custom_id: " + _opt_str(self.custom_id)
            + ", await_frame: " + _opt_bool(self.await_frame)
            + ", timeout: " + _opt_f64(self.timeout)
            + ", compact: " + _b(self.compact) + " }"
        )


union InspectJsonSource(Copyable):
    case Inline(String)
    case File(String)
    case Stdin()

    def debug(self) -> String:
        match self:
            case InspectJsonSource.Inline(s):
                return "Inline(" + _q(s) + ")"
            case InspectJsonSource.File(p):
                return "File(" + _q(p) + ")"
            case InspectJsonSource.Stdin():
                return "Stdin"


@fieldwise_init
struct InspectInputArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var source: InspectJsonSource
    var await_frame: Optional[Bool]
    var timeout: Optional[Float64]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectInputArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", source: " + self.source.debug()
            + ", await_frame: " + _opt_bool(self.await_frame)
            + ", timeout: " + _opt_f64(self.timeout)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectSnapArgs(Copyable, Movable):
    var socket: String
    var out: String
    var window: Optional[String]
    var rect: Optional[SIMD[DType.float32, 4]]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectSnapArgs { socket: " + _q(self.socket) + ", out: " + _q(self.out)
            + ", window: " + _opt_str(self.window)
            + ", rect: " + _opt_rect(self.rect)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectCaptureSaveArgs(Copyable, Movable):
    var socket: String
    var out: String
    var window: Optional[String]
    var max_bytes: Optional[Int]
    var build_id: Optional[String]
    var allow_keys: List[String]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectCaptureSaveArgs { socket: " + _q(self.socket) + ", out: " + _q(self.out)
            + ", window: " + _opt_str(self.window)
            + ", max_bytes: " + _opt_int(self.max_bytes)
            + ", build_id: " + _opt_str(self.build_id)
            + ", allow_keys: " + _list_str(self.allow_keys)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectWaitArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var key: Optional[String]
    var text: Optional[String]
    var idle: Bool
    var frame: Optional[UInt64]
    var timeout: Optional[Float64]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectWaitArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", key: " + _opt_str(self.key)
            + ", text: " + _opt_str(self.text)
            + ", idle: " + _b(self.idle)
            + ", frame: " + _opt_u64(self.frame)
            + ", timeout: " + _opt_f64(self.timeout)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectClockArgs(Copyable, Movable):
    var socket: String
    var window: Optional[String]
    var mode: Optional[String]
    var advance: Optional[Float64]
    var await_frame: Optional[Bool]
    var timeout: Optional[Float64]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectClockArgs { socket: " + _q(self.socket) + ", window: " + _opt_str(self.window)
            + ", mode: " + _opt_str(self.mode)
            + ", advance: " + _opt_f64(self.advance)
            + ", await_frame: " + _opt_bool(self.await_frame)
            + ", timeout: " + _opt_f64(self.timeout)
            + ", compact: " + _b(self.compact) + " }"
        )


@fieldwise_init
struct InspectCallArgs(Copyable, Movable):
    var socket: String
    var method: String
    var params: Optional[InspectJsonSource]
    var compact: Bool

    def debug(self) -> String:
        return (
            "InspectCallArgs { socket: " + _q(self.socket) + ", method: " + _q(self.method)
            + ", params: " + _opt_src(self.params)
            + ", compact: " + _b(self.compact) + " }"
        )


union InspectCommand(Copyable):
    case Mcp(InspectMcpArgs)
    case Hello(InspectHelloArgs)
    case Windows(InspectWindowsArgs)
    case Tree(InspectTreeArgs)
    case TreeDiff(InspectTreeDiffArgs)
    case A11yAudit(InspectA11yAuditArgs)
    case Action(InspectActionArgs)
    case Input(InspectInputArgs)
    case Snap(InspectSnapArgs)
    case CaptureSave(InspectCaptureSaveArgs)
    case Wait(InspectWaitArgs)
    case Clock(InspectClockArgs)
    case Call(InspectCallArgs)

    def debug(self) -> String:
        match self:
            case InspectCommand.Mcp(a):
                return "Mcp(" + a.debug() + ")"
            case InspectCommand.Hello(a):
                return "Hello(" + a.debug() + ")"
            case InspectCommand.Windows(a):
                return "Windows(" + a.debug() + ")"
            case InspectCommand.Tree(a):
                return "Tree(" + a.debug() + ")"
            case InspectCommand.TreeDiff(a):
                return "TreeDiff(" + a.debug() + ")"
            case InspectCommand.A11yAudit(a):
                return "A11yAudit(" + a.debug() + ")"
            case InspectCommand.Action(a):
                return "Action(" + a.debug() + ")"
            case InspectCommand.Input(a):
                return "Input(" + a.debug() + ")"
            case InspectCommand.Snap(a):
                return "Snap(" + a.debug() + ")"
            case InspectCommand.CaptureSave(a):
                return "CaptureSave(" + a.debug() + ")"
            case InspectCommand.Wait(a):
                return "Wait(" + a.debug() + ")"
            case InspectCommand.Clock(a):
                return "Clock(" + a.debug() + ")"
            case InspectCommand.Call(a):
                return "Call(" + a.debug() + ")"


comptime INSPECT_HELP: String = """Live inspector CLI and MCP adapter over Unix sockets and Windows named pipes.

Usage:
  rune inspect [--socket <path>] <subcommand> [options]

Subcommands:
  mcp           Run stdio MCP JSON-RPC 2.0 adapter over the inspect socket
  hello         Query protocol version, transport, supported methods, and windows
  windows       List open windows with frame counts, revisions, and clock mode
  tree          Dump a window's element tree and record its semantic revision
  tree-diff     Return an incremental privacy-safe semantic tree delta
  a11y-audit    Audit a window's accessibility tree for WCAG 2.2 AA issues
  action        Dispatch a revision-fenced semantic accessibility action
  input         Inject synthetic pointer, wheel, keyboard, text, IME, or file events
  snap          Capture a window PNG screenshot off the UI thread
  capture-save  Save a bounded privacy-safe .runecap diagnostic bundle
  wait          Wait for a deterministic element, text, idle, or frame condition
  clock         Inspect, switch, or advance a window's virtual frame clock
  call          Send a raw JSON-RPC 2.0 method and JSON object params

Common options:
  --socket <path>         Unix socket path or Windows named pipe (\\\\.\\pipe\\<name>)
  --compact               Print single-line compact JSON instead of pretty JSON
  -h, --help              Show this help message

Subcommand options:
  tree:          [--window <key>]
  tree-diff:     [--window <key>] [--since-revision <n>] [--allow-key <k>...]
  a11y-audit:    [--window <key>] [--contrast] [--min-target <pt>] [--disable <rule>...]
                 [--allow-key <k>...]
  action:        --revision <n> (--node-id <id> | --key <key>) <action>
                 [--custom-id <id>] [--window <key>] [--no-await-frame] [--timeout <s>]
  input:         (<events-json> | --file <path> | --stdin) [--window <key>]
                 [--no-await-frame] [--timeout <s>]
  snap:          <out.png> [--window <key>] [--rect X,Y,W,H]
  capture-save:  <out.runecap> [--window <key>] [--max-bytes <n>] [--build-id <id>]
                 [--allow-key <k>...]
  wait:          [--window <key>] [--key <key>] [--text <substr>] [--idle]
                 [--frame <n>] [--timeout <s>]
  clock:         [--window <key>] [--mode <wall|virtual>] [--advance <s>]
                 [--no-await-frame] [--timeout <s>]
  call:          <method> [<params-json> | --params <json> | --file <path> | --stdin]

Notes:
  Prints the JSON-RPC result to stdout and exits non-zero on transport or JSON-RPC errors.
"""
