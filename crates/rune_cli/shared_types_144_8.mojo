# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/bundle/cli.rs (AppImageArgs, MsixArgs), crates/rune-cli/src/bundle/mod.rs (BundleFormat), crates/rune-cli/src/inspect/compat.rs (ClientVersionInfo), crates/rune-cli/src/external.rs (is_valid_external_name), crates/rune-cli/src/inspect/unix_socket.rs (validate_unix_socket_path_input)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-cli import cycle (args/capture, args/commands, bundle and 9 more).

Deviations from Rust:
- `Option<T>` fields are `Optional[T]`; `Vec<T>` is `List[T]`.
- `ClientVersionInfo<'a>` owns its `&str` fields as `String`s; `current()` reads `build_rev()` from lib.mojo
  and uses the Cargo package version "0.0.1" as a constant (Mojo has no `env!`).
- `check_hello_compatibility` quotes strings the way Rust's `{:?}` does for plain ASCII only (no escapes).
- Rust `str::trim` is ASCII-whitespace trim here.
- `BundleFormat::parse`, `target_os`, `target_key` and `defaults_for` need `CliError`
  (144.2) or `BundleTargetOs` / `BundleArch` (bundle/mod.rs, part 144.12), so they stay in 144.12.
- `validate_unix_socket_path_input` returns `Result<(), String>` as `raises` with the same message.
- Enum equality uses `==` through the `Equatable` conformance.
"""

from std.os import getenv, stat
from std.ffi import external_call
from std.sys import CompilationTarget

from rune_json.value import Value
from rune_cli.git_rev import is_valid_git_sha
from rune_cli.inspect_mcp.mod import MAX_RPC_REPLY_BYTES, rpc_read_timeout
from rune_cli.json import json_line, parse_slice
from rune_cli.lib import CliError, build_rev


comptime INSPECT_PROTOCOL_NAME = "rune-inspect"
comptime INSPECT_PROTOCOL_VERSION: UInt32 = 2
comptime INSPECT_PROTOCOL_MIN_VERSION: UInt32 = 1


struct AppImageArgs(Copyable, Movable, Defaultable):
    """Rust `AppImageArgs`: sidecar `--appimagetool` and `--appimage-runtime-file` flags."""

    var appimagetool: Optional[String]
    var appimage_runtime_file: Optional[String]

    def __init__(out self):
        self.appimagetool = None
        self.appimage_runtime_file = None


struct MsixArgs(Copyable, Movable, Defaultable):
    """Rust `MsixArgs`: sidecar `--appinstaller-url` flag."""

    var appinstaller_url: Optional[String]

    def __init__(out self):
        self.appinstaller_url = None


struct BundleArgs(Copyable, Movable, Defaultable):
    """Rust `BundleArgs` (bundle/cli.rs): parsed options for `rune bundle`.

    Lives here, not in bundle/cli.mojo, so that args/mod.mojo's `Command` can hold it without an
    import cycle (bundle/cli.mojo imports args/mod.mojo for `Command`).
    """

    var manifest_path: Optional[String]
    var package: Optional[String]
    var bin: Optional[String]
    var features: List[String]
    var no_default_features: Bool
    var target: Optional[String]
    var debug: Bool
    var target_dir: Optional[String]
    var bin_path: Optional[String]
    var out_dir: Optional[String]
    var name: Optional[String]
    var id: Optional[String]
    var version: Optional[String]
    var build_version: Optional[String]
    var icon: Optional[String]
    var resources: List[String]
    var schemes: List[String]
    var file_types: List[String]
    var category: Optional[String]
    var copyright: Optional[String]
    var min_macos: Optional[String]
    var entitlements: Optional[String]
    var usage: List[Tuple[String, String]]
    var mic: Optional[String]
    var camera: Optional[String]
    var formats: List[BundleFormat]
    var sign_identity: Optional[String]
    var notarize: Bool
    var sign: Bool
    var publisher: Optional[String]
    var shortcut_basename: Optional[String]
    var dry_run: Bool
    var json: Bool

    def __init__(out self):
        self.manifest_path = None
        self.package = None
        self.bin = None
        self.features = List[String]()
        self.no_default_features = False
        self.target = None
        self.debug = False
        self.target_dir = None
        self.bin_path = None
        self.out_dir = None
        self.name = None
        self.id = None
        self.version = None
        self.build_version = None
        self.icon = None
        self.resources = List[String]()
        self.schemes = List[String]()
        self.file_types = List[String]()
        self.category = None
        self.copyright = None
        self.min_macos = None
        self.entitlements = None
        self.usage = List[Tuple[String, String]]()
        self.mic = None
        self.camera = None
        self.formats = List[BundleFormat]()
        self.sign_identity = None
        self.notarize = False
        self.sign = False
        self.publisher = None
        self.shortcut_basename = None
        self.dry_run = False
        self.json = False


struct ClientVersionInfo(Copyable, Movable):
    """Rust `ClientVersionInfo<'a>`: protocol and Rune build metadata for a `hello` comparison."""

    var protocol_version: UInt32
    var protocol_min_version: UInt32
    var rune_version: String
    var rune_rev: String

    def __init__(
        out self,
        protocol_version: UInt32,
        protocol_min_version: UInt32,
        var rune_version: String,
        var rune_rev: String,
    ):
        self.protocol_version = protocol_version
        self.protocol_min_version = protocol_min_version
        self.rune_version = rune_version^
        self.rune_rev = rune_rev^

    @staticmethod
    def current() -> ClientVersionInfo:
        """Rust `ClientVersionInfo::current`: this build's protocol range, Rune version and BUILD_REV."""
        return ClientVersionInfo(
            INSPECT_PROTOCOL_VERSION,
            INSPECT_PROTOCOL_MIN_VERSION,
            String("0.0.1"),
            build_rev(),
        )


