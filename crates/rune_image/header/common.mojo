# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header.rs (shared helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte readers, the dimension check and the ISO-BMFF box reader shared by the header probes.

Kept apart from `header/mod.mojo` so that the EXR, JPEG XL and KTX2 probes (which `mod.mojo`
dispatches to) can import these helpers without an import cycle.
"""

from rune_image.lib import ImageError
from rune_image.limits import ImageLimits, fits


def be_u32(b: List[UInt8], at: Int) -> Optional[Int]:
    if at < 0 or at + 4 > len(b):
        return Optional[Int]()
    return Optional[Int]((Int(b[at]) << 24) | (Int(b[at + 1]) << 16) | (Int(b[at + 2]) << 8) | Int(b[at + 3]))


def le_u32(b: List[UInt8], at: Int) -> Optional[Int]:
    if at < 0 or at + 4 > len(b):
        return Optional[Int]()
    return Optional[Int](Int(b[at]) | (Int(b[at + 1]) << 8) | (Int(b[at + 2]) << 16) | (Int(b[at + 3]) << 24))


def le_u16(b: List[UInt8], at: Int) -> Int:
    return Int(b[at]) | (Int(b[at + 1]) << 8)


def be_u16(b: List[UInt8], at: Int) -> Int:
    return (Int(b[at]) << 8) | Int(b[at + 1])


def u24_le(b: List[UInt8], at: Int) -> Int:
    return Int(b[at]) | (Int(b[at + 1]) << 8) | (Int(b[at + 2]) << 16)


def check_dimensions(w: Int, h: Int, limits: ImageLimits) raises:
    """Rust `check_dimensions` (header.rs) with its messages."""
    if w == 0 or h == 0:
        raise Error("ImageError(\"" + String(w) + "\u00d7" + String(h) + " has zero dimension\")")
    if w > limits.max_side or h > limits.max_side:
        raise Error("ImageError(\"" + String(w) + "\u00d7" + String(h) + " is over " + String(limits.max_side) + " pixels a side\")")
    if not fits(limits, w, h, 4):
        raise Error("ImageError(\"" + String(w) + "\u00d7" + String(h) + " exceeds maximum decoded size\")")


def be_u64(b: List[UInt8], at: Int) -> Optional[Int]:
    """Big-endian u64 as Int; values at or above 2^63 are reported as None (never valid box sizes here)."""
    if at < 0 or at + 8 > len(b):
        return Optional[Int]()
    var v = 0
    for i in range(8):
        if v >= (1 << 55):
            return Optional[Int]()
        v = (v << 8) | Int(b[at + i])
    return Optional[Int](v)


@fieldwise_init
struct BmffBox(Copyable, Movable):
    """Rust `read_bmff_box` result: box kind, payload range `[start, end)`; the next box starts at `end`."""

    var kind: List[UInt8]
    var start: Int
    var end: Int


def read_bmff_box(bytes: List[UInt8], pos: Int, invalid_msg: String) raises -> Optional[BmffBox]:
    """Rust `read_bmff_box`: one ISO-BMFF box at `pos`, or None at end of input."""
    if pos >= len(bytes):
        return Optional[BmffBox]()
    if pos + 8 > len(bytes):
        raise Error("ImageError(\"" + invalid_msg + "\")")
    var size32_opt = be_u32(bytes, pos)
    if not size32_opt:
        raise Error("ImageError(\"" + invalid_msg + "\")")
    var size32 = size32_opt.value()
    var kind = List[UInt8]()
    for i in range(4):
        kind.append(bytes[pos + 4 + i])
    var payload_start = pos + 8
    var end = len(bytes)
    if size32 == 0:
        pass  # Runs to the end of the input (`end` already holds `len(bytes)`).
    elif size32 == 1:
        if pos + 16 > len(bytes):
            raise Error("ImageError(\"" + invalid_msg + "\")")
        var size64_opt = be_u64(bytes, pos + 8)
        if not size64_opt:
            raise Error("ImageError(\"" + invalid_msg + "\")")
        var size64 = size64_opt.value()
        if size64 < 16:
            raise Error("ImageError(\"" + invalid_msg + "\")")
        var cand = pos + size64
        if cand > len(bytes):
            raise Error("ImageError(\"" + invalid_msg + "\")")
        end = cand
        payload_start = pos + 16
    elif size32 < 8:
        raise Error("ImageError(\"" + invalid_msg + "\")")
    else:
        var cand = pos + size32
        if cand > len(bytes):
            raise Error("ImageError(\"" + invalid_msg + "\")")
        end = cand
    return Optional[BmffBox](BmffBox(kind^, payload_start, end))
