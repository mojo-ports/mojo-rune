# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/dev/cdylib/linker.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Startup fast-linker auto-detection for `rune dev --cdylib`.

Probes once at `rune dev` startup (only when the user has not explicitly configured a linker for the
active host target in environment variables or `.cargo/config.toml`) and returns per-crate `rustc`
flags to forward via `cargo rustc -- <args>`.

Deviations from Rust:
- `TargetPlatform` is a set of `PLATFORM_*` integer tags, not an enum. `FastLinkerProbe` and
  `DetectedFastLinker` are structs with the same fields.
- `Option<T>` results are `Optional[T]`; `&str` arguments are `String`.
- Windows is not detected (Mojo 1.3 `CompilationTarget` has no `is_windows`), so it reports
  `PLATFORM_OTHER` and the Windows MSVC probe is deferred. The arm64 check uses `has_neon()` (Mojo
  has no `is_aarch64`). Linux is always glibc: the `musl` triple variant is not distinguished.
  `x86` (32-bit) triples are not produced.
- Rust `select_linux_linker_flag` takes a `cc` probe closure. Mojo 1.3 has no closures, so the probe
  is `probe_cc_linker_flag` called directly, in the same lazy order (cc only runs when the program is
  found on PATH).
- `has_explicit_linker_configured` reads the four fixed environment names (`RUSTFLAGS`,
  `CARGO_ENCODED_RUSTFLAGS`, `CARGO_BUILD_RUSTFLAGS`, `CARGO_TARGET_<TRIPLE>_LINKER|_RUSTFLAGS`) with
  `getenv`, instead of scanning the whole environment. The result is the same because only the active
  triple prefix is matched.
- `apply_extra_path` (Rust `Command::env`) is `extra_path_env`, which returns the new `PATH` value
  for the caller to set on its spawn overrides.
- Empty `PATH` entries are skipped. The temp file name uses `getpid` and the monotonic clock in place
  of a process-wide atomic counter.
