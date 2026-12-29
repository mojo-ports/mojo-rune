# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/bundle/cli.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Argument parser and help text for `rune bundle`.

Deviations from Rust:
- `BundleArgs`, `AppImageArgs` and `MsixArgs` live in shared_types_144_8.mojo (imported here and re-exported
  by name): args/mod.mojo's `Command` holds `BundleArgs`, and this module imports args/mod.mojo, so the
  structs cannot live here without an import cycle.
- `PathBuf` is `String`; `Vec<(String, String)>` is `List[Tuple[String, String]]`.
- `Result<_, CliError>` is `raises CliError`; `BundleFormat::parse` is `bundle_format_parse` (bundle/mod.mojo).
- `parse_bundle_with_appimage` is `parse_bundle_with_appimage` below; the Rust `pub use` re-exports of
  bundle/mod.rs are not repeated.
"""

from rune_cli.args.flags import split_flag
from rune_cli.args.mod import Command, usage_fmt
from rune_cli.args.flags import value_or_next
from rune_cli.bundle.mod import bundle_format_parse
from rune_cli.lib import CliError
from rune_cli.shared_types_144_8 import AppImageArgs, BundleArgs, BundleFormat, MsixArgs


comptime BUNDLE_HELP = """Build signed, installable desktop application bundles for macOS, Windows, and Linux.

Usage:
  rune bundle [options]

Build options:
  --manifest-path <Cargo.toml>    Path to the app's Cargo.toml (auto-detected by default)
  -p, --package <name>            Cargo package name
  --bin <name>                    Binary target name
  -F, --features <a,b>            Extra Cargo features (repeatable or comma-separated)
  --no-default-features           Pass --no-default-features to Cargo
  --target <triple>               Target Rust triple (defaults to host platform)
  --debug                         Build/package the debug profile instead of release
  --target-dir <dir>              Override Cargo target directory
  --bin-path <file>               Package an existing binary instead of running `cargo build`
  -o, --out-dir <dir>             Output directory (default: <target-dir>/bundle)

Metadata & assets:
  --name <name>                   Human-readable display name
  --id <bundle-id>                Reverse-DNS application ID (e.g. com.example.app)
  --version <semver>              Application version (default: Cargo.toml version)
  --build-version <ver>           Platform build version / CFBundleVersion (default: --version)
  --icon <path>                   Application icon (.icon, .icns, .ico, .png, or .svg)
  --resource <src[:dst]>          Extra asset file or directory to bundle (repeatable)
  --scheme <scheme>               Custom URL scheme to register (repeatable or comma-separated)
  --file-type <ext:mime[:uti[:role]]>
                                  Document association (repeatable; role: Viewer|Editor|Shell|None)
  --category <cat>                App category (LSApplicationCategoryType / FreeDesktop category)
  --copyright <text>              Copyright string (NSHumanReadableCopyright / maintainer)

macOS options:
  --min-macos <ver>               LSMinimumSystemVersion (default: 13.0)
  --entitlements <file>           Entitlements plist for hardened-runtime codesign
  --usage <KEY=DESC>              Info.plist privacy usage description (repeatable)
  --mic[=<desc>]                  Add NSMicrophoneUsageDescription (and MSIX microphone cap)
  --camera[=<desc>]               Add NSCameraUsageDescription (and MSIX webcam cap)
  --sign-identity <id>            Codesign identity (Developer ID or `-` for ad-hoc)
  --notarize                      Submit to Apple notarization (`xcrun notarytool`) and staple

Windows & Linux options:
  --sign                          Sign Windows binaries/setup/MSIX (or require signing on macOS)
  --publisher <dn>                Windows publisher / MSIX DN (e.g. CN=Example Corp)
  --shortcut-basename <name>      Custom Windows Start menu/Desktop shortcut stem (without .lnk)
  --appinstaller-url <uri>        Emit a companion `.appinstaller` XML beside `.msix` from this URI
  --appimagetool <path>           Path or name of the `appimagetool` executable (default: appimagetool)
  --appimage-runtime-file <file>  Offline AppImage type-2 runtime passed via `--runtime-file`

Output options:
  --format <fmt>                  Output format (repeatable or comma-separated):
                                  macOS:   app, app-zip, dmg
                                  Windows: win-dir, win-zip, win-setup, msix
                                  Linux:   linux-dir, tar-gz, deb, appimage
  --dry-run                       Resolve plan and emit receipt without building or writing files
  --json                          Print the bundle receipt as pretty JSON to stdout
  -h, --help                      Show this help message

