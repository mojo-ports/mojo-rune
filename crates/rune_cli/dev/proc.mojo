# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/dev/proc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Child process management with process-group isolation and graceful teardown (Unix).

Deviations from Rust:
- Unix only. The Windows console path (CTRL events, taskkill, console modes) is not ported.
- Spawn is `posix_spawnp` with POSIX_SPAWN_SETPGROUP (pgid = child pid), in place of
  `Command::process_group(0)`. `spawn` takes argv and env overrides; the rest of the environment
  is the parent's.
- The wait while stopping polls `waitpid(WNOHANG)` every 25 ms. Rust uses pidfd (Linux) or
  kqueue (macOS) for a blocking wait. Results are the same; latency is a little higher.
- `Drop` is an explicit `stop()`. Mojo 1.3 has no drop-time teardown here.
- `ExitStatus` is the raw wait status (Int32); `status_success` checks for exit code 0."""

from std.ffi import external_call
from std.memory import Pointer
from std.time import perf_counter_ns, sleep
from rune_unix.err import IS_MACOS
from rune_unix.fd import write as fd_write

comptime GRACEFUL_TIMEOUT_NS: Int = 3_000_000_000
comptime POLL_STEP_NS: Int = 25_000_000
comptime ANSI_TERMINAL_RESTORE: String = "\x1b[?1049l\x1b[?25h\x1b[0m"
comptime SIGINT: Int32 = 2
comptime SIGKILL: Int32 = 9
comptime SIGTERM: Int32 = 15
comptime SIGTTOU: Int32 = 22
comptime SIGCONT: Int32 = 19 if IS_MACOS else 18
comptime SIG_IGN: Int = 1
comptime SIG_ERR: Int = -1
comptime WNOHANG: Int32 = 1
comptime TCSANOW: Int32 = 0
comptime POSIX_SPAWN_SETPGROUP: Int32 = 2
comptime TERMIOS_BYTES: Int = 256
comptime SPAWNATTR_BYTES: Int = 512


def status_success(status: Int32) -> Bool:
    """True for a normal exit with code 0 (raw wait status)."""
    return (status & 0x7F) == 0 and ((status >> 8) & 0xFF) == 0


def _now_ns() -> Int:
    return Int(perf_counter_ns())


def _ptr_cell(addr: Int) -> Int:
    return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=addr)[])


def _cstr_at(addr: Int) -> String:
    var n = Int(external_call["strlen", Int, Int](addr))
    var buf = List[UInt8](length=n, fill=0)
    _ = external_call["memcpy", Int, Int, Int, Int](Int(buf.unsafe_ptr()), addr, n)
    return String(unsafe_from_utf8=Span(buf))


def _cbytes(s: String) -> List[UInt8]:
    """NUL-terminated bytes of a string, for passing as a C string."""
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _environ_base() -> Int:
    """Address of the parent's `char **environ`."""
    comptime if IS_MACOS:
        var pp = Int(external_call["_NSGetEnviron", Int]())
        return _ptr_cell(pp)
    else:
        var name = _cbytes("environ")
        var sym = Int(external_call["dlsym", Int, Int, Int](0, Int(name.unsafe_ptr())))
        return _ptr_cell(sym)


def _merged_env(overrides: List[Tuple[String, String]]) -> List[String]:
    """The parent's environment with `overrides` replacing same-named entries, then appended."""
    var out = List[String]()
    var base = _environ_base()
    var i = 0
    while True:
        var cell = _ptr_cell(base + 8 * i)
        if cell == 0:
            break
        var entry = _cstr_at(cell)
        var key = String()
        for b in entry.as_bytes():
            if b == 61:
                break
            key += String(chr(Int(b)))
        var replaced = False
        for ov in overrides:
            if ov[0] == key:
                replaced = True
        if not replaced:
            out.append(entry)
        i += 1
    for ov in overrides:
        out.append(ov[0] + "=" + ov[1])
    return out^


def _send_group(pid: Int32, sig: Int32):
    """Signal the child's own process group (kill(-pid, sig))."""
    if pid > 0:
        _ = external_call["kill", Int32, Int32, Int32](-pid, sig)


