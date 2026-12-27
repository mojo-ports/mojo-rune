# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte offsets between editable content and shaped text that wraps pills in isolates."""

comptime ISOLATE: UInt = 3
comptime IsolateRange = Tuple[UInt32, UInt32]


def shaped_offset(isolates: Span[IsolateRange, _], local: UInt) -> UInt:
    """Maps a content byte to its shaped byte, accounting for FSI and PDI insertions."""
    var shift = UInt(0)
    for isolate in isolates:
        shift += ISOLATE * (UInt(UInt(isolate[0]) < local) + UInt(UInt(isolate[1]) <= local))
    return local + shift


def content_offset(isolates: Span[IsolateRange, _], at: UInt) -> UInt:
    """Maps a shaped byte to content, collapsing each isolate to the adjacent pill edge."""
    var shift = UInt(0)
    for isolate in isolates:
        var begin = UInt(isolate[0])
        var end = UInt(isolate[1])
        var fsi = begin + shift
        if at <= fsi:
            return at - shift
        if at <= fsi + ISOLATE:
            return begin
        var pdi = end + shift + ISOLATE
        if at < pdi:
            return at - shift - ISOLATE
        if at <= pdi + ISOLATE:
            return end
        shift += 2 * ISOLATE
    return at - shift
