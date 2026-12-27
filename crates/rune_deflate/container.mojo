# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/zlib.rs and gzip.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 1950 zlib and RFC 1952 gzip framing around raw DEFLATE.

Deviation: streaming (`ZlibDeflater`, `ZlibInflater`, Read/Write adapters) is not ported.
Errors are raised as `Error("<DeflateError variant>")`.
"""

from rune_deflate.checksum import Adler32, adler32, crc32
from rune_deflate.deflate import compress_raw, RawDeflater
from rune_deflate.tables import INT_MAX
from rune_deflate.inflate import InflateLimits, InflateScratch, inflate_raw_stream_with_limits

comptime FLG_FHCRC: Int = 0x02
comptime FLG_FEXTRA: Int = 0x04
comptime FLG_FNAME: Int = 0x08
comptime FLG_FCOMMENT: Int = 0x10
comptime FLG_RESERVED: Int = 0xE0
comptime DEFAULT_MAX_CONSECUTIVE_EMPTY_MEMBERS: Int = 64
comptime NO_LIMIT: Int = -1


def decompress_zlib_with_scratch(
    src: List[UInt8], mut out: List[UInt8], max_output_bytes: Int, mut scratch: InflateScratch
) raises -> Int:
    if len(src) < 2:
        raise Error("UnexpectedEof")
    var cmf = Int(src[0])
    var flg = Int(src[1])
    var cm = cmf & 0x0F
    var cinfo = cmf >> 4
    if cm != 8 or cinfo > 7 or ((cmf << 8) | flg) % 31 != 0:
        raise Error("InvalidHeader")
    if flg & 0x20 != 0:
        raise Error("UnsupportedPresetDict")
    var out_start = len(out)
    var limits = InflateLimits.new(max_output_bytes)
    limits.max_window_bytes = 1 << (cinfo + 8)
    var end_pos = inflate_raw_stream_with_limits(src, 2, out, limits, scratch)
    var trailer_end = end_pos + 4
    if trailer_end > len(src):
        raise Error("UnexpectedEof")
    var expected = (
        (UInt32(src[end_pos]) << 24)
        | (UInt32(src[end_pos + 1]) << 16)
        | (UInt32(src[end_pos + 2]) << 8)
        | UInt32(src[end_pos + 3])
    )
    if adler32(out, out_start) != expected:
        raise Error("ChecksumMismatch")
    return trailer_end


def decompress_zlib_limit(src: List[UInt8], max_output_bytes: Int) raises -> List[UInt8]:
    var scratch = InflateScratch()
    var out = List[UInt8]()
    var consumed = decompress_zlib_with_scratch(src, out, max_output_bytes, scratch)
    if consumed != len(src):
        raise Error("TrailingData")
    return out^


def decompress_zlib(src: List[UInt8]) raises -> List[UInt8]:
    return decompress_zlib_limit(src, INT_MAX)


def write_zlib_header(level_in: Int, mut out: List[UInt8]):
    var level = min(max(level_in, 0), 9)
    var cmf = 0x78
    var flevel: Int
    if level <= 1:
        flevel = 0
    elif level <= 5:
        flevel = 1
    elif level <= 7:
        flevel = 2
    else:
        flevel = 3
    var flg = flevel << 6
    var rem = ((cmf << 8) | flg) % 31
    if rem != 0:
        flg += 31 - rem
    out.append(UInt8(cmf))
    out.append(UInt8(flg))


def compress_zlib(src: List[UInt8], level: Int) -> List[UInt8]:
    var out = List[UInt8]()
    write_zlib_header(level, out)
    var raw = compress_raw(src, level)
    out.extend(raw^)
    var a = adler32(src)
    out.append(UInt8((a >> 24) & 0xFF))
    out.append(UInt8((a >> 16) & 0xFF))
    out.append(UInt8((a >> 8) & 0xFF))
    out.append(UInt8(a & 0xFF))
    return out^


@fieldwise_init
struct GzipLimits(Copyable, ImplicitlyCopyable):
    """`-1` means `None` for the optional caps; `has_member_inflate_limits` replaces the `Option`."""

    var max_output_bytes: Int
    var max_members: Int
    var max_consecutive_empty_members: Int
    var max_total_empty_members: Int
    var has_member_inflate_limits: Bool
    var member_inflate_limits: InflateLimits

    @staticmethod
    def new(max_output_bytes: Int) -> GzipLimits:
        return GzipLimits(
            max_output_bytes,
            NO_LIMIT,
            DEFAULT_MAX_CONSECUTIVE_EMPTY_MEMBERS,
            NO_LIMIT,
            False,
            InflateLimits.new(max_output_bytes),
        )


def _skip_nul(src: List[UInt8], pos: Int) raises -> Int:
    var i = pos
    while i < len(src):
        if src[i] == 0:
            return i + 1
        i += 1
    raise Error("UnexpectedEof")


def _decompress_member(
    src: List[UInt8],
    start: Int,
    mut out: List[UInt8],
    member_limits: InflateLimits,
    mut scratch: InflateScratch,
) raises -> Int:
    var head_end = start + 10
    if head_end > len(src):
        raise Error("UnexpectedEof")
    if src[start] != 0x1F or src[start + 1] != 0x8B or src[start + 2] != 8 or (Int(src[start + 3]) & FLG_RESERVED) != 0:
        raise Error("InvalidHeader")
    var flg = Int(src[start + 3])
    var pos = head_end

    if flg & FLG_FEXTRA != 0:
        var len_end = pos + 2
        if len_end > len(src):
            raise Error("UnexpectedEof")
        var xlen = Int(src[pos]) | (Int(src[pos + 1]) << 8)
        pos = len_end + xlen
        if pos > len(src):
            raise Error("UnexpectedEof")
    if flg & FLG_FNAME != 0:
        pos = _skip_nul(src, pos)
    if flg & FLG_FCOMMENT != 0:
        pos = _skip_nul(src, pos)
    if flg & FLG_FHCRC != 0:
        var crc_end = pos + 2
        if crc_end > len(src):
            raise Error("UnexpectedEof")
        var expected_hcrc = UInt32(src[pos]) | (UInt32(src[pos + 1]) << 8)
        var actual_hcrc = crc32(src, start, pos) & 0xFFFF
        if actual_hcrc != expected_hcrc:
            raise Error("InvalidHeader")
        pos = crc_end

    var member_out_start = len(out)
    var end_pos = inflate_raw_stream_with_limits(src, pos, out, member_limits, scratch)
    var trailer_end = end_pos + 8
    if trailer_end > len(src):
        raise Error("UnexpectedEof")
    var expected_crc = (
        UInt32(src[end_pos])
        | (UInt32(src[end_pos + 1]) << 8)
        | (UInt32(src[end_pos + 2]) << 16)
        | (UInt32(src[end_pos + 3]) << 24)
    )
    var expected_size = (
        UInt32(src[end_pos + 4])
        | (UInt32(src[end_pos + 5]) << 8)
        | (UInt32(src[end_pos + 6]) << 16)
        | (UInt32(src[end_pos + 7]) << 24)
    )
    if crc32(out, member_out_start) != expected_crc:
        raise Error("ChecksumMismatch")
    if UInt32((len(out) - member_out_start) & 0xFFFFFFFF) != expected_size:
        raise Error("LengthMismatch")
    return trailer_end


def decompress_gzip_stream_with_limits(
    src: List[UInt8],
    start_pos: Int,
    mut out: List[UInt8],
    limits: GzipLimits,
    mut scratch: InflateScratch,
) raises -> Int:
    if start_pos > len(src):
        raise Error("UnexpectedEof")
    var pos = start_pos
    var members = 0
    var empty_members = 0
    var total_empty_members = 0
    while True:
        var before = len(out)
        var member_limits = InflateLimits.new(limits.max_output_bytes)
        if limits.has_member_inflate_limits:
            member_limits = limits.member_inflate_limits
            var sum = before + member_limits.max_output_bytes
            if sum < 0:
                sum = INT_MAX
            member_limits.max_output_bytes = min(sum, limits.max_output_bytes)
        pos = _decompress_member(src, pos, out, member_limits, scratch)
        members += 1
        if limits.max_members != NO_LIMIT and members > limits.max_members:
            raise Error("TooManyBlocks")
        if len(out) == before:
            empty_members += 1
            if (
                limits.max_consecutive_empty_members != NO_LIMIT
                and empty_members > limits.max_consecutive_empty_members
            ):
                raise Error("TooManyBlocks")
            total_empty_members += 1
            if (
                limits.max_total_empty_members != NO_LIMIT
                and total_empty_members > limits.max_total_empty_members
            ):
                raise Error("TooManyBlocks")
        else:
            empty_members = 0
        if pos >= len(src) or not (pos + 1 < len(src) and src[pos] == 0x1F and src[pos + 1] == 0x8B):
            break
    return pos


def decompress_gzip_with_limits(
    src: List[UInt8], mut out: List[UInt8], limits: GzipLimits, mut scratch: InflateScratch
) raises -> Int:
    var consumed = decompress_gzip_stream_with_limits(src, 0, out, limits, scratch)
    if consumed != len(src):
        raise Error("TrailingData")
    return consumed


def decompress_gzip_limit(src: List[UInt8], max_output_bytes: Int) raises -> List[UInt8]:
    var scratch = InflateScratch()
    var out = List[UInt8]()
    _ = decompress_gzip_with_limits(src, out, GzipLimits.new(max_output_bytes), scratch)
    return out^


def decompress_gzip(src: List[UInt8]) raises -> List[UInt8]:
    return decompress_gzip_limit(src, INT_MAX)


def write_gzip_header(level_in: Int, mut out: List[UInt8]):
    var level = min(max(level_in, 0), 9)
    var xfl = 0
    if level >= 9:
        xfl = 2
    elif level <= 1:
        xfl = 4
    var h: List[UInt8] = [0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, UInt8(xfl), 0x03]
    out.extend(h^)


def compress_gzip(src: List[UInt8], level: Int) -> List[UInt8]:
    var out = List[UInt8]()
    write_gzip_header(level, out)
    var raw = compress_raw(src, level)
    out.extend(raw^)
    var c = crc32(src)
    var n = UInt32(len(src) & 0xFFFFFFFF)
    for i in range(4):
        out.append(UInt8((c >> UInt32(8 * i)) & 0xFF))
    for i in range(4):
        out.append(UInt8((n >> UInt32(8 * i)) & 0xFF))
    return out^


struct ZlibDeflater(Copyable):
    """Incremental zlib compressor; output equals `compress_zlib` for any chunking."""

    var level: Int
    var header_written: Bool
    var adler: Adler32
    var deflater: RawDeflater

    def __init__(out self, level_in: Int):
        self.level = min(max(level_in, 0), 9)
        self.header_written = False
        self.adler = Adler32()
        self.deflater = RawDeflater(self.level)

    def write(mut self, input: List[UInt8], start: Int, end: Int, mut out: List[UInt8]):
        if not self.header_written:
            write_zlib_header(self.level, out)
            self.header_written = True
        if end <= start:
            return
        self.adler.update(input, start, end)
        self.deflater.write(input, start, end, out)

    def finish(mut self, mut out: List[UInt8]):
        if not self.header_written:
            write_zlib_header(self.level, out)
            self.header_written = True
        self.deflater.finish(out)
        var a = self.adler.finalize()
        out.append(UInt8((a >> 24) & 0xFF))
        out.append(UInt8((a >> 16) & 0xFF))
        out.append(UInt8((a >> 8) & 0xFF))
        out.append(UInt8(a & 0xFF))
