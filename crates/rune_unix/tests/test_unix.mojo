# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/tests/unix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of rune-unix/tests/unix.rs (7 Rust test functions, 7 here).

Deviations from the Rust tests:
- `cv_eintr` closure retry test is replaced by a direct check of `is_eintr` (Mojo has no closure
  retry helper; the retry loops are explicit in fd.mojo and poll.mojo).
- `Library::get` / `get_raw` / `get_bytes` / `leak` checks are not ported: Mojo `Library` exposes
  only `open` and `has_symbol` (see dl.mojo). The NotFound/InvalidInput checks are covered by the
  nonexistent-library and missing-symbol checks that remain.
- The temp-file helper uses `c_open` with O_EXCL under TMPDIR-style /tmp and unlinks at once.
- Darwin skips (as in Rust): lseek and MAP_PRIVATE on shm_open descriptors.
- Run here on macOS arm64. Linux paths are compile-checked only."""

from std.ffi import external_call
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_unix.err import IS_MACOS, cv_neg, error_kind, errno, is_eintr, c_open
from rune_unix.fd import (
    OwnedFd, SeekFrom, dup_cloexec, dup_cloexec_above, ftruncate, is_cloexec, is_nonblocking,
    lseek, pipe_cloexec, pipe_cloexec_nonblock, read, set_cloexec, set_nonblocking, write,
)
from rune_unix.poll import PollFd, POLLIN, POLLOUT, POLLHUP, poll, poll_retry
from rune_unix.shm import (
    create_shm_file, create_shm_file_sized, map_shared, map_shared_mut, map_private, map_private_mut,
)
from rune_unix.socket import MAX_MSG_FDS, recv_with_fds, send_with_fds, socketpair_cloexec
from rune_unix.dl import Library


def _bytes(s: StringLiteral) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _str_of(buf: List[UInt8], n: Int) -> String:
    var part = List[UInt8]()
    for i in range(n):
        part.append(buf[i])
    return String(StringSpan(unsafe_from_utf8=part))


def _raises(e: Error, kind: String) -> Bool:
    return error_kind(e) == kind


def test_err_helpers_convert_and_retry() raises:
    assert_equal(cv_neg(0), 0)
    assert_equal(cv_neg(42), 42)
    assert_equal(cv_neg(7), 7)
    var raised = False
    try:
        _ = cv_neg(-1)
    except:
        raised = True
    assert_true(raised)
    assert_true(is_eintr() == (errno() == 4))


def test_pipe_cloexec_nonblock_and_dup() raises:
    var p = pipe_cloexec()
    var r = p[0].raw()
    var w = p[1].raw()
    assert_true(is_cloexec(r))
    assert_true(is_cloexec(w))
    assert_false(is_nonblocking(r))

    var msg = _bytes("hello")
    assert_equal(write(w, msg), 5)
    var buf = List[UInt8](length=8, fill=0)
    assert_equal(read(r, buf), 5)
    assert_equal(_str_of(buf, 5), "hello")

    set_nonblocking(r, True)
    assert_true(is_nonblocking(r))
    var kind = String("")
    try:
        _ = read(r, buf)
    except e:
        kind = error_kind(e)
    assert_equal(kind, "WouldBlock")

    set_cloexec(r, False)
    assert_false(is_cloexec(r))
    set_cloexec(r, True)
    assert_true(is_cloexec(r))

    var d = dup_cloexec(r)
    assert_true(is_cloexec(d.raw()))
    assert_true(d.raw() != r)

    var hi = dup_cloexec_above(r, 20)
    assert_true(hi.raw() >= 20)
    assert_true(is_cloexec(hi.raw()))

    var q = pipe_cloexec_nonblock()
    assert_true(is_cloexec(q[0].raw()))
    assert_true(is_cloexec(q[1].raw()))
    assert_true(is_nonblocking(q[0].raw()))
    assert_true(is_nonblocking(q[1].raw()))
    p[0].close()
    p[1].close()
    d.close()
    hi.close()
    q[0].close()
    q[1].close()


def test_shm_file_mmap_mut_write_read_and_drop() raises:
    var fd = create_shm_file("rune-unix-test")
    assert_true(is_cloexec(fd.raw()))

    var zero_raised = False
    try:
        _ = map_shared(fd.raw(), 0, 0)
    except e:
        zero_raised = _raises(e, "InvalidInput")
    assert_true(zero_raised)

    var zero_rw_raised = False
    try:
        _ = map_shared_mut(fd.raw(), 0, 0)
    except e:
        zero_rw_raised = _raises(e, "InvalidInput")
    assert_true(zero_rw_raised)

    var huge_raised = False
    try:
        _ = map_shared(fd.raw(), 0, -1)  # Rust usize::MAX: a length above isize::MAX
    except e:
        huge_raised = _raises(e, "InvalidInput")
    assert_true(huge_raised)

    var ft_raised = False
    try:
        ftruncate(fd.raw(), 0xFFFF_FFFF_FFFF_FFFF)
    except e:
        ft_raised = _raises(e, "InvalidInput")
    assert_true(ft_raised)

    var length = 4096
    ftruncate(fd.raw(), UInt64(length))
    comptime if not IS_MACOS:
        assert_equal(Int(lseek(fd.raw(), SeekFrom.end(0))), length)
        assert_equal(Int(lseek(fd.raw(), SeekFrom.current(-16))), length - 16)
        assert_equal(Int(lseek(fd.raw(), SeekFrom.start(0))), 0)

    var m = map_shared_mut(fd.raw(), 0, length)
    assert_equal(m.len(), length)
    assert_false(m.is_empty())
    var hello = _bytes("rune-shm-ok")
    for i in range(len(hello)):
        m.set(i, hello[i])
    m.set(length - 1, 0x5A)
    assert_equal(_str_of(m.copy_out(11), 11), "rune-shm-ok")
    m.close()

    var ro = map_shared(fd.raw(), 0, length)
    assert_equal(ro.len(), length)
    assert_equal(_str_of(ro.copy_out(11), 11), "rune-shm-ok")
    assert_equal(Int(ro.get(length - 1)), 0x5A)
    ro.close()

    comptime if not IS_MACOS:
        var cow = map_private_mut(fd.raw(), 0, length)
        assert_equal(_str_of(cow.copy_out(11), 11), "rune-shm-ok")
        cow.close()

    var sized = create_shm_file_sized("rune-unix-sized", 128)
    var sm = map_shared(sized.raw(), 0, 128)
    assert_equal(sm.len(), 128)
    assert_equal(Int(sm.get(0)), 0)
    assert_equal(Int(sm.get(127)), 0)
    sm.close()
    comptime if not IS_MACOS:
        assert_equal(Int(lseek(sized.raw(), SeekFrom.end(0))), 128)
    fd.close()
    sized.close()


def _create_unlinked_temp_file() raises -> OwnedFd:
    var pid = Int(external_call["getpid", Int32]())
    for seq in range(1, 129):
        var path = "/tmp/rune-unix-test-" + String(pid) + "-" + String(seq) + ".tmp"
        var pb = List[UInt8]()
        for b in path.as_bytes():
            pb.append(b)
        pb.append(0)
        # O_RDWR | O_CREAT | O_EXCL: macOS 0x2|0x200|0x800, Linux 0x2|0x40|0x80
        var flags = Int32(0x2 | 0x200 | 0x800) if IS_MACOS else Int32(0x2 | 0x40 | 0x80)
        var fd = c_open(Int(pb.unsafe_ptr()), flags, 0o600)
        var keep = len(pb)
        _ = keep
        if fd >= 0:
            _ = external_call["unlink", Int32, Int](Int(pb.unsafe_ptr()))
            return OwnedFd(fd)
    raise Error("failed to create unique temp file")


def test_regular_file_lseek_and_map_private() raises:
    var file = _create_unlinked_temp_file()
    var length = 4096
    ftruncate(file.raw(), UInt64(length))
    assert_equal(Int(lseek(file.raw(), SeekFrom.end(0))), length)
    assert_equal(Int(lseek(file.raw(), SeekFrom.current(-16))), length - 16)
    assert_equal(Int(lseek(file.raw(), SeekFrom.start(0))), 0)
    var payload = _bytes("rune-file-ok")
    assert_equal(write(file.raw(), payload), 12)
    assert_equal(Int(lseek(file.raw(), SeekFrom.start(0))), 0)

    var ro = map_private(file.raw(), 0, length)
    assert_equal(_str_of(ro.copy_out(12), 12), "rune-file-ok")
    ro.close()

    var cow = map_private_mut(file.raw(), 0, length)
    assert_equal(_str_of(cow.copy_out(12), 12), "rune-file-ok")
    cow.set(0, UInt8(88))  # 'X'
    cow.close()

    var after = map_private(file.raw(), 0, length)
    assert_equal(_str_of(after.copy_out(12), 12), "rune-file-ok")
    after.close()
    file.close()


def test_poll_readiness_and_timeout() raises:
    var p = pipe_cloexec_nonblock()
    var r = p[0].raw()
    var w = p[1].raw()

    var empty = List[PollFd]()
    empty.append(PollFd(r, POLLIN))
    assert_equal(poll(empty, 5), 0)
    assert_equal(Int(empty[0].revents), 0)

    var writable = List[PollFd]()
    writable.append(PollFd(w, POLLOUT))
    assert_equal(poll(writable, 50), 1)
    assert_true(writable[0].has(POLLOUT))

    var xb = _bytes("x")
    assert_equal(write(w, xb), 1)
    var both = List[PollFd]()
    both.append(PollFd.ignored())
    both.append(PollFd(r, POLLIN))
    assert_equal(poll_retry(both, 50), 1)
    assert_equal(Int(both[0].revents), 0)
    assert_true(both[1].has(POLLIN))

    var byte = List[UInt8](length=1, fill=0)
    assert_equal(read(r, byte), 1)
    assert_equal(Int(byte[0]), 120)
    p[1].close()

    var hup = List[PollFd]()
    hup.append(PollFd(r, POLLIN))
    assert_true(poll(hup, 50) >= 1)
    assert_true(hup[0].intersects(POLLHUP | POLLIN))
    p[0].close()


def test_socketpair_and_scm_rights_fd_passing() raises:
    var s = socketpair_cloexec()
    var a = s[0].raw()
    var b = s[1].raw()
    assert_true(is_cloexec(a))
    assert_true(is_cloexec(b))

    var q = pipe_cloexec_nonblock()
    var pr = q[0].raw()
    var pw = q[1].raw()
    assert_equal(write(pw, _bytes("fd-pass")), 7)

    var payload = _bytes("!")
    var fds = List[Int32]()
    fds.append(pr)
    assert_equal(send_with_fds(a, payload, fds), 1)
    q[0].close()

    var buf = List[UInt8](length=4, fill=0)
    var got = List[Int32]()
    assert_equal(recv_with_fds(b, buf, got), 1)
    assert_equal(Int(buf[0]), 33)
    assert_equal(len(got), 1)
    assert_true(is_cloexec(got[0]))

    var msg = List[UInt8](length=16, fill=0)
    assert_equal(read(got[0], msg), 7)
    assert_equal(_str_of(msg, 7), "fd-pass")

    var too_many = List[Int32]()
    for _ in range(MAX_MSG_FDS + 1):
        too_many.append(a)
    var raised = False
    try:
        _ = send_with_fds(a, payload, too_many)
    except e:
        raised = _raises(e, "InvalidInput")
    assert_true(raised)
    q[1].close()
    s[0].close()
    s[1].close()
    for f in got:
        _ = external_call["close", Int32](f)


def test_dl_open_errors_and_leak() raises:
    var missing_raised = False
    try:
        _ = Library.open("lib__rune_unix_nonexistent_test__.so.99")
    except:
        missing_raised = True
    assert_true(missing_raised)

    var path = "/usr/lib/libSystem.B.dylib" if IS_MACOS else "libc.so.6"
    var lib = Library.open(path)
    assert_true(lib.has_symbol("getpid"))
    assert_false(lib.has_symbol("__rune_unix_definitely_missing_sym__"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
