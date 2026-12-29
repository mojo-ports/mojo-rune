# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/app/flags.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Static metadata for Rune's tooling command-line flags.

Deviations from Rust:
- `FlagValue` is a struct with a kind (0 none, 1 required, 2 optional) and a placeholder string
  (no payload enums in Mojo 1.3). Use `flag_none()`, `flag_required(p)`, `flag_optional(p)`.
- `FlagSpec.short` and `FlagSpec.feature` are `String`; an empty string means `None`.
- The Rust `cfg` feature gate is fixed to the default build: the `hot`-feature flags (`--hot`,
  `--snap-on-patch`, `--hot-control`) are not in the list.
- `dev_tooling_enabled()` is `True`, matching a debug build with the `devtools` feature (the
  build the golden printer uses). `flags_for(False)` returns an empty list, as in Rust.
- Not ported: `lookup_flag` and `flag_names` (they need the `FlagId` enum), and the
  `FlagSpec` / `FlagValue` doc-test examples.
"""


struct FlagValue(Copyable, ImplicitlyCopyable, Equatable):
    # kind: 0 = FlagValue::None, 1 = Required(placeholder), 2 = Optional(placeholder).
    var kind: Int
    var placeholder: String

    def __init__(out self, kind: Int, placeholder: String):
        self.kind = kind
        self.placeholder = placeholder

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.placeholder == other.placeholder


def flag_none() -> FlagValue:
    return FlagValue(0, "")


def flag_required(placeholder: String) -> FlagValue:
    return FlagValue(1, placeholder)


def flag_optional(placeholder: String) -> FlagValue:
    return FlagValue(2, placeholder)


struct FlagSpec(Copyable, ImplicitlyCopyable, Equatable):
    # Long name including "--"; short alias including "-" ("" when none).
    var name: String
    var short: String
    var value: FlagValue
    var description: String
    # Cargo feature required for this flag ("" when none). Always "" in the default build.
    var feature: String
    var repeatable: Bool
    var experimental: Bool

    def __init__(
        out self,
        name: String,
        short: String,
        value: FlagValue,
        description: String,
        feature: String,
        repeatable: Bool,
        experimental: Bool,
    ):
        self.name = name
        self.short = short
        self.value = value
        self.description = description
        self.feature = feature
        self.repeatable = repeatable
        self.experimental = experimental

    def __eq__(self, other: Self) -> Bool:
        return (
            self.name == other.name
            and self.short == other.short
            and self.value == other.value
            and self.description == other.description
            and self.feature == other.feature
            and self.repeatable == other.repeatable
            and self.experimental == other.experimental
        )


def dev_tooling_enabled() -> Bool:
    # Debug build with the `devtools` feature (see the module docstring).
    return True


def flags() -> List[FlagSpec]:
    return flags_for(dev_tooling_enabled())


def flags_for(dev_tooling: Bool) -> List[FlagSpec]:
    var flags = List[FlagSpec]()
    if not dev_tooling:
        return flags^
    flags.append(FlagSpec(
        "--snap", "", flag_required("OUT.png"), "render offscreen (no window) to a PNG at --at seconds", "", False, False,
    ))
    flags.append(FlagSpec(
        "--plan", "", flag_required("FILE.json|-"), "capture a JSON batch plan of playground snapshots in one process (- for stdin)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--scene", "", flag_required("NAME"), "start from a named scene (--list-scenes)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--stage-only", "", flag_none(), "crop playground pixel outputs to the stage", "", False, True,
    ))
    flags.append(FlagSpec(
        "--seekable", "", flag_none(), "encode all-intra H.264 or VP9 for frame-accurate seeking", "", False, True,
    ))
    flags.append(FlagSpec(
        "--video-fps", "", flag_required("N"), "encoded frame rate (default --fps)", "", False, True,
    ))
    flags.append(FlagSpec(
        "--until-idle", "", flag_required("SECS"), "stop after continuous idle with no remaining events or scheduled wakes", "", False, True,
    ))
    flags.append(FlagSpec(
        "--max-duration", "", flag_required("SECS"), "cap total virtual capture time", "", False, True,
    ))
    flags.append(FlagSpec(
        "--clip-out", "", flag_required("PATH.json"), "write machine-readable clip metadata", "", False, True,
    ))
    flags.append(FlagSpec(
        "--json", "", flag_none(), "list scenes as JSON", "", False, True,
    ))
    flags.append(FlagSpec(
        "--list-stories", "", flag_optional("PATH.json"), "list story metadata as JSON without a window (default stdout)", "", False, True,
    ))
    flags.append(FlagSpec(
        "--inspect-socket", "", flag_required("PATH"), "listen on a local JSON-RPC 2.0 socket (or stdin) to inspect and drive a window (or headless with --realtime)", "", False, True,
    ))
    flags.append(FlagSpec(
        "--inspect-background", "", flag_none(), "keep driven windows non-activating in the background while using --inspect-socket", "", False, True,
    ))
    flags.append(FlagSpec(
        "--list-scenes", "", flag_none(), "print the app's scene names and exit", "", False, False,
    ))
    flags.append(FlagSpec(
        "--playground", "", flag_optional("NAME"), "open App::playground at launch, optionally at a named story", "", False, False,
    ))
    flags.append(FlagSpec(
        "--variant", "", flag_required("N|NAME"), "open --playground's story on a variant (1 is the first)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--whole-window", "", flag_none(), "capture the whole window; keyed crops can search outside the playground stage", "", False, False,
    ))
    flags.append(FlagSpec(
        "--settle", "", flag_none(), "settle layout callbacks (and App::settle_ready) before each captured frame", "", False, False,
    ))
    flags.append(FlagSpec(
        "--at", "", flag_required("SECONDS"), "virtual capture time in seconds or mark:NAME[+-S]", "", False, False,
    ))
    flags.append(FlagSpec(
        "--size", "", flag_required("WxH"), "viewport size in points", "", False, False,
    ))
    flags.append(FlagSpec(
        "--stage", "", flag_required("WxH"), "playground stage size in points (sizes the window around it)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--scale", "", flag_required("N"), "device scale factor (default 2)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--theme", "", flag_required("dark|light"), "system appearance", "", False, False,
    ))
    flags.append(FlagSpec(
        "--prefer", "", flag_required("LIST"), "accessibility preferences: comma-separated reduce-motion, reduce-transparency, increase-contrast", "", False, False,
    ))
    flags.append(FlagSpec(
        "--text-scale", "", flag_required("N"), "system text-size scale factor (default 1.0, clamped to 0.25..=5.0)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--scroll-bars", "", flag_required("MODE"), "scroll bar mode: when-scrolling, always, or automatic", "", False, False,
    ))
    flags.append(FlagSpec(
        "--font-smoothing", "", flag_required("MODE"), "font smoothing mode: on, off, windfoil, windfoil-chromium, windfoil-rgb, slug, hinted-gpu, hinted, direct-write, or clear-type", "", False, False,
    ))
    flags.append(FlagSpec(
        "--script", "", flag_required("FILE.json"), "replay timestamped input events headlessly from a JSON script", "", False, False,
    ))
    flags.append(FlagSpec(
        "--frames", "", flag_required("N"), "number of frames to capture or trace", "", False, False,
    ))
    flags.append(FlagSpec(
        "--start", "", flag_required("SECONDS"), "start time for frame dumps in seconds or mark:NAME[+-S]", "", False, False,
    ))
    flags.append(FlagSpec(
        "--fps", "", flag_required("N"), "frame rate for dumped frames and video (default 60)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--shutter", "", flag_required("N[:ANGLE]"), "render N subframes per captured frame and average in linear light (default angle 180)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--out", "", flag_required("DIR"), "directory for dumped PNG frames", "", False, False,
    ))
    flags.append(FlagSpec(
        "--video", "", flag_required("OUT.mp4"), "stream frames into ffmpeg (.mp4, .mov, .webm)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--codec", "", flag_required("CODEC"), "video codec override for --video: h264 or hevc (Main 10 for >8-bit)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--prores", "", flag_required("PROFILE"), "ProRes profile override for .mov --video: 4444, 4444xq, or 422hq", "", False, False,
    ))
    flags.append(FlagSpec(
        "--crf", "", flag_required("N"), "constant rate factor override for --video (0-51 H.264/HEVC, 0-63 VP9)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--bitrate", "", flag_required("RATE"), "target video bitrate override for --video (for example 20M or 8000k)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--duration", "", flag_required("SECONDS|auto"), "recording length in seconds, or auto (to end mark or 1 s after last event)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--keys", "", flag_optional("CORNER"), "draw keycaps for script keys over frames (default bottom-left)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--keys-theme", "", flag_required("auto|light|dark"), "keycap overlay colour theme (default auto)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--pointer", "", flag_none(), "draw a ripple where the script presses", "", False, False,
    ))
    flags.append(FlagSpec(
        "--desktop", "", flag_required("BACKDROP.png"), "composite every visible window over a backdrop image", "", False, False,
    ))
    flags.append(FlagSpec(
        "--strip", "", flag_required("OUT.png"), "tile dumped frames into one contact-sheet PNG", "", False, False,
    ))
    flags.append(FlagSpec(
        "--crop", "", flag_required("x,y,w,h|KEY"), "crop pixel outputs to a key/path or stack x,y,w,h regions in --strip (repeatable)", "", True, False,
    ))
    flags.append(FlagSpec(
        "--every", "", flag_required("K"), "sample every K-th frame for --out and --strip (default 1)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--cols", "", flag_required("N"), "columns per row in --strip (default 10)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--tree", "", flag_required("OUT.json"), "write the element tree with animated values as JSON", "", False, False,
    ))
    flags.append(FlagSpec(
        "--tree-at", "", flag_required("T1,T2,..."), "also write the element tree at each comma-separated time to <tree>.<i>.json", "", False, False,
    ))
    flags.append(FlagSpec(
        "--html", "", flag_required("OUT.html"), "export the scene as static HTML and CSS", "", False, False,
    ))
    flags.append(FlagSpec(
        "--html-widths", "", flag_required("W,..."), "comma-separated viewport widths in points for --html @media rules", "", False, False,
    ))
    flags.append(FlagSpec(
        "--html-template", "", flag_required("FILE"), "HTML template filled at <!-- rune:css --> and <!-- rune:body -->", "", False, False,
    ))
    flags.append(FlagSpec(
        "--trace", "", flag_required("OUT.jsonl"), "write per-frame rects and opacity in motion-lint JSONL", "", False, False,
    ))
    flags.append(FlagSpec(
        "--trace-all", "", flag_none(), "include unkeyed elements by path in --trace", "", False, False,
    ))
    flags.append(FlagSpec(
        "--native", "", flag_none(), "trace native window submissions instead of a virtual headless clock", "", False, False,
    ))
    flags.append(FlagSpec(
        "--realtime", "", flag_none(), "pace headless frames to the wall clock, print marks, and run on_ready", "", False, False,
    ))
    flags.append(FlagSpec(
        "--window-script", "", flag_required("FILE.json"), "replay a JSON input script on the wall clock in a real window", "", False, False,
    ))
    flags.append(FlagSpec(
        "--first-pixels", "", flag_none(), "report when the first GPU-complete offscreen pixels are readable", "", False, False,
    ))
    flags.append(FlagSpec(
        "--window", "", flag_required("KEY"), "select a window key for headless tools or --window-script", "", False, False,
    ))
    flags.append(FlagSpec(
        "--list-windows", "", flag_none(), "list window keys using a deterministic virtual display", "", False, False,
    ))
    flags.append(FlagSpec(
        "--chrome", "", flag_none(), "draw macOS traffic-light positions and report overlapping elements", "", False, False,
    ))
    flags.append(FlagSpec(
        "--cpu-boot", "", flag_required("DIR"), "also paint the --snap frame on the CPU into DIR", "", False, False,
    ))
    flags.append(FlagSpec(
        "--cpu-boot-threads", "", flag_required("N"), "worker thread count for --cpu-boot (default 6)", "", False, False,
    ))
    flags.append(FlagSpec(
        "--help", "-h", flag_none(), "print Rune tooling flag usage and exit", "", False, False,
    ))
    return flags^
