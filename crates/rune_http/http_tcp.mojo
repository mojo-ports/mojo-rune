# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/client.rs (dial_tcp, connect_addrs, resolve_addrs) and the std::net calls in crates/rune-http/tests/http11.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TCP sockets for the HTTP client and the loopback test servers: stands in for std::net::TcpStream,
TcpListener and ToSocketAddrs. Same external_call style as rune_unix.

Deviations from Rust:
- DNS is a synchronous getaddrinfo on the calling thread. There is no DNS worker pool (upstream
  client.rs DnsPool: 2 workers, queue of 16, 30 s idle retire) and no 5-second, 32-entry resolve
  cache, so the stale-cache retry in dial_tcp does not exist. Reason: the cache is a performance
  path only (a miss re-resolves, so connection outcomes match). The pool's observable part is the
  "DNS timeout" Error::Timeout when a lookup outlives the request deadline; that needs a worker
  thread that can be abandoned, which this tree does not have. So a slow getaddrinfo is not cut
  off by the request timeout. Upstream DNS pool and cache tests are inline unit tests in
  client.rs, not in tests/, so no ported test covers them.
- Connect timeouts use a non-blocking connect plus poll(2). Read and write deadlines are applied by
  http_stream.Conn with poll(2) before each call, not with SO_RCVTIMEO.
