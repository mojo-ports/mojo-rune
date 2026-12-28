# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/wipe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte zeroization and constant-time equality (upstream `wipe.rs`).

Upstream writes zeros with volatile stores and a `SeqCst` fence so the compiler cannot drop them.
Mojo 1.3 has no volatile store, so `wipe_bytes` calls libc `memset_s` (macOS), which the compiler
must not elide. `Wiped` is the Drop wrapper: its `__del__` wipes its bytes.

Deviation: a `List` keeps its spare capacity, which the Mojo API does not expose, so only the
`len` bytes are zeroed; upstream `wipe(&mut String)` also zeroes the spare capacity.
"""


from std.ffi import external_call


def wipe_bytes(mut buf: List[UInt8]):
    """Overwrites every byte of `buf` with zero (length unchanged)."""
    var n = len(buf)
    if n == 0:
        return
    _ = external_call["memset_s", Int32, Int, Int, Int32, Int](
        Int(buf.unsafe_ptr()), n, Int32(0), n
    )


def ct_eq_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    """Equality that folds the length XOR and every shared byte's XOR, with no early exit."""
    var diff = UInt64(len(a) ^ len(b))
    var n = min(len(a), len(b))
    for i in range(n):
        diff |= UInt64(a[i] ^ b[i])
    return diff == 0


struct Wiped(Movable):
    """Document text kept aside: its bytes are zeroed when the value goes."""

    var bytes: List[UInt8]

    def __init__(out self, var bytes: List[UInt8]):
        self.bytes = bytes^

    def __deinit__(deinit self):
        wipe_bytes(self.bytes)
