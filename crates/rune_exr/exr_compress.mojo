# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/compress.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chunk (de)compression: NONE, RLE, ZIPS/ZIP (zlib), PIZ, plus the predictor/reorder transforms.

Deviation: deflate/ does not report `needed` for OutputLimitExceeded, so it is recovered here by bisection.
Deviation: the SWAR `reconstruct_interleave` / `reorder_predict` fast paths are replaced by the scalar
reference (`reconstruct` + `interleave`, `reorder` + `predictor`), which Rust's tests define as equivalent.
`decompress_chunk` leaves its result in `scratch.raw[0:expected_len]` instead of returning a slice.
"""

from rune_exr.exr_mem import copy_bytes
from rune_exr.exr_header import slice_copy
from std.os import abort
from rune_deflate.container import compress_zlib
from rune_deflate.container import decompress_zlib_with_scratch
from rune_deflate.inflate import InflateScratch
from rune_exr.exr_error import mem_limit_error, map_deflate_err, NEEDED_NONE
from rune_exr.exr_types import Channel, Compression
from rune_exr.exr_piz import PizScratch, decompress_piz

comptime MIN_RUN_LEN: Int = 3
comptime MAX_RUN_LEN: Int = 127


struct DecodeScratch(Copyable):
    var inflate: InflateScratch
    var raw: List[UInt8]
    var tmp: List[UInt8]
    var piz: List[PizScratch]  # lazily holds 0 or 1 element

    def __init__(out self):
        self.inflate = InflateScratch()
        self.raw = List[UInt8]()
        self.tmp = List[UInt8]()
        self.piz = List[PizScratch]()


def reorder_predict(raw: List[UInt8], mut dst: List[UInt8]):
    """Reorders even bytes then odd bytes and applies the byte-delta predictor over the whole buffer."""
    var n = len(raw)
    dst.clear()
    if n == 0:
        return
    dst.resize(n, 0)
    var rp = raw.unsafe_ptr()
    var dp = dst.unsafe_ptr()
    var half = (n + 1) // 2
    for i in range(half):
        dp.unsafe_offset(i)[] = rp.unsafe_offset(2 * i)[]
    for i in range(n // 2):
        dp.unsafe_offset(half + i)[] = rp.unsafe_offset(2 * i + 1)[]
    var prev = Int(dp.unsafe_offset(0)[])
    for i in range(1, n):
        var cur = Int(dp.unsafe_offset(i)[])
        dp.unsafe_offset(i)[] = UInt8((cur - prev + 128) & 0xFF)
        prev = cur


def reconstruct_interleave(src: List[UInt8], mut raw: List[UInt8], n: Int):
    """Inverse of `reorder_predict`: undo the predictor then interleave halves into `raw[0:n]`."""
    if n == 0:
        return
    if len(raw) < n or len(src) < n:
        abort("reconstruct_interleave: buffer too small")
    var half = (n + 1) // 2
    var sp = src.unsafe_ptr()
    var rp = raw.unsafe_ptr()
    var prev = Int(sp.unsafe_offset(0)[])
    rp.unsafe_offset(0)[] = UInt8(prev)
    for i in range(1, half):
        prev = (prev + Int(sp.unsafe_offset(i)[]) - 128) & 0xFF
        rp.unsafe_offset(2 * i)[] = UInt8(prev)
    for i in range(half, n):
        prev = (prev + Int(sp.unsafe_offset(i)[]) - 128) & 0xFF
        rp.unsafe_offset(2 * (i - half) + 1)[] = UInt8(prev)


def rle_decompress(src: List[UInt8], mut out: List[UInt8], expected_len: Int) raises:
    out.clear()
    var pos = 0
    while pos < len(src):
        var c = Int(src[pos])
        var count = c - 256 if c >= 128 else c
        pos += 1
        if count < 0:
            var n = -count
            var end = pos + n
            if end > len(src):
                raise Error("UnexpectedEof")
            if len(out) + n > expected_len:
                raise Error("InvalidData")
            for i in range(pos, end):
                out.append(src[i])
            pos = end
        else:
            var n = count + 1
            if pos >= len(src):
                raise Error("UnexpectedEof")
            var val = src[pos]
            pos += 1
            if len(out) + n > expected_len:
                raise Error("InvalidData")
            for _ in range(n):
                out.append(val)
    if len(out) != expected_len:
        raise Error("InvalidData")


def rle_compress(src: List[UInt8], mut out: List[UInt8]) -> Bool:
    """Returns True when the encoding stays strictly smaller than `src`."""
    out.clear()
    var max_out = len(src)
    var run_start = 0
    while run_start < max_out:
        var run_end = run_start + 1
        while run_end < max_out and src[run_end] == src[run_start] and run_end - run_start < MAX_RUN_LEN:
            run_end += 1
        if run_end - run_start >= MIN_RUN_LEN:
            if len(out) + 2 >= max_out:
                return False
            out.append(UInt8(run_end - run_start - 1))
            out.append(src[run_start])
        else:
            while (
                run_end < max_out
                and run_end - run_start < MAX_RUN_LEN
                and (
                    run_end + 2 >= max_out
                    or src[run_end] != src[run_end + 1]
                    or src[run_end] != src[run_end + 2]
                )
            ):
                run_end += 1
            var n = run_end - run_start
            if len(out) + 1 + n >= max_out:
                return False
            out.append(UInt8((256 - n) & 0xFF))
            for i in range(run_start, run_end):
                out.append(src[i])
        run_start = run_end
    return True


def _progresses(packed: List[UInt8], limit: Int, base_len: Int, mut inflate: InflateScratch) -> Bool:
    """True if inflating with output cap `limit` gets past the step that stopped at `base_len` bytes."""
    var t = List[UInt8]()
    try:
        _ = decompress_zlib_with_scratch(packed, t, limit, inflate)
        return True
    except e:
        return len(t) > base_len


def _recover_needed(packed: List[UInt8], fail_len: Int, mut inflate: InflateScratch) -> Int:
    """Rust reports `needed = out_len + step_len` for the failing step; deflate/ does not carry it.

    The step length is recovered by bisecting the smallest output cap under which the stream gets
    past the failing step (steps are at most 65535 bytes). Returns NEEDED_NONE if not found.
    """
    var lo = fail_len + 1
    var hi = fail_len + 65535
    if not _progresses(packed, hi, fail_len, inflate):
        return NEEDED_NONE
    while lo < hi:
        var mid = (lo + hi) // 2
        if _progresses(packed, mid, fail_len, inflate):
            hi = mid
        else:
            lo = mid + 1
    return lo


def decompress_chunk(
    compression: Compression,
    packed: List[UInt8],
    expected_len: Int,
    width: Int,
    lines: Int,
    channels: List[Channel],
    max_bytes: Int,
    mut scratch: DecodeScratch,
) raises:
    """Decompresses `packed` into `scratch.raw[0:expected_len]`."""
    if len(packed) > expected_len or (compression == Compression.Uncompressed and len(packed) != expected_len):
        raise Error("InvalidData")
    if not compression.is_decodable():
        raise Error("UnsupportedCompression(" + String(compression.to_byte()) + ")")
    if expected_len > max_bytes:
        raise mem_limit_error(expected_len, max_bytes)
    if len(scratch.raw) < expected_len:
        scratch.raw.resize(expected_len, 0)
    if len(packed) == expected_len:
        if expected_len > 0:
            copy_bytes(scratch.raw, 0, packed, 0, expected_len)
        return
    if compression == Compression.Rle:
        rle_decompress(packed, scratch.tmp, expected_len)
        reconstruct_interleave(scratch.tmp, scratch.raw, expected_len)
    elif compression == Compression.Zips or compression == Compression.Zip:
        scratch.tmp.clear()
        var consumed: Int
        try:
            consumed = decompress_zlib_with_scratch(packed, scratch.tmp, expected_len, scratch.inflate)
        except e:
            var msg = String(e)
            if msg == "OutputLimitExceeded":
                raise mem_limit_error(_recover_needed(packed, len(scratch.tmp), scratch.inflate), max_bytes)
            raise map_deflate_err(msg, max_bytes)
        if consumed != len(packed):
            raise Error("TrailingData")
        if len(scratch.tmp) != expected_len:
            raise Error("InvalidData")
        reconstruct_interleave(scratch.tmp, scratch.raw, expected_len)
    elif compression == Compression.Piz:
        if len(scratch.piz) == 0:
            scratch.piz.append(PizScratch())
        decompress_piz(packed, width, lines, channels, scratch.raw, expected_len, scratch.piz[0], max_bytes)
    elif compression == Compression.Uncompressed:
        raise Error("InvalidData")
    else:
        raise Error("UnsupportedCompression(" + String(compression.to_byte()) + ")")


def decompress_chunk_range(
    compression: Compression,
    bytes: List[UInt8],
    lo: Int,
    hi: Int,
    expected_len: Int,
    width: Int,
    lines: Int,
    channels: List[Channel],
    max_bytes: Int,
    mut scratch: DecodeScratch,
) raises:
    """`decompress_chunk` over `bytes[lo:hi]`; chunks stored verbatim skip the intermediate copy."""
    var n = hi - lo
    if n == expected_len and compression.is_decodable() and expected_len <= max_bytes:
        if len(scratch.raw) < expected_len:
            scratch.raw.resize(expected_len, 0)
        copy_bytes(scratch.raw, 0, bytes, lo, expected_len)
        return
    var packed = slice_copy(bytes, lo, hi)
    decompress_chunk(compression, packed, expected_len, width, lines, channels, max_bytes, scratch)


def compress_chunk(
    compression: Compression,
    zlib_level: Int,
    raw: List[UInt8],
    mut tmp: List[UInt8],
    mut compressed: List[UInt8],
) raises -> Bool:
    """True if `compressed` holds a smaller encoding than `raw`."""
    if compression == Compression.Uncompressed:
        return False
    if compression == Compression.Rle:
        reorder_predict(raw, tmp)
        return rle_compress(tmp, compressed)
    if compression == Compression.Zips or compression == Compression.Zip:
        reorder_predict(raw, tmp)
        compressed = compress_zlib(tmp, min(zlib_level, 9))
        return len(compressed) < len(raw)
    raise Error("UnsupportedCompression(" + String(compression.to_byte()) + ")")
