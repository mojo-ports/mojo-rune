# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/external.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Discovery and execution of external `rune-<name>` subcommands on `PATH` (unix).

`is_valid_external_name`, `is_builtin_command`, `find_in_dirs`, `search_dirs` and
`search_dirs_from` are declared in shared_types_144_8.mojo (part 144.8) and are used from there.

Deviations from Rust:
- `PathBuf` / `OsString` are `String`; `Vec<OsString>` is `List[String]`.
- `check_recursion_depth` takes the raw env value as a `String` where `""` means unset.
- `list_in_dirs` keeps the first directory that provides a name (unix rank is always 0), returns
  names sorted ascending, and skips unreadable directories.
- `run` and `run_inherit` spawn with `posix_spawnp` (inherited stdio). Environment edits are
  applied to a copy of `environ`; the working directory uses `posix_spawn_file_actions_addchdir_np`
  (macOS 26 and later). Rust's `Command::env` is a merge, which is the same here.
- `current_exe` reads `_NSGetExecutablePath` (macOS) or `/proc/self/exe` (Linux). Rust's
  `current_dir` is replaced by `$PWD` because Mojo 1.3 std has no getcwd.
- The Windows `pathext_extensions` / `parse_bin_entry` branches are not ported.
"""

from std.ffi import external_call
from std.memory import Pointer
from std.os import getenv, listdir, stat
from std.pathlib import Path

from rune_unix.err import IS_MACOS

from rune_cli.config import find_manifest, find_workspace_root, parse_toml
from rune_cli.git_rev import is_upstream_rune_url
from rune_cli.lib import CliError, build_rev, default_rev
from rune_cli.pins.entries import DepEntry, collect_dep_entries
from rune_cli.pins.mod import RUNE_PIN_FILE, read_rune_pin
from rune_cli.shared_types_144_8 import is_builtin_command, is_valid_external_name


comptime MAX_RECURSION_DEPTH: UInt8 = 16
comptime RECURSION_ENV: String = "RUNE_EXTERNAL_DEPTH"
comptime BIN_PREFIX: String = "rune-"
comptime CLI_VERSION: String = "0.0.1"
comptime _FILE_ACTIONS_BYTES: Int = 256


@fieldwise_init
struct ExternalArgs(Copyable, Movable):
    """Rust `ExternalArgs`: a resolved external command with trailing arguments."""

    var name: String
    var program: String
    var args: List[String]


@fieldwise_init
struct ExternalCommand(Copyable, Movable):
    """Rust `ExternalCommand`: a discovered `rune-<name>` executable."""

    var name: String
    var program: String


def _join(dir: String, name: String) -> String:
    if dir.endswith("/"):
        return dir + name
    return dir + "/" + name


def _is_executable_file(path: String) -> Bool:
    """Regular file (following symlinks) with an execute bit set."""
    try:
        var mode = Int(stat(path).st_mode)
        return (mode & 0o170000) == 0o100000 and (mode & 0o111) != 0
    except:
        return False


def _bytes_from(s: String, start: Int) -> String:
    """`s[start..]` as a new String (byte offsets; `start` is at most `byte_length()`)."""
    var b = s.as_bytes()
    var out = String()
    for k in range(start, len(b)):
        out += String(chr(Int(b[k])))
    return out^


def check_recursion_depth(name: String, raw: String) raises CliError -> UInt8:
    """Rust `check_recursion_depth`: parses `RUNE_EXTERNAL_DEPTH` and returns depth + 1.

    Unset, blank or non-numeric values count as 0; a numeric value at or above the limit, or one
    that does not fit in u64, is clamped to the limit and rejected.
    """
    var t = raw.strip()
    var depth = UInt8(0)
    var b = t.as_bytes()
    if len(b) > 0:
        var start = 1 if b[0] == 43 else 0
        var all_digits = len(b) > start
        for k in range(start, len(b)):
            if b[k] < 48 or b[k] > 57:
                all_digits = False
        if all_digits:
            if len(b) - start > 19:
                depth = MAX_RECURSION_DEPTH
            else:
                var n = UInt64(0)
                for k in range(start, len(b)):
                    n = n * 10 + UInt64(Int(b[k]) - 48)
                if n >= UInt64(MAX_RECURSION_DEPTH):
                    depth = MAX_RECURSION_DEPTH
                else:
                    depth = UInt8(n)
    if depth >= MAX_RECURSION_DEPTH:
        raise CliError.new(
            "external command recursion limit ("
            + String(Int(MAX_RECURSION_DEPTH))
            + ") exceeded while running `rune "
            + name
            + "`"
        )
    return depth + 1


def cli_rev() -> Optional[String]:
    """Rust `cli_rev`: the build revision, else the default upstream revision, when either is set."""
    var build = build_rev()
    if build.byte_length() > 0:
        return Optional[String](build)
    var default = default_rev()
    if default.byte_length() > 0:
        return Optional[String](default)
    return None


def list_in_dirs(dirs: List[String]) -> List[ExternalCommand]:
    """Rust `list_in_dirs` (unix): executable `rune-<name>` commands, first directory wins, sorted."""
    var names = List[String]()
    var programs = List[String]()
    for dir in dirs:
        if dir == "":
            continue
        try:
            for entry in listdir(dir):
                if not entry.startswith(BIN_PREFIX):
                    continue
                var name = _bytes_from(entry, BIN_PREFIX.byte_length())
                if not is_valid_external_name(name) or is_builtin_command(name):
                    continue
                var seen = False
                for existing in names:
                    if existing == name:
                        seen = True
                        break
                if seen:
                    continue
                var path = _join(dir, entry)
                if _is_executable_file(path):
                    names.append(name)
                    programs.append(path)
        except:
            continue
    # Sort by name (insertion sort), keeping programs aligned.
    for i in range(1, len(names)):
        var j = i
        while j > 0 and names[j - 1] > names[j]:
            var tn = names[j - 1]
            names[j - 1] = names[j]
            names[j] = tn
            var tp = programs[j - 1]
            programs[j - 1] = programs[j]
            programs[j] = tp
            j -= 1
    var out = List[ExternalCommand]()
    for k in range(len(names)):
        out.append(ExternalCommand(names[k], programs[k]))
    return out^


@fieldwise_init
struct WorkspaceContext(Copyable, Movable):
    """Rust `WorkspaceContext`: enclosing workspace root and the single pinned upstream rev, if any."""

    var workspace_root: String
    var pinned_rev: Optional[String]


def _ptr_cell(addr: Int) -> Int:
    return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=addr)[])


def _cstr_at(addr: Int) -> String:
    var n = Int(external_call["strlen", Int, Int](addr))
    var buf = List[UInt8](length=n, fill=0)
    _ = external_call["memcpy", Int, Int, Int, Int](Int(buf.unsafe_ptr()), addr, n)
    return String(unsafe_from_utf8=Span(buf))


def _cbytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _pack_cstrings(strings: List[String]) -> List[UInt8]:
    var flat = List[UInt8]()
    for s in strings:
        for b in s.as_bytes():
            flat.append(b)
        flat.append(0)
    return flat^


def _cstring_ptrs(flat: List[UInt8], strings: List[String]) -> List[Int]:
    """Addresses of each packed string inside `flat`, plus a trailing NULL."""
    var base = Int(flat.unsafe_ptr())
    var ptrs = List[Int]()
    var pos = 0
    for s in strings:
        ptrs.append(base + pos)
        pos += s.byte_length() + 1
    ptrs.append(0)
    return ptrs^


def _environ_base() -> Int:
    """Value of the parent's `char **environ`."""
    comptime if IS_MACOS:
        return _ptr_cell(Int(external_call["_NSGetEnviron", Int]()))
    else:
        var name = _cbytes("environ")
        return _ptr_cell(Int(external_call["dlsym", Int, Int, Int](0, Int(name.unsafe_ptr()))))


