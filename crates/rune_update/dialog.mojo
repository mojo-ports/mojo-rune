# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/dialog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native OS message boxes for manual update checks (info/error alerts and Restart/Later
confirmation). Upstream invokes these off the UI thread; this port calls them synchronously.

Deviations:
- `Kind` is an enum in Rust; here it is `Int` codes `KIND_INFO` and `KIND_ERROR`.
- The Windows `TaskDialogIndirect` backend is not ported (Mojo 1.3 targets only macOS and Linux
  here; see step 131). Windows builds return the no-op result.
- Headless detection uses only the non-`in-app` branch of upstream: `RUNE_HEADLESS` or `CI` set to
  a truthy value. The `rune_core::headless` branch is not reachable from this crate.
- The macOS backend runs `/usr/bin/osascript` with stdout piped (for `confirm`) and stdin and
  stderr on /dev/null. The Linux backend runs `zenity`, then `kdialog`, found only in the fixed
  system bin dirs or a safe `PATH` entry (not group or world writable, no `..`).
- Child processes are spawned with `posix_spawnp` in the same way as `rune_cli/git_rev.mojo`.
"""

from std.ffi import external_call
from std.memory import Pointer
from std.os import getenv, stat
from std.sys.info import CompilationTarget


comptime KIND_INFO = 0
comptime KIND_ERROR = 1

comptime _IS_MACOS = CompilationTarget.is_macos()
comptime _IS_LINUX = CompilationTarget.is_linux()
comptime _OSASCRIPT = "/usr/bin/osascript"
comptime _POSIX_SPAWN_FILE_ACTIONS_BYTES: Int = 256
comptime _O_RDONLY: Int32 = 0


def _env_truthy(key: String) -> Bool:
    """Upstream `env_truthy`: set, non-empty, and not `0` or `false` (case-insensitive)."""
    var v = getenv(key)
    if v.byte_length() == 0:
        return False
    var low = v.lower()
    return low != "0" and low != "false"


def is_headless() -> Bool:
    """Upstream `is_headless` without the `in-app` feature: RUNE_HEADLESS or CI is truthy."""
    return _env_truthy("RUNE_HEADLESS") or _env_truthy("CI")


def _cbytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _ptr_cell(addr: Int) -> Int:
    return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=addr)[])


def _environ_base() -> Int:
    """Value of the parent's `char **environ`."""
    comptime if _IS_MACOS:
        return _ptr_cell(Int(external_call["_NSGetEnviron", Int]()))
    else:
        var name = _cbytes("environ")
        return _ptr_cell(Int(external_call["dlsym", Int, Int, Int](0, Int(name.unsafe_ptr()))))


def _is_dir_not_world_writable(path: String) -> Bool:
    try:
        var mode = Int(stat(path).st_mode)
        return (mode & 0o170000) == 0o040000 and (mode & 0o002) == 0
    except:
        return False


def _is_executable_file(path: String) -> Bool:
    try:
        var mode = Int(stat(path).st_mode)
        return (mode & 0o170000) == 0o100000 and (mode & 0o111) != 0 and (mode & 0o002) == 0
    except:
        return False


def _is_safe_bin_dir(dir: String) -> Bool:
    if not dir.startswith("/"):
        return False
    for part in dir.split("/"):
        if part == "..":
            return False
    return _is_dir_not_world_writable(dir)


def _join(dir: String, name: String) -> String:
    if dir.endswith("/"):
        return dir + name
    return dir + "/" + name


def _find_dialog_bin(name: String) -> Optional[String]:
    """Upstream `find_dialog_bin`: fixed system bin dirs first, then safe `PATH` entries."""
    var system_dirs = List[String]()
    system_dirs.append("/usr/bin")
    system_dirs.append("/bin")
    system_dirs.append("/run/current-system/sw/bin")
    system_dirs.append("/run/current-system/profile/bin")
    for dir in system_dirs:
        if _is_safe_bin_dir(dir):
            var cand = _join(dir, name)
            if _is_executable_file(cand):
                return cand
    var path_env = getenv("PATH")
    for dir in path_env.split(":"):
        var d = String(dir)
        var is_system = False
        for sys_dir in system_dirs:
            if d == sys_dir:
                is_system = True
        if is_system or d.byte_length() == 0 or not _is_safe_bin_dir(d):
            continue
        var cand = _join(d, name)
        if _is_executable_file(cand):
            return cand
    return None