def _set_foreground_pgrp(fd: Int32, pgid: Int32):
    """tcsetpgrp with SIGTTOU ignored around the call, then the old disposition restored."""
    var prev = external_call["signal", Int, Int32, Int](SIGTTOU, SIG_IGN)
    _ = external_call["tcsetpgrp", Int32, Int32, Int32](fd, pgid)
    if prev != SIG_ERR:
        _ = external_call["signal", Int, Int32, Int](SIGTTOU, prev)


def _restore_terminal_if_tty():
    if external_call["isatty", Int32, Int32](2) == 1:
        var msg = _cbytes(ANSI_TERMINAL_RESTORE)
        msg.resize(len(msg) - 1, 0)
        try:
            _ = fd_write(2, msg)
        except:
            pass


def _pack_cstrings(strings: List[String]) -> List[UInt8]:
    """All strings NUL-terminated in one buffer. Offsets are `_cstring_offsets`."""
    var flat = List[UInt8]()
    for s in strings:
        for b in s.as_bytes():
            flat.append(b)
        flat.append(0)
    return flat^


def _cstring_offsets(strings: List[String]) -> List[Int]:
    var offs = List[Int]()
    var pos = 0
    for s in strings:
        offs.append(pos)
        pos += s.byte_length() + 1
    return offs^


def _ptr_array(flat: List[UInt8], offs: List[Int]) -> List[Int]:
    var base = Int(flat.unsafe_ptr())
    var ptrs = List[Int]()
    for off in offs:
        ptrs.append(base + off)
    ptrs.append(0)
    return ptrs^


def _spawn_raw(argv: List[String], overrides: List[Tuple[String, String]]) raises -> Int32:
    """posix_spawnp into its own process group; returns the child pid."""
    if len(argv) == 0:
        raise Error("spawn: empty argv")
    var env_strs = _merged_env(overrides)
    # Named buffers: their heap storage must outlive the spawn call (checked by the keep-alive below).
    var arg_flat = _pack_cstrings(argv)
    var argv_ptrs = _ptr_array(arg_flat, _cstring_offsets(argv))
    var env_flat = _pack_cstrings(env_strs)
    var envp_ptrs = _ptr_array(env_flat, _cstring_offsets(env_strs))

    var attr = List[UInt8](length=SPAWNATTR_BYTES, fill=0)
    var attr_addr = Int(attr.unsafe_ptr())
    _ = external_call["posix_spawnattr_init", Int32, Int](attr_addr)
    _ = external_call["posix_spawnattr_setflags", Int32, Int, Int32](attr_addr, POSIX_SPAWN_SETPGROUP)
    _ = external_call["posix_spawnattr_setpgroup", Int32, Int, Int32](attr_addr, 0)
    var pid = List[Int32](length=1, fill=0)
    var rc = external_call["posix_spawnp", Int32, Int, Int, Int, Int, Int, Int](
        Int(pid.unsafe_ptr()),
        argv_ptrs[0],
        0,
        attr_addr,
        Int(argv_ptrs.unsafe_ptr()),
        Int(envp_ptrs.unsafe_ptr()),
    )
    _ = external_call["posix_spawnattr_destroy", Int32, Int](attr_addr)
    # Keep the packed buffers alive until here.
    _ = len(arg_flat) + len(env_flat) + len(attr)
    if rc != 0:
        raise Error("spawn failed: " + argv[0] + " (errno " + String(rc) + ")")
    return pid[0]


