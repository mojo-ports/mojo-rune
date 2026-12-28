# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/src/shm.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Anonymous shared-memory descriptors and `mmap(2)` / `munmap(2)` wrappers.

Deviations from Rust:
- `Mmap` / `MmapMut` are one `MmapRegion` struct with explicit `close()` (no drop-time munmap,
  see fd.mojo). Read-only versus writable is a flag checked in `set`.
- Rust slices are replaced by `get(i)` / `set(i, v)` / `copy_out(n)`.
- Rust `memfd_create` is used on Linux; the `SYS_memfd_create` syscall fallback for non-glibc
  targets is not ported (Mojo links glibc/musl symbols directly).
- macOS `shm_open` path is the one used on this machine (compile and run checked here)."""

from std.ffi import external_call
from std.memory import Pointer
from std.sys import CompilationTarget
from rune_unix.err import IS_MACOS, EEXIST, EINTR, EINVAL, c_shm_open, cv_neg, errno, io_error, kind_of_errno, os_error
from rune_unix.fd import OwnedFd, ftruncate, set_cloexec

comptime PROT_READ: Int32 = 1
comptime PROT_WRITE: Int32 = 2
comptime MAP_SHARED: Int32 = 1
comptime MAP_PRIVATE: Int32 = 2
comptime O_RDWR: Int32 = 2
comptime O_CREAT: Int32 = 0x200 if IS_MACOS else 0x40
comptime O_EXCL: Int32 = 0x800 if IS_MACOS else 0x80
comptime MFD_CLOEXEC: Int32 = 1
comptime MFD_ALLOW_SEALING: Int32 = 2
comptime ISIZE_MAX: UInt64 = 0x7FFF_FFFF_FFFF_FFFF
comptime OFF_T_MAX: UInt64 = 0x7FFF_FFFF_FFFF_FFFF


def _nul_terminated(name: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in name.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _memfd(name: String, flags: Int32) raises -> Int32:
    var nb = _nul_terminated(name)
    var fd = external_call["memfd_create", Int32, Int, Int32](Int(nb.unsafe_ptr()), flags)
    _ = len(nb)
    if fd < 0:
        raise os_error("memfd_create failed")
    return fd


def create_shm_file(name: String) raises -> OwnedFd:
    """An anonymous, close-on-exec shared-memory file. `name` is a debugging label."""
    comptime if IS_MACOS:
        return _shm_open_anon()
    else:
        try:
            return OwnedFd(_memfd(name, MFD_CLOEXEC | MFD_ALLOW_SEALING))
        except e:
            # EINVAL: kernel without sealing support; retry without MFD_ALLOW_SEALING.
            if errno() != EINVAL:
                raise e^
            return OwnedFd(_memfd(name, MFD_CLOEXEC))


def create_shm_file_sized(name: String, length: UInt64) raises -> OwnedFd:
    var fd = create_shm_file(name)
    ftruncate(fd.raw(), length)
    return fd^


def _shm_open_anon() raises -> OwnedFd:
    """macOS: POSIX shm object with a unique name, unlinked immediately (no lasting name)."""
    var pid = _getpid()
    for seq in range(1, 129):
        var name = "/rs-" + _hex(pid) + "-" + _hex(seq)
        var nb = _nul_terminated(name)
        var raw = c_shm_open(Int(nb.unsafe_ptr()), O_RDWR | O_CREAT | O_EXCL, 0o600)
        var e = errno()
        _ = len(nb)
        if raw < 0:
            if e == EEXIST or e == EINTR:
                continue
            raise os_error("shm_open failed")
        var fd = OwnedFd(raw)
        var nb2 = _nul_terminated(name)
        var u = external_call["shm_unlink", Int32, Int](Int(nb2.unsafe_ptr()))
        _ = len(nb2)
        if u < 0:
            fd.close()
            raise os_error("shm_unlink failed")
        set_cloexec(fd.raw(), True)
        return fd^
    raise io_error("AlreadyExists", "failed to create unique shared-memory object")


def _getpid() -> Int:
    return Int(external_call["getpid", Int32]())


def _hex(v: Int) -> String:
    var digits = "0123456789abcdef"
    var n = v
    if n == 0:
        return "0"
    var rev = String()
    while n > 0:
        var ch = String(digits[byte=n & 15])
        rev += ch
        n = n >> 4
    var out = String()
    for i in range(rev.byte_length()):
        out += String(rev[byte=rev.byte_length() - 1 - i])
    return out^


struct MmapRegion(Copyable, ImplicitlyCopyable):
    """A mapped region of `len` bytes at `addr`. Writable only when mapped with PROT_WRITE."""

    var addr: Int
    var length: Int
    var writable: Bool

    def __init__(out self, addr: Int, length: Int, writable: Bool):
        self.addr = addr
        self.length = length
        self.writable = writable

    def len(self) -> Int:
        return self.length

    def is_empty(self) -> Bool:
        return self.length == 0

    def get(self, i: Int) -> UInt8:
        return Pointer[UInt8, MutAnyOrigin](unsafe_from_address=self.addr)[unsafe_offset=i]

    def set(self, i: Int, v: UInt8) raises:
        if not self.writable:
            raise io_error("PermissionDenied", "mapping is read-only")
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=self.addr)[unsafe_offset=i] = v

    def copy_out(self, n: Int) -> List[UInt8]:
        var out = List[UInt8]()
        for i in range(n):
            out.append(self.get(i))
        return out^

    def close(self):
        _ = external_call["munmap", Int32, Int, Int](self.addr, self.length)


def _mmap_raw(fd: Int32, offset: UInt64, length: Int, prot: Int32, flags: Int32) raises -> Int:
    if length == 0:
        raise io_error("InvalidInput", "mmap length must be greater than zero")
    # Rust usize::MAX has no Int form: a negative Int stands for a length above isize::MAX.
    if length < 0 or UInt64(length) > ISIZE_MAX:
        raise io_error("InvalidInput", "mmap length exceeds isize::MAX")
    if offset > OFF_T_MAX:
        raise io_error("InvalidInput", "mmap offset exceeds off_t::MAX")
    var raw = external_call["mmap", Int, Int, Int, Int32, Int32, Int32, Int64](
        0, length, prot, flags, fd, Int64(offset)
    )
    if raw == -1:
        raise os_error("mmap failed")
    if raw == 0:
        _ = external_call["munmap", Int32, Int, Int](raw, length)
        raise io_error("Other", "mmap returned null address")
    return raw


def map_shared(fd: Int32, offset: UInt64, length: Int) raises -> MmapRegion:
    """Read-only shared mapping (Rust `Mmap::map_shared`)."""
    var addr = _mmap_raw(fd, offset, length, PROT_READ, MAP_SHARED)
    return MmapRegion(addr, length, False)


def map_private(fd: Int32, offset: UInt64, length: Int) raises -> MmapRegion:
    """Read-only private mapping (Rust `Mmap::map_private`)."""
    var addr = _mmap_raw(fd, offset, length, PROT_READ, MAP_PRIVATE)
    return MmapRegion(addr, length, False)


def map_shared_mut(fd: Int32, offset: UInt64, length: Int) raises -> MmapRegion:
    """Writable shared mapping (Rust `MmapMut::map_shared`)."""
    var addr = _mmap_raw(fd, offset, length, PROT_READ | PROT_WRITE, MAP_SHARED)
    return MmapRegion(addr, length, True)


def map_private_mut(fd: Int32, offset: UInt64, length: Int) raises -> MmapRegion:
    """Writable copy-on-write mapping (Rust `MmapMut::map_private`)."""
    var addr = _mmap_raw(fd, offset, length, PROT_READ | PROT_WRITE, MAP_PRIVATE)
    return MmapRegion(addr, length, True)
