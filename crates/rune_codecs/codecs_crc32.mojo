# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/chunks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CRC-32 (IEEE) with a slice-by-8 fast path for large chunk payloads.

Small inputs use the `checksum` package; large IDAT payloads build eight 256-entry tables once per
call, which is negligible against the byte-at-a-time loop it replaces."""

from rune_deflate.checksum import crc32 as crc32_small
from rune_codecs.codecs_png_filter import rptr

comptime SLICE8_MIN: Int = 4096
comptime POLY: UInt32 = 0xEDB88320


def _tables() -> List[UInt32]:
    var t = List[UInt32](length=2048, fill=0)
    for i in range(256):
        var c = UInt32(i)
        for _ in range(8):
            if c & 1 != 0:
                c = (c >> 1) ^ POLY
            else:
                c = c >> 1
        t[i] = c
    for i in range(256):
        var c = t[i]
        for k in range(1, 8):
            c = t[Int(c & 0xFF)] ^ (c >> 8)
            t[k * 256 + i] = c
    return t^


def crc32(bytes: List[UInt8], start: Int = 0, end: Int = -1) -> UInt32:
    var stop = len(bytes) if end < 0 else end
    if stop - start < SLICE8_MIN:
        return crc32_small(bytes, start, stop)
    var t = _tables()
    var tp = t.unsafe_ptr()
    var p = rptr(bytes)
    var crc = ~UInt32(0)
    var i = start
    while i + 8 <= stop:
        var lo = (
            UInt32(p[unsafe_offset=i])
            | (UInt32(p[unsafe_offset=i + 1]) << 8)
            | (UInt32(p[unsafe_offset=i + 2]) << 16)
            | (UInt32(p[unsafe_offset=i + 3]) << 24)
        ) ^ crc
        var hi = (
            UInt32(p[unsafe_offset=i + 4])
            | (UInt32(p[unsafe_offset=i + 5]) << 8)
            | (UInt32(p[unsafe_offset=i + 6]) << 16)
            | (UInt32(p[unsafe_offset=i + 7]) << 24)
        )
        crc = (
            tp[unsafe_offset=7 * 256 + Int(lo & 0xFF)]
            ^ tp[unsafe_offset=6 * 256 + Int((lo >> 8) & 0xFF)]
            ^ tp[unsafe_offset=5 * 256 + Int((lo >> 16) & 0xFF)]
            ^ tp[unsafe_offset=4 * 256 + Int(lo >> 24)]
            ^ tp[unsafe_offset=3 * 256 + Int(hi & 0xFF)]
            ^ tp[unsafe_offset=2 * 256 + Int((hi >> 8) & 0xFF)]
            ^ tp[unsafe_offset=256 + Int((hi >> 16) & 0xFF)]
            ^ tp[unsafe_offset=Int(hi >> 24)]
        )
        i += 8
    while i < stop:
        crc = (crc >> 8) ^ tp[unsafe_offset=Int((crc ^ UInt32(p[unsafe_offset=i])) & 0xFF)]
        i += 1
    return ~crc