def _entry_key(entry: String) -> String:
    var out = String()
    for b in entry.as_bytes():
        if b == 61:
            break
        out += String(chr(Int(b)))
    return out


def _merged_env(removes: List[String], sets: List[Tuple[String, String]]) -> List[String]:
    """The parent's environment without `removes` and without keys that `sets` replaces, then `sets`."""
    var out = List[String]()
    var base = _environ_base()
    var i = 0
    while True:
        var cell = _ptr_cell(base + 8 * i)
        if cell == 0:
            break
        var entry = _cstr_at(cell)
        var key = _entry_key(entry)
        var drop = False
        for r in removes:
            if r == key:
                drop = True
        for kv in sets:
            if kv[0] == key:
                drop = True
        if not drop:
            out.append(entry)
        i += 1
    for kv in sets:
        out.append(kv[0] + "=" + kv[1])
    return out^


def run_inherit(
    argv: List[String],
    removes: List[String],
    sets: List[Tuple[String, String]],
    cwd: Optional[String],
) raises -> Int32:
    """Spawns `argv` with inherited stdio, the environment edited by `removes` and `sets`, and an
    optional working directory; waits for it and returns the raw wait status word.

    Raises when the child cannot be spawned (the message carries the errno).
    """
    if len(argv) == 0:
        raise Error("spawn: empty argv")
    var env_strs = _merged_env(removes, sets)
    var arg_flat = _pack_cstrings(argv)
    var argv_ptrs = _cstring_ptrs(arg_flat, argv)
    var env_flat = _pack_cstrings(env_strs)
    var envp_ptrs = _cstring_ptrs(env_flat, env_strs)
    var fa = List[UInt8](length=_FILE_ACTIONS_BYTES, fill=0)
    var fa_addr = Int(fa.unsafe_ptr())
    _ = external_call["posix_spawn_file_actions_init", Int32, Int](fa_addr)
    var cwd_buf = _cbytes(cwd.value() if cwd else String(""))
    if cwd:
        var rc_cwd = external_call["posix_spawn_file_actions_addchdir_np", Int32, Int, Int](
            fa_addr, Int(cwd_buf.unsafe_ptr())
        )
        if rc_cwd != 0:
            _ = external_call["posix_spawn_file_actions_destroy", Int32, Int](fa_addr)
            raise Error("cannot change to working directory (errno " + String(rc_cwd) + ")")
    var pid = List[Int32](length=1, fill=0)
    var rc = external_call["posix_spawnp", Int32, Int, Int, Int, Int, Int, Int](
        Int(pid.unsafe_ptr()),
        argv_ptrs[0],
        fa_addr,
        0,
        Int(argv_ptrs.unsafe_ptr()),
        Int(envp_ptrs.unsafe_ptr()),
    )
    _ = external_call["posix_spawn_file_actions_destroy", Int32, Int](fa_addr)
    # Mojo destroys a value after its last use, so every buffer whose address was handed to C is
    # kept alive to here, after the spawn has copied what it needs.
    _ = len(arg_flat) + len(env_flat) + len(cwd_buf) + len(argv_ptrs) + len(envp_ptrs) + len(fa)
    if rc != 0:
        raise Error("errno " + String(rc))
    var st = List[Int32](length=1, fill=0)
    _ = external_call["waitpid", Int32, Int32, Int, Int32](pid[0], Int(st.unsafe_ptr()), 0)
    return st[0]


