# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/doctor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Environment and project health diagnostics for `rune doctor`.

Deviations from Rust:
- `Result<(), CliError>` is `raises CliError`. `PathBuf` / `&Path` are `String` (joined with `/`).
- `CStr` soname lists are `List[String]`. `probe_sonames` takes the list of sonames that are loadable
  (Rust takes a `try_load` closure; Mojo 1.3 has no closures), so the search order is the same.
- The live probes are not run here: the `dlopen` probe of the Linux runtime libraries (`dlopen_probe`,
  `probe_linux_runtime_lib`) and the ldconfig cache read are one-line markers in `check_platform_prereqs`.
  The pure status formatting, the search-path parser and the musl notice are ported and tested.
- Tool probes (`rustc`, `cargo`, `dx`, `dlltool`, `as`) go through `git_rev.run_capture`.
- `cfg!(windows)` is `CompilationTarget.is_windows()`.
- The golden diff under golden/doctor/ is deferred: it needs a driver that runs the upstream binary.
"""

from std.os import getenv
from std.os.path import isfile
from std.pathlib import Path
from std.sys import CompilationTarget

from rune_cli.args.mod import DoctorArgs
from rune_cli.config import find_manifest, load_crate_meta, load_rune_toml
from rune_cli.dx import DX_READY, DX_WRONG_VERSION, DX_MISSING, DxStatus, detect, install_hint, is_required_dioxus_version
from rune_cli.git_rev import run_capture
from rune_cli.lib import CliError, REQUIRED_DX_VERSION
from rune_cli.pins.mod import check_pins, combine_workspace_and_crate_if_needed, resolve_required_patches


comptime IS_WINDOWS = CompilationTarget.is_windows()
comptime PROBE_DLOPEN: Int = 0
comptime PROBE_SEARCH_PATH: Int = 1
comptime PROBE_LDCONFIG: Int = 2
comptime PROBE_MISSING: Int = 3


struct LinuxRuntimeLib(Copyable, Movable):
    """Rust `LinuxRuntimeLib`: a runtime library with its candidate sonames (search order) and packages."""

    var name: String
    var sonames: List[String]
    var debian_pkg: String
    var fedora_pkg: String
    var arch_pkg: String

    def __init__(
        out self,
        var name: String,
        var sonames: List[String],
        var debian_pkg: String,
        var fedora_pkg: String,
        var arch_pkg: String,
    ):
        self.name = name^
        self.sonames = sonames^
        self.debian_pkg = debian_pkg^
        self.fedora_pkg = fedora_pkg^
        self.arch_pkg = arch_pkg^


struct LinuxLibProbe(Copyable, Movable):
    """Rust `LinuxLibProbe`: how a runtime library was found (`kind`) and the soname that matched."""

    var kind: Int
    var soname: String

    def __init__(out self, kind: Int, var soname: String):
        self.kind = kind
        self.soname = soname^


def linux_runtime_libs() -> List[LinuxRuntimeLib]:
    """Rust `LINUX_RUNTIME_LIBS`."""
    var out = List[LinuxRuntimeLib]()
    var xkb_names = List[String]()
    xkb_names.append("libxkbcommon.so.0")
    xkb_names.append("libxkbcommon.so")
    out.append(LinuxRuntimeLib("libxkbcommon", xkb_names^, "libxkbcommon0", "libxkbcommon", "libxkbcommon"))
    var wl_names = List[String]()
    wl_names.append("libwayland-client.so.0")
    wl_names.append("libwayland-client.so")
    out.append(LinuxRuntimeLib("libwayland-client", wl_names^, "libwayland-client0", "wayland-client", "wayland"))
    return out^


def probe_sonames(sonames: List[String], loadable: List[String]) -> Optional[String]:
    """Rust `probe_sonames`: the first soname (in candidate order) that `loadable` contains."""
    for s in sonames:
        for ok in loadable:
            if s == ok:
                return s
    return None


def format_linux_lib_status(lib: LinuxRuntimeLib, probe: LinuxLibProbe) -> String:
    """Rust `format_linux_lib_status`."""
    if probe.kind == PROBE_DLOPEN:
        return "[ok]   linux runtime library: " + lib.name + " (" + probe.soname + " loaded via dlopen)"
    if probe.kind == PROBE_SEARCH_PATH:
        return (
            "[ok]   linux runtime library: " + lib.name + " (" + probe.soname
            + " found in library search path)"
        )
    if probe.kind == PROBE_LDCONFIG:
        return "[ok]   linux runtime library: " + lib.name + " (" + probe.soname + " found via ldconfig)"
    var primary = lib.name
    if len(lib.sonames) > 0:
        primary = lib.sonames[0]
    return (
        "[warn] linux runtime library: " + lib.name + " (" + primary
        + ") not found — needed only at runtime for windowed apps (not required to build or run headless;"
        + " install Debian/Ubuntu: " + lib.debian_pkg + ", Fedora: " + lib.fedora_pkg
        + ", Arch: " + lib.arch_pkg + ")"
    )


def musl_dlopen_notice(host: String) -> Optional[String]:
    """Rust `musl_dlopen_notice`: an info line only on musl hosts."""
    if "musl" in host:
        return (
            "[info] linux musl: windowed binaries need `RUSTFLAGS=\"-C target-feature=-crt-static\"` so"
            " `dlopen` can load shared libraries (headless builds work with default static linking)"
        )
    return None


def parse_musl_ld_path(contents: String) -> List[String]:
    """Rust `parse_musl_ld_path`: entries split on `:`, newline and CR; trimmed; empties dropped."""
    var out = List[String]()
    var cur = String()
    for ch in contents.codepoint_slices():
        if ch == ":" or ch == "\n" or ch == "\r":
            _push_trimmed(out, cur)
            cur = String()
        else:
            cur += ch
    _push_trimmed(out, cur)
    return out^


def _push_trimmed(mut out: List[String], raw: String):
    var t = String(raw.strip())
    if t.byte_length() > 0:
        out.append(t)


def find_soname_in_dirs(soname: String, dirs: List[String]) -> Bool:
    """Rust `find_soname_in_dirs`: whether `dir/soname` is a regular file in any directory."""
    for dir in dirs:
        if isfile(dir + "/" + soname):
            return True
    return False


def parse_ldconfig_has_soname(cache_output: String, soname: String) -> Bool:
    """Rust `parse_ldconfig_has_soname`: an `ldconfig -p` line whose first token is exactly `soname`."""
    for line in cache_output.split("\n"):
        if "=>" in line:
            var first = String(line.split()[0]) if len(line.split()) > 0 else String()
            if first == soname:
                return True
    return False


def tool_version(bin: String, args: List[String]) -> Optional[String]:
    """Rust `tool_version`: first non-empty stdout line of a successful run."""
    var argv = List[String]()
    argv.append(bin)
    for a in args:
        argv.append(a)
    var out = run_capture(argv)
    if not out:
        return None
    var o = out.value().copy()
    if o.status != 0:
        return None
    for line in o.stdout.split("\n"):
        var t = String(line.strip())
        if t.byte_length() > 0:
            return t
        return None
    return None


def rustc_host_triple() -> Optional[String]:
    """Rust `rustc_host_triple`: the `host:` line of `rustc -vV`."""
    var argv = List[String]()
    argv.append("rustc")
    argv.append("-vV")
    var out = run_capture(argv)
    if not out:
        return None
    var o = out.value().copy()
    if o.status != 0:
        return None
    for line in o.stdout.split("\n"):
        if line.startswith("host:"):
            return String(String(line.removeprefix("host:")).strip())
    return None


def _one(args: String) -> List[String]:
    var out = List[String]()
    out.append(args)
    return out^


def check_platform_prereqs(host: String):
    """Rust `check_platform_prereqs`. The Linux dlopen / ldconfig probes are markers: see the module note."""
    if "windows-gnu" in host:
        var has_dlltool = tool_version("dlltool", _one("--version")).__bool__()
        var has_as = tool_version("as", _one("--version")).__bool__()
        if has_dlltool and has_as:
            print("[ok]   windows-gnu binutils: dlltool and as found on PATH")
        else:
            print(
                "[warn] windows-gnu binutils: missing dlltool/as on PATH (install MSYS2"
                " mingw-w64-ucrt-x86_64-binutils or switch to x86_64-pc-windows-msvc)"
            )
    if CompilationTarget.is_linux():
        # MARKER: live dlopen / ldconfig probes of libxkbcommon and libwayland-client are not run here.
        if "musl" in host:
            var notice = musl_dlopen_notice(host)
            if notice:
                print(notice.value())


def _project_read(path: String) raises -> String:
    return Path(path).read_text()


def check_project(manifest: String, rune_manifest: Optional[String]) -> Int:
    """Rust `check_project`: crate metadata, `hot` feature, config and Rune pin checks. Returns the error count."""
    var errors = 0
    try:
        var meta = load_crate_meta(manifest)
        print("[ok]   project: " + meta.package_name + " (" + meta.manifest_path + ")")
        if meta.has_hot_feature:
            print("[ok]   hot feature: [features] hot is defined")
        else:
            print(
                "[warn] hot feature: missing in " + meta.manifest_path
                + " — add `hot = [\"rune/hot\"]` under [features] for live patching"
            )
        if meta.has_hot_profile:
            print("[ok]   hot profile: [profile.rune-hot] is defined")
        else:
            print(
                "[info] hot profile: not in Cargo.toml (`rune dev` supplies one automatically when needed)"
            )
        try:
            var cfg = load_rune_toml(meta.crate_dir, meta.workspace_root)
            if cfg:
                print("[ok]   config: " + cfg.value()[0])
            else:
                print("[info] config: no rune.toml (using Cargo.toml metadata / defaults)")
        except err:
            print("[err]  config: " + String(err))
            errors += 1

        var ws_manifest = meta.workspace_root + "/Cargo.toml"
        var required: List[String]
        try:
            required = resolve_required_patches(rune_manifest)
        except err:
            print("[err]  rune manifest: " + err.message)
            return errors + 1
        try:
            var ws_text = _project_read(ws_manifest)
            var crate_text = _project_read(meta.manifest_path)
            var lock_path = meta.workspace_root + "/Cargo.lock"
            var lock_text = Optional[String]()
            try:
                lock_text = Optional[String](_project_read(lock_path))
            except:
                print(
                    "[info] lockfile: no Cargo.lock yet (run `cargo generate-lockfile` or `rune dev` to generate one)"
                )
            try:
                var combined = combine_workspace_and_crate_if_needed(
                    ws_manifest, ws_text, meta.manifest_path, crate_text
                )
                var problems = check_pins(combined, required, lock_text, None)
                if len(problems) == 0:
                    print("[ok]   Rune pins: URL, rev, and [patch.crates-io] agree")
                else:
                    for p in problems:
                        print("[warn] Rune pins: " + p)
            except err:
                print("[err]  Rune pins: " + String(err))
                errors += 1
        except:
            # Rust: the whole pin block is skipped when either manifest cannot be read.
            pass
    except err:
        print("[info] project: " + manifest + " (" + err.message + ")")
    return errors


def run(opts: DoctorArgs) raises CliError:
    """Rust `run`: prints the health report and fails with the error count."""
    var errors = 0

    var rustc = tool_version("rustc", _one("--version"))
    if rustc:
        print("[ok]   rustc: " + rustc.value())
    else:
        print("[err]  rustc: not found on PATH")
        errors += 1
    var cargo = tool_version("cargo", _one("--version"))
    if cargo:
        print("[ok]   cargo: " + cargo.value())
    else:
        print("[err]  cargo: not found on PATH")
        errors += 1

    var host = rustc_host_triple()
    if host:
        print("[ok]   host target: " + host.value())
        check_platform_prereqs(host.value())

    var dx = detect()
    if dx.kind == DX_READY:
        var unpinned_tag = String("")
        if not is_required_dioxus_version(dx.version):
            unpinned_tag = " [unpinned; default pin is 0.7.10]"
        if IS_WINDOWS:
            print(
                "[warn] dx: " + dx.version + " (" + dx.path + ")" + unpinned_tag
                + " — stock upstream dx " + REQUIRED_DX_VERSION
                + " has known Windows patching bugs; `rune dev` defaults to watch-and-restart"
                + " (pass `--mode hot` with a patched/newer dx via RUNE_DX or RUNE_DX_UNPINNED=1 to opt in)"
            )
        else:
            print("[ok]   dx: " + dx.version + " (" + dx.path + ")" + unpinned_tag)
    elif dx.kind == DX_WRONG_VERSION:
        print(
            "[warn] dx: found '" + dx.version + "' at " + dx.path + ", expected dioxus-cli "
            + REQUIRED_DX_VERSION + " (the Deno `dx` command is unrelated). Install with: "
            + install_hint() + " (or set RUNE_DX / RUNE_DX_UNPINNED=1)"
        )
    else:
        print(
            "[warn] dx: not found. `rune dev` will use watch-and-restart mode. For live fn-body patching, install: "
            + install_hint()
        )

    var cwd = getenv("PWD", "")
    if cwd == "":
        raise CliError.new("cannot read current directory: PWD is not set")
    try:
        var manifest = find_manifest(opts.manifest_path, cwd)
        errors += check_project(manifest, opts.rune_manifest)
    except err:
        if opts.manifest_path:
            raise err^
        print("[info] project: no Cargo.toml found in current directory")

    if errors > 0:
        raise CliError.new("doctor reported " + String(errors) + " error(s)")