enum CompatSeverity(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `CompatSeverity`: a wire-usable skew (Warning) or an incompatible protocol (Incompatible)."""

    case Warning
    case Incompatible


struct CompatDiagnostic(Copyable, Movable):
    """Rust `CompatDiagnostic`: severity and actionable message."""

    var severity: CompatSeverity
    var message: String

    def __init__(out self, severity: CompatSeverity, var message: String):
        self.severity = severity
        self.message = message^


enum BundleFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `BundleFormat`: output package formats supported by `rune bundle`."""

    case App
    case AppZip
    case Dmg
    case WinDir
    case WinZip
    case WinSetup
    case Msix
    case LinuxDir
    case TarGz
    case Deb
    case AppImage


def bundle_format_as_str(fmt: BundleFormat) -> String:
    """Rust `BundleFormat::as_str`: the canonical CLI spelling of a format."""
    if fmt == BundleFormat.App:
        return "app"
    if fmt == BundleFormat.AppZip:
        return "app-zip"
    if fmt == BundleFormat.Dmg:
        return "dmg"
    if fmt == BundleFormat.WinDir:
        return "win-dir"
    if fmt == BundleFormat.WinZip:
        return "win-zip"
    if fmt == BundleFormat.WinSetup:
        return "win-setup"
    if fmt == BundleFormat.Msix:
        return "msix"
    if fmt == BundleFormat.LinuxDir:
        return "linux-dir"
    if fmt == BundleFormat.TarGz:
        return "tar-gz"
    if fmt == BundleFormat.Deb:
        return "deb"
    return "appimage"


def is_valid_external_name(name: String) -> Bool:
    """Rust `is_valid_external_name`: true if the name matches `[A-Za-z0-9][A-Za-z0-9_-]*`."""
    var bytes = name.as_bytes()
    var n = len(bytes)
    if n == 0:
        return False
    for i in range(n):
        var b = Int(bytes[i])
        var alnum = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        if i == 0:
            if not alnum:
                return False
        elif not (alnum or b == 95 or b == 45):
            return False
    return True


def validate_unix_socket_path_input(bytes: List[UInt8]) raises:
    """Rust `validate_unix_socket_path_input`: basic invariants of a socket path's raw bytes."""
    var n = len(bytes)
    if n == 0:
        raise Error("Unix inspect socket path must not be empty")
    for i in range(n):
        if bytes[i] == 0:
            raise Error("Unix inspect socket path must not contain NUL bytes")
    if bytes[n - 1] == 47:
        raise Error("Unix inspect socket path must end with a socket filename")
    # Last segment after the final '/' (the whole path when there is none).
    var start = 0
    for i in range(n):
        if bytes[i] == 47:
            start = i + 1
    var seg_len = n - start
    if seg_len == 0:
        raise Error("Unix inspect socket path must end with a socket filename")
    if seg_len == 1 and bytes[start] == 46:
        raise Error("Unix inspect socket path must end with a socket filename")
    if seg_len == 2 and bytes[start] == 46 and bytes[start + 1] == 46:
        raise Error("Unix inspect socket path must end with a socket filename")


def _builtin_command_names() -> List[String]:
    """Built-in `rune` command names that external binaries may never shadow (external.rs BUILTIN_COMMANDS)."""
    var names = List[String]()
    for n in [
        "new", "dev", "check", "pins", "doctor", "preview", "capture", "replay", "inspect", "android",
        "bundle", "split", "help", "version",
    ]:
        names.append(String(n))
    return names^


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        var c = Int(b)
        if c >= 65 and c <= 90:
            c += 32
        out += String(chr(c))
    return out^


def is_builtin_command(name: String) -> Bool:
    """Rust `is_builtin_command`: ASCII case-insensitive match against the built-in command names."""
    var lower = _ascii_lower(name)
    for b in _builtin_command_names():
        if lower == b:
            return True
    return False


def _is_executable_file(path: String) -> Bool:
    """Rust `is_executable_file` (unix): a regular file, following symlinks, with any exec bit set."""
    try:
        var mode = Int(stat(path).st_mode)
        return (mode & 0o170000) == 0o100000 and (mode & 0o111) != 0
    except:
        return False


def _join_path(dir: String, name: String) -> String:
    """`PathBuf::join` for a relative `name`: one separator between dir and name."""
    if dir.endswith("/"):
        return dir + name
    return dir + "/" + name


def find_in_dirs(name: String, dirs: List[String]) -> Optional[String]:
    """Rust `find_in_dirs` (unix): first executable `rune-<name>` in `dirs`, never shadowing built-ins.

    Platform extensions are unix-only here (`[""]`); the Windows PATHEXT branch is not ported.
    """
    if not is_valid_external_name(name) or is_builtin_command(name):
        return None
    for dir in dirs:
        if dir == "":
            continue
        var candidate = _join_path(dir, "rune-" + name)
        if _is_executable_file(candidate):
            return Optional[String](candidate)
    return None


def _push_unique(mut dirs: List[String], dir: String):
    if dir == "":
        return
    for existing in dirs:
        if existing == dir:
            return
    dirs.append(dir)


def search_dirs_from(path_var: String, cargo_home: String, home_dir: String) -> List[String]:
    """Rust `search_dirs_from` (unix): PATH entries, then `$CARGO_HOME/bin`, then `~/.cargo/bin`.

    An empty string stands for an unset (or empty) variable, as Rust's `Option` filters do.
    PATH is split on ':' and empty segments are skipped; duplicates keep their first position.
    """
    var dirs = List[String]()
    var bytes = path_var.as_bytes()
    var n = len(bytes)
    var start = 0
    var i = 0
    while i <= n:
        if i == n or bytes[i] == 58:
            _push_unique(dirs, String(path_var[byte=start:i]))
            start = i + 1
        i += 1
    if cargo_home != "":
        _push_unique(dirs, _join_path(cargo_home, "bin"))
    if home_dir != "":
        _push_unique(dirs, _join_path(_join_path(home_dir, ".cargo"), "bin"))
    return dirs^


def search_dirs() -> List[String]:
    """Rust `search_dirs`: reads PATH, CARGO_HOME and HOME from the environment.

    Deviation: HOME is read with `getenv("HOME")`; Rust uses `dx::home_dir` (part 144.2, not ported).
    """
    return search_dirs_from(getenv("PATH", ""), getenv("CARGO_HOME", ""), getenv("HOME", ""))


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 11 or b == 12


def _trim_ascii(s: String) -> String:
    """ASCII whitespace trim of both ends (Rust `str::trim`)."""
    var bytes = s.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and _is_ws(bytes[start]):
        start += 1
    while end > start and _is_ws(bytes[end - 1]):
        end -= 1
    return String(s[byte=start:end])


def _lower_b(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def revs_match(a: String, b: String) -> Bool:
    """Rust `revs_match`: same commit, by case-insensitive equality or a 7..=40 hex prefix match."""
    var ta = _trim_ascii(a)
    var tb = _trim_ascii(b)
    var ab = ta.as_bytes()
    var bb = tb.as_bytes()
    if len(ab) == 0 or len(bb) == 0 or _ascii_lower(ta) == _ascii_lower(tb):
        return True
    if not is_valid_git_sha(ta) or not is_valid_git_sha(tb):
        return False
    var n = min(len(ab), len(bb))
    for i in range(n):
        if _lower_b(ab[i]) != _lower_b(bb[i]):
            return False
    return True


def short_rev(rev: String) -> String:
    """Rust `short_rev`: the trimmed revision, or its 9-char prefix when it is a full hex SHA (>10 chars)."""
    var trimmed = _trim_ascii(rev)
    var bytes = trimmed.as_bytes()
    if len(bytes) <= 10:
        return trimmed
    for b in bytes:
        var c = Int(b)
        var hex = (c >= 48 and c <= 57) or (c >= 65 and c <= 70) or (c >= 97 and c <= 102)
        if not hex:
            return trimmed
    return String(trimmed[byte=0:9])


def _str_field(val: Value, key: String) -> Optional[String]:
    var found = val.get(key)
    if not found:
        return None
    return found.value().as_str()


def _nonempty_str(val: Value, key: String) -> Optional[String]:
    """Rust `nonempty_str`: the trimmed, non-empty string at `key`."""
    var s = _str_field(val, key)
    if not s:
        return None
    var t = _trim_ascii(s.value())
    if len(t.as_bytes()) == 0:
        return None
    return Optional[String](t)


def _u32_field(val: Value, key: String) -> Optional[UInt32]:
    """Rust `parse_u32_field`: an unsigned integer at `key` that fits in u32."""
    var found = val.get(key)
    if not found:
        return None
    var n = found.value().as_u64()
    if not n:
        return None
    var v = n.value()
    if v > UInt64(4294967295):
        return None
    return Optional[UInt32](UInt32(v))


def _format_rev_label(rev: Optional[String]) -> String:
    """Rust `format_rev_label`: short trimmed revision, or "unknown" when absent or blank."""
    if rev:
        var t = _trim_ascii(rev.value())
        if len(t.as_bytes()) > 0:
            return short_rev(t)
    return String("unknown")


def _opt_version(v: Optional[UInt32]) -> String:
    """Rust `OptVersion`: "v<n>" or "unknown"."""
    if v:
        return String("v") + String(v.value())
    return String("unknown")


def _diag(severity: CompatSeverity, var message: String) -> Optional[CompatDiagnostic]:
    return Optional[CompatDiagnostic](CompatDiagnostic(severity, message^))


def check_hello_compatibility(
    hello: Value,
    client: ClientVersionInfo,
    requested_method: Optional[String],
) -> Optional[CompatDiagnostic]:
    """Rust `check_hello_compatibility`: compares a server `hello` result with `client`.

    Returns the first actionable diagnostic: protocol name, protocol range, requested method,
    protocol skew, Rune revision, then Rune version.
    """
    var proto = _str_field(hello, "protocol")
    if proto:
        if proto.value() != INSPECT_PROTOCOL_NAME:
            return _diag(
                CompatSeverity.Incompatible,
                String('unexpected inspect protocol "') + proto.value()
                + String('" (client expects "') + INSPECT_PROTOCOL_NAME + String('")'),
            )

    var server_rev = _nonempty_str(hello, "runeRev")
    var server_pkg_ver = _nonempty_str(hello, "runeVersion")
    var client_rev_t = _trim_ascii(client.rune_rev)
    var client_rev: Optional[String] = None
    if len(client_rev_t.as_bytes()) > 0:
        client_rev = Optional[String](client_rev_t)
    var s_rev_lbl = _format_rev_label(server_rev)
    var c_rev_lbl = _format_rev_label(client_rev)

    var server_ver = _u32_field(hello, "version")
    var server_min = _u32_field(hello, "minVersion")
    if not server_min:
        server_min = server_ver

    if server_ver and server_min:
        var s_ver = server_ver.value()
        var s_min = server_min.value()
        if s_min > client.protocol_version:
            return _diag(
                CompatSeverity.Incompatible,
                String("inspect protocol mismatch: server requires v") + String(s_min)
                + String("..=v") + String(s_ver) + String(" (rev ") + s_rev_lbl
                + String("), but rune-cli supports v") + String(client.protocol_min_version)
                + String("..=v") + String(client.protocol_version) + String(" (rev ") + c_rev_lbl
                + String("); reinstall rune-cli from the server's Rune pin"),
            )
        if s_ver < client.protocol_min_version:
            return _diag(
                CompatSeverity.Incompatible,
                String("inspect protocol mismatch: server speaks v") + String(s_ver)
                + String(" (rev ") + s_rev_lbl + String("), but rune-cli requires at least v")
                + String(client.protocol_min_version) + String(" (rev ") + c_rev_lbl
                + String("); update the app's Rune pin or use a matching rune-cli"),
            )

    if requested_method:
        var methods = hello.get("methods")
        if methods and methods.value().is_array():
            var arr = methods.value().copy()
            var has_name = False
            var matched = False
            for i in range(arr.len()):
                var item = arr.index(i)
                if item:
                    var name = item.value().as_str()
                    if name:
                        has_name = True
                        if name.value() == requested_method.value():
                            matched = True
            if has_name and not matched:
                var supported = String()
                var first = True
                for i in range(arr.len()):
                    var item = arr.index(i)
                    if item:
                        var name = item.value().as_str()
                        if name:
                            if not first:
                                supported += String(", ")
                            supported += name.value()
                            first = False
                return _diag(
                    CompatSeverity.Incompatible,
                    String('method "') + requested_method.value()
                    + String('" is not supported by this server (protocol ')
                    + _opt_version(server_ver) + String(", server rev ") + s_rev_lbl
                    + String(", client rev ") + c_rev_lbl + String("; supported: ")
                    + supported + String(")"),
                )

    if server_ver and server_min:
        var s_ver = server_ver.value()
        var s_min = server_min.value()
        if s_ver != client.protocol_version:
            var detail: String
            if s_ver < client.protocol_version:
                detail = (
                    String("inspect protocol skew: server speaks v") + String(s_ver)
                    + String(" while rune-cli supports v") + String(client.protocol_version)
                    + String(" (newer commands may be unavailable; server rev ") + s_rev_lbl
                    + String(", client rev ") + c_rev_lbl + String(")")
                )
            else:
                detail = (
                    String("inspect protocol skew: server speaks v") + String(s_ver)
                    + String(" (min v") + String(s_min) + String(") while rune-cli supports up to v")
                    + String(client.protocol_version) + String(" (server rev ") + s_rev_lbl
                    + String(", client rev ") + c_rev_lbl
                    + String("; reinstall rune-cli to use newer methods)")
                )
            return _diag(CompatSeverity.Warning, detail^)

    if server_rev and client_rev:
        if not revs_match(client_rev.value(), server_rev.value()):
            var ver_note = String("")
            if server_ver:
                ver_note = String("protocol v") + String(server_ver.value()) + String(" is compatible; ")
            var s_short = short_rev(server_rev.value())
            var c_short = short_rev(client_rev.value())
            return _diag(
                CompatSeverity.Warning,
                String("rune inspect revision mismatch: client rev ") + c_short
                + String(" differs from server rev ") + s_short + String(" (") + ver_note
                + String("reinstall rune-cli at ") + s_short + String(" to align pins)"),
            )

    if server_pkg_ver:
        var s_pkg = server_pkg_ver.value()
        if len(client.rune_version.as_bytes()) > 0 and s_pkg != client.rune_version:
            var ver_note = String("")
            if server_ver:
                ver_note = String(" (protocol v") + String(server_ver.value()) + String(" is compatible)")
            return _diag(
                CompatSeverity.Warning,
                String("rune inspect version mismatch: client v") + client.rune_version
                + String(" differs from server v") + s_pkg + ver_note,
            )

    return None


comptime _AF_UNIX: Int32 = 1
comptime _SOCK_STREAM: Int32 = 1
comptime UNIX_SUN_PATH_MAX: Int = 103 if CompilationTarget.is_macos() else 107


def unix_sockaddr(path: String) -> List[UInt8]:
    """sockaddr_un bytes for path: macOS leads with sun_len, Linux with a 16-bit family.

    Only the direct-path case: the caller checks the length against UNIX_SUN_PATH_MAX.
    """
    var b = path.as_bytes()
    comptime off = 2  # sun_len + family on macOS, 16-bit family on Linux
    var out = List[UInt8](length=off + len(b) + 1, fill=0)
    if CompilationTarget.is_macos():
        out[0] = UInt8(off + len(b))
        out[1] = UInt8(_AF_UNIX)
    else:
        out[0] = UInt8(_AF_UNIX)
    for i in range(len(b)):
        out[off + i] = b[i]
    return out^


def connect_unix_stream(path: String) raises -> Int32:
    """Rust `connect_unix_stream`, direct-path case: connect and return the socket fd.

    Paths longer than UNIX_SUN_PATH_MAX need the temporary-symlink alias (unix_socket.rs
    TempSocketAlias), which is deferred. The caller owns and must close the returned fd.
    """
    if len(path.as_bytes()) == 0 or len(path.as_bytes()) > UNIX_SUN_PATH_MAX:
        raise Error("Unix socket path must be 1.." + String(UNIX_SUN_PATH_MAX) + " bytes")
    var fd = external_call["socket", Int32, Int32, Int32, Int32](_AF_UNIX, _SOCK_STREAM, 0)
    if fd < 0:
        raise Error("cannot create Unix socket")
    var addr = unix_sockaddr(path)
    var r = external_call["connect", Int32, Int32, Int, Int32](
        fd, Int(addr.unsafe_ptr()), Int32(len(addr))
    )
    _ = len(addr)  # keep the sockaddr buffer alive across the call (Mojo destroys at last use)
    if r != 0:
        _ = external_call["close", Int32, Int32](fd)
        raise Error("cannot connect to Unix socket " + path)
    return fd


comptime _SOL_SOCKET: Int32 = 0xFFFF if CompilationTarget.is_macos() else 1
comptime _SO_RCVTIMEO: Int32 = 0x1006 if CompilationTarget.is_macos() else 20
comptime _SO_SNDTIMEO: Int32 = 0x1005 if CompilationTarget.is_macos() else 21
comptime _AF_INET: Int32 = 2
comptime _AF_INET6: Int32 = 30 if CompilationTarget.is_macos() else 10
comptime _IPPROTO_TCP: Int32 = 6
comptime _TCP_NODELAY: Int32 = 1
comptime _SEND_TIMEOUT_SECS: Float64 = 5.0


def _to_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=len(s.as_bytes()))
    for b in s.as_bytes():
        out.append(b)
    return out^


def _set_sock_timeout(fd: Int32, opt: Int32, secs: Float64):
    """setsockopt SO_RCVTIMEO / SO_SNDTIMEO with a `timeval` (errors ignored, as Rust `.ok()`)."""
    var whole = Int(secs)
    var tv = List[Int](length=2, fill=0)
    tv[0] = whole
    tv[1] = Int((secs - Float64(whole)) * 1000000.0)
    _ = external_call["setsockopt", Int32, Int32, Int32, Int32, Int, UInt32](
        fd, _SOL_SOCKET, opt, Int(tv.unsafe_ptr()), UInt32(16)
    )
    _ = tv[0]  # keep the timeval buffer alive across the call


def _write_all(fd: Int32, data: List[UInt8]) raises:
    var off = 0
    var n = len(data)
    while off < n:
        var w = external_call["send", Int, Int32, Int, Int, Int32](
            fd, Int(data.unsafe_ptr()) + off, n - off, Int32(0)
        )
        if w <= 0:
            raise Error("write failed")
        off += w


def _read_line_bounded(fd: Int32, limit: Int) raises -> Optional[List[UInt8]]:
    """Rust `read_line_bounded`: one line without its newline (and CR), None at EOF before any byte."""
    var buf = List[UInt8]()
    var chunk = List[UInt8](length=4096, fill=0)
    while True:
        var r = external_call["recv", Int, Int32, Int, Int, Int32](fd, Int(chunk.unsafe_ptr()), 4096, Int32(0))
        if r < 0:
            raise Error("read failed")
        if r == 0:
            if len(buf) == 0:
                return None
            break
        for i in range(r):
            var b = chunk[i]
            if b == 10:
                if len(buf) > 0 and buf[len(buf) - 1] == 13:
                    _ = buf.pop()
                return Optional[List[UInt8]](buf^)
            if len(buf) >= limit:
                raise Error("line exceeds " + String(limit) + "-byte limit")
            buf.append(b)
    if len(buf) > 0 and buf[len(buf) - 1] == 13:
        _ = buf.pop()
    return Optional[List[UInt8]](buf^)


def _read_reply_line(fd: Int32, label: String) raises CliError -> Optional[List[UInt8]]:
    """Reads the reply line; on error the caller closes `fd`."""
    try:
        return _read_line_bounded(fd, MAX_RPC_REPLY_BYTES)
    except e:
        raise CliError.new("failed to read reply from " + label + ": " + String(e))


def _exchange(fd: Int32, request: Value, label: String) raises CliError -> Value:
    """Writes one JSON line, reads one bounded reply line and closes `fd` on every path."""
    _set_sock_timeout(fd, _SO_RCVTIMEO, rpc_read_timeout(request))
    _set_sock_timeout(fd, _SO_SNDTIMEO, _SEND_TIMEOUT_SECS)
    var payload: List[UInt8]
    try:
        payload = _to_bytes(json_line(request, False))
    except e:
        _ = external_call["close", Int32, Int32](fd)
        raise CliError.new("invalid JSON-RPC request: " + String(e))
    try:
        _write_all(fd, payload)
    except e:
        _ = external_call["close", Int32, Int32](fd)
        raise CliError.new("failed to write to " + label + ": " + String(e))
    var line = _read_reply_line(fd, label)
    _ = external_call["close", Int32, Int32](fd)
    if not line:
        raise CliError.new("inspector socket closed before replying")
    try:
        return parse_slice(line.value())
    except e:
        raise CliError.new("invalid JSON-RPC reply: " + String(e))


def _tcp_loopback_sockaddr(addr_str: String) raises CliError -> Tuple[Int32, List[UInt8]]:
    """Parses `127.0.0.1:<port>` or `[::1]:<port>` (literal strict loopback only) into (family, sockaddr).

    Deviation: only the two literal loopback spellings are accepted; any other spelling gets the
    usage error of the first check (upstream reports "refusing" for other literal addresses).
    """
    var usage = (
        "tcp:// inspect endpoint requires a literal loopback address (127.0.0.1:<port> or [::1]:<port>), got \""
        + addr_str + "\""
    )
    var bytes = addr_str.as_bytes()
    var colon = -1
    for i in range(len(bytes)):
        if bytes[i] == 58:
            colon = i
    if colon <= 0 or colon == len(bytes) - 1:
        raise CliError.usage(usage)
    var host = String(addr_str[byte=0:colon])
    var port_str = String(addr_str[byte=colon + 1:len(bytes)])
    var port = 0
    for b in port_str.as_bytes():
        if b < 48 or b > 57:
            raise CliError.usage(usage)
        port = port * 10 + Int(b) - 48
        if port > 65535:
            raise CliError.usage(usage)
    var v6 = host == "[::1]"
    if host == "127.0.0.1":
        var out = List[UInt8](length=16, fill=0)
        out[0] = UInt8(16) if CompilationTarget.is_macos() else UInt8(_AF_INET)
        out[1] = UInt8(_AF_INET) if CompilationTarget.is_macos() else UInt8(0)
        out[2] = UInt8(port // 256)
        out[3] = UInt8(port % 256)
        out[4] = 127
        out[7] = 1
        return (_AF_INET, out^)
    if v6:
        var out = List[UInt8](length=28, fill=0)
        out[0] = UInt8(28) if CompilationTarget.is_macos() else UInt8(_AF_INET6)
        out[1] = UInt8(_AF_INET6) if CompilationTarget.is_macos() else UInt8(0)
        out[2] = UInt8(port // 256)
        out[3] = UInt8(port % 256)
        out[23] = 1
        return (_AF_INET6, out^)
    raise CliError.usage(
        "tcp:// inspect endpoint must target strict loopback (127.0.0.1 or [::1]), refusing " + host
    )


def _send_tcp(addr_str: String, request: Value) raises CliError -> Value:
    """Rust `send_inspect_rpc_loopback_tcp`: blocking connect (Rust uses a 5 s connect timeout here)."""
    var parsed = _tcp_loopback_sockaddr(addr_str)
    var fam = parsed[0]
    var addr = parsed[1].copy()
    var fd = external_call["socket", Int32, Int32, Int32, Int32](fam, _SOCK_STREAM, 0)
    if fd < 0:
        raise CliError.new("failed to connect to tcp://" + addr_str + ": cannot create socket")
    var one = List[Int32](length=1, fill=1)
    _ = external_call["setsockopt", Int32, Int32, Int32, Int32, Int, UInt32](
        fd, _IPPROTO_TCP, _TCP_NODELAY, Int(one.unsafe_ptr()), UInt32(4)
    )
    _ = one[0]
    var r = external_call["connect", Int32, Int32, Int, Int32](
        fd, Int(addr.unsafe_ptr()), Int32(len(addr))
    )
    _ = len(addr)  # keep the sockaddr buffer alive across the call
    if r != 0:
        _ = external_call["close", Int32, Int32](fd)
        raise CliError.new("failed to connect to tcp://" + addr_str)
    return _exchange(fd, request, "tcp://" + addr_str)


def send_inspect_rpc(socket: String, request: Value) raises CliError -> Value:
    """Rust `send_inspect_rpc` (unix and loopback TCP): one JSON-RPC request, one bounded reply.

    Deviations: the Windows named-pipe branch is not ported (macOS/Linux target); the TCP connect has
    no 5 s connect timeout; the Unix path uses `connect_unix_stream` (long-path alias included there
    as a direct connect only, see its note).
    """
    if socket.startswith("tcp://"):
        return _send_tcp(String(socket[byte=6:len(socket.as_bytes())]), request)
    try:
        validate_unix_socket_path_input(_to_bytes(socket))
    except e:
        raise CliError.usage(String(e))
    var fd: Int32
    try:
        fd = connect_unix_stream(socket)
    except e:
        raise CliError.new("failed to connect to " + socket + ": " + String(e))
    return _exchange(fd, request, socket)


# Deferred (need unported parts; one-line markers):
# - parse_capture, parse_check, parse_dev, parse_doctor, parse_new, parse_pins, parse_replay, parse_split: return `Command`, which args/mod.mojo defers to dispatch (144.11), and use usage_fmt/error_fmt (not ported); bodies live in 144.11's args/commands.mojo and args/capture.mojo.
# - parse_bundle_with_extras: needs BundleFormat::parse (bundle/mod.rs, 144.12) and the Command/BundleArgs dispatch types.
# - parse_view, parse_inspect, parse_preview: return `Command`, which is deferred (144.11 dispatch); parse_view and parse_inspect also need the capture/inspect flag helpers.
# - check_lock: needs pins/mod.rs helpers norm_url, rev_matches, toml_err (144.11) and rune_toml.
# - send_inspect_rpc: needs the TCP loopback path of inspect_mcp.rs and the JSON request writer.
# - connect_unix_stream: long-path (> UNIX_SUN_PATH_MAX) temporary symlink alias fallback (unix_socket.rs TempSocketAlias) not ported.
# - BundleFormat::parse, target_os, target_key, defaults_for: need CliError (now ported in lib.mojo) plus BundleTargetOs / BundleArch (144.12).
