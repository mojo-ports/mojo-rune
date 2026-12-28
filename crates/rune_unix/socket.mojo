# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/src/socket.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unix-domain socketpair and SCM_RIGHTS file descriptor passing.

Deviations from Rust:
- `msghdr` and `cmsghdr` are built as byte buffers with explicit offsets, because their layouts
  differ on macOS and Linux (checked on macOS here; the Linux layout is compile-checked only).
- Rust `Vec<OwnedFd>` on receive becomes a `List[Int32]` of raw fds; the caller closes them.
- The single payload byte is sent as a one-byte iovec (SCM_RIGHTS needs non-empty data).
- macOS has no SOCK_CLOEXEC or MSG_CMSG_CLOEXEC: close-on-exec is set with fcntl, and
  SO_NOSIGPIPE is set on each socket."""

from std.ffi import external_call
from std.sys import CompilationTarget
from rune_unix.err import EMSGSIZE, IS_MACOS, c_fcntl, errno, io_error, os_error
from rune_unix.fd import OwnedFd, set_cloexec

comptime MAX_MSG_FDS = 64
comptime CMSG_BUF_BYTES = 512
comptime AF_UNIX: Int32 = 1
comptime SOCK_STREAM: Int32 = 1
comptime SOCK_CLOEXEC: Int32 = 0x80000
comptime SOL_SOCKET: Int32 = 0xFFFF if IS_MACOS else 1
comptime SO_NOSIGPIPE: Int32 = 0x1022
comptime SCM_RIGHTS: Int32 = 1
comptime MSG_CMSG_CLOEXEC: Int32 = 0 if IS_MACOS else 0x4000_0000
comptime MSG_CTRUNC: Int32 = 0x20 if IS_MACOS else 0x8
comptime FD_BYTES: Int = 4
# msghdr layout: (name_off, namelen_off, iov_off, iovlen_off, control_off, controllen_off, flags_off, size)
comptime MSGHDR_SIZE: Int = 48 if IS_MACOS else 56
comptime CMSG_HDR: Int = 12 if IS_MACOS else 16
comptime CMSG_ALIGN: Int = 4 if IS_MACOS else 8


def _put(mut buf: List[UInt8], off: Int, size: Int, value: Int):
    var v = value
    for i in range(size):
        buf[off + i] = UInt8(v & 0xFF)
        v = v >> 8


def _get(buf: List[UInt8], off: Int, size: Int) -> Int:
    var out = 0
    for i in range(size):
        out |= Int(buf[off + i]) << (8 * i)
    return out


def _cmsg_align(n: Int) -> Int:
    return (n + CMSG_ALIGN - 1) & ~(CMSG_ALIGN - 1)


def socketpair_cloexec() raises -> Tuple[OwnedFd, OwnedFd]:
    var sv = List[Int32]()
    sv.append(-1)
    sv.append(-1)
    var flags = SOCK_STREAM
    comptime if not IS_MACOS:
        flags = SOCK_STREAM | SOCK_CLOEXEC
    var r = external_call["socketpair", Int32, Int32, Int32, Int32, Int](AF_UNIX, flags, Int32(0), Int(sv.unsafe_ptr()))
    if r < 0:
        raise os_error("socketpair failed")
    var a = OwnedFd(sv[0])
    var b = OwnedFd(sv[1])
    comptime if IS_MACOS:
        set_cloexec(a.raw(), True)
        set_cloexec(b.raw(), True)
        _set_nosigpipe(a.raw())
        _set_nosigpipe(b.raw())
    return (a, b)


def _set_nosigpipe(fd: Int32) raises:
    var one = List[Int32]()
    one.append(1)
    var r = external_call["setsockopt", Int32, Int32, Int32, Int32, Int, Int32](
        fd, SOL_SOCKET, SO_NOSIGPIPE, Int(one.unsafe_ptr()), Int32(4)
    )
    _ = len(one)
    if r < 0:
        raise os_error("setsockopt(SO_NOSIGPIPE) failed")


def send_with_fds(fd: Int32, payload: List[UInt8], fds: List[Int32]) raises -> Int:
    """Sends `payload` with `fds` as SCM_RIGHTS in one sendmsg(2). Returns bytes sent (may be short)."""
    if len(fds) > MAX_MSG_FDS:
        raise io_error("InvalidInput", "too many fds for one message")
    if len(payload) == 0:
        raise io_error("InvalidInput", "SCM_RIGHTS needs at least one payload byte")
    var ctl = List[UInt8](length=CMSG_BUF_BYTES, fill=0)
    var data_len = FD_BYTES * len(fds)
    var ctl_len = CMSG_HDR + data_len
    _put(ctl, 0, 4 if IS_MACOS else 8, ctl_len)
    _put(ctl, 4 if IS_MACOS else 8, 4, Int(SOL_SOCKET))
    _put(ctl, (8 if IS_MACOS else 12), 4, Int(SCM_RIGHTS))
    for i in range(len(fds)):
        _put(ctl, CMSG_HDR + FD_BYTES * i, FD_BYTES, Int(fds[i]))
    var space = _cmsg_align(ctl_len)
    var iov = List[Int](length=2, fill=0)
    iov[0] = Int(payload.unsafe_ptr())
    iov[1] = len(payload)
    var mh = List[UInt8](length=MSGHDR_SIZE, fill=0)
    _put(mh, 16, 8, Int(iov.unsafe_ptr()))
    _put(mh, 24, 4 if IS_MACOS else 8, 1)
    _put(mh, 32, 8, Int(ctl.unsafe_ptr()))
    _put(mh, 40, 4 if IS_MACOS else 8, space)
    var n = external_call["sendmsg", Int, Int32, Int, Int32](fd, Int(mh.unsafe_ptr()), Int32(0))
    _ = len(payload) + len(ctl) + len(mh) + len(iov)
    if n < 0:
        if IS_MACOS and errno() == EMSGSIZE:
            # macOS fails a non-blocking stream send into a full buffer with EMSGSIZE, not EAGAIN.
            raise io_error("WouldBlock", "sendmsg: socket buffer full (macOS EMSGSIZE)")
        raise os_error("sendmsg failed")
    return n


def recv_with_fds(fd: Int32, mut buf: List[UInt8], mut out_fds: List[Int32]) raises -> Int:
    """Receives into `buf`; any passed fds are appended to `out_fds` (caller must close them).
    Raises if the control buffer was truncated (MSG_CTRUNC), since fds would be lost."""
    var ctl = List[UInt8](length=CMSG_BUF_BYTES, fill=0)
    var iov = List[Int](length=2, fill=0)
    iov[0] = Int(buf.unsafe_ptr())
    iov[1] = len(buf)
    var mh = List[UInt8](length=MSGHDR_SIZE, fill=0)
    _put(mh, 16, 8, Int(iov.unsafe_ptr()))
    _put(mh, 24, 4 if IS_MACOS else 8, 1)
    _put(mh, 32, 8, Int(ctl.unsafe_ptr()))
    _put(mh, 40, 4 if IS_MACOS else 8, CMSG_BUF_BYTES)
    var flags = MSG_CMSG_CLOEXEC
    var n = external_call["recvmsg", Int, Int32, Int, Int32](fd, Int(mh.unsafe_ptr()), flags)
    _ = len(buf) + len(ctl) + len(mh) + len(iov)
    if n < 0:
        raise os_error("recvmsg failed")
    var msg_flags = Int32(_get(mh, 44 if IS_MACOS else 48, 4))
    var controllen = _get(mh, 40 if IS_MACOS else 40, 4 if IS_MACOS else 8)
    var off = 0
    while off + CMSG_HDR <= controllen:
        var clen = _get(ctl, off, 4 if IS_MACOS else 8)
        if clen < CMSG_HDR:
            break
        var level = Int32(_get(ctl, off + (4 if IS_MACOS else 8), 4))
        var ctype = Int32(_get(ctl, off + (8 if IS_MACOS else 12), 4))
        if level == SOL_SOCKET and ctype == SCM_RIGHTS:
            var count = (clen - CMSG_HDR) // FD_BYTES
            for i in range(count):
                var f = Int32(_get(ctl, off + CMSG_HDR + FD_BYTES * i, FD_BYTES))
                out_fds.append(f)
        off += _cmsg_align(clen)
    if (msg_flags & MSG_CTRUNC) != 0:
        raise io_error("Other", "control message truncated; passed fds may be lost")
    comptime if IS_MACOS:
        # No MSG_CMSG_CLOEXEC on macOS: set close-on-exec on each received fd.
        for i in range(len(out_fds)):
            set_cloexec(out_fds[i], True)
    return n