def current_exe() -> Optional[String]:
    """Rust `env::current_exe` (not canonicalized): `_NSGetExecutablePath` on macOS, `/proc/self/exe` elsewhere."""
    var buf = List[UInt8](length=4096, fill=0)
    comptime if IS_MACOS:
        var size = List[UInt32](length=1, fill=UInt32(4096))
        var rc = external_call["_NSGetExecutablePath", Int32, Int, Int](
            Int(buf.unsafe_ptr()), Int(size.unsafe_ptr())
        )
        if rc != 0:
            return None
        return Optional[String](_cstr_at(Int(buf.unsafe_ptr())))
    else:
        var link = _cbytes("/proc/self/exe")
        var n = Int(external_call["readlink", Int, Int, Int, Int](
            Int(link.unsafe_ptr()), Int(buf.unsafe_ptr()), 4095
        ))
        if n <= 0:
            return None
        buf[n] = 0
        return Optional[String](_cstr_at(Int(buf.unsafe_ptr())))


def status_exit_code(status: Int32) -> Optional[Int32]:
    """The exit code of a wait status, or None when the child was killed by a signal."""
    if (status & 0x7F) == 0:
        return Optional[Int32]((status >> 8) & 0xFF)
    return None


def _status_to_result(status: Int32) raises CliError:
    """Rust `status_to_result`: success is Ok; otherwise the exit code, or 128 + signal."""
    var code = status_exit_code(status)
    if code:
        if code.value() == 0:
            return
        raise CliError.with_code("", code.value())
    raise CliError.with_code("", 128 + (status & 0x7F))


