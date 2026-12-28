# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/zeroize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zeroization trait and drop-zeroizing wrapper (upstream `zeroize.rs`), built on `wipe.mojo`.

Deviations from upstream:
- Mojo 1.3 has no way to add trait conformance to builtin scalars, so the scalar impls are the
  free functions `zeroize_scalar_*`. Only user structs implement `Zeroize`.
- `List` does not expose spare capacity, so `zeroize_bytes` zeroes the `len` bytes and then clears
  the list; the spare-capacity scrub of upstream `Vec` is not reproduced.
- `Zeroizing` calls `zeroize` on its inner value in `__deinit__`; `Debug` redaction is `__repr__`.
"""

from rune_core.wipe import wipe_bytes


trait Zeroize(Movable, Deinitable):
    """Overwrites a value with zeros in place."""

    def zeroize(mut self):
        ...


def zeroize_bytes(mut buf: List[UInt8]):
    """Zeroes every byte, then clears the list (upstream `Vec<u8>` zeroize without spare scrub)."""
    wipe_bytes(buf)
    buf.clear()


def zeroize_range(mut buf: List[UInt8], start: Int, end: Int):
    """Zeroes the bytes `buf[start:end]` and leaves the rest and the length unchanged."""
    var lo = max(0, start)
    var hi = min(len(buf), end)
    for i in range(lo, hi):
        buf[i] = 0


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
