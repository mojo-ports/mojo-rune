# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Raw byte copy and fill helpers (libc memcpy/memmove/memset; Mojo 1.3 std has no import for them)."""

from std.ffi import external_call


@always_inline
def memcpy_bytes[so: Origin](dest: Pointer[UInt8, MutAnyOrigin], src: Pointer[UInt8, so], count: Int):
    """Non-overlapping copy of `count` bytes."""
    _ = external_call["memcpy", Pointer[UInt8, MutAnyOrigin]](dest, src, count)


@always_inline
def memset_bytes(dest: Pointer[UInt8, MutAnyOrigin], value: UInt8, count: Int):
    _ = external_call["memset", Pointer[UInt8, MutAnyOrigin]](dest, Int(value), count)