def run(args: ExternalArgs) raises CliError:
    """Rust `run`: executes a resolved `rune-<name>` binary with trailing args and Rune context env vars."""
    var next_depth = check_recursion_depth(args.name, getenv(RECURSION_ENV, ""))
    var removes = List[String]()
    removes.append("RUNE_CLI_REV")
    removes.append("RUNE_WORKSPACE_ROOT")
    removes.append("RUNE_PINNED_REV")
    var sets = List[Tuple[String, String]]()
    sets.append(("RUNE_CLI_VERSION", CLI_VERSION))
    sets.append((RECURSION_ENV, String(Int(next_depth))))
    var exe = current_exe()
    if exe:
        sets.append(("RUNE_CLI", exe.value()))
    var rev = cli_rev()
    if rev:
        sets.append(("RUNE_CLI_REV", rev.value()))
    var cwd = getenv("PWD", "")
    if cwd != "":
        var ws = discover_workspace_context(cwd)
        if ws:
            sets.append(("RUNE_WORKSPACE_ROOT", ws.value().workspace_root))
            var pinned = ws.value().pinned_rev
            if pinned:
                sets.append(("RUNE_PINNED_REV", pinned.value()))
    var argv = List[String]()
    argv.append(args.program)
    for a in args.args:
        argv.append(a)
    var status: Int32
    try:
        status = run_inherit(argv, removes, sets, None)
    except e:
        raise CliError.new("failed to execute `" + args.program + "`: " + String(e))
    _status_to_result(status)


def _parent_of(path: String) -> Optional[String]:
    """Rust `Path::parent` for a string path (None for the root or a bare name)."""
    var b = path.as_bytes()
    var last = -1
    for k in range(len(b)):
        if b[k] == 47:
            last = k
    if last < 0:
        return None
    if last == 0:
        return Optional[String]("/")
    return Optional[String](String(path[byte=0:last]))


def _manifest_entries(path: String) -> Optional[List[DepEntry]]:
    """Dependency entries of a manifest file; None when unreadable or not valid TOML."""
    var text: String
    try:
        text = Path(path).read_text()
    except:
        return None
    try:
        var doc = parse_toml(text, path)
        return Optional[List[DepEntry]](collect_dep_entries(doc))
    except:
        return None


def discover_workspace_context(start_dir: String) -> Optional[WorkspaceContext]:
    """Rust `discover_workspace_context`: best-effort offline lookup of the enclosing Rune workspace
    root and the pinned upstream Rune rev (`.rune-pin.json`, else the single upstream rev in the manifests)."""
    var manifest: String
    try:
        manifest = find_manifest(Optional[String](), start_dir)
    except:
        return None
    var manifest_dir = _parent_of(manifest)
    if not manifest_dir:
        return None
    var workspace_root: String
    try:
        workspace_root = find_workspace_root(manifest_dir.value())
    except:
        return None
    var pin_path = workspace_root + "/" + RUNE_PIN_FILE
    try:
        var pin = read_rune_pin(pin_path)
        if pin:
            return Optional[WorkspaceContext](
                WorkspaceContext(workspace_root, Optional[String](pin.value().rev))
            )
    except:
        return None

    var entries_opt = _manifest_entries(manifest)
    if not entries_opt:
        return None
    var entries = entries_opt.value().copy()
    var ws_manifest = workspace_root + "/Cargo.toml"
    if ws_manifest != manifest:
        var more = _manifest_entries(ws_manifest)
        if not more:
            return None
        for e in more.value():
            entries.append(e.copy())

    var is_rune = False
    for e in entries:
        if e.crate_name == "rune" or e.crate_name.startswith("rune-"):
            is_rune = True
        elif e.git_url:
            if is_upstream_rune_url(e.git_url.value()):
                is_rune = True
    if not is_rune:
        return None

    var revs = List[String]()
    for e in entries:
        if not e.git_url:
            continue
        if not is_upstream_rune_url(e.git_url.value()):
            continue
        var raw = String("")
        if e.rev:
            raw = String(e.rev.value().strip())
        if raw == "":
            return Optional[WorkspaceContext](WorkspaceContext(workspace_root, None))
        var rev = raw.lower()
        var seen = False
        for r in revs:
            if r == rev:
                seen = True
        if not seen:
            revs.append(rev)
    if len(revs) == 1:
        return Optional[WorkspaceContext](WorkspaceContext(workspace_root, Optional[String](revs[0])))
    return Optional[WorkspaceContext](WorkspaceContext(workspace_root, None))
