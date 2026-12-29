# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/bundle/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bundle target enums, the `BundleFormat` parser and receipt shapes (bundle/mod.rs).

`BundleFormat` itself is declared in shared_types_144_8.mojo (part 144.8); its parser and target
helpers live here. `BundleTargetOs::current` is not ported (Mojo 1.3 has no `cfg!` equivalent
for the host OS check in this file); `from_rust_target` and `as_str` are.

Deviations from Rust:
- `Result<_, CliError>` is `raises CliError -> T`.
- Rust `impl BundleFormat` methods are free functions: `bundle_format_parse`,
  `bundle_format_target_os`, `bundle_format_defaults_for`, `bundle_format_target_key`.
- `Vec<T>` is `List[T]`, `Option<T>` is `Optional[T]`, `PathBuf` is `String`.
- `BundleReceipt::to_json_pretty_with_runtime` serializes through `rune_json.writer.to_string_pretty`.
- Deferred with reasons: `CommandSpec` (used only by the macOS/Windows/Linux pipelines, 144.17),
  `BundleTargetOs::current` / `BundleArch::current` (need a host check; see module docs of 144.17).
- The `archive_tests`, `linux_tests`, `msix_tests`, `tests` and `windows_tests` modules are not
  ported here; they belong to 144.17 and 144.15.
"""

from rune_cli.lib import CliError
from rune_json.writer import to_string_pretty
from rune_cli.shared_types_144_8 import BundleFormat, bundle_format_as_str
from rune_json.value import Value


enum BundleTargetOs(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `BundleTargetOs`: target desktop operating system for `rune bundle`."""

    case MacOs
    case Windows
    case Linux


def bundle_target_os_as_str(os: BundleTargetOs) -> String:
    """Rust `BundleTargetOs::as_str`."""
    if os == BundleTargetOs.MacOs:
        return "macos"
    if os == BundleTargetOs.Windows:
        return "windows"
    return "linux"


