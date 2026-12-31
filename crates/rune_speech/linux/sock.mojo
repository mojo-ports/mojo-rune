# Port runtime helper (no upstream file). Blocking socket FFI for the SSIP client and the test daemon.
# Imports only std.
#
# Every call returns a plain code (-1 on failure) instead of raising, so the same helpers can run
# on the mock daemon's thread, where a raise would be caught by the job trampoline.
#
# Platform differences handled here (macOS and Linux, both arm64/x86_64):
# - sockaddr_un and sockaddr_in carry a `sin_len`/`sun_len` byte on macOS only.
# - AF_INET6 is 30 on macOS and 10 on Linux.
# - SO_SNDTIMEO and SOL_SOCKET values differ; SO_NOSIGPIPE exists on macOS only and MSG_NOSIGNAL on
#   Linux only. Together they keep a write to a closed peer from raising SIGPIPE.
# - Every call used here has a fixed (non-variadic) signature.

from std.ffi import external_call
from std.sys import CompilationTarget

comptime IS_MACOS = CompilationTarget.is_macos()
comptime AF_UNIX: Int32 = 1
comptime AF_INET: Int32 = 2
comptime AF_INET6: Int32 = 30 if IS_MACOS else 10
comptime SOCK_STREAM: Int32 = 1
comptime SOL_SOCKET: Int32 = 0xFFFF if IS_MACOS else 1
comptime SO_SNDTIMEO: Int32 = 0x1005 if IS_MACOS else 21
comptime SO_NOSIGPIPE: Int32 = 0x1022
comptime MSG_NOSIGNAL: Int32 = 0 if IS_MACOS else 0x4000
comptime POLLIN: Int32 = 1
comptime POLLOUT: Int32 = 4
comptime SHUT_RDWR: Int32 = 2
comptime LISTEN_BACKLOG: Int32 = 8
comptime SUN_PATH_MAX: Int = 103


def _zero_list(n: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=0)


def _nul_terminated(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length() + 1)
    for c in s.as_bytes():
        out.append(c)
    out.append(0)
    return out^


def _set_nosigpipe(fd: Int32):
    comptime if IS_MACOS:
        var one = List[Int32](length=1, fill=1)
        _ = external_call["setsockopt", Int32, Int32, Int32, Int32, Int, Int32](
            fd, SOL_SOCKET, SO_NOSIGPIPE, Int(one.unsafe_ptr()), Int32(4)
        )
        _ = len(one)


def set_write_timeout(fd: Int32, timeout_ms: Int):
    """SO_SNDTIMEO: a blocked send fails after `timeout_ms` instead of waiting forever."""
    var tv = List[Int](length=2, fill=0)
    tv[0] = timeout_ms // 1000
    tv[1] = (timeout_ms % 1000) * 1000
    _ = external_call["setsockopt", Int32, Int32, Int32, Int32, Int, Int32](
        fd, SOL_SOCKET, SO_SNDTIMEO, Int(tv.unsafe_ptr()), Int32(16)
    )
    _ = len(tv)


def _unix_addr(path: String) -> Optional[List[UInt8]]:
    var b = path.as_bytes()
    if len(b) == 0 or len(b) > SUN_PATH_MAX:
        return None
    var n = 2 + len(b) + 1
    var buf = _zero_list(n)
    if IS_MACOS:
        buf[0] = UInt8(n)
        buf[1] = UInt8(AF_UNIX)
    else:
        buf[0] = UInt8(AF_UNIX)
    for i in range(len(b)):
        buf[2 + i] = b[i]
    return buf^


def _port_bytes(mut buf: List[UInt8], port: Int):
    buf[2] = UInt8((port >> 8) & 0xFF)
    buf[3] = UInt8(port & 0xFF)


def _inet_addr(host: String, port: Int) -> Optional[Tuple[List[UInt8], Int32]]:
    """sockaddr_in for a dotted IPv4 literal, or sockaddr_in6 for an IPv6 literal (no zone ids)."""
    var z = _nul_terminated(host)
    var v4 = _zero_list(16)
    if external_call["inet_pton", Int32, Int32, Int, Int](AF_INET, Int(z.unsafe_ptr()), Int(v4.unsafe_ptr()) + 4) == 1:
        if IS_MACOS:
            v4[0] = 16
            v4[1] = UInt8(AF_INET)
        else:
            v4[0] = UInt8(AF_INET)
        _port_bytes(v4, port)
        _ = len(z)
        return (v4^, Int32(16))
    var v6 = _zero_list(28)
    if external_call["inet_pton", Int32, Int32, Int, Int](AF_INET6, Int(z.unsafe_ptr()), Int(v6.unsafe_ptr()) + 8) == 1:
        if IS_MACOS:
            v6[0] = 28
            v6[1] = UInt8(AF_INET6)
        else:
            v6[0] = UInt8(AF_INET6)
        _port_bytes(v6, port)
        _ = len(z)
        return (v6^, Int32(28))
    _ = len(z)
    return None


def _connect_addr(fd: Int32, addr: List[UInt8], addrlen: Int32) -> Bool:
    var ok = external_call["connect", Int32, Int32, Int, Int32](fd, Int(addr.unsafe_ptr()), addrlen)
    _ = len(addr)
    return ok == 0


