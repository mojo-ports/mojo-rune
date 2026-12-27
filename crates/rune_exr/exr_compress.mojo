# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/compress.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chunk (de)compression: NONE, RLE, ZIPS/ZIP (zlib), PIZ, plus the predictor/reorder transforms.

Deviation: deflate/ does not report `needed` for OutputLimitExceeded, so it is recovered here by bisection.
The SWAR `reorder_predict` / `reconstruct_interleave` fast paths are ported (little-endian loads assumed).
Deviation: `decompress_chunk` leaves its result in `scratch.raw[0:expected_len]` instead of returning a slice,
and `compress_chunk` allocates its zlib output (no DeflateScratch argument).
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


# Byte-lane SWAR helpers (8 unsigned bytes per UInt64, little-endian lane order). The bulk loads and
# stores below assume a little-endian target (arm64 and x86-64 both are).
comptime SWAR_LO_7: UInt64 = 0x7F7F_7F7F_7F7F_7F7F
comptime SWAR_HI_1: UInt64 = 0x8080_8080_8080_8080
comptime SWAR_SPLAT: UInt64 = 0x0101_0101_0101_0101


@always_inline
def swar_add_u8(a: UInt64, b: UInt64) -> UInt64:
    """Eight independent unsigned bytes modulo 256 with zero cross-lane carry."""
    return ((a & SWAR_LO_7) + (b & SWAR_LO_7)) ^ ((a ^ b) & SWAR_HI_1)


@always_inline
def swar_prefix_sum_u8(x0: UInt64) -> UInt64:
    """Inclusive bytewise prefix sum modulo 256 over the eight lanes (three carry-free steps)."""
    var x = swar_add_u8(x0, x0 << 8)
    x = swar_add_u8(x, x << 16)
    return swar_add_u8(x, x << 32)


def sum_even_end(lo: List[UInt8], n: Int) -> UInt8:
    """Reconstructed final byte of the even half `lo[0:n]` (n > 0), without writing the half out.

    Each predictor step subtracts 128 modulo 256 (the same as `^ 0x80`), so pairs cancel and only an
    even `n` flips bit 7 of the modulo-256 byte sum.
    """
    var p = lo.unsafe_ptr()
    var chunks = n // 8
    var pairs = chunks // 2
    var acc0 = UInt64(0)
    var acc1 = UInt64(0)
    for k in range(pairs):
        acc0 = swar_add_u8(acc0, p.unsafe_offset(16 * k).unsafe_bitcast[UInt64]()[])
        acc1 = swar_add_u8(acc1, p.unsafe_offset(16 * k + 8).unsafe_bitcast[UInt64]()[])
    if chunks % 2 == 1:
        acc0 = swar_add_u8(acc0, p.unsafe_offset(8 * (chunks - 1)).unsafe_bitcast[UInt64]()[])
    var merged = swar_add_u8(acc0, acc1)
    var sum = 0
    for k in range(8):
        sum += Int((merged >> UInt64(8 * k)) & 0xFF)
    for i in range(chunks * 8, n):
        sum += Int(p.unsafe_offset(i)[])
    sum &= 0xFF
    if n % 2 == 0:
        sum ^= 0x80
    return UInt8(sum)


def reorder_predict(raw: List[UInt8], mut dst: List[UInt8]):
    """Fused even/odd reorder and forward byte predictor (`d = cur - prev + 128`) in one pass over `raw`."""
    var n = len(raw)
    dst.clear()
    if n == 0:
        return
    dst.resize(n, 0)
    var rp = raw.unsafe_ptr()
    var dp = dst.unsafe_ptr()
    var half = (n + 1) // 2
    var first_even = rp.unsafe_offset(0)[]
    dp.unsafe_offset(0)[] = first_even
    if n == 1:
        return
    var first_odd = rp.unsafe_offset(1)[]
    var prev_even = Int(first_even)
    var prev_odd = Int(first_odd)
    # Pair 0 is skipped: even[0] is raw[0] verbatim; odd[0] is differenced against the final even byte.
    var pairs = (n - 2) // 2
    for j in range(pairs):
        var e = Int(rp.unsafe_offset(2 + 2 * j)[])
        var o = Int(rp.unsafe_offset(3 + 2 * j)[])
        dp.unsafe_offset(1 + j)[] = UInt8((e - prev_even + 128) & 0xFF)
        dp.unsafe_offset(half + 1 + j)[] = UInt8((o - prev_odd + 128) & 0xFF)
        prev_even = e
        prev_odd = o
    if (n - 2) % 2 == 1:
        var last_even = Int(rp.unsafe_offset(n - 1)[])
        dp.unsafe_offset(half - 1)[] = UInt8((last_even - prev_even + 128) & 0xFF)
        prev_even = last_even
    dp.unsafe_offset(half)[] = UInt8((Int(first_odd) - prev_even + 128) & 0xFF)


