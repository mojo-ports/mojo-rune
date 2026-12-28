# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/animated/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lightweight frame-timing scanners for GIF, WebP and APNG.

Each scanner walks only the container's block/chunk structure (no pixel decompression), so
streaming animations know their frame count and cumulative frame end times up front.
"""

from std.math import isfinite


def frame_duration_secs(ms: Float64) -> Float64:
    """Frame delay in milliseconds to seconds: delays of 10 ms or less display for 100 ms."""
    if not isfinite(ms) or ms <= 10.0:
        return 0.1
    return ms / 1000.0


def _match_at(bytes: List[UInt8], off: Int, pat: String) -> Bool:
    """True when `bytes[off..off+len(pat)]` equals the ASCII bytes of `pat`."""
    var p = pat.as_bytes()
    if off < 0 or off + len(p) > len(bytes):
        return False
    for i in range(len(p)):
        if bytes[off + i] != p[i]:
            return False
    return True


def _u32_le(bytes: List[UInt8], off: Int) -> Int:
    return (
        Int(bytes[off])
        + (Int(bytes[off + 1]) << 8)
        + (Int(bytes[off + 2]) << 16)
        + (Int(bytes[off + 3]) << 24)
    )


def _u32_be(bytes: List[UInt8], off: Int) -> Int:
    return (
        (Int(bytes[off]) << 24)
        + (Int(bytes[off + 1]) << 16)
        + (Int(bytes[off + 2]) << 8)
        + Int(bytes[off + 3])
    )


def _u16_be(bytes: List[UInt8], off: Int) -> Int:
    return (Int(bytes[off]) << 8) + Int(bytes[off + 1])


def skip_gif_sub_blocks(bytes: List[UInt8], start: Int) -> Int:
    """Skips GIF data sub-blocks starting at `start`; returns the position after the terminator."""
    var pos = start
    var n = len(bytes)
    while True:
        if pos >= n:
            return n
        var size = Int(bytes[pos])
        pos += 1
        if size == 0:
            return pos
        pos += size
        if pos >= n:
            return n


def scan_gif_ends(bytes: List[UInt8]) -> Optional[List[Float64]]:
    """Cumulative frame end times of a GIF, without LZW decompression. None if not a GIF."""
    var n = len(bytes)
    if n < 13 or not (_match_at(bytes, 0, "GIF87a") or _match_at(bytes, 0, "GIF89a")):
        return None
    var packed = Int(bytes[10])
    var pos = 13
    if packed & 0x80 != 0:
        var gct_len = 3 << ((packed & 0x07) + 1)
        pos += gct_len
        if pos > n:
            return None
    var ends = List[Float64]()
    var elapsed: Float64 = 0.0
    var has_pending = False
    var pending_delay_ms: Float64 = 0.0
    while pos < n:
        var b = Int(bytes[pos])
        if b == 0x3B:
            break
        elif b == 0x21:
            pos += 1
            if pos >= n:
                return None
            var label = Int(bytes[pos])
            pos += 1
            if label == 0xF9:
                if pos >= n:
                    return None
                var block_size = Int(bytes[pos])
                if block_size >= 4 and pos + 1 + block_size <= n:
                    var delay_cs = Int(bytes[pos + 2]) + (Int(bytes[pos + 3]) << 8)
                    pending_delay_ms = Float64(delay_cs) * 10.0
                    has_pending = True
            pos = skip_gif_sub_blocks(bytes, pos)
        elif b == 0x2C:
            if pos + 10 > n:
                break
            var img_packed = Int(bytes[pos + 9])
            pos += 10
            if img_packed & 0x80 != 0:
                var lct_len = 3 << ((img_packed & 0x07) + 1)
                pos += lct_len
                if pos >= n:
                    break
            if pos >= n:
                break
            pos += 1
            pos = skip_gif_sub_blocks(bytes, pos)
            var ms: Float64 = pending_delay_ms if has_pending else 0.0
            has_pending = False
            elapsed += frame_duration_secs(ms)
            ends.append(elapsed)
        elif b == 0x00:
            pos += 1
        else:
            break
    return ends^


def scan_webp_ends(bytes: List[UInt8]) -> Optional[List[Float64]]:
    """Cumulative frame end times of an animated WebP (RIFF `ANMF` chunks). None if not WebP."""
    var n = len(bytes)
    if n < 12 or not _match_at(bytes, 0, "RIFF") or not _match_at(bytes, 8, "WEBP"):
        return None
    var pos = 12
    var ends = List[Float64]()
    var elapsed: Float64 = 0.0
    while pos + 8 <= n:
        var len_ = _u32_le(bytes, pos + 4)
        var data_start = pos + 8
        var data_end = data_start + len_
        if data_end > n:
            break
        if _match_at(bytes, pos, "ANMF") and len_ >= 16:
            var dur_ms = _u32_le(bytes, data_start + 12) & 0xFFFFFF
            elapsed += frame_duration_secs(Float64(dur_ms))
            ends.append(elapsed)
        var pad = len_ & 1
        pos = data_end + pad
    return ends^


def scan_apng_ends(bytes: List[UInt8]) -> Optional[List[Float64]]:
    """Cumulative frame end times of an APNG from its `fcTL` chunks. None if not a PNG."""
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    var n = len(bytes)
    if n < 8:
        return None
    for i in range(8):
        if bytes[i] != sig[i]:
            return None
    var pos = 8
    var ends = List[Float64]()
    var elapsed: Float64 = 0.0
    while pos + 12 <= n:
        var len_ = _u32_be(bytes, pos)
        var data_start = pos + 8
        var data_end = data_start + len_
        var next = data_end + 4
        if next > n:
            break
        if _match_at(bytes, pos + 4, "fcTL") and len_ == 26:
            var num = _u16_be(bytes, data_start + 20)
            var den = _u16_be(bytes, data_start + 22)
            var denom: Float64 = 100.0 if den == 0 else Float64(den)
            var ms = Float64(num) * 1000.0 / denom
            elapsed += frame_duration_secs(ms)
            ends.append(elapsed)
        elif _match_at(bytes, pos + 4, "IEND"):
            break
        pos = next
    return ends^