def connect_unix(path: String, timeout_ms: Int) -> Int32:
    var addr_opt = _unix_addr(path)
    if not addr_opt:
        return -1
    var addr = addr_opt.value().copy()
    var fd = external_call["socket", Int32, Int32, Int32, Int32](AF_UNIX, SOCK_STREAM, Int32(0))
    if fd < 0:
        return -1
    _set_nosigpipe(fd)
    set_write_timeout(fd, timeout_ms)
    if not _connect_addr(fd, addr, Int32(len(addr))):
        close_fd(fd)
        return -1
    return fd


def connect_tcp(host: String, port: Int, timeout_ms: Int) -> Int32:
    var addr_opt = _inet_addr(host, port)
    if not addr_opt:
        return -1
    var pair = addr_opt.value().copy()
    var fd = external_call["socket", Int32, Int32, Int32, Int32](
        AF_INET6 if len(pair[0]) == 28 else AF_INET, SOCK_STREAM, Int32(0)
    )
    if fd < 0:
        return -1
    _set_nosigpipe(fd)
    set_write_timeout(fd, timeout_ms)
    if not _connect_addr(fd, pair[0], pair[1]):
        close_fd(fd)
        return -1
    return fd


def listen_unix(path: String) -> Int32:
    """Binds and listens on a Unix socket path. The caller unlinks the path when done."""
    var addr_opt = _unix_addr(path)
    if not addr_opt:
        return -1
    var addr = addr_opt.value().copy()
    unlink_path(path)
    var fd = external_call["socket", Int32, Int32, Int32, Int32](AF_UNIX, SOCK_STREAM, Int32(0))
    if fd < 0:
        return -1
    var bound = external_call["bind", Int32, Int32, Int, Int32](fd, Int(addr.unsafe_ptr()), Int32(len(addr)))
    _ = len(addr)
    if bound != 0 or external_call["listen", Int32, Int32, Int32](fd, LISTEN_BACKLOG) != 0:
        close_fd(fd)
        return -1
    return fd


def listen_tcp(host: String, port: Int) -> Tuple[Int32, Int]:
    """Binds `host:port` (port 0 picks a free port). Returns (fd, bound port), or (-1, 0)."""
    var addr_opt = _inet_addr(host, port)
    if not addr_opt:
        return (Int32(-1), 0)
    var pair = addr_opt.value().copy()
    var family = AF_INET6 if len(pair[0]) == 28 else AF_INET
    var fd = external_call["socket", Int32, Int32, Int32, Int32](family, SOCK_STREAM, Int32(0))
    if fd < 0:
        return (Int32(-1), 0)
    var bound = external_call["bind", Int32, Int32, Int, Int32](fd, Int(pair[0].unsafe_ptr()), pair[1])
    _ = len(pair[0])
    if bound != 0 or external_call["listen", Int32, Int32, Int32](fd, LISTEN_BACKLOG) != 0:
        close_fd(fd)
        return (Int32(-1), 0)
    var got = _zero_list(28)
    var got_len = List[Int32](length=1, fill=Int32(28))
    _ = external_call["getsockname", Int32, Int32, Int, Int](fd, Int(got.unsafe_ptr()), Int(got_len.unsafe_ptr()))
    _ = len(got_len)
    var bound_port = Int(got[2]) * 256 + Int(got[3])
    _ = len(got)
    return (fd, bound_port)


def accept_conn(listen_fd: Int32) -> Int32:
    var fd = external_call["accept", Int32, Int32, Int, Int](listen_fd, 0, 0)
    if fd >= 0:
        _set_nosigpipe(fd)
        set_write_timeout(fd, 2000)
    return fd


def unlink_path(path: String):
    var z = _nul_terminated(path)
    _ = external_call["unlink", Int32, Int](Int(z.unsafe_ptr()))
    _ = len(z)


def close_fd(fd: Int32):
    if fd >= 0:
        _ = external_call["close", Int32, Int32](fd)


def shutdown_fd(fd: Int32):
    if fd >= 0:
        _ = external_call["shutdown", Int32, Int32, Int32](fd, SHUT_RDWR)


def poll_fd(fd: Int32, events: Int32, timeout_ms: Int) -> Int32:
    """Waits up to `timeout_ms` for `events` on `fd`. Returns the revents bits, 0 on timeout, -1 on error."""
    var pfd = List[Int32](length=2, fill=0)
    pfd[0] = fd
    pfd[1] = events
    var r = external_call["poll", Int32, Int, Int, Int32](Int(pfd.unsafe_ptr()), 1, Int32(timeout_ms))
    if r < 0:
        return -1
    if r == 0:
        return 0
    return (pfd[1] >> 16) & 0xFFFF


def recv_into(fd: Int32, mut buf: List[UInt8]) -> Int:
    """One recv into `buf`. Returns the count, 0 at EOF, -1 on error."""
    var n = external_call["recv", Int, Int32, Int, Int, Int32](fd, Int(buf.unsafe_ptr()), len(buf), Int32(0))
    _ = len(buf)
    return n


def send_all(fd: Int32, data: List[UInt8]) -> Bool:
    """Writes every byte. False on error, peer close or a blocked write past SO_SNDTIMEO."""
    var sent = 0
    var total = len(data)
    var base = Int(data.unsafe_ptr())
    while sent < total:
        var n = external_call["send", Int, Int32, Int, Int, Int32](fd, base + sent, total - sent, MSG_NOSIGNAL)
        if n <= 0:
            return False
        sent += n
    _ = len(data)
    return True


def send_text(fd: Int32, text: String) -> Bool:
    var bytes = List[UInt8](capacity=text.byte_length())
    for c in text.as_bytes():
        bytes.append(c)
    return send_all(fd, bytes)
