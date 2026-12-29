# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/args/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Argument types of the `rune` CLI (the structs and enums declared in args/mod.rs).

Deviations from Rust:
- `PathBuf` is `String`; `Option<T>` is `Optional[T]`; `Vec<T>` is `List[T]`.
- `DevMode::parse` and `DevMode::as_str` are the free functions `dev_mode_parse` and `dev_mode_as_str`.
- `#[derive(Debug, PartialEq)]` is not ported: no upstream test reads these values (args/mod.rs has 0 test lines).
- `usage_fmt` (CliError code 2) and `error_fmt` (code 1) return `CliError`; Rust's `format_args!` is a `String`.
- `Command` is a `union` (Rust enum). Its payloads are the args structs of this file plus `PreviewArgs`
  and `BundleArgs`, which live in preview/cli_args.mojo and shared_types_144_8.mojo so that this module
  never imports a parser module. `External(ExternalArgs)` is in the union (ExternalArgs lives in external.mojo,
  which does not import args/). `Inspect(InspectCommand)` is in the union (InspectCommand lives in
  inspect/args.mojo, which imports nothing, so there is no cycle). Variants not ported: `Android` / `Split`,
  which are out of the rune-cli port (plan line 11673).
- The dispatch `parse` / `parse_os*` lives in args/commands.mojo (part 144.11), because it imports the
  parsers, which import this module; the Mojo import graph has no cycle that way.
- The `pub use` re-exports of `crate::inspect` are not repeated here; import `InspectCommand` from
  `rune_cli.inspect.args` directly.
"""

from rune_cli.lib import CliError
from rune_cli.external import ExternalArgs
from rune_cli.inspect.args import InspectCommand
from rune_cli.preview.cli_args import PreviewArgs
from rune_cli.shared_types_144_8 import BundleArgs


def usage_fmt(message: String) -> CliError:
    """Rust `usage_fmt`: a CliError with exit code 2."""
    return CliError.usage(message)


def error_fmt(message: String) -> CliError:
    """Rust `error_fmt`: a CliError with exit code 1."""
    return CliError.new(message)


enum DevMode(Copyable, ImplicitlyCopyable, Equatable):
    case Auto
    case Cdylib
    case Hot
    case Restart


def dev_mode_parse(value: String) raises -> DevMode:
    """Rust `DevMode::parse`: accepts auto, cdylib, hot or restart."""
    if value == "auto":
        return DevMode.Auto
    if value == "cdylib":
        return DevMode.Cdylib
    if value == "hot":
        return DevMode.Hot
    if value == "restart":
        return DevMode.Restart
    raise Error(
        "invalid --mode '" + value + "'; expected one of: auto, cdylib, hot, restart"
    )


def dev_mode_as_str(mode: DevMode) -> String:
    """Rust `DevMode::as_str`."""
    if mode == DevMode.Auto:
        return "auto"
    if mode == DevMode.Cdylib:
        return "cdylib"
    if mode == DevMode.Hot:
        return "hot"
    return "restart"


struct NewArgs(Copyable, Movable):
    var target: String
    var name: Optional[String]
    var rev: Optional[String]
    var git: Optional[String]
    var rune_path: Optional[String]
    var android: Bool
    var force: Bool
    var no_git: Bool
    var no_lockfile: Bool

    def __init__(out self, target: String):
        self.target = target
        self.name = None
        self.rev = None
        self.git = None
        self.rune_path = None
        self.android = False
        self.force = False
        self.no_git = False
        self.no_lockfile = False


struct DevArgs(Copyable, Movable):
    var manifest_path: Optional[String]
    var package: Optional[String]
    var bin: Optional[String]
    var features: List[String]
    var patch: List[String]
    var port: Optional[UInt16]
    var mode: Optional[DevMode]
    var interactive: Optional[Bool]
    var jobs: Optional[Int]
    var target_dir: Optional[String]
    var app_args: List[String]

    def __init__(out self):
        self.manifest_path = None
        self.package = None
        self.bin = None
        self.features = List[String]()
        self.patch = List[String]()
        self.port = None
        self.mode = None
        self.interactive = None
        self.jobs = None
        self.target_dir = None
        self.app_args = List[String]()


struct CheckArgs(Copyable, Movable):
    var manifest_path: Optional[String]
    var lock_path: Optional[String]
    var rune_manifest: Optional[String]
    var wasm_bindgen_cli: Optional[String]
    var pins_only: Bool
    var cargo_args: List[String]

    def __init__(out self):
        self.manifest_path = None
        self.lock_path = None
        self.rune_manifest = None
        self.wasm_bindgen_cli = None
        self.pins_only = False
        self.cargo_args = List[String]()


struct SyncArgs(Copyable, Movable):
    """Options for `rune pins sync`."""

    var manifest_path: Optional[String]
    var rev: Optional[String]
    var rune_manifest: Optional[String]
    var from_peer: Optional[String]
    var peer_rev: Optional[String]
    var dry_run: Bool
    var no_lock: Bool

    def __init__(out self):
        self.manifest_path = None
        self.rev = None
        self.rune_manifest = None
        self.from_peer = None
        self.peer_rev = None
        self.dry_run = False
        self.no_lock = False


struct DoctorArgs(Copyable, Movable):
    var manifest_path: Optional[String]
    var rune_manifest: Optional[String]

    def __init__(out self):
        self.manifest_path = None
        self.rune_manifest = None


@fieldwise_init
struct CaptureInspectArgs(Copyable, Movable):
    var path: String
    var json: Bool


@fieldwise_init
struct CaptureDiffArgs(Copyable, Movable):
    var base: String
    var other: String
    var json: Bool


@fieldwise_init
struct CaptureSaveArgs(Copyable, Movable):
    var socket: String
    var out: String
    var window: Optional[String]
    var max_bytes: Optional[Int]
    var build_id: Optional[String]
    var json: Bool


@fieldwise_init
struct CaptureViewArgs(Copyable, Movable):
    var path: String
    var viewer_bin: Optional[String]
    var manifest_path: Optional[String]
    var dry_run: Bool
    var json: Bool


union CaptureCommand(Copyable):
    case Inspect(CaptureInspectArgs)
    case Diff(CaptureDiffArgs)
    case Save(CaptureSaveArgs)
    case View(CaptureViewArgs)


@fieldwise_init
struct ReplayArgs(Copyable, Movable):
    var plan: String
    var actual_revisions: Optional[String]
    var validate_only: Bool
    var json: Bool


union Command(Copyable):
    """Rust `Command`: the parsed subcommand. Parsers that build it live in args/commands.mojo and
    args/capture.mojo; `Android` and `Split` are out of the port (see the module docstring)."""

    case New(NewArgs)
    case Dev(DevArgs)
    case Check(CheckArgs)
    case PinsSync(SyncArgs)
    case Doctor(DoctorArgs)
    case Preview(PreviewArgs)
    case Capture(CaptureCommand)
    case Replay(ReplayArgs)
    case Inspect(InspectCommand)
    case Bundle(BundleArgs)
    case External(ExternalArgs)
    case Help(Optional[String])
    case Version()
    case List()
