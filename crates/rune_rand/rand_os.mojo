# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-rand/src/os.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OS cryptographic entropy via getentropy (Apple/BSD) or getrandom (Linux).

The wasm32 hook and Windows ProcessPrng backends are not ported (not targets of
this port); other targets would return EntropyError.unsupported()."""

from std.ffi import external_call, get_errno
from std.sys import CompilationTarget
from rune_rand.rand_error import EntropyError

comptime MAX_GETENTROPY_CHUNK = 256
comptime ENOSYS: Int32 = 78 if CompilationTarget.is_macos() else 38
comptime EINTR: Int32 = 4


def fill_os_random(mut dest: List[UInt8]) raises EntropyError:
    """Fills `dest` with cryptographically secure random bytes."""
    fill_os_random_range(dest, 0, len(dest))


def fill_os_random_range(mut dest: List[UInt8], start: Int, count: Int) raises EntropyError:
    var done = 0
    comptime if CompilationTarget.is_macos():
        while done < count:
            var n = min(MAX_GETENTROPY_CHUNK, count - done)
            var rc = external_call["getentropy", Int32](dest.unsafe_ptr().unsafe_offset(start + done), n)
            if rc != 0:
                var code = Int32(get_errno().value)
                if code == ENOSYS:
                    raise EntropyError.unsupported()
                raise EntropyError.os(code)
            done += n
    else:
        while done < count:
            var n = external_call["getrandom", Int](dest.unsafe_ptr().unsafe_offset(start + done), count - done, 0)
            if n < 0:
                var code = Int32(get_errno().value)
                if code == EINTR:
                    continue
                if code == ENOSYS:
                    raise EntropyError.unsupported()
                raise EntropyError.os(code)
            if n == 0 or n > count - done:
                raise EntropyError.unavailable()
            done += n


def os_u32() raises EntropyError -> UInt32:
    var b = List[UInt8](length=4, fill=0)
    fill_os_random(b)
    return UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)


def os_u64() raises EntropyError -> UInt64:
    var b = List[UInt8](length=8, fill=0)
    fill_os_random(b)
    var v: UInt64 = 0
    for i in range(8):
        v |= UInt64(b[i]) << UInt64(8 * i)
    return v
