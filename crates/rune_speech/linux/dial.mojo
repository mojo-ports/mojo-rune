# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Transport for the Linux SSIP backend: dial an endpoint, and the one bounded `speech-dispatcher --spawn`.

Rust `connect_endpoint` and `try_spawn_speechd`. The spawn fallback uses posix_spawnp with stdio on
/dev/null, then polls `waitpid(WNOHANG)` for `SPAWN_WAIT_BUDGET_MS`. A child still running at the
budget is not reaped (Rust's reaper thread is not ported here).
"""

from std.ffi import external_call
from std.memory import Pointer
from std.time import perf_counter_ns
from rune_speech.linux.sock import IS_MACOS, connect_tcp, connect_unix
from rune_speech.linux.ssip import SsipEndpoint

comptime CONNECT_TIMEOUT_MS: Int = 2000
comptime REPLY_TIMEOUT_MS: Int = 2000
comptime SPAWN_WAIT_BUDGET_MS: Int = 500
comptime SPAWN_POLL_US: Int32 = 10_000
comptime _WNOHANG: Int32 = 1
comptime _FILE_ACTIONS_BYTES: Int = 256


def to_cbytes(s: String) -> List[UInt8]:
    """NUL-terminated bytes of `s`."""
    var out = List[UInt8](capacity=s.byte_length() + 1)
    for c in s.as_bytes():
        out.append(c)
    out.append(0)
    return out^


def open_endpoint(ep: SsipEndpoint) -> Int32:
    """Dials `ep` once. -1 on failure. A Unix socket connect has the reply timeout as its write timeout."""
    if ep.is_unix:
        return connect_unix(ep.path, REPLY_TIMEOUT_MS)
    var host = ep.host
    if host == "localhost":
        host = "127.0.0.1"
    return connect_tcp(host, ep.port, CONNECT_TIMEOUT_MS)


def _environ_base() -> Int:
    """Address of the parent's `char **environ` value (macOS: `_NSGetEnviron()`, else `dlsym` of `environ`)."""
    comptime if IS_MACOS:
        return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=Int(external_call["_NSGetEnviron", Int]()))[])
    else:
        var name = to_cbytes("environ")
        var cell = Int(external_call["dlsym", Int, Int, Int](0, Int(name.unsafe_ptr())))
        return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=cell)[])


def spawn_speechd():
    """Rust `try_spawn_speechd`: runs `speech-dispatcher --spawn` with stdin, stdout and stderr on
    /dev/null, then polls `waitpid(WNOHANG)` until it exits or `SPAWN_WAIT_BUDGET_MS` passes.
    Never raises: a failed spawn just returns, and the caller's reconnect reports the outcome."""
    var argv = List[String]()
    argv.append("speech-dispatcher")
    argv.append("--spawn")
    var arg_flat = List[UInt8]()
    var offs = List[Int]()
    for s in argv:
        offs.append(len(arg_flat))
        for b in s.as_bytes():
            arg_flat.append(b)
        arg_flat.append(0)
    var arg_base = Int(arg_flat.unsafe_ptr())
    var argv_ptrs = List[Int]()
    for off in offs:
        argv_ptrs.append(arg_base + off)
    argv_ptrs.append(0)
    var devnull = to_cbytes("/dev/null")
    var fa = List[UInt8](length=_FILE_ACTIONS_BYTES, fill=0)
    var fa_addr = Int(fa.unsafe_ptr())
    _ = external_call["posix_spawn_file_actions_init", Int32, Int](fa_addr)
    _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
        fa_addr, 0, Int(devnull.unsafe_ptr()), 0, 0
    )
    _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
        fa_addr, 1, Int(devnull.unsafe_ptr()), 1, 0
    )
    _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
        fa_addr, 2, Int(devnull.unsafe_ptr()), 1, 0
    )
    var pid = List[Int32](length=1, fill=0)
    var rc = external_call["posix_spawnp", Int32, Int, Int, Int, Int, Int, Int](
        Int(pid.unsafe_ptr()), argv_ptrs[0], fa_addr, 0, Int(argv_ptrs.unsafe_ptr()), _environ_base()
    )
    _ = external_call["posix_spawn_file_actions_destroy", Int32, Int](fa_addr)
    # Mojo may destroy a buffer after its last typed use, so the buffers whose addresses went to C
    # are kept alive to here, after the spawn has copied what it needs.
    _ = len(arg_flat) + len(devnull) + len(fa) + len(argv_ptrs)
    if rc != 0:
        return
    var st = List[Int32](length=1, fill=0)
    var start = perf_counter_ns()
    while True:
        var r = external_call["waitpid", Int32, Int32, Int, Int32](pid[0], Int(st.unsafe_ptr()), _WNOHANG)
        if r != 0:
            return
        var elapsed_ms = Int((perf_counter_ns() - start) // 1_000_000)
        if elapsed_ms >= SPAWN_WAIT_BUDGET_MS:
            return
        _ = external_call["usleep", Int32, Int32](SPAWN_POLL_US)


def dial(ep: SsipEndpoint, want_spawn: Bool) -> Int32:
    """Rust `open_transport` after the endpoint is known: one dial, then (only when `want_spawn`, which
    the caller takes once per backend and only for Unix sockets) a spawn and a second dial. -1 on failure."""
    var fd = open_endpoint(ep)
    if fd < 0 and want_spawn:
        spawn_speechd()
        fd = open_endpoint(ep)
    return fd
