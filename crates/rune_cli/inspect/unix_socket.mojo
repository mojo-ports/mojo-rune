# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/inspect/unix_socket.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unix domain socket connect for paths longer than UNIX_SUN_PATH_MAX, without changing the cwd.

Deviations from Rust:
- Only the connect side is ported. `bind_unix_listener` is a `cfg(test)` helper and is deferred
  (no upstream test in this part; the listener is needed only by tests of other parts).
- The Linux `/proc/self/fd/<dirfd>` fast path (`try_proc_fd_op`) is deferred: this run has no Linux
  target. The temporary-symlink alias below is the portable path and gives the same result.
- Mojo 1.3 has no getcwd, so a relative path is made absolute against `$PWD` (as in capture/mod.mojo).
- Rust's RAII `TempSocketAlias` becomes explicit cleanup after each connect attempt, because Mojo
  1.3 destructors would run at the last use of the value, not at the same points as Rust's Drop.
- Errors are `raises` with the message text; the errno of a failed connect is not kept (the shared
  direct-path connect in shared_types_144_8.mojo reports only the path).
- The alias directory is `/tmp` first, then `$TMPDIR`, as in Rust's `allocate_private_alias_dir`.
- `validate_unix_socket_path_input` stays in shared_types_144_8.mojo (144.8); it is not used here.
"""

from std.ffi import external_call
from std.os import getenv
from std.time import perf_counter_ns

from rune_unix.err import EEXIST, errno, os_error
from rune_cli.inspect_mcp.mod import UNIX_SUN_PATH_MAX
from rune_cli.shared_types_144_8 import connect_unix_stream as _connect_direct

comptime _ALIAS_ATTEMPTS = 64
comptime _ALIAS_DIR_MODE: Int32 = 448  # 0o700


def _cstr(s: String) -> List[UInt8]:
    """NUL-terminated byte copy of `s`; the caller keeps the list alive across the C call."""
    var b = s.as_bytes()
    var out = List[UInt8](length=len(b) + 1, fill=0)
    for i in range(len(b)):
        out[i] = b[i]
    return out^


def _hex(n: Int) -> String:
    var digits = "0123456789abcdef"
    if n == 0:
        return "0"
    var rev = List[String]()
    var v = n
    while v > 0:
        rev.append(String(digits[byte=v % 16]))
        v = v // 16
    var out = String("")
    for i in range(len(rev)):
        out += rev[len(rev) - 1 - i]
    return out


def _is_absolute(p: String) -> Bool:
    return p.byte_length() > 0 and p.as_bytes()[0] == 47


def _absolutize(p: String) -> String:
    """Rust `absolutize`, with `$PWD` standing in for `current_dir` (no getcwd in Mojo 1.3)."""
    if _is_absolute(p):
        return p
    var cwd = getenv("PWD", "")
    if cwd == "":
        cwd = "."
    return cwd + "/" + p


def _split_socket_path(path: String) raises -> Tuple[String, String]:
    """Rust `split_socket_path`: (parent dir, socket file name). The parent is "." when there is no
    directory part and "/" for a root-level name."""
    var b = path.as_bytes()
    var n = len(b)
    if n == 0 or b[n - 1] == 47:
        raise Error("Unix inspect socket path must end with a socket filename")
    var slash = -1
    for i in range(n):
        if b[i] == 47:
            slash = i
    var file_name = String(path[byte=slash + 1:n])
    if file_name == "." or file_name == "..":
        raise Error("Unix inspect socket path must end with a socket filename")
    var parent: String
    if slash < 0:
        parent = "."
    elif slash == 0:
        parent = "/"
    else:
        parent = String(path[byte=0:slash])
    return (parent, file_name)


def _make_alias(link_name: String, target: String) raises -> Tuple[String, String]:
    """Rust `TempSocketAlias::create`: a private 0700 directory holding one symlink `link_name`
    to the absolute `target`. Returns (dir, link). Raises if no directory name is free."""
    var bases = List[String]()
    bases.append("/tmp")
    var tmpdir = getenv("TMPDIR", "")
    if tmpdir != "" and tmpdir != "/tmp":
        bases.append(tmpdir)
    for bi in range(len(bases)):
        var base = bases[bi]
        var pid = Int(external_call["getpid", Int32]())
        var seed = Int(perf_counter_ns() % 1000000000)
        for attempt in range(_ALIAS_ATTEMPTS):
            var dir = base + "/r" + _hex(pid) + "_" + _hex(seed + attempt)
            var dir_c = _cstr(dir)
            var r = external_call["mkdir", Int32, Int, Int32](Int(dir_c.unsafe_ptr()), _ALIAS_DIR_MODE)
            _ = len(dir_c)
            if r == 0:
                var link = dir + "/" + link_name
                var t_c = _cstr(target)
                var l_c = _cstr(link)
                var s = external_call["symlink", Int32, Int, Int](Int(t_c.unsafe_ptr()), Int(l_c.unsafe_ptr()))
                _ = len(t_c)
                _ = len(l_c)
                if s == 0:
                    return (dir, link)
                _ = external_call["rmdir", Int32, Int](Int(dir_c.unsafe_ptr()))
                _ = len(dir_c)
                raise os_error("symlink failed for Unix socket alias")
            if errno() != EEXIST:
                break
    raise Error("failed to allocate temporary Unix socket alias directory")


def _remove_alias(dir: String, link: String):
    """Removes the alias symlink and its directory; errors are ignored like Rust's `.ok()`."""
    var l_c = _cstr(link)
    _ = external_call["unlink", Int32, Int](Int(l_c.unsafe_ptr()))
    _ = len(l_c)
    var d_c = _cstr(dir)
    _ = external_call["rmdir", Int32, Int](Int(d_c.unsafe_ptr()))
    _ = len(d_c)