Environment (credentials are never read from TOML):
  APPLE_SIGN_IDENTITY / RUNE_BUNDLE_SIGN_IDENTITY
  APPLE_NOTARY_PROFILE  (or APPLE_NOTARY_KEY + APPLE_NOTARY_KEY_ID + APPLE_NOTARY_ISSUER_ID)
  WINDOWS_SIGN_TOOL (signtool|osslsigncode|jsign) / WINDOWS_SIGN_CMD (argv template; {file})
  WINDOWS_SIGN_SHA1 / WINDOWS_SIGN_PFX + WINDOWS_SIGN_PFX_PASS
  WINDOWS_SIGN_DLIB + WINDOWS_SIGN_DMDF + WINDOWS_SIGN_TIMESTAMP_URL
  APPIMAGETOOL / RUNE_APPIMAGETOOL (path or name of appimagetool)
  APPIMAGE_RUNTIME_FILE / RUNE_APPIMAGE_RUNTIME_FILE (forwarded as --runtime-file)
  APPIMAGETOOL_ARGS / RUNE_APPIMAGETOOL_ARGS (extra whitespace/quote-split flags; no shell)

Configuration:
  Defaults can be placed in `Cargo.toml` under `[package.metadata.rune.bundle]` or in
  `rune.toml` under `[bundle]`. Precedence: defaults < Cargo.toml < rune.toml < env < CLI.
