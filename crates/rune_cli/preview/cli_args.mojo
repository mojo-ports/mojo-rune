# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/preview/cli_args.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Argument struct and help text for `rune preview`.

Deviations from Rust:
- `PathBuf` is `String`; `Option<T>` is `Optional[T]`; `Vec<T>` is `List[T]`.
- `#[derive(Default)]` is the `__init__(out self)` constructor, which sets the Rust defaults.
- `#[derive(Debug, PartialEq)]` is not ported: no upstream test reads these values (cli_args.rs has 0 test lines).

Moved (not deferred): `parse_preview` and its helpers are in preview/parse.mojo. It returns `Command`,
which args/mod.mojo defines and which imports `PreviewArgs` from this file, so it cannot live here (import cycle).
"""


struct PreviewArgs(Copyable, Movable):
    """Rust `PreviewArgs`: every `rune preview` option, with the Rust defaults."""

    var story: Optional[String]
    var title: Optional[String]
    var scene: Optional[String]
    var variant: Optional[String]
    var head: Optional[String]
    var baseline: Optional[String]
    var widths: List[UInt32]
    var height: Optional[UInt32]
    var scale: Optional[String]
    var theme: Optional[String]
    var out: Optional[String]
    var interactive: Optional[String]
    var requires_jspi: Bool
    var no_webgpu: Bool
    var webgl2: Bool
    var font_pack: Optional[String]
    var fixture: Optional[String]
    var seed: UInt64
    var clock: Optional[String]
    var script: Optional[String]
    var base_rev: Optional[String]
    var head_rev: Optional[String]
    var base_ref: Optional[String]
    var head_ref: Optional[String]
    var no_git: Bool
    var handoff_displacement: Optional[String]
    var app_bin: Optional[String]
    var manifest_path: Optional[String]
    var package: Optional[String]
    var bin: Optional[String]
    var features: List[String]
    var verify: Optional[String]
    var force: Bool
    var json: Bool

    def __init__(out self):
        self.story = None
        self.title = None
        self.scene = None
        self.variant = None
        self.head = None
        self.baseline = None
        self.widths = List[UInt32]()
        self.height = None
        self.scale = None
        self.theme = None
        self.out = None
        self.interactive = None
        self.requires_jspi = False
        self.no_webgpu = False
        self.webgl2 = False
        self.font_pack = None
        self.fixture = None
        self.seed = 0
        self.clock = None
        self.script = None
        self.base_rev = None
        self.head_rev = None
        self.base_ref = None
        self.head_ref = None
        self.no_git = False
        self.handoff_displacement = None
        self.app_bin = None
        self.manifest_path = None
        self.package = None
        self.bin = None
        self.features = List[String]()
        self.verify = None
        self.force = False
        self.json = False


comptime PREVIEW_HELP = """Build or verify an offline, static-first, content-addressed story preview bundle.

Usage:
  rune preview --story <name> [options]
  rune preview --verify <bundle-dir> [--json]

Options:
  --story <name>                Story or seeded scenario name (required unless --verify)
  --title <text>                Display title (defaults to --story)
  --scene <name>                App scene name for --app-bin / Cargo --html capture (defaults to --story)
  --variant <name>              Recorded story variant label (with --head <dir>)
  --head <dir>                  Directory of pre-captured head HTML exports or an existing preview bundle
  --baseline <dir>              Optional baseline HTML exports or previous preview bundle
  --width <w>                   Logical viewport width in px (repeatable or comma-separated; max 16)
  --height <h>                  Logical viewport height in px (default: 720)
  --scale <s>                   Device pixel scale factor in (0, 16] (default: 2.0)
  --theme <dark|light>          Captured color theme (default: dark)
  --out <dir>                   Output bundle directory (default: target/rune-preview/<story-slug>)
  --interactive <wasm-dir>      Optional standalone story WASM directory (loaded only on click)
  --requires-jspi[=<bool>]      Declare WebAssembly JSPI requirement (default: false)
  --webgl2                      Declare WebGL2 fallback support alongside WebGPU
  --no-webgpu                   Do not require WebGPU when WebGL2 is supported
  --font-pack <id>              Font pack identifier recorded in manifest (default: builtin-inter)
  --fixture <id>                Fixture identifier recorded in manifest (default: story slug)
  --seed <u64>                  Deterministic fixture seed (default: 0)
  --clock <timestamp>           Virtual clock timestamp label (default: 1970-01-01T00:00:00Z)
  --script <file.json>          Shared Rune action script JSON recorded in the bundle
  --base-rev <sha>              Baseline git commit SHA (auto-inherited from baseline bundle if omitted)
  --head-rev <sha>              Head git commit SHA (auto-detected locally unless --no-git)
  --base-ref <name>             Baseline git ref label
  --head-ref <name>             Head git ref label
  --no-git                      Skip automatic local git HEAD lookup
  --handoff-displacement <px>   Optional measured visual handoff displacement (scoped to this story/viewport/font)
  --app-bin <exe>               Built Rune binary to invoke headlessly with --scene/--html
  --manifest-path <Cargo.toml>  Cargo manifest for headless `cargo run -- --scene/--html` capture
  -p, --package <name>          Cargo package name for headless capture
  --bin <name>                  Cargo binary target name for headless capture
  -F, --features <a,b>          Extra Cargo features for headless capture
  --verify <bundle-dir>         Validate manifest.json and verify blake3 digests of all hashed assets
  --force                       Allow writing into a non-empty non-bundle output directory
  --json                        Emit machine-readable JSON summary to stdout
  -h, --help                    Show this help message
"""