def _escape_qt_html(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        if b == 38:
            out += "&amp;"
        elif b == 60:
            out += "&lt;"
        elif b == 62:
            out += "&gt;"
        elif b == 34:
            out += "&quot;"
        elif b == 39:
            out += "&#39;"
        elif b == 0:
            continue
        else:
            out += String(chr(Int(b)))
    return out


def _drain(fd: Int32) -> String:
    var bytes = List[UInt8]()
    while True:
        var chunk = List[UInt8](length=4096, fill=0)
        var n = Int(external_call["read", Int, Int32, Int, Int](fd, Int(chunk.unsafe_ptr()), 4096))
        if n <= 0:
            break
        for i in range(n):
            bytes.append(chunk[i])
    return String(unsafe_from_utf8=Span(bytes))


def _spawn(argv: List[String], capture_stdout: Bool) -> Optional[Tuple[Int32, String]]:
    """Runs `argv` with stdin and stderr on /dev/null. Returns the exit code (-1 when the child
    died from a signal) and, when `capture_stdout`, its stdout. None when the spawn fails."""
    if len(argv) == 0:
        return None
    var fout = List[Int32](length=2, fill=0)
    if capture_stdout:
        if external_call["pipe", Int32, Int](Int(fout.unsafe_ptr())) != 0:
            return None
    var fa = List[UInt8](length=_POSIX_SPAWN_FILE_ACTIONS_BYTES, fill=0)
    var fa_addr = Int(fa.unsafe_ptr())
    var devnull = _cbytes("/dev/null")
    _ = external_call["posix_spawn_file_actions_init", Int32, Int](fa_addr)
    _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
        fa_addr, 0, Int(devnull.unsafe_ptr()), _O_RDONLY, 0
    )
    _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
        fa_addr, 2, Int(devnull.unsafe_ptr()), 1, 0
    )
    if capture_stdout:
        _ = external_call["posix_spawn_file_actions_adddup2", Int32, Int, Int32, Int32](
            fa_addr, fout[1], 1
        )
        _ = external_call["posix_spawn_file_actions_addclose", Int32, Int, Int32](fa_addr, fout[0])
    else:
        _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
            fa_addr, 1, Int(devnull.unsafe_ptr()), 1, 0
        )
    var arg_flat = List[UInt8]()
    var offs = List[Int]()
    for s in argv:
        offs.append(len(arg_flat))
        for b in s.as_bytes():
            arg_flat.append(b)
        arg_flat.append(0)
    var base = Int(arg_flat.unsafe_ptr())
    var argv_ptrs = List[Int]()
    for off in offs:
        argv_ptrs.append(base + off)
    argv_ptrs.append(0)
    var pid = List[Int32](length=1, fill=0)
    var rc = external_call["posix_spawnp", Int32, Int, Int, Int, Int, Int, Int](
        Int(pid.unsafe_ptr()), argv_ptrs[0], fa_addr, 0, Int(argv_ptrs.unsafe_ptr()), _environ_base()
    )
    _ = external_call["posix_spawn_file_actions_destroy", Int32, Int](fa_addr)
    # Buffers whose addresses went to C stay alive to here, after the spawn has copied them.
    _ = len(arg_flat) + len(fa) + len(devnull) + len(argv_ptrs)
    var out = String()
    if capture_stdout:
        _ = external_call["close", Int32, Int32](fout[1])
    if rc != 0:
        if capture_stdout:
            _ = external_call["close", Int32, Int32](fout[0])
        return None
    if capture_stdout:
        out = _drain(fout[0])
        _ = external_call["close", Int32, Int32](fout[0])
    var st = List[Int32](length=1, fill=0)
    _ = external_call["waitpid", Int32, Int32, Int, Int32](pid[0], Int(st.unsafe_ptr()), 0)
    var code: Int32 = -1
    if (st[0] & 0x7F) == 0:
        code = (st[0] >> 8) & 0xFF
    return (code, out^)