"""


def _reject_inline(flag: String, inline: Optional[String]) raises CliError:
    if inline:
        raise usage_fmt(flag + " does not take a value")


def _value(args: List[String], mut i: Int, flag: String, inline: Optional[String]) raises CliError -> String:
    try:
        return value_or_next(args, i, flag, inline)
    except e:
        raise CliError.usage(String(e))


def _push_unique(mut target: List[String], raw: String):
    """Rust `push_csv`: comma-separated, trimmed, non-empty, no duplicates."""
    for part in raw.split(","):
        var s = String(part.strip())
        if s.byte_length() == 0:
            continue
        var seen = False
        for existing in target:
            if existing == s:
                seen = True
        if not seen:
            target.append(s)


def _parse_usage_pair(raw: String) raises CliError -> Tuple[String, String]:
    """Rust `parse_usage_pair`: `KEY=DESC` split at the first `=`; both sides trimmed and non-empty."""
    var eq = raw.find("=")
    if not eq:
        raise usage_fmt("invalid --usage '" + raw + "'; expected KEY=DESC")
    var cut = eq.value()
    var key = String(String(raw[byte=0:cut]).strip())
    var desc = String(String(raw[byte=cut + 1 :]).strip())
    if key.byte_length() == 0 or desc.byte_length() == 0:
        raise usage_fmt(
            "invalid --usage '" + raw + "'; both KEY and DESC must be non-empty"
        )
    return (key, desc)


def _is_blank(s: String) -> Bool:
    return s.strip().byte_length() == 0


def parse_bundle_with_appimage(args: List[String]) raises CliError -> Tuple[Command, AppImageArgs]:
    """Rust `parse_bundle_with_appimage`: the command and AppImage sidecar flags."""
    var parsed = parse_bundle_with_extras(args)
    return (parsed[0].copy(), parsed[1].copy())


def parse_bundle_with_extras(args: List[String]) raises CliError -> Tuple[Command, AppImageArgs, MsixArgs]:
    """Rust `parse_bundle_with_extras`: `rune bundle` flags, with the AppImage and MSIX sidecars."""
    var opts = BundleArgs()
    var appimage = AppImageArgs()
    var msix = MsixArgs()
    var i = 0

    while i < len(args):
        var raw = args[i]
        var parts = split_flag(raw)
        var flag = parts[0]
        var inline = parts[1]
        if flag == "-h" or flag == "--help":
            return (Command.Help(Optional[String]("bundle")), AppImageArgs(), MsixArgs())
        elif flag == "--manifest-path":
            opts.manifest_path = Optional[String](_value(args, i, "--manifest-path", inline))
        elif flag == "-p" or flag == "--package":
            opts.package = Optional[String](_value(args, i, "--package", inline))
        elif flag == "--bin":
            opts.bin = Optional[String](_value(args, i, "--bin", inline))
        elif flag == "-F" or flag == "--features":
            _push_unique(opts.features, _value(args, i, "--features", inline))
        elif flag == "--no-default-features":
            _reject_inline("--no-default-features", inline)
            opts.no_default_features = True
        elif flag == "--target":
            opts.target = Optional[String](_value(args, i, "--target", inline))
        elif flag == "--debug":
            _reject_inline("--debug", inline)
            opts.debug = True
        elif flag == "--target-dir":
            opts.target_dir = Optional[String](_value(args, i, "--target-dir", inline))
        elif flag == "--bin-path":
            opts.bin_path = Optional[String](_value(args, i, "--bin-path", inline))
        elif flag == "-o" or flag == "--out-dir":
            opts.out_dir = Optional[String](_value(args, i, "--out-dir", inline))
        elif flag == "--name":
            opts.name = Optional[String](_value(args, i, "--name", inline))
        elif flag == "--id":
            opts.id = Optional[String](_value(args, i, "--id", inline))
        elif flag == "--version":
            opts.version = Optional[String](_value(args, i, "--version", inline))
        elif flag == "--build-version":
            opts.build_version = Optional[String](_value(args, i, "--build-version", inline))
        elif flag == "--icon":
            opts.icon = Optional[String](_value(args, i, "--icon", inline))
        elif flag == "--resource":
            opts.resources.append(_value(args, i, "--resource", inline))
        elif flag == "--scheme":
            _push_unique(opts.schemes, _value(args, i, "--scheme", inline))
        elif flag == "--file-type":
            opts.file_types.append(_value(args, i, "--file-type", inline))
        elif flag == "--category":
            opts.category = Optional[String](_value(args, i, "--category", inline))
        elif flag == "--copyright":
            opts.copyright = Optional[String](_value(args, i, "--copyright", inline))
        elif flag == "--min-macos":
            opts.min_macos = Optional[String](_value(args, i, "--min-macos", inline))
        elif flag == "--entitlements":
            opts.entitlements = Optional[String](_value(args, i, "--entitlements", inline))
        elif flag == "--usage":
            opts.usage.append(_parse_usage_pair(_value(args, i, "--usage", inline)))
        elif flag == "--mic":
            opts.mic = Optional[String]("" if not inline else inline.value())
        elif flag == "--camera":
            opts.camera = Optional[String]("" if not inline else inline.value())
        elif flag == "--format":
            var v = _value(args, i, "--format", inline)
            var any_part = False
            for part in v.split(","):
                var s = String(part.strip())
                if s.byte_length() == 0:
                    continue
                any_part = True
                var fmt = bundle_format_parse(s)
                var seen = False
                for existing in opts.formats:
                    if existing == fmt:
                        seen = True
                if not seen:
                    opts.formats.append(fmt)
            if not any_part:
                raise CliError.usage("--format must not be empty")
        elif flag == "--sign-identity":
            opts.sign_identity = Optional[String](_value(args, i, "--sign-identity", inline))
        elif flag == "--notarize":
            _reject_inline("--notarize", inline)
            opts.notarize = True
        elif flag == "--sign":
            _reject_inline("--sign", inline)
            opts.sign = True
        elif flag == "--publisher":
            opts.publisher = Optional[String](_value(args, i, "--publisher", inline))
        elif flag == "--shortcut-basename":
            opts.shortcut_basename = Optional[String](
                _value(args, i, "--shortcut-basename", inline)
            )
        elif flag == "--appinstaller-url":
            var v = _value(args, i, "--appinstaller-url", inline)
            if _is_blank(v):
                raise CliError.usage("--appinstaller-url must not be empty")
            msix.appinstaller_url = Optional[String](v)
        elif flag == "--appimagetool":
            var v = _value(args, i, "--appimagetool", inline)
            if _is_blank(v):
                raise CliError.usage("--appimagetool must not be empty")
            appimage.appimagetool = Optional[String](v)
        elif flag == "--appimage-runtime-file":
            var v = _value(args, i, "--appimage-runtime-file", inline)
            if _is_blank(v):
                raise CliError.usage("--appimage-runtime-file must not be empty")
            appimage.appimage_runtime_file = Optional[String](v)
        elif flag == "--dry-run":
            _reject_inline("--dry-run", inline)
            opts.dry_run = True
        elif flag == "--json":
            _reject_inline("--json", inline)
            opts.json = True
        else:
            raise usage_fmt("unknown argument for `rune bundle`: " + raw)
        i += 1

    return (Command.Bundle(opts^), appimage^, msix^)