def connect_unix_stream(path: String) raises -> Int32:
    """Rust `connect_unix_stream`: connects to the socket at `path` and returns its fd (the caller
    owns and closes it). Paths longer than UNIX_SUN_PATH_MAX go through a temporary symlink alias
    of the parent directory, or of the socket itself, so the process cwd never changes.
    """
    if len(path.as_bytes()) <= UNIX_SUN_PATH_MAX:
        return _connect_direct(path)

    var split = _split_socket_path(path)
    var parent = split[0]
    var file_name = split[1]

    # Alias of the parent directory: short enough when the socket name itself fits.
    var abs_parent = _absolutize(parent)
    var parent_alias = _make_alias("d", abs_parent)
    var short_path = parent_alias[1] + "/" + file_name
    if len(short_path.as_bytes()) <= UNIX_SUN_PATH_MAX:
        var fd: Int32
        try:
            fd = _connect_direct(short_path)
        except e:
            _remove_alias(parent_alias[0], parent_alias[1])
            raise e^
        _remove_alias(parent_alias[0], parent_alias[1])
        return fd
    _remove_alias(parent_alias[0], parent_alias[1])

    # Alias of the socket file itself.
    var abs_socket = _absolutize(path)
    var file_alias = _make_alias("s", abs_socket)
    if len(file_alias[1].as_bytes()) > UNIX_SUN_PATH_MAX:
        _remove_alias(file_alias[0], file_alias[1])
        raise Error(
            "temporary Unix socket alias exceeds SUN_PATH_MAX ("
            + String(UNIX_SUN_PATH_MAX) + " bytes)"
        )
    var sfd: Int32
    try:
        sfd = _connect_direct(file_alias[1])
    except e:
        _remove_alias(file_alias[0], file_alias[1])
        raise e^
    _remove_alias(file_alias[0], file_alias[1])
    return sfd


# Deferred (one-line markers):
# - bind_unix_listener (cfg(test) helper): needs a bind(2) FFI and a listener in tests; no test here uses it.
# - try_proc_fd_op (Linux /proc/self/fd fast path): no Linux target in this run; the alias path covers it.