def _status(bin: String, args: List[String]) -> Optional[Int32]:
    var argv = List[String]()
    argv.append(bin)
    for a in args:
        argv.append(a)
    var r = _spawn(argv, False)
    if r:
        return r.value()[0]
    return None


def _alert_macos(kind: Int, title: String, message: String):
    var style = "critical" if kind == KIND_ERROR else "informational"
    var script = (
        "on run argv\ndisplay alert (item 1 of argv) message (item 2 of argv) as "
        + style
        + "\nend run"
    )
    var argv = List[String]()
    argv.append(_OSASCRIPT)
    argv.append("-e")
    argv.append(script)
    argv.append("--")
    argv.append(title)
    argv.append(message)
    _ = _spawn(argv, False)


def _confirm_macos(title: String, message: String, primary: String, cancel: String) -> Bool:
    var script = (
        "on run argv\nset r to display alert (item 1 of argv) message (item 2 of argv) as"
        " informational buttons {item 4 of argv, item 3 of argv} default button (item 3 of argv)"
        " cancel button (item 4 of argv)\nreturn button returned of r\nend run"
    )
    var argv = List[String]()
    argv.append(_OSASCRIPT)
    argv.append("-e")
    argv.append(script)
    argv.append("--")
    argv.append(title)
    argv.append(message)
    argv.append(primary)
    argv.append(cancel)
    var r = _spawn(argv, True)
    if not r:
        return False
    var res = r.value()
    return res[0] == 0 and res[1].strip() == primary


def _alert_linux(kind: Int, title: String, message: String):
    var flag = "--error" if kind == KIND_ERROR else "--info"
    var kflag = "--error" if kind == KIND_ERROR else "--msgbox"
    var zenity = _find_dialog_bin("zenity")
    if zenity:
        var args = List[String]()
        args.append(flag)
        args.append("--title")
        args.append(title)
        args.append("--text")
        args.append(message)
        args.append("--no-markup")
        if _status(zenity.value(), args):
            return
    var kdialog = _find_dialog_bin("kdialog")
    if kdialog:
        var args = List[String]()
        args.append("--title")
        args.append(title)
        args.append(kflag)
        args.append(_escape_qt_html(message))
        _ = _status(kdialog.value(), args)


def _confirm_linux(title: String, message: String, primary: String, cancel: String) -> Bool:
    var zenity = _find_dialog_bin("zenity")
    if zenity:
        var args = List[String]()
        args.append("--question")
        args.append("--title")
        args.append(title)
        args.append("--text")
        args.append(message)
        args.append("--no-markup")
        args.append("--ok-label")
        args.append(primary)
        args.append("--cancel-label")
        args.append(cancel)
        var st = _status(zenity.value(), args)
        if st:
            return st.value() == 0
    var kdialog = _find_dialog_bin("kdialog")
    if kdialog:
        var args = List[String]()
        args.append("--title")
        args.append(title)
        args.append("--yesno")
        args.append(_escape_qt_html(message))
        args.append("--yes-label")
        args.append(primary)
        args.append("--no-label")
        args.append(cancel)
        var st = _status(kdialog.value(), args)
        if st:
            return st.value() == 0
    return False


def alert(kind: Int, title: String, message: String):
    """Shows a single-button native alert box (`OK`). No-op in headless or non-desktop builds."""
    if is_headless():
        return
    comptime if _IS_MACOS:
        _alert_macos(kind, title, message)
    elif _IS_LINUX:
        _alert_linux(kind, title, message)


def confirm(title: String, message: String, primary: String, cancel: String) -> Bool:
    """Two-button native confirmation: True when the user chose `primary`. False in headless or
    non-desktop runs."""
    if is_headless():
        return False
    comptime if _IS_MACOS:
        return _confirm_macos(title, message, primary, cancel)
    elif _IS_LINUX:
        return _confirm_linux(title, message, primary, cancel)
    else:
        return False