def reconstruct_interleave(src: List[UInt8], mut raw: List[UInt8], n: Int):
    """Fused inverse predictor and reinterleave: decodes `src[0:n]` (`[even..., odd...]`) into `raw[0:n]`.

    Two independent 8-byte prefix-sum chains (even, odd) write 16 interleaved bytes per block; a scalar
    loop handles the remaining 0..15 bytes. `src` is not modified.
    """
    if n == 0:
        return
    if len(raw) < n or len(src) < n:
        abort("reconstruct_interleave: buffer too small")
    if n == 1:
        raw[0] = src[0]
        return
    var half = (n + 1) // 2
    var sp = src.unsafe_ptr()
    var rp = raw.unsafe_ptr()
    # Seeding the even accumulator at 0x80 cancels the `^ 0x80` offset on lo[0].
    var acc_e = 0x80
    var acc_o = Int(sum_even_end(src, half))
    var blocks = n // 16
    for b in range(blocks):
        var e8 = sp.unsafe_offset(8 * b).unsafe_bitcast[UInt64]()[]
        var o8 = sp.unsafe_offset(half + 8 * b).unsafe_bitcast[UInt64]()[]
        var e_pref = swar_prefix_sum_u8(e8 ^ SWAR_HI_1)
        var o_pref = swar_prefix_sum_u8(o8 ^ SWAR_HI_1)
        var e_vals = swar_add_u8(UInt64(acc_e) * SWAR_SPLAT, e_pref)
        var o_vals = swar_add_u8(UInt64(acc_o) * SWAR_SPLAT, o_pref)
        acc_e = (acc_e + Int(e_pref >> 56)) & 0xFF
        acc_o = (acc_o + Int(o_pref >> 56)) & 0xFF
        var dst = rp.unsafe_offset(16 * b)
        for k in range(8):
            dst.unsafe_offset(2 * k)[] = UInt8((e_vals >> UInt64(8 * k)) & 0xFF)
            dst.unsafe_offset(2 * k + 1)[] = UInt8((o_vals >> UInt64(8 * k)) & 0xFF)
    var done = blocks * 8
    var base = 16 * blocks
    for k in range(((n - base) // 2)):
        acc_e = (acc_e + (Int(sp.unsafe_offset(done + k)[]) ^ 0x80)) & 0xFF
        acc_o = (acc_o + (Int(sp.unsafe_offset(half + done + k)[]) ^ 0x80)) & 0xFF
        rp.unsafe_offset(base + 2 * k)[] = UInt8(acc_e)
        rp.unsafe_offset(base + 2 * k + 1)[] = UInt8(acc_o)
    if (n - base) % 2 == 1:
        rp.unsafe_offset(n - 1)[] = UInt8((acc_e + (Int(sp.unsafe_offset(half - 1)[]) ^ 0x80)) & 0xFF)


# Scalar reference helpers. Rust compiles these only for tests; the Mojo port keeps them as the
# reference the SWAR paths are checked against.
def reorder_into(raw: List[UInt8], mut dst: List[UInt8]):
    """Writes the even-indexed bytes of `raw` then the odd-indexed bytes into `dst`."""
    dst.clear()
    var pairs = len(raw) // 2
    for i in range(pairs):
        dst.append(raw[2 * i])
    if len(raw) % 2 == 1:
        dst.append(raw[len(raw) - 1])
    for i in range(pairs):
        dst.append(raw[2 * i + 1])


def interleave(src: List[UInt8], mut raw: List[UInt8]):
    """Reinterleaves the even (lower) and odd (upper) halves of `src` back into `raw` (no predictor)."""
    var n = len(raw)
    var half = (n + 1) // 2
    for i in range(n // 2):
        raw[2 * i] = src[i]
        raw[2 * i + 1] = src[half + i]
    if n % 2 == 1:
        raw[n - 1] = src[half - 1]


def predictor(mut buf: List[UInt8]):
    """OpenEXR forward horizontal byte predictor in place (`d[i] = cur - prev + 128`)."""
    if len(buf) == 0:
        return
    var prev = buf[0]
    for i in range(1, len(buf)):
        var cur = buf[i]
        buf[i] = UInt8((Int(cur) - Int(prev) + 128) & 0xFF)
        prev = cur


def reconstruct(mut buf: List[UInt8]):
    """OpenEXR inverse horizontal byte predictor in place (`cur = prev + d[i] - 128`)."""
    if len(buf) == 0:
        return
    var prev = buf[0]
    for i in range(1, len(buf)):
        var cur = UInt8((Int(prev) + Int(buf[i]) - 128) & 0xFF)
        buf[i] = cur
        prev = cur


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