"""

from std.ffi import external_call
from std.os import getenv, remove
from std.os.path import exists, isfile
from std.pathlib import Path
from std.sys import CompilationTarget
from std.time import perf_counter_ns

from rune_toml.toml_parser import parse
from rune_toml.toml_value import Value
from rune_cli.dx import home_dir
from rune_cli.git_rev import run_capture

comptime PLATFORM_WINDOWS_MSVC = 0
comptime PLATFORM_WINDOWS_GNU = 1
comptime PLATFORM_LINUX = 2
comptime PLATFORM_MACOS = 3
comptime PLATFORM_OTHER = 4


struct FastLinkerProbe(Copyable, Defaultable, ImplicitlyCopyable, Movable):
    """Discovered fast-linker availability on the current host (after verifying `cc` driver support
    on Linux)."""

    var has_rust_lld: Bool
    var has_lld_link: Bool
    var has_wild: Bool
    var has_mold: Bool
    var has_ld_lld: Bool

    def __init__(out self):
        self.has_rust_lld = False
        self.has_lld_link = False
        self.has_wild = False
        self.has_mold = False
        self.has_ld_lld = False


struct DetectedFastLinker(Copyable, Defaultable, Movable):
    """Result of the one-time startup fast-linker probe."""

    var rustc_args: List[String]
    """Extra `rustc` arguments forwarded after `--` in `cargo rustc -- <args>`."""
    var extra_path_dir: Optional[String]
    """Directory to prepend to `PATH` for `cargo rustc` (Windows MSVC, bundled `rust-lld.exe`)."""

    def __init__(out self):
        self.rustc_args = List[String]()
        self.extra_path_dir = None


# ---------------------------------------------------------------------------
# Small string helpers (byte based; the inputs are ASCII in practice)
# ---------------------------------------------------------------------------


def _sub(s: String, start: Int, end: Int) -> String:
    """Bytes `[start, end)` of `s` as a new String."""
    var bs = s.as_bytes()
    var out = List[UInt8]()
    var i = start
    while i < end:
        out.append(bs[i])
        i += 1
    return String(unsafe_from_utf8=Span(out))


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or (b >= 9 and b <= 13)


def _trim(s: String) -> String:
    """Rust `str::trim` for ASCII whitespace."""
    var bs = s.as_bytes()
    var start = 0
    var end = len(bs)
    while start < end and _is_ws(bs[start]):
        start += 1
    while end > start and _is_ws(bs[end - 1]):
        end -= 1
    return _sub(s, start, end)


def _trim_quotes(s: String) -> String:
    """Rust `trim_matches('"')`."""
    var bs = s.as_bytes()
    var start = 0
    var end = len(bs)
    while start < end and bs[start] == 34:
        start += 1
    while end > start and bs[end - 1] == 34:
        end -= 1
    return _sub(s, start, end)


def _ascii_upper_norm(s: String) -> String:
    """Rust `to_ascii_uppercase().replace(['-', '.'], "_")`."""
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 97 and b <= 122:
            out.append(b - 32)
        elif b == 45 or b == 46:
            out.append(95)
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


def _path_join(base: String, rel: String) -> String:
    """Rust `Path::join` for a relative `rel`."""
    if len(base.as_bytes()) == 0:
        return rel
    if base.endswith("/"):
        return base + rel
    return base + "/" + rel


def _parent(p: String) -> Optional[String]:
    """Rust `Path::parent`: None for the root and for the empty path."""
    var bs = p.as_bytes()
    var end = len(bs)
    while end > 1 and bs[end - 1] == 47:
        end -= 1
    if end == 0 or (end == 1 and bs[0] == 47):
        return None
    var i = end - 1
    while i >= 0 and bs[i] != 47:
        i -= 1
    if i < 0:
        return String("")
    if i == 0:
        return String("/")
    return _sub(p, 0, i)


# ---------------------------------------------------------------------------
# Host target
# ---------------------------------------------------------------------------


def host_target_platform() -> Int:
    """Platform category of the current host build (`PLATFORM_*`). Windows is not detected: Mojo 1.3
    `CompilationTarget` has no `is_windows`, so Windows reports `PLATFORM_OTHER` (deferred)."""
    comptime if CompilationTarget.is_macos():
        return PLATFORM_MACOS
    elif CompilationTarget.is_linux():
        return PLATFORM_LINUX
    else:
        return PLATFORM_OTHER


def host_target_triple() -> String:
    """Rust target triple for the current host build, or "" when unknown."""
    comptime if CompilationTarget.is_macos():
        comptime if CompilationTarget.has_neon():
            return "aarch64-apple-darwin"
        else:
            return "x86_64-apple-darwin"
    elif CompilationTarget.is_linux():
        comptime if CompilationTarget.has_neon():
            return "aarch64-unknown-linux-gnu"
        else:
            return "x86_64-unknown-linux-gnu"
    else:
        return ""


# ---------------------------------------------------------------------------
# rustc arguments
# ---------------------------------------------------------------------------


def _push_pair(mut args: List[String], a: String, b: String):
    args.append(a)
    args.append(b)


def fast_linker_rustc_args(
    platform: Int, probe: FastLinkerProbe, explicit_linker: Bool
) -> List[String]:
    """`rustc` arguments for the platform and probe results. Empty when `explicit_linker` is True so
    user-configured linkers are never overridden."""
    var args = List[String]()
    if explicit_linker:
        return args^
    if platform == PLATFORM_WINDOWS_MSVC:
        if probe.has_rust_lld:
            _push_pair(args, "-C", "linker=rust-lld")
        elif probe.has_lld_link:
            _push_pair(args, "-C", "linker=lld-link")
        _push_pair(args, "-C", "link-arg=/DEBUG:NONE")
    elif platform == PLATFORM_LINUX:
        if probe.has_wild:
            _push_pair(args, "-C", "link-arg=--ld-path=wild")
        elif probe.has_mold:
            _push_pair(args, "-C", "link-arg=-fuse-ld=mold")
        elif probe.has_ld_lld:
            _push_pair(args, "-C", "link-arg=-fuse-ld=lld")
    elif platform == PLATFORM_MACOS:
        _push_pair(args, "-C", "split-debuginfo=off")
    return args^


# ---------------------------------------------------------------------------
# Linux probe
# ---------------------------------------------------------------------------


def _find_program_in_dirs(name: String, dirs: List[String]) -> Bool:
    """Rust `find_program_in_dirs`: `dir/name` is a file for some dir."""
    for dir in dirs:
        if isfile(_path_join(dir, name)):
            return True
    return False


def _probe_cc_linker_flag(flag: String) -> Bool:
    """Verifies that the host `cc` driver accepts `flag` when linking a shared library (GCC rejects
    Clang's `--ld-path=wild`, and older GCC rejects `-fuse-ld=mold`)."""
    var tmp_dir = getenv("TMPDIR", "")
    if len(tmp_dir.as_bytes()) == 0:
        tmp_dir = "/tmp"
    var pid = Int(external_call["getpid", Int32]())
    var seq = Int(perf_counter_ns()) % 1_000_000_007
    var tmp_out = _path_join(
        tmp_dir, "rune-cc-linker-probe-" + String(pid) + "-" + String(seq) + ".so"
    )
    var argv = List[String]()
    argv.append("cc")
    argv.append(flag)
    argv.append("-shared")
    argv.append("-nostdlib")
    argv.append("-x")
    argv.append("c")
    argv.append("/dev/null")
    argv.append("-o")
    argv.append(tmp_out)
    var supported = False
    var out = run_capture(argv)
    if out:
        supported = out.value().status == 0
    try:
        if exists(tmp_out):
            remove(tmp_out)
    except:
        pass
    return supported


def select_linux_linker_flag(path_dirs: List[String]) -> FastLinkerProbe:
    """Selects the highest-priority Linux fast linker present in `path_dirs` whose flag is accepted
    by the active `cc` driver (`wild` -> `mold` -> `ld.lld`)."""
    var probe = FastLinkerProbe()
    if _find_program_in_dirs("wild", path_dirs) and _probe_cc_linker_flag("--ld-path=wild"):
        probe.has_wild = True
    elif _find_program_in_dirs("mold", path_dirs) and _probe_cc_linker_flag("-fuse-ld=mold"):
        probe.has_mold = True
    elif _find_program_in_dirs("ld.lld", path_dirs) and _probe_cc_linker_flag("-fuse-ld=lld"):
        probe.has_ld_lld = True
    return probe^


# ---------------------------------------------------------------------------
# Explicit linker detection (cargo config TOML and environment)
# ---------------------------------------------------------------------------


def _rustflags_configure_linker(raw: String) -> Bool:
    """True when a rustflags string selects a linker. The patterns contain no whitespace or \\x1f, so a
    substring match over the whole string is the same as matching each token."""
    return "linker=" in raw or "-fuse-ld=" in raw or "--ld-path=" in raw


def _rustflags_item_configures_linker(item: Value) -> Bool:
    if item.is_str():
        return _rustflags_configure_linker(item.as_str().value())
    if item.is_array():
        for v in item.items:
            if v.is_str() and _rustflags_configure_linker(v.as_str().value()):
                return True
    return False


def _split_top_level_commas(s: String) -> List[String]:
    """Splits on commas outside quotes and parentheses; trims parts and drops empty ones."""
    var parts = List[String]()
    var depth = 0
    var in_quotes = False
    var start = 0
    var bs = s.as_bytes()
    var i = 0
    while i < len(bs):
        var ch = bs[i]
        if ch == 34:
            in_quotes = not in_quotes
        elif ch == 40 and not in_quotes:
            depth += 1
        elif ch == 41 and not in_quotes:
            if depth > 0:
                depth -= 1
        elif ch == 44 and not in_quotes and depth == 0:
            var slice = _trim(_sub(s, start, i))
            if len(slice.as_bytes()) > 0:
                parts.append(slice)
            start = i + 1
        i += 1
    var tail = _trim(_sub(s, start, len(bs)))
    if len(tail.as_bytes()) > 0:
        parts.append(tail)
    return parts^


def _cfg_expr_matches(
    expr: String,
    os: String,
    arch: String,
    env_abi: String,
    is_unix: Bool,
    is_windows: Bool,
) -> Bool:
    var e = _trim(expr)
    if len(e.as_bytes()) == 0:
        return True
    if e.startswith("all(") and e.endswith(")"):
        var parts = _split_top_level_commas(_sub(e, 4, len(e.as_bytes()) - 1))
        for part in parts:
            if not _cfg_expr_matches(part, os, arch, env_abi, is_unix, is_windows):
                return False
        return True
    if e.startswith("any(") and e.endswith(")"):
        var parts = _split_top_level_commas(_sub(e, 4, len(e.as_bytes()) - 1))
        for part in parts:
            if _cfg_expr_matches(part, os, arch, env_abi, is_unix, is_windows):
                return True
        return False
    if e.startswith("not(") and e.endswith(")"):
        return not _cfg_expr_matches(
            _sub(e, 4, len(e.as_bytes()) - 1), os, arch, env_abi, is_unix, is_windows
        )
    if e == "unix":
        return is_unix
    if e == "windows":
        return is_windows
    if "=" in e:
        var eq = e.find("=").value()
        var key = _trim(_sub(e, 0, eq))
        var val = _trim_quotes(_trim(_sub(e, eq + 1, len(e.as_bytes()))))
        if key == "target_os":
            return val == os
        if key == "target_arch":
            return val == arch
        if key == "target_env":
            return val == env_abi
        if key == "target_family":
            return (val == "unix" and is_unix) or (val == "windows" and is_windows)
        return True
    return True


def _cargo_target_spec_matches(spec: String, active_triple: String) -> Bool:
    var trimmed = _trim(spec)
    if len(active_triple.as_bytes()) == 0:
        return True
    if trimmed == active_triple:
        return True
    if not (trimmed.startswith("cfg(") and trimmed.endswith(")")):
        return False
    var inner = _sub(trimmed, 4, len(trimmed.as_bytes()) - 1)
    var is_windows = "-windows-" in active_triple
    var os = String("")
    if is_windows:
        os = "windows"
    elif "-apple-darwin" in active_triple:
        os = "macos"
    elif "-linux-" in active_triple:
        os = "linux"
    var is_unix = os == "linux" or os == "macos"
    var arch = String(active_triple.split("-")[0])
    var env_abi = String("")
    if active_triple.endswith("-msvc"):
        env_abi = "msvc"
    elif active_triple.endswith("-gnu"):
        env_abi = "gnu"
    elif active_triple.endswith("-musl"):
        env_abi = "musl"
    return _cfg_expr_matches(inner, os, arch, env_abi, is_unix, is_windows)


def has_explicit_linker_in_cargo_config(toml_text: String, active_triple: String) -> Bool:
    """True when a Cargo config TOML document explicitly sets a linker or linker-selecting rustflag in
    `[build]` or in a `[target.*]` table matching `active_triple`. Unparseable text is False."""
    var doc: Value
    try:
        doc = parse(toml_text)
    except:
        return False
    var flags = doc.get_path(["build", "rustflags"])
    if flags:
        if _rustflags_item_configures_linker(flags.value()):
            return True
    var targets = doc.get("target")
    if targets and targets.value().is_table():
        var tv = targets.value().copy()
        for i in range(len(tv.keys)):
            var spec = tv.keys[i]
            var item = tv.items[i].copy()
            if not _cargo_target_spec_matches(spec, active_triple) or not item.is_table():
                continue
            var linker = item.get("linker")
            if linker and len(_trim(linker.value().as_str().value()).as_bytes()) > 0:
                return True
            var item_flags = item.get("rustflags")
            if item_flags and _rustflags_item_configures_linker(item_flags.value()):
                return True
    return False


def has_explicit_linker_in_env(vars: List[Tuple[String, String]], active_triple: String) -> Bool:
    """True when an environment variable in `vars` explicitly selects a linker for `active_triple` or
    globally (`RUSTFLAGS`, `CARGO_ENCODED_RUSTFLAGS`, `CARGO_BUILD_RUSTFLAGS`,
    `CARGO_TARGET_<ACTIVE>_LINKER`, `CARGO_TARGET_<ACTIVE>_RUSTFLAGS`)."""
    var has_prefix = len(active_triple.as_bytes()) > 0
    var target_prefix = String("")
    if has_prefix:
        target_prefix = "CARGO_TARGET_" + _ascii_upper_norm(active_triple) + "_"
    for kv in vars:
        var key = kv[0]
        var val = kv[1]
        if has_prefix and key.startswith(target_prefix):
            var rest = _sub(key, len(target_prefix.as_bytes()), len(key.as_bytes()))
            if rest == "LINKER" and len(_trim(val).as_bytes()) > 0:
                return True
            if rest == "RUSTFLAGS" and _rustflags_configure_linker(val):
                return True
        var is_global = key == "RUSTFLAGS" or key == "CARGO_ENCODED_RUSTFLAGS" or key == "CARGO_BUILD_RUSTFLAGS"
        if is_global and _rustflags_configure_linker(val):
            return True
    return False


def _read_opt(path: String) -> Optional[String]:
    """Rust `fs::read_to_string(path).ok()`."""
    if not exists(path):
        return None
    try:
        return Path(path).read_text()
    except:
        return None


def _has_explicit_linker_configured(crate_dir: String, active_triple: String) -> Bool:
    var vars = List[Tuple[String, String]]()
    var names = List[String]()
    names.append("RUSTFLAGS")
    names.append("CARGO_ENCODED_RUSTFLAGS")
    names.append("CARGO_BUILD_RUSTFLAGS")
    if len(active_triple.as_bytes()) > 0:
        var prefix = "CARGO_TARGET_" + _ascii_upper_norm(active_triple) + "_"
        names.append(prefix + "LINKER")
        names.append(prefix + "RUSTFLAGS")
    for name in names:
        var val = getenv(name, "")
        if len(val.as_bytes()) > 0:
            vars.append((name, val))
    if has_explicit_linker_in_env(vars, active_triple):
        return True

    var cur = Optional[String](crate_dir)
    while cur:
        var dir = cur.value()
        for name in [".cargo/config.toml", ".cargo/config"]:
            var text = _read_opt(_path_join(dir, name))
            if text and has_explicit_linker_in_cargo_config(text.value(), active_triple):
                return True
        cur = _parent(dir)

    var cargo_home = getenv("CARGO_HOME", "")
    if len(cargo_home.as_bytes()) == 0:
        var h = home_dir()
        if h:
            cargo_home = _path_join(h.value(), ".cargo")
    if len(cargo_home.as_bytes()) > 0:
        for name in ["config.toml", "config"]:
            var text = _read_opt(_path_join(cargo_home, name))
            if text and has_explicit_linker_in_cargo_config(text.value(), active_triple):
                return True
    return False


# ---------------------------------------------------------------------------
# Sysroot and PATH helpers
# ---------------------------------------------------------------------------


def sysroot_rust_lld_dir(sysroot: String, host_triple: String) -> Optional[String]:
    """`<sysroot>/lib/rustlib/<host_triple>/bin` when bundled `rust-lld.exe` exists there."""
    var bin_dir = _path_join(
        _path_join(_path_join(_path_join(sysroot, "lib"), "rustlib"), host_triple), "bin"
    )
    if isfile(_path_join(bin_dir, "rust-lld.exe")):
        return bin_dir
    return None


def _probe_rustc_sysroot() -> Optional[String]:
    var rustc = getenv("RUSTC", "")
    if len(rustc.as_bytes()) == 0:
        rustc = "rustc"
    var argv = List[String]()
    argv.append(rustc)
    argv.append("--print")
    argv.append("sysroot")
    var out = run_capture(argv)
    if not out:
        return None
    var output = out.value().copy()
    if output.status != 0:
        return None
    var trimmed = _trim(output.stdout)
    if len(trimmed.as_bytes()) == 0:
        return None
    return trimmed


def _env_path_dirs() -> List[String]:
    """Entries of `PATH` (':'-separated); empty entries are skipped."""
    var dirs = List[String]()
    var path = getenv("PATH", "")
    var bs = path.as_bytes()
    var start = 0
    var i = 0
    while i <= len(bs):
        if i == len(bs) or bs[i] == 58:
            if i > start:
                dirs.append(_sub(path, start, i))
            start = i + 1
        i += 1
    return dirs^


def extra_path_env(extra_path_dir: Optional[String]) -> Optional[String]:
    """The `PATH` value to set when `extra_path_dir` is present: the directory first, then the
    existing `PATH`. The caller applies it as a spawn override (Rust `Command::env`)."""
    if not extra_path_dir:
        return None
    var existing = getenv("PATH", "")
    if len(existing.as_bytes()) == 0:
        return extra_path_dir.value()
    return extra_path_dir.value() + ":" + existing


# ---------------------------------------------------------------------------
# Startup probe
# ---------------------------------------------------------------------------


def detect_fast_linker(crate_dir: String) -> DetectedFastLinker:
    """Probes the host once at `rune dev` startup for a fast linker unless the user explicitly
    configured a linker for the active target via environment variables or `.cargo/config.toml`."""
    var active_triple = host_target_triple()
    if _has_explicit_linker_configured(crate_dir, active_triple):
        return DetectedFastLinker()

    var platform = host_target_platform()
    var probe = FastLinkerProbe()
    var extra_path_dir: Optional[String] = None

    if platform == PLATFORM_WINDOWS_MSVC:
        var sysroot = _probe_rustc_sysroot()
        if sysroot:
            var dir = sysroot_rust_lld_dir(sysroot.value(), active_triple)
            if dir:
                probe.has_rust_lld = True
                extra_path_dir = dir
        if not probe.has_rust_lld:
            probe.has_lld_link = _find_program_in_dirs("lld-link.exe", _env_path_dirs())
    elif platform == PLATFORM_LINUX:
        probe = select_linux_linker_flag(_env_path_dirs())

    var out = DetectedFastLinker()
    out.rustc_args = fast_linker_rustc_args(platform, probe, False)
    out.extra_path_dir = extra_path_dir^
    return out^
