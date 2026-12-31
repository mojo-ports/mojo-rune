# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/zeroize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zeroization trait and drop-zeroizing wrapper (upstream `zeroize.rs`), built on `wipe.mojo`.

Deviations from upstream:
- Mojo 1.3 has no way to add trait conformance to builtin scalars, so the scalar impls are the
  free functions `zeroize_scalar[dt]` (any integer or float width) and `zeroize_scalar_*`. Only user
  structs implement `Zeroize`. Fixed arrays (`InlineArray`) are not importable in Mojo 1.3, so they
  have no impl; `String` has no capacity API, so its spare bytes are not scrubbed.
- Upstream `Vec` scrubs spare capacity with volatile stores; here `zeroize_bytes` memsets the whole
  allocated capacity (`List.capacity()` and `unsafe_ptr()`) with `memset_s`, then clears the list.
- `Zeroizing` calls `zeroize` on its inner value in `__deinit__`; `Debug` redaction is `__repr__`.
"""

from std.ffi import external_call
from std.sys import size_of


trait Zeroize(Movable, Deinitable):
    """Overwrites a value with zeros in place."""

    def zeroize(mut self):
        ...


def zeroize_bytes(mut buf: List[UInt8]):
    """Zeroes the length and spare capacity of `buf`, then clears it (upstream `Vec<u8>` zeroize)."""
    var cap = buf.capacity()
    if cap > 0:
        _ = external_call["memset_s", Int32, Int, Int, Int32, Int](
            Int(buf.unsafe_ptr()), cap, Int32(0), cap
        )
    buf.clear()


def zeroize_range(mut buf: List[UInt8], start: Int, end: Int):
    """Zeroes the bytes `buf[start:end]` and leaves the rest and the length unchanged."""
    var lo = max(0, start)
    var hi = min(len(buf), end)
    for i in range(lo, hi):
        buf[i] = 0


def zeroize_list[T: Zeroize](mut buf: List[T]):
    """Zeroizes each element, scrubs the spare capacity past `len` (upstream `Vec<Z>` zeroize),
    then clears the list. Spare bytes are memset from `size_of[T]()` with `memset_s`."""
    for i in range(len(buf)):
        buf[i].zeroize()
    var size = size_of[T]()
    var spare = (buf.capacity() - len(buf)) * size
    if spare > 0:
        var start = Int(buf.unsafe_ptr()) + len(buf) * size
        _ = external_call["memset_s", Int32, Int, Int, Int32, Int](start, spare, Int32(0), spare)
    buf.clear()


def zeroize_scalar[dt: DType](mut v: Scalar[dt]):
    """Zeroes an integer or float scalar of any width (upstream `impl Zeroize for u8..isize`)."""
    v = 0


def zeroize_scalar_int(mut v: Int):
    v = 0


def zeroize_scalar_u8(mut v: UInt8):
    v = 0


def zeroize_scalar_bool(mut v: Bool):
    v = False


struct Zeroizing[Z: Zeroize](Movable):
    """Holds a value and zeroizes it when dropped. `repr` redacts the value."""

    var inner: Self.Z

    def __init__(out self, var value: Self.Z):
        self.inner = value^

    def __deinit__(deinit self):
        self.inner.zeroize()

    def zeroize(mut self):
        self.inner.zeroize()

    def __repr__(self) -> String:
        return "Zeroizing { .. }"
