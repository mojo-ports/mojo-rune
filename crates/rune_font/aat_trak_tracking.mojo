# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/trak.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Horizontal AAT `trak` track-0 interpolation across point sizes."""
from std.memory import bitcast

def _trak_u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    if offset < 0 or offset + 2 > len(data):
        return 0
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _trak_i16(data: Span[UInt8, _], offset: Int) -> Int16:
    return Int16(_trak_u16(data, offset))


def _trak_u32(data: Span[UInt8, _], offset: Int) -> UInt32:
    if offset < 0 or offset + 4 > len(data):
        return 0
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def _trak_fixed(data: Span[UInt8, _], offset: Int) -> Float32:
    return Float32(Int32(_trak_u32(data, offset))) / 65536.0


def aat_trak_horizontal_tracking(data: Span[UInt8, _], point_size: Float32) -> Float32:
    """Evaluate horizontal track-0 at a point size, returning zero for malformed/unusable data."""
    var bits = bitcast[DType.uint32](point_size)
    if len(data) < 12 or (bits & 0x7F800000) == 0x7F800000:
        return 0.0
    if _trak_u32(data, 0) != 0x00010000 or _trak_u16(data, 4) != 0:
        return 0.0
    var h = Int(_trak_u16(data, 6))
    if h == 0 or h + 8 > len(data):
        return 0.0
    var n_tracks = Int(_trak_u16(data, h))
    var n_sizes = Int(_trak_u16(data, h + 2))
    var size_offset = Int(_trak_u32(data, h + 4))
    if n_tracks == 0 or n_sizes == 0 or h + 8 + n_tracks * 8 > len(data):
        return 0.0
    if size_offset + n_sizes * 4 > len(data):
        return 0.0

    var lo = 0
    while lo + 1 < n_tracks and _trak_fixed(data, h + 8 + (lo + 1) * 8) <= 0.0:
        lo += 1
    var hi = n_tracks - 1
    while hi > 0 and _trak_fixed(data, h + 8 + (hi - 1) * 8) >= 0.0:
        hi -= 1
    var t0 = _trak_fixed(data, h + 8 + lo * 8)
    var t1 = _trak_fixed(data, h + 8 + hi * 8)
    var t: Float32 = 0.0
    if lo != hi and abs(t1 - t0) >= 1.1920928955078125e-7:
        t = -t0 / (t1 - t0)
    var off_a = Int(_trak_u16(data, h + 8 + lo * 8 + 6))
    var off_b = Int(_trak_u16(data, h + 8 + hi * 8 + 6))
    if off_a + n_sizes * 2 > len(data) or (lo != hi and off_b + n_sizes * 2 > len(data)):
        return 0.0

    var requested = point_size
    if requested < _trak_fixed(data, size_offset):
        return Float32(_trak_i16(data, off_a)) if lo == hi else Float32(_trak_i16(data, off_a)) * (1.0 - t) + Float32(_trak_i16(data, off_b)) * t
    var upper = 0
    while upper < n_sizes and _trak_fixed(data, size_offset + upper * 4) < requested:
        upper += 1

    var a0 = Float32(_trak_i16(data, off_a))
    var b0 = a0
    if lo != hi:
        b0 = Float32(_trak_i16(data, off_b))
    if upper == 0:
        return a0 + t * (b0 - a0)
    if upper == n_sizes:
        var last_a = Float32(_trak_i16(data, off_a + (n_sizes - 1) * 2))
        if lo == hi:
            return last_a
        var last_b = Float32(_trak_i16(data, off_b + (n_sizes - 1) * 2))
        return last_a + t * (last_b - last_a)
    var lower = upper - 1
    var s0 = _trak_fixed(data, size_offset + lower * 4)
    var s1 = _trak_fixed(data, size_offset + upper * 4)
    var va = Float32(_trak_i16(data, off_a + lower * 2))
    var vb = va
    if lo != hi:
        vb = Float32(_trak_i16(data, off_b + lower * 2))
    var v0 = va + t * (vb - va)
    va = Float32(_trak_i16(data, off_a + upper * 2))
    vb = va
    if lo != hi:
        vb = Float32(_trak_i16(data, off_b + upper * 2))
    var v1 = va + t * (vb - va)
    if abs(s1 - s0) < 1.1920928955078125e-7:
        return 0.5 * (v0 + v1)
    return v0 + (requested - s0) / (s1 - s0) * (v1 - v0)