- Addresses are kept as raw bytes (4 for IPv4, 16 for IPv6) plus a family flag."""

from std.ffi import external_call
from std.time import perf_counter_ns
from rune_unix.err import IS_MACOS, errno, is_eintr
from rune_unix.fd import OwnedFd, set_cloexec, set_nonblocking
from rune_unix.poll import POLLIN, POLLOUT, PollFd, poll
from rune_http.http_error import IoError, IoErrorKind
from rune_http.http_proxy import Ip, parse_ip

comptime AF_UNSPEC: Int32 = 0
comptime AF_INET: Int32 = 2
comptime AF_INET6: Int32 = 30 if IS_MACOS else 10
comptime SOCK_STREAM: Int32 = 1
comptime IPPROTO_TCP: Int32 = 6
comptime SOL_SOCKET: Int32 = 0xFFFF if IS_MACOS else 1
comptime SO_ERROR: Int32 = 0x1007 if IS_MACOS else 4
comptime TCP_NODELAY: Int32 = 1
comptime EINPROGRESS: Int32 = 36 if IS_MACOS else 115
comptime EAGAIN_TCP: Int32 = 35 if IS_MACOS else 11
comptime LISTEN_BACKLOG: Int32 = 16
comptime AI_ADDR_OFFSET: Int = 32 if IS_MACOS else 24
comptime AI_NEXT_OFFSET: Int = 40
comptime NS_PER_MS: Int = 1000000


struct HostAddr(Copyable):
    """One resolved address: family flag plus raw address bytes (4 for IPv4, 16 for IPv6)."""

    var v6: Bool
    var ip: List[UInt8]

    def __init__(out self, v6: Bool, var ip: List[UInt8]):
        self.v6 = v6
        self.ip = ip^


def _io(kind: IoErrorKind, msg: String) -> IoError:
    return IoError(kind, msg)


def _from_rune_error(err: Error) -> IoError:
    return IoError(IoErrorKind.Other, String(err))


def ip_to_bytes(ip: Ip) -> List[UInt8]:
    var out = List[UInt8]()
    var n = 16 if ip.v6 else 4
    var shift = (n - 1) * 8
    for _ in range(n):
        out.append(UInt8((ip.v >> UInt128(shift)) & 0xFF))
        shift -= 8
    return out^


def _put_be16(mut buf: List[UInt8], off: Int, value: Int):
    buf[off] = UInt8((value >> 8) & 0xFF)
    buf[off + 1] = UInt8(value & 0xFF)


def _get_be16(buf: List[UInt8], off: Int) -> Int:
    return (Int(buf[off]) << 8) | Int(buf[off + 1])


def sockaddr_bytes(addr: HostAddr, port: Int) -> List[UInt8]:
    """BSD `sockaddr_in` / `sockaddr_in6`: macOS has a leading length byte and a one-byte family;
    Linux has a two-byte little-endian family."""
    var buf: List[UInt8]
    if addr.v6:
        buf = List[UInt8](length=28, fill=0)
        if IS_MACOS:
            buf[0] = 28
            buf[1] = UInt8(AF_INET6)
        else:
            buf[0] = UInt8(AF_INET6 & 0xFF)
        _put_be16(buf, 2, port)
        for i in range(16):
            buf[8 + i] = addr.ip[i]
    else:
        buf = List[UInt8](length=16, fill=0)
        if IS_MACOS:
            buf[0] = 16
            buf[1] = UInt8(AF_INET)
        else:
            buf[0] = UInt8(AF_INET & 0xFF)
        _put_be16(buf, 2, port)
        for i in range(4):
            buf[4 + i] = addr.ip[i]
    return buf^


def sockaddr_len(v6: Bool) -> Int32:
    return 28 if v6 else 16


def tcp_socket(v6: Bool) raises IoError -> Int32:
    var family = AF_INET6 if v6 else AF_INET
    var fd = external_call["socket", Int32, Int32, Int32, Int32](family, SOCK_STREAM, IPPROTO_TCP)
    if fd < 0:
        raise _io(IoErrorKind.Other, "socket failed")
    try:
        set_cloexec(fd, True)
    except e:
        raise _from_rune_error(e)
    return fd


def _set_nodelay(fd: Int32):
    var one = List[Int32](length=1, fill=1)
    _ = external_call["setsockopt", Int32, Int32, Int32, Int32, Int, Int32](
        fd, IPPROTO_TCP, TCP_NODELAY, Int(one.unsafe_ptr()), Int32(4)
    )
    _ = len(one)


def _remaining_ms(deadline_ns: Int) -> Int:
    """Milliseconds until an absolute perf_counter_ns deadline (rounded up, at least 1)."""
    var now = Int(perf_counter_ns())
    if now >= deadline_ns:
        return 0
    var ms = (deadline_ns - now + NS_PER_MS - 1) // NS_PER_MS
    return ms if ms > 0 else 1


def tcp_connect(addr: HostAddr, port: Int, deadline_ns: Int) raises IoError -> OwnedFd:
    """Non-blocking connect that waits for writability up to `deadline_ns` (0 means no deadline).
    Returns a blocking socket with TCP_NODELAY set."""
    var fd = tcp_socket(addr.v6)
    try:
        set_nonblocking(fd, True)
    except e:
        _ = external_call["close", Int32](fd)
        raise _from_rune_error(e)
    var sa = sockaddr_bytes(addr, port)
    var rc = external_call["connect", Int32, Int32, Int, Int32](fd, Int(sa.unsafe_ptr()), sockaddr_len(addr.v6))
    _ = len(sa)  # keep the address buffer alive across the call
    if rc != 0:
        var e = errno()
        if e != EINPROGRESS and e != EAGAIN_TCP:
            _ = external_call["close", Int32](fd)
            raise _io(IoErrorKind.Other, String("connect refused or failed errno=", e))
        var fds = List[PollFd]()
        fds.append(PollFd(fd, POLLOUT))
        var ready: Int
        while True:
            var ms: Int32 = -1
            if deadline_ns != 0:
                var left = _remaining_ms(deadline_ns)
                if left == 0:
                    _ = external_call["close", Int32](fd)
                    raise _io(IoErrorKind.TimedOut, "connect timed out")
                ms = Int32(left)
            try:
                ready = poll(fds, ms)
            except e:
                _ = external_call["close", Int32](fd)
                raise _from_rune_error(e)
            if ready < 0 and is_eintr():
                continue
            break
        if ready == 0:
            _ = external_call["close", Int32](fd)
            raise _io(IoErrorKind.TimedOut, "connect timed out")
        var err_cell = List[Int32](length=1, fill=0)
        var len_cell = List[Int32](length=1, fill=4)
        _ = external_call["getsockopt", Int32, Int32, Int32, Int32, Int, Int](
            fd, SOL_SOCKET, SO_ERROR, Int(err_cell.unsafe_ptr()), Int(len_cell.unsafe_ptr())
        )
        var so_err = err_cell[0]
        _ = len(len_cell)
        if so_err != 0:
            _ = external_call["close", Int32](fd)
            raise _io(IoErrorKind.Other, String("connect refused or failed so_error=", so_err))
    try:
        set_nonblocking(fd, False)
    except e:
        _ = external_call["close", Int32](fd)
        raise _from_rune_error(e)
    _set_nodelay(fd)
    return OwnedFd(fd)


def _read_addr_cell(addr: Int) -> Int:
    return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=addr)[])


def _copy_from(addr: Int, n: Int) -> List[UInt8]:
    """Copies n bytes from a raw address (memcpy into a fresh List)."""
    var out = List[UInt8](length=n, fill=0)
    _ = external_call["memcpy", Int, Int, Int, Int](Int(out.unsafe_ptr()), addr, n)
    return out^


def _read_i32(addr: Int) -> Int32:
    return Pointer[Int32, MutAnyOrigin](unsafe_from_address=addr)[]


def resolve_host(host: String, port: Int) raises IoError -> List[HostAddr]:
    """getaddrinfo for `host`; returns IPv4 and IPv6 results in resolver order. Numeric literals
    (IPv4 or IPv6, brackets already removed) skip the resolver."""
    var out = List[HostAddr]()
    var literal = parse_ip(host)
    if literal:
        var ip = literal.value().copy()
        out.append(HostAddr(ip.v6, ip_to_bytes(ip)))
        return out^
    var hints = List[UInt8](length=48, fill=0)
    hints[8] = UInt8(SOCK_STREAM)
    var res_cell = List[Int](length=1, fill=0)
    var port_str = String(port)
    var rc = external_call["getaddrinfo", Int32, Int, Int, Int, Int](
        Int(host.unsafe_ptr()), Int(port_str.unsafe_ptr()), Int(hints.unsafe_ptr()), Int(res_cell.unsafe_ptr())
    )
    _ = len(hints)
    if rc != 0:
        raise _io(IoErrorKind.Other, "name resolution failed")
    var node = res_cell[0]
    var p = node
    while p != 0:
        var family = _read_i32(p + 4)
        var sa = _read_addr_cell(p + AI_ADDR_OFFSET)
        if family == AF_INET and sa != 0:
            out.append(HostAddr(False, _copy_from(sa + 4, 4)))
        elif family == AF_INET6 and sa != 0:
            out.append(HostAddr(True, _copy_from(sa + 8, 16)))
        p = _read_addr_cell(p + AI_NEXT_OFFSET)
    external_call["freeaddrinfo", NoneType, Int](node)
    return out^


def tcp_listen_loopback(v6: Bool) raises IoError -> Tuple[OwnedFd, Int]:
    """Binds 127.0.0.1 (or ::1) on an ephemeral port and listens. Returns the listener and its port."""
    var fd = tcp_socket(v6)
    var loop = HostAddr(v6, List[UInt8](length=16 if v6 else 4, fill=0))
    if v6:
        loop.ip[15] = 1
    else:
        loop.ip[0] = 127
        loop.ip[3] = 1
    var sa = sockaddr_bytes(loop, 0)
    var rc = external_call["bind", Int32, Int32, Int, Int32](fd, Int(sa.unsafe_ptr()), sockaddr_len(v6))
    _ = len(sa)
    if rc != 0:
        _ = external_call["close", Int32](fd)
        raise _io(IoErrorKind.Other, "bind failed")
    if external_call["listen", Int32, Int32, Int32](fd, LISTEN_BACKLOG) != 0:
        _ = external_call["close", Int32](fd)
        raise _io(IoErrorKind.Other, "listen failed")
    var port = tcp_local_port(fd)
    return (OwnedFd(fd), port)


def tcp_local_port(fd: Int32) raises IoError -> Int:
    var buf = List[UInt8](length=32, fill=0)
    var len_cell = List[Int32](length=1, fill=28)
    var rc = external_call["getsockname", Int32, Int32, Int, Int](fd, Int(buf.unsafe_ptr()), Int(len_cell.unsafe_ptr()))
    _ = len(len_cell)
    var port = 0
    if rc == 0:
        port = (Int(buf[2]) << 8) | Int(buf[3])
    if rc != 0:
        raise _io(IoErrorKind.Other, "getsockname failed")
    return port


def tcp_accept(listener: Int32) raises IoError -> OwnedFd:
    """accept(2). Returns WouldBlock when the listener is non-blocking and nothing is pending."""
    while True:
        var fd = external_call["accept", Int32, Int32, Int, Int](listener, 0, 0)
        if fd >= 0:
            try:
                set_cloexec(fd, True)
            except e:
                _ = external_call["close", Int32](fd)
                raise _from_rune_error(e)
            _set_nodelay(fd)
            return OwnedFd(fd)
        if is_eintr():
            continue
        var e = errno()
        if e == EAGAIN_TCP:
            raise _io(IoErrorKind.WouldBlock, "accept would block")
        raise _io(IoErrorKind.Other, "accept failed")


def tcp_set_nonblocking(fd: Int32, nonblocking: Bool) raises IoError:
    try:
        set_nonblocking(fd, nonblocking)
    except e:
        raise _from_rune_error(e)


def tcp_wait(fd: Int32, events: Int16, timeout_ms: Int32) raises IoError -> Bool:
    """poll(2) on one descriptor. Returns False on timeout (timeout_ms -1 waits forever)."""
    var fds = List[PollFd]()
    fds.append(PollFd(fd, events))
    while True:
        var ready: Int
        try:
            ready = poll(fds, timeout_ms)
        except e:
            raise _from_rune_error(e)
        if ready < 0 and is_eintr():
            continue
        return ready > 0


def tcp_readable(fd: Int32, timeout_ms: Int32) raises IoError -> Bool:
    return tcp_wait(fd, POLLIN, timeout_ms)