struct ChildGuard(Movable):
    """Owns a spawned child in its own process group and stops it (and its tree) gracefully before
    escalating to SIGKILL. Interactive children also get the terminal state saved and restored."""

    var pid: Int32
    var running: Bool
    var status: Int32
    var term_active: Bool
    var has_termios: Bool
    var termios: List[UInt8]
    var parent_pgid: Int32

    def __init__(out self, pid: Int32):
        self.pid = pid
        self.running = True
        self.status = 0
        self.term_active = False
        self.has_termios = False
        self.termios = List[UInt8]()
        self.parent_pgid = -1

    def id(self) -> Optional[Int32]:
        if self.running:
            return Optional[Int32](self.pid)
        return Optional[Int32]()

    def _reap(mut self) -> Bool:
        """Non-blocking reap. True once the child has exited (or is gone)."""
        if not self.running:
            return True
        var st = List[Int32](length=1, fill=0)
        var r = external_call["waitpid", Int32, Int32, Int, Int32](self.pid, Int(st.unsafe_ptr()), WNOHANG)
        if r == self.pid or r < 0:
            self.running = False
            self.status = st[0]
            return True
        return False

    def _blocking_reap(mut self):
        if not self.running:
            return
        var st = List[Int32](length=1, fill=0)
        _ = external_call["waitpid", Int32, Int32, Int, Int32](self.pid, Int(st.unsafe_ptr()), 0)
        self.running = False
        self.status = st[0]

    def try_wait(mut self) -> Optional[Int32]:
        """The exit status if the child has exited, else None. Restores the terminal on exit."""
        if not self.running:
            return Optional[Int32]()
        if not self._reap():
            return Optional[Int32]()
        if self.term_active:
            self._restore()
            self.term_active = False
            if not status_success(self.status):
                _restore_terminal_if_tty()
        return Optional[Int32](self.status)

    def _wait_for_exit(mut self, timeout_ns: Int) -> Bool:
        if self._reap():
            return True
        if timeout_ns <= 0:
            return False
        var started = _now_ns()
        while True:
            if self._reap():
                return True
            var rem = timeout_ns - (_now_ns() - started)
            if rem <= 0:
                return False
            var step = POLL_STEP_NS if POLL_STEP_NS < rem else rem
            sleep(Float64(step) / 1_000_000_000.0)

    def _terminate_tree(mut self, grace_ns: Int):
        if grace_ns > 0:
            _send_group(self.pid, SIGINT)
            var half = grace_ns // 2
            var first = grace_ns - 500_000_000
            if first < half:
                first = half
            if self._wait_for_exit(first):
                return
            _send_group(self.pid, SIGTERM)
            var remaining = grace_ns - first
            if remaining > 0 and self._wait_for_exit(remaining):
                return
        _send_group(self.pid, SIGKILL)
        if self.running:
            _ = external_call["kill", Int32, Int32, Int32](self.pid, SIGKILL)

    def stop(mut self):
        self.stop_with_timeout(GRACEFUL_TIMEOUT_NS)

    def stop_with_timeout(mut self, grace_ns: Int):
        var stopped_live_child = False
        if self.running and not self._reap():
            self._terminate_tree(grace_ns)
            self._blocking_reap()
            stopped_live_child = True
        var had_terminal = self.term_active
        if self.term_active:
            self._restore()
            self.term_active = False
        if stopped_live_child or had_terminal:
            _restore_terminal_if_tty()

    def _capture_terminal(mut self):
        var tio = List[UInt8](length=TERMIOS_BYTES, fill=0)
        if external_call["isatty", Int32, Int32](0) == 1:
            if external_call["tcgetattr", Int32, Int32, Int](0, Int(tio.unsafe_ptr())) == 0:
                self.termios = tio^
                self.has_termios = True
            var our = external_call["getpgrp", Int32]()
            var fg = external_call["tcgetpgrp", Int32, Int32](0)
            if our > 0 and fg == our:
                self.parent_pgid = our

    def _hand_off_foreground(mut self, child_pid: Int32):
        if self.parent_pgid < 0 or child_pid <= 0:
            return
        _set_foreground_pgrp(0, child_pid)
        _send_group(child_pid, SIGCONT)

    def _restore(mut self):
        if self.parent_pgid >= 0:
            _set_foreground_pgrp(0, self.parent_pgid)
            self.parent_pgid = -1
        if self.has_termios:
            var prev = external_call["signal", Int, Int32, Int](SIGTTOU, SIG_IGN)
            _ = external_call["tcsetattr", Int32, Int32, Int32, Int](0, TCSANOW, Int(self.termios.unsafe_ptr()))
            if prev != SIG_ERR:
                _ = external_call["signal", Int, Int32, Int](SIGTTOU, prev)
            self.has_termios = False


def spawn(argv: List[String], overrides: List[Tuple[String, String]]) raises -> ChildGuard:
    """Spawns a child in its own process group."""
    var pid = _spawn_raw(argv, overrides)
    return ChildGuard(pid)


def spawn_interactive(argv: List[String], overrides: List[Tuple[String, String]]) raises -> ChildGuard:
    """Spawns a child that may own the terminal: saves terminal state first, hands the foreground
    process group to the child when this process owns the TTY, and restores on exit or stop."""
    var guard = ChildGuard(0)
    guard._capture_terminal()
    guard.term_active = True
    var pid = _spawn_raw(argv, overrides)
    guard.pid = pid
    guard.running = True
    guard._hand_off_foreground(pid)
    return guard^
