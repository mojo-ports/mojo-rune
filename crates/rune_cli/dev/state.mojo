# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/dev/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-session dev-state snapshot handoff for `rune dev` (`App::dev_state`).

Creates a per-session state file path (or keeps one already set by the caller) and listens on an
ephemeral loopback control socket. Before the child process restarts after an edit,
`request_save_with_timeout` asks each connected app to flush its snapshot and waits for `OK\\n`.

Deviations from Rust (Mojo 1.3 has no threads, Mutex or atomics):
- The background accept thread becomes a lazy drain: each `request_save` first accepts every
  pending loopback connection (non-blocking listener), then runs the save handshake on them. The set
  of clients seen is the same as long as they connected before the request.
- `Drop` is an explicit `close()`; `OwnedFd` has no drop-time close in Mojo 1.3.
- Durations are `Int` nanoseconds; `Duration::MAX` is `Int` max, and poll timeouts are clamped.
- Sockets come from `rune_http.http_tcp` (the repo's loopback TCP helpers).
- `apply_env` becomes `env_pairs`, a list of (name, value) for the process spawner.
- Tests: the fake app's thread is replaced by the test doing the client steps in order (the
  pre-written `OK` reply and the state-file write happen before the save request)."""

from std.ffi import external_call
from std.os import getenv, mkdir
from std.time import perf_counter_ns
from std.pathlib import Path
from std.os.path import isdir
from rune_unix.fd import OwnedFd, read, write
from rune_http.http_tcp import HostAddr, tcp_accept, tcp_listen_loopback, tcp_readable, tcp_set_nonblocking, tcp_connect
from rune_cli.dev.fingerprint import remove_dir_all_ok
from rune_cli.capture.scan import validate_utf8

comptime STATE_FILE_ENV: String = "RUNE_DEV_STATE_FILE"
comptime STATE_CONTROL_ENV: String = "RUNE_DEV_STATE_CONTROL"
comptime DEFAULT_SAVE_TIMEOUT_NS: Int = 2_000_000_000
comptime MAX_CONTROL_LINE_BYTES: Int = 4096
comptime POLL_MS_MAX: Int = 2147483647


def _now_ns() -> Int:
    return Int(perf_counter_ns())


def _poll_ms(rem_ns: Int) -> Int32:
    """Poll timeout in ms, rounded up and clamped below INFINITE (no Int overflow for huge budgets)."""
    if rem_ns >= POLL_MS_MAX * 1_000_000:
        return Int32(POLL_MS_MAX)
    return Int32(rem_ns // 1_000_000 + 1)


def _accept_nb(listener: Int32) -> Int32:
    """Accepted descriptor, or -1 when no connection is pending."""
    try:
        var c = tcp_accept(listener)
        return c.raw()
    except:
        return -1


def _set_blocking(fd: Int32):
    try:
        tcp_set_nonblocking(fd, False)
    except:
        pass


def _readable(fd: Int32, ms: Int32) -> Bool:
    try:
        return tcp_readable(fd, ms)
    except:
        return False


def _read_byte(fd: Int32) -> Int:
    """One byte from fd, or -1 on EOF or error."""
    var buf = List[UInt8](length=1, fill=0)
    try:
        var n = read(fd, buf)
        if n <= 0:
            return -1
    except:
        return -1
    return Int(buf[0])


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _write_all(fd: Int32, data: List[UInt8]) -> Bool:
    try:
        return write(fd, data) == len(data)
    except:
        return False


def read_control_line_fd(
    fd: Int32, limit: Int, start_ns: Int, budget_ns: Int
) raises -> Optional[String]:
    """Reads one line of at most `limit` bytes (including the trailing '\\n') within `budget_ns`
    counted from `start_ns`. Returns None on EOF before any byte. Errors: over-long line, timeout,
    invalid UTF-8."""
    var buf = List[UInt8]()
    while True:
        var rem = budget_ns - (_now_ns() - start_ns)
        if rem <= 0 or not _readable(fd, _poll_ms(rem)):
            raise Error("control line read timed out")
        var b = _read_byte(fd)
        if b < 0:
            break
        if len(buf) + 1 > limit:
            raise Error("control line exceeds maximum length")
        buf.append(UInt8(b))
        if b == 10:
            break
    if len(buf) == 0:
        return Optional[String]()
    try:
        validate_utf8(buf, "control line")
    except:
        raise Error("invalid UTF-8 control line")
    return Optional[String](String(unsafe_from_utf8=Span(buf)))


def _try_read_line(fd: Int32, start_ns: Int, budget_ns: Int) -> Optional[String]:
    try:
        return read_control_line_fd(fd, MAX_CONTROL_LINE_BYTES, start_ns, budget_ns)
    except:
        return Optional[String]()


def _create_session_dir() raises -> String:
    var base = getenv("TMPDIR", "")
    if base == "":
        base = "/tmp"
    while base.endswith("/") and base.byte_length() > 1:
        var trimmed = base.byte_length() - 1
        var head = String(base[byte=0:trimmed])
        base = head^
    var pid = external_call["getpid", Int32]()
    var seq = _now_ns() % 1_000_000_007
    for attempt in range(32):
        var dir = base + "/rune-dev-state-" + String(pid) + "-" + String(seq + attempt)
        try:
            mkdir(dir)
            return dir
        except:
            continue
    raise Error("could not create unique rune-dev-state directory")


struct DevStateHandoff(Movable):
    """Manages a per-session snapshot file and loopback save-request listener across restarts."""

    var state_file: String
    var owned_dir: String
    var control_port: Int
    var control_addr: String
    var listener: OwnedFd
    var clients: List[OwnedFd]
    var closed: Bool

    def __init__(
        out self, state_file: String, owned_dir: String, control_port: Int, listener: OwnedFd
    ):
        self.state_file = state_file
        self.owned_dir = owned_dir
        self.control_port = control_port
        self.control_addr = "127.0.0.1:" + String(control_port)
        self.listener = listener
        self.clients = List[OwnedFd]()
        self.closed = False

    def env_pairs(self) -> List[Tuple[String, String]]:
        """`RUNE_DEV_STATE_FILE` and `RUNE_DEV_STATE_CONTROL` for the child process environment."""
        var out = List[Tuple[String, String]]()
        out.append((STATE_FILE_ENV, self.state_file))
        out.append((STATE_CONTROL_ENV, self.control_addr))
        return out^

    def _drain_accept(mut self):
        while True:
            var fd = _accept_nb(self.listener.raw())
            if fd < 0:
                break
            _set_blocking(fd)
            self.clients.append(OwnedFd(fd))

    def request_save(mut self) -> Bool:
        return self.request_save_with_timeout(DEFAULT_SAVE_TIMEOUT_NS)

    def request_save_with_timeout(mut self, timeout_ns: Int) -> Bool:
        """Asks every connected app to save, waiting at most `timeout_ns` overall."""
        self._drain_accept()
        var clients = self.clients.copy()
        self.clients = List[OwnedFd]()
        if len(clients) == 0:
            return False
        var start = _now_ns()
        var saved = False
        for i in range(len(clients)):
            var fd = clients[i].raw()
            var rem = timeout_ns - (_now_ns() - start)
            if rem <= 0:
                clients[i].close()
                continue
            if not _write_all(fd, _bytes_of("SAVE\n")):
                clients[i].close()
                continue
            var reply = _try_read_line(fd, start, timeout_ns)
            if reply:
                if reply.value().startswith("OK"):
                    saved = True
            clients[i].close()
        return saved

    def close(mut self):
        """Closes the listener and any connected clients, and removes the owned session dir."""
        if self.closed:
            return
        self.closed = True
        for i in range(len(self.clients)):
            self.clients[i].close()
        self.clients = List[OwnedFd]()
        self.listener.close()
        if self.owned_dir != "":
            _ = remove_dir_all_ok(self.owned_dir)
            self.owned_dir = ""


def new_with_path(preset: Optional[String]) raises -> DevStateHandoff:
    """Creates a handoff session. A preset state-file path is used as is (not owned)."""
    var state_file: String
    var owned_dir: String
    if preset:
        state_file = preset.value()
        owned_dir = ""
    else:
        owned_dir = _create_session_dir()
        state_file = owned_dir + "/dev-state.bin"
    var listener: OwnedFd
    var port: Int
    try:
        var bound = tcp_listen_loopback(False)
        listener = bound[0]
        port = bound[1]
        tcp_set_nonblocking(listener.raw(), True)
    except:
        if owned_dir != "":
            _ = remove_dir_all_ok(owned_dir)
        raise Error("could not bind the rune dev state control socket")
    return DevStateHandoff(state_file, owned_dir, port, listener)


def from_env() raises -> DevStateHandoff:
    """Creates a handoff session, honouring an existing `RUNE_DEV_STATE_FILE` if set."""
    var preset = getenv(STATE_FILE_ENV, "")
    if preset == "":
        return new_with_path(Optional[String]())
    return new_with_path(Optional[String](preset))


def connect_loopback(port: Int) raises -> OwnedFd:
    """Blocking loopback client connection to a handoff control socket (for tests and apps)."""
    try:
        var ip = List[UInt8]()
        ip.append(127)
        ip.append(0)
        ip.append(0)
        ip.append(1)
        return tcp_connect(HostAddr(False, ip^), port, 0)
    except:
        raise Error("connect to control socket failed")