enum BundleArch(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `BundleArch`: supported CPU architectures for desktop bundles."""

    case X86_64
    case Aarch64


def bundle_arch_as_str(arch: BundleArch) -> String:
    """Rust `BundleArch::as_str`."""
    if arch == BundleArch.X86_64:
        return "x86_64"
    return "aarch64"


def bundle_arch_short(arch: BundleArch) -> String:
    """Rust `BundleArch::short_arch`: `x64` or `arm64`."""
    if arch == BundleArch.X86_64:
        return "x64"
    return "arm64"


def bundle_arch_deb(arch: BundleArch) -> String:
    """Rust `BundleArch::deb_arch`: `amd64` or `arm64`."""
    if arch == BundleArch.X86_64:
        return "amd64"
    return "arm64"


def bundle_arch_msix(arch: BundleArch) -> String:
    """Rust `BundleArch::msix_arch` (same spelling as `short_arch`)."""
    return bundle_arch_short(arch)


def _trim_lower(value: String) -> String:
    """Rust `value.trim().to_ascii_lowercase()` for ASCII whitespace."""
    var bytes = value.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and (bytes[start] == 32 or (bytes[start] >= 9 and bytes[start] <= 13)):
        start += 1
    while end > start and (bytes[end - 1] == 32 or (bytes[end - 1] >= 9 and bytes[end - 1] <= 13)):
        end -= 1
    var out = String()
    for i in range(start, end):
        var c = Int(bytes[i])
        if c >= 65 and c <= 90:
            c += 32
        out += String(chr(c))
    return out^


def bundle_target_os_from_rust_target(triple: String) raises CliError -> BundleTargetOs:
    """Rust `BundleTargetOs::from_rust_target`: maps a target triple to macOS, Windows or Linux."""
    var lower = _trim_lower(triple)
    if "apple-darwin" in lower or lower == "macos" or lower == "darwin":
        return BundleTargetOs.MacOs
    if "-windows-" in lower or lower == "windows" or lower == "win32":
        return BundleTargetOs.Windows
    if ("-linux-" in lower and "android" not in lower) or lower == "linux":
        return BundleTargetOs.Linux
    raise CliError.usage(
        "unsupported target '"
        + triple
        + "' for `rune bundle`; expected a macOS, Windows, or Linux target triple"
    )


def bundle_arch_from_rust_target(triple: String) raises CliError -> BundleArch:
    """Rust `BundleArch::from_rust_target`: maps a target triple to x86_64 or aarch64."""
    var lower = _trim_lower(triple)
    if (
        lower.startswith("x86_64-")
        or lower == "x86_64"
        or lower == "amd64"
        or lower == "x64"
    ):
        return BundleArch.X86_64
    if (
        lower.startswith("aarch64-")
        or lower.startswith("arm64-")
        or lower == "aarch64"
        or lower == "arm64"
    ):
        return BundleArch.Aarch64
    raise CliError.usage(
        "unsupported architecture in target '" + triple + "'; expected x86_64 or aarch64"
    )


def bundle_format_parse(value: String) raises CliError -> BundleFormat:
    """Rust `BundleFormat::parse`: trims, lowercases, and accepts the eleven canonical spellings."""
    var lower = _trim_lower(value)
    if lower == "app":
        return BundleFormat.App
    if lower == "app-zip":
        return BundleFormat.AppZip
    if lower == "dmg":
        return BundleFormat.Dmg
    if lower == "win-dir":
        return BundleFormat.WinDir
    if lower == "win-zip":
        return BundleFormat.WinZip
    if lower == "win-setup":
        return BundleFormat.WinSetup
    if lower == "msix":
        return BundleFormat.Msix
    if lower == "linux-dir":
        return BundleFormat.LinuxDir
    if lower == "tar-gz":
        return BundleFormat.TarGz
    if lower == "deb":
        return BundleFormat.Deb
    if lower == "appimage":
        return BundleFormat.AppImage
    raise CliError.usage(
        "unknown bundle format '"
        + lower
        + "'; expected one of: app, app-zip, dmg, win-dir, win-zip, win-setup, msix, linux-dir, tar-gz, deb, appimage"
    )


def bundle_format_target_os(fmt: BundleFormat) -> BundleTargetOs:
    """Rust `BundleFormat::target_os`."""
    if fmt == BundleFormat.App or fmt == BundleFormat.AppZip or fmt == BundleFormat.Dmg:
        return BundleTargetOs.MacOs
    if (
        fmt == BundleFormat.WinDir
        or fmt == BundleFormat.WinZip
        or fmt == BundleFormat.WinSetup
        or fmt == BundleFormat.Msix
    ):
        return BundleTargetOs.Windows
    return BundleTargetOs.Linux


def bundle_format_defaults_for(os: BundleTargetOs) -> List[BundleFormat]:
    """Rust `BundleFormat::defaults_for`: the formats built when no `--format` is given."""
    var out = List[BundleFormat]()
    if os == BundleTargetOs.MacOs:
        out.append(BundleFormat.App)
        out.append(BundleFormat.AppZip)
    elif os == BundleTargetOs.Windows:
        out.append(BundleFormat.WinDir)
        out.append(BundleFormat.WinZip)
    else:
        out.append(BundleFormat.LinuxDir)
        out.append(BundleFormat.TarGz)
        out.append(BundleFormat.Deb)
    return out^


def bundle_format_target_key(fmt: BundleFormat, arch: BundleArch) -> Optional[String]:
    """Rust `BundleFormat::target_key`: the `rune-update` manifest key, `None` for staging dirs."""
    var canon = bundle_arch_as_str(arch)
    var short = bundle_arch_short(arch)
    if (
        fmt == BundleFormat.WinDir
        or fmt == BundleFormat.App
        or fmt == BundleFormat.LinuxDir
    ):
        return None
    if fmt == BundleFormat.WinSetup:
        return Optional[String]("windows-" + short + "-setup")
    if fmt == BundleFormat.WinZip:
        return Optional[String]("windows-" + canon)
    if fmt == BundleFormat.Msix:
        return Optional[String]("windows-" + canon + "-msix")
    if fmt == BundleFormat.AppZip:
        return Optional[String]("darwin-" + canon)
    if fmt == BundleFormat.Dmg:
        return Optional[String]("darwin-" + canon + "-dmg")
    if fmt == BundleFormat.AppImage:
        return Optional[String]("linux-" + short + "-appimage")
    if fmt == BundleFormat.TarGz:
        return Optional[String]("linux-" + canon + "-tar-gz")
    return Optional[String]("linux-" + canon + "-deb")


@fieldwise_init
struct BundleArtifact(Copyable, Movable):
    """Rust `BundleArtifact`: one packaged artifact recorded in a receipt."""

    var format: BundleFormat
    var path: String
    var bytes: UInt64
    var sha256: Optional[String]
    var blake3: Optional[String]
    var target_key: Optional[String]

    def to_json(self) -> Value:
        """Rust `BundleArtifact::to_json`, keys in Rust order."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("format")
        items.append(Value.string(bundle_format_as_str(self.format)))
        keys.append("path")
        items.append(Value.string(self.path))
        keys.append("bytes")
        items.append(Value.uint(self.bytes))
        keys.append("sha256")
        items.append(_opt_string(self.sha256))
        keys.append("blake3")
        items.append(_opt_string(self.blake3))
        keys.append("target_key")
        items.append(_opt_string(self.target_key))
        return Value.object(keys^, items^)


@fieldwise_init
struct AppImageRuntimeReceipt(Copyable, Movable):
    """Rust `AppImageRuntimeReceipt`: provenance for an explicit AppImage runtime file."""

    var path: String
    var bytes: UInt64
    var sha256: Optional[String]
    var blake3: Optional[String]

    def to_json(self) -> Value:
        """Rust `AppImageRuntimeReceipt::to_json`."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("path")
        items.append(Value.string(self.path))
        keys.append("bytes")
        items.append(Value.uint(self.bytes))
        keys.append("sha256")
        items.append(_opt_string(self.sha256))
        keys.append("blake3")
        items.append(_opt_string(self.blake3))
        return Value.object(keys^, items^)


def _opt_string(value: Optional[String]) -> Value:
    """`Option<String>` as a JSON string or null."""
    if value:
        return Value.string(value.value())
    return Value.null()


@fieldwise_init
struct BundleReceipt(Copyable, Movable):
    """Rust `BundleReceipt`: the `<stem>.bundle.json` packaging receipt."""

    var schema: UInt32
    var app_id: String
    var name: String
    var executable: String
    var version: String
    var build_version: String
    var target: String
    var signed: Bool
    var notarized: Bool
    var artifacts: List[BundleArtifact]

    def to_json(self) -> Value:
        """Rust `BundleReceipt::to_json`."""
        return self.to_json_with_runtime(None)

    def to_json_with_runtime(self, appimage_runtime: Optional[AppImageRuntimeReceipt]) -> Value:
        """Rust `to_json_with_runtime`: appends `appimage_runtime` when supplied."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("schema")
        items.append(Value.uint(UInt64(self.schema)))
        keys.append("app_id")
        items.append(Value.string(self.app_id))
        keys.append("name")
        items.append(Value.string(self.name))
        keys.append("executable")
        items.append(Value.string(self.executable))
        keys.append("version")
        items.append(Value.string(self.version))
        keys.append("build_version")
        items.append(Value.string(self.build_version))
        keys.append("target")
        items.append(Value.string(self.target))
        keys.append("signed")
        items.append(Value.boolean(self.signed))
        keys.append("notarized")
        items.append(Value.boolean(self.notarized))
        var artifacts = List[Value]()
        for artifact in self.artifacts:
            artifacts.append(artifact.to_json())
        keys.append("artifacts")
        items.append(Value.array(artifacts^))
        if appimage_runtime:
            keys.append("appimage_runtime")
            items.append(appimage_runtime.value().to_json())
        return Value.object(keys^, items^)

    def to_json_pretty_with_runtime(self, appimage_runtime: Optional[AppImageRuntimeReceipt]) raises CliError -> String:
        """Rust `to_json_pretty_with_runtime`: pretty JSON text of the receipt."""
        try:
            return to_string_pretty(self.to_json_with_runtime(appimage_runtime))
        except e:
            raise CliError.new("failed to serialize bundle receipt: " + String(e))
