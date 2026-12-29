# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/dx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Detection and version verification for Dioxus CLI (`dx`).

Deviations from Rust:
- The `OnceLock` caches of `RUNE_DX`, `RUNE_DX_UNPINNED`, the candidate list and `HOME` are dropped: the
  environment is read on every call (the results are the same for a single process).
- `read_version` runs the child through `git_rev.run_capture` (posix_spawnp with piped stdout and stderr).
  A spawn failure yields "failed to execute: ..." as in Rust.
- Empty `PATH` entries are skipped (Rust would probe a relative `dx` in the working directory).
"""

from std.os import getenv
from std.os.path import isfile

from rune_cli.git_rev import run_capture
from rune_cli.lib import REQUIRED_DX_VERSION

comptime DX_READY = 0
comptime DX_WRONG_VERSION = 1
comptime DX_MISSING = 2


struct DxStatus(Copyable, Equatable, ImplicitlyCopyable, Movable):
    """Rust `DxStatus`: `kind` is DX_READY (path and version set), DX_WRONG_VERSION (path and version set) or DX_MISSING."""

    var kind: Int
    var path: String
    var version: String

    def __init__(out self, kind: Int, var path: String, var version: String):
        self.kind = kind
        self.path = path^
        self.version = version^

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.path == other.path and self.version == other.version


def install_hint() -> String:
    """Rust `DxStatus::install_hint`."""
    return "cargo install dioxus-cli --version " + REQUIRED_DX_VERSION + " --locked"


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out += String(chr(Int(b) + 32))
        else:
            out += String(chr(Int(b)))
    return out^


def _trim(s: String) -> String:
    return String(s.strip())


def home_dir() -> Optional[String]:
    """Rust `home_dir`: `HOME`, else `USERPROFILE`, when non-empty."""
    var home = getenv("HOME", "")
    if len(home.as_bytes()) > 0:
        return home
    var profile = getenv("USERPROFILE", "")
    if len(profile.as_bytes()) > 0:
        return profile
    return None


def is_any_dioxus_version(version_output: String) -> Bool:
    """True if `version_output` mentions `dioxus` (case-insensitive), excluding unrelated binaries such as Deno's `dx`."""
    return "dioxus" in _ascii_lower(version_output)


def is_required_dioxus_version(version_output: String) -> Bool:
    """True if `version_output` identifies Dioxus CLI `REQUIRED_DX_VERSION` as an exact token (`0.7.10`, `v0.7.10`)."""
    if not is_any_dioxus_version(version_output):
        return False
    var required = _ascii_lower(REQUIRED_DX_VERSION)
    var token = String()
    var tokens = List[String]()
    for b in version_output.as_bytes():
        var is_alnum = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        if is_alnum or b == 46:
            token += String(chr(Int(b)))
        else:
            tokens.append(token)
            token = String()
    tokens.append(token)
    for tok in tokens:
        var t = _ascii_lower(tok)
        if t == required:
            return True
        if len(t.as_bytes()) > 1 and t.startswith("v") and String(t[byte=1:]) == required:
            return True
    return False


def accepts_version(version_output: String, explicit_override: Bool, unpinned: Bool) -> Bool:
    """Rust `accepts_version`: decides whether a `dx --version` string is accepted under the pin policy."""
    if explicit_override and unpinned:
        return not version_output.startswith("failed to execute:")
    if explicit_override or unpinned:
        return is_any_dioxus_version(version_output)
    return is_required_dioxus_version(version_output)


def parse_unpinned_flag(value: String) -> Bool:
    """Rust `parse_unpinned_flag` for `RUNE_DX_UNPINNED`: `1`, `true`, `yes` or `on` (case-insensitive, trimmed)."""
    var t = _ascii_lower(_trim(value))
    return t == "1" or t == "true" or t == "yes" or t == "on"


def _is_unpinned_env() -> Bool:
    return parse_unpinned_flag(getenv("RUNE_DX_UNPINNED", ""))


def _first_line(text: String) -> Optional[String]:
    """Rust `first_line`: the first line of the trimmed text, None when nothing is left."""
    var t = _trim(text)
    if len(t.as_bytes()) == 0:
        return None
    for line in t.split("\n"):
        return String(line)
    return None


def read_version(path: String) -> String:
    """Rust `read_version`: first line of `<path> --version` stdout, else stderr, else `exit <code>`."""
    var argv = List[String]()
    argv.append(path)
    argv.append("--version")
    var out = run_capture(argv)
    if not out:
        return "failed to execute: spawn failed"
    var o = out.value().copy()
    var line = _first_line(o.stdout)
    if line:
        return line.value()
    var err_line = _first_line(o.stderr)
    if err_line:
        return err_line.value()
    return "exit " + String(o.status)


def _auto_candidate_paths() -> List[String]:
    """Rust `auto_candidate_paths`: `$CARGO_HOME/bin/dx`, `~/.cargo/bin/dx`, then each `PATH` entry's `dx`, deduplicated."""
    var out = List[String]()
    var cargo_home = getenv("CARGO_HOME", "")
    if len(cargo_home.as_bytes()) > 0:
        out.append(cargo_home + "/bin/dx")
    var home = home_dir()
    if home:
        var p = home.value() + "/.cargo/bin/dx"
        var seen = False
        for q in out:
            if q == p:
                seen = True
        if not seen:
            out.append(p)
    for part in getenv("PATH", "").split(":"):
        var dir = String(part)
        if len(dir.as_bytes()) == 0:
            continue
        var p = dir + "/dx"
        var seen = False
        for q in out:
            if q == p:
                seen = True
        if not seen:
            out.append(p)
    return out^


def detect() -> DxStatus:
    """Rust `detect`: locates `dx` (RUNE_DX, then auto candidates) and checks it is a supported Dioxus CLI.

    Auto-detected binaries must match `REQUIRED_DX_VERSION`; `RUNE_DX` accepts any Dioxus build and
    `RUNE_DX_UNPINNED` also relaxes the pin on auto-detected paths.
    """
    var unpinned = _is_unpinned_env()
    var explicit = getenv("RUNE_DX", "")
    if len(explicit.as_bytes()) > 0:
        if not isfile(explicit):
            return DxStatus(DX_MISSING, "", "")
        var version = read_version(explicit)
        if accepts_version(version, True, unpinned):
            return DxStatus(DX_READY, explicit, version)
        return DxStatus(DX_WRONG_VERSION, explicit, version)

    var fallback_path = String()
    var fallback_version = String()
    var have_fallback = False
    for path in _auto_candidate_paths():
        if not isfile(path):
            continue
        var version = read_version(path)
        if accepts_version(version, False, unpinned):
            return DxStatus(DX_READY, path, version)
        if not have_fallback:
            have_fallback = True
            fallback_path = path
            fallback_version = version
    if have_fallback:
        return DxStatus(DX_WRONG_VERSION, fallback_path, fallback_version)
    return DxStatus(DX_MISSING, "", "")
