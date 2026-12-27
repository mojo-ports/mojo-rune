# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/chunks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PNG chunk framing, CRC-32 validation, ordering checks, and metadata parsers."""

from rune_codecs.codecs_crc32 import crc32
from rune_deflate.inflate import InflateScratch
from rune_deflate.inflate_stream import ZlibInflater
from rune_deflate.container import decompress_zlib_with_scratch
from rune_codecs.codecs_error import (
    DecodeLimits,
    MAX_PNG_U31,
    err_critical,
    err_crc,
    err_memory,
    map_deflate_err,
)
from rune_codecs.codecs_png_types import (
    AnimationControl,
    BitDepth,
    BlendOp,
    Chromaticities,
    Cicp,
    ColorType,
    DisposeOp,
    FrameControl,
    IccProfile,
    InterlaceMethod,
    K_ACTL,
    K_CHRM,
    K_CICP,
    K_EXIF,
    K_FCTL,
    K_FDAT,
    K_GAMA,
    K_ICCP,
    K_IDAT,
    K_IEND,
    K_IHDR,
    K_PHYS,
    K_PLTE,
    K_SRGB,
    K_TRNS,
    PixelDimensions,
    PngHeader,
    PngInfo,
    SrgbIntent,
    Transparency,
    Unit,
)


@fieldwise_init
struct ChunkSpan(Copyable, ImplicitlyCopyable):
    var kind: UInt32
    var start: Int
    var end: Int


def be32(data: List[UInt8], off: Int) -> UInt32:
    return (
        (UInt32(data[off]) << 24)
        | (UInt32(data[off + 1]) << 16)
        | (UInt32(data[off + 2]) << 8)
        | UInt32(data[off + 3])
    )


def be16(data: List[UInt8], off: Int) -> Int:
    return (Int(data[off]) << 8) | Int(data[off + 1])


def is_ascii_alphabetic(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def is_critical(kind: UInt32) -> Bool:
    return ((kind >> 24) & 0x20) == 0


struct ChunkIter(Copyable, ImplicitlyCopyable):
    """CRC-32-verifying iterator over PNG chunks; the input bytes are passed to each call."""

    var pos: Int
    var done: Bool

    def __init__(out self, pos: Int, done: Bool):
        self.pos = pos
        self.done = done

    @staticmethod
    def new(bytes: List[UInt8]) raises -> ChunkIter:
        """Verifies the 8-byte PNG signature and positions the iterator at `IHDR`."""
        if len(bytes) < 8:
            raise Error("UnexpectedEof")
        if be32(bytes, 0) != 0x89504E47 or be32(bytes, 4) != 0x0D0A1A0A:
            raise Error("InvalidSignature")
        return ChunkIter(8, False)

    def peek_kind(self, bytes: List[UInt8]) -> Int:
        """The next chunk's type as `u32`, or `-1` when fewer than 8 bytes remain."""
        if self.done:
            return -1
        if self.pos + 8 > len(bytes):
            return -1
        return Int(be32(bytes, self.pos + 4))

    def next_chunk(mut self, bytes: List[UInt8]) raises -> Optional[ChunkSpan]:
        return self.next_chunk_with_crc(bytes, True)

    def next_chunk_with_crc(
        mut self, bytes: List[UInt8], verify_crc: Bool
    ) raises -> Optional[ChunkSpan]:
        if self.done:
            return None
        var header_end = self.pos + 8
        if header_end > len(bytes):
            raise Error("UnexpectedEof")
        var length = Int(be32(bytes, self.pos))
        if length > MAX_PNG_U31:
            raise Error("InvalidChunk")
        var kind = be32(bytes, self.pos + 4)
        for i in range(4):
            if not is_ascii_alphabetic(bytes[self.pos + 4 + i]):
                raise Error("InvalidChunk")
        var data_end = header_end + length
        var crc_end = data_end + 4
        if crc_end > len(bytes):
            raise Error("UnexpectedEof")
        if verify_crc:
            var expected = be32(bytes, data_end)
            var actual = crc32(bytes, self.pos + 4, data_end)
            if actual != expected:
                raise err_crc(kind, expected, actual)
        self.pos = crc_end
        if kind == K_IEND:
            if length != 0:
                raise Error("InvalidChunk")
            if self.pos != len(bytes):
                raise Error("TrailingData")
            self.done = True
        return Optional[ChunkSpan](ChunkSpan(kind, header_end, data_end))


@fieldwise_init
struct ChunkRun(Copyable, ImplicitlyCopyable):
    """Byte range of a run of matching `IDAT` or `fdAT` chunks inside the source buffer."""

    var kind: UInt32
    var payload_skip: Int
    var start: Int
    var end: Int
    var non_empty_count: Int
    var total_bytes: Int
    var first_start: Int
    var first_end: Int

    @staticmethod
    def empty(kind: UInt32, payload_skip: Int) -> ChunkRun:
        return ChunkRun(kind, payload_skip, 0, 0, 0, 0, 0, 0)

    def record(mut self, chunk: ChunkSpan, payload_start: Int, payload_end: Int):
        var chunk_start = chunk.start - 8
        var chunk_end = chunk.end + 4
        if self.end == 0:
            self.start = chunk_start
        self.end = chunk_end
        if payload_start < payload_end:
            if self.non_empty_count == 0:
                self.first_start = payload_start
                self.first_end = payload_end
            self.non_empty_count += 1
            self.total_bytes += payload_end - payload_start

    def is_empty(self) -> Bool:
        return self.non_empty_count == 0


@fieldwise_init
struct PayloadRange(Copyable, ImplicitlyCopyable):
    var found: Bool
    var start: Int
    var end: Int


struct ChunkCursor(Copyable, ImplicitlyCopyable):
    var kind: UInt32
    var payload_skip: Int
    var pos: Int
    var end: Int
    var verify_crc: Bool

    def __init__(out self, run: ChunkRun, verify_crc: Bool):
        self.kind = run.kind
        self.payload_skip = run.payload_skip
        self.pos = run.start
        self.end = run.end
        self.verify_crc = verify_crc

    def next_payload_range(mut self, bytes: List[UInt8]) raises -> PayloadRange:
        """The next non-empty matching chunk payload range, or `found == False`."""
        while self.pos < self.end:
            var iter = ChunkIter(self.pos, False)
            var is_match = iter.peek_kind(bytes) == Int(self.kind)
            var chunk_opt = iter.next_chunk_with_crc(bytes, self.verify_crc and is_match)
            if not chunk_opt:
                return PayloadRange(False, 0, 0)
            var chunk = chunk_opt.value()
            self.pos = iter.pos
            if chunk.kind == self.kind:
                var p_start = chunk.start + self.payload_skip
                if p_start > chunk.end:
                    raise Error("InvalidAnimation")
                if p_start < chunk.end:
                    return PayloadRange(True, p_start, chunk.end)
        return PayloadRange(False, 0, 0)

    def drain_and_has_more(mut self, bytes: List[UInt8]) raises -> Bool:
        return self.next_payload_range(bytes).found


def parse_ihdr(bytes: List[UInt8], start: Int, end: Int) raises -> PngHeader:
    """Parses and validates a 13-byte `IHDR` payload."""
    if end - start != 13:
        raise Error("InvalidHeader")
    var width = Int(be32(bytes, start))
    var height = Int(be32(bytes, start + 4))
    if width == 0 or height == 0 or width > MAX_PNG_U31 or height > MAX_PNG_U31:
        raise Error("InvalidDimensions")
    var bd = BitDepth.from_byte(bytes[start + 8])
    if not bd:
        raise Error("InvalidHeader")
    var ct = ColorType.from_byte(bytes[start + 9])
    if not ct:
        raise Error("InvalidHeader")
    if not ct.value().valid_bit_depth(bd.value()):
        raise Error("InvalidHeader")
    if bytes[start + 10] != 0 or bytes[start + 11] != 0:
        raise Error("UnsupportedFormat")
    var interlace = InterlaceMethod.None_
    if bytes[start + 12] == 1:
        interlace = InterlaceMethod.Adam7
    elif bytes[start + 12] != 0:
        raise Error("UnsupportedFormat")
    return PngHeader(width, height, bd.value(), ct.value(), interlace)


def parse_fctl(
    bytes: List[UInt8], start: Int, end: Int, canvas_w: Int, canvas_h: Int
) raises -> FrameControl:
    """Parses an APNG `fcTL` chunk payload (26 bytes) against the canvas dimensions."""
    if end - start != 26:
        raise Error("InvalidAnimation")
    var sequence_number = Int(be32(bytes, start))
    var width = Int(be32(bytes, start + 4))
    var height = Int(be32(bytes, start + 8))
    var x_offset = Int(be32(bytes, start + 12))
    var y_offset = Int(be32(bytes, start + 16))
    if (
        width == 0
        or height == 0
        or x_offset + width > canvas_w
        or y_offset + height > canvas_h
    ):
        raise Error("InvalidAnimation")
    var delay_num = be16(bytes, start + 20)
    var delay_den = be16(bytes, start + 22)
    var dispose_op = DisposeOp.None_
    var d = bytes[start + 24]
    if d == 1:
        dispose_op = DisposeOp.Background
    elif d == 2:
        dispose_op = DisposeOp.Previous
    elif d != 0:
        raise Error("InvalidAnimation")
    var blend_op = BlendOp.Source
    var b = bytes[start + 25]
    if b == 1:
        blend_op = BlendOp.Over
    elif b != 0:
        raise Error("InvalidAnimation")
    return FrameControl(
        sequence_number, width, height, x_offset, y_offset, delay_num, delay_den, dispose_op, blend_op
    )


def parse_plte(
    bytes: List[UInt8], start: Int, end: Int, color_type: ColorType, bit_depth: BitDepth, max_bytes: Int
) raises -> List[UInt8]:
    var n = end - start
    if (
        color_type == ColorType.Grayscale
        or color_type == ColorType.GrayscaleAlpha
        or n == 0
        or n % 3 != 0
        or n > 256 * 3
    ):
        raise Error("InvalidPalette")
    var count = n // 3
    if color_type == ColorType.Indexed and count > (1 << bit_depth.bits()):
        raise Error("InvalidPalette")
    if n > max_bytes:
        raise err_memory(n, max_bytes)
    var palette = List[UInt8](capacity=n)
    for i in range(start, end):
        palette.append(bytes[i])
    return palette^


def parse_trns(
    bytes: List[UInt8],
    start: Int,
    end: Int,
    color_type: ColorType,
    palette_len: Int,
    max_bytes: Int,
) raises -> Transparency:
    """`palette_len < 0` stands for no palette."""
    var n = end - start
    if color_type == ColorType.Grayscale and n == 2:
        return Transparency.Gray(be16(bytes, start))
    if color_type == ColorType.Rgb and n == 6:
        return Transparency.Rgb(be16(bytes, start), be16(bytes, start + 2), be16(bytes, start + 4))
    if color_type == ColorType.Indexed:
        if palette_len < 0:
            raise Error("InvalidTransparency")
        if n > palette_len or n > 256:
            raise Error("InvalidTransparency")
        if n > max_bytes:
            raise err_memory(n, max_bytes)
        var alphas = List[UInt8](capacity=n)
        for i in range(start, end):
            alphas.append(bytes[i])
        return Transparency.Indexed(alphas^)
    raise Error("InvalidTransparency")


def parse_iccp(
    bytes: List[UInt8], start: Int, end: Int, max_bytes: Int, mut scratch: InflateScratch
) raises -> IccProfile:
    var nul = -1
    for i in range(start, end):
        if bytes[i] == 0:
            nul = i - start
            break
    if nul < 0:
        raise Error("InvalidMetadata")
    if nul == 0 or nul > 79:
        raise Error("InvalidMetadata")
    if start + nul + 1 >= end:
        raise Error("InvalidMetadata")
    if bytes[start + nul + 1] != 0:
        raise Error("UnsupportedFormat")
    var cstart = start + nul + 2
    var clen = end - cstart
    if clen == 0:
        raise Error("InvalidMetadata")
    var init_cap = min(max(clen * 2, 256), 64 * 1024)
    init_cap = min(init_cap, max_bytes)
    if init_cap > max_bytes:
        raise err_memory(init_cap, max_bytes)
    var compressed = List[UInt8](capacity=clen)
    for i in range(cstart, end):
        compressed.append(bytes[i])
    var profile = List[UInt8](capacity=init_cap)
    var consumed: Int
    try:
        consumed = decompress_zlib_with_scratch(compressed, profile, max_bytes, scratch)
    except e:
        raise map_deflate_err(e, max_bytes)
    if consumed != clen:
        raise Error("TrailingData")
    var name_bytes = 0
    for i in range(start, start + nul):
        name_bytes += 2 if bytes[i] >= 128 else 1
    if name_bytes > max_bytes:
        raise err_memory(name_bytes, max_bytes)
    var name = List[UInt8](capacity=nul)
    for i in range(start, start + nul):
        name.append(bytes[i])
    return IccProfile(name^, profile^)


def parse_srgb(bytes: List[UInt8], start: Int, end: Int) raises -> SrgbIntent:
    if end - start == 1:
        var v = bytes[start]
        if v == 0:
            return SrgbIntent.Perceptual
        if v == 1:
            return SrgbIntent.RelativeColorimetric
        if v == 2:
            return SrgbIntent.Saturation
        if v == 3:
            return SrgbIntent.AbsoluteColorimetric
    raise Error("InvalidMetadata")


def parse_cicp(bytes: List[UInt8], start: Int, end: Int) raises -> Cicp:
    if end - start != 4 or bytes[start + 3] > 1:
        raise Error("InvalidMetadata")
    return Cicp(
        Int(bytes[start]), Int(bytes[start + 1]), Int(bytes[start + 2]), bytes[start + 3] == 1
    )


def parse_chrm(bytes: List[UInt8], start: Int, end: Int) raises -> Chromaticities:
    if end - start != 32:
        raise Error("InvalidMetadata")
    return Chromaticities(
        Int(be32(bytes, start)),
        Int(be32(bytes, start + 4)),
        Int(be32(bytes, start + 8)),
        Int(be32(bytes, start + 12)),
        Int(be32(bytes, start + 16)),
        Int(be32(bytes, start + 20)),
        Int(be32(bytes, start + 24)),
        Int(be32(bytes, start + 28)),
    )


def parse_phys(bytes: List[UInt8], start: Int, end: Int) raises -> PixelDimensions:
    if end - start != 9:
        raise Error("InvalidMetadata")
    var unit = Unit.Unspecified
    if bytes[start + 8] == 1:
        unit = Unit.Meter
    elif bytes[start + 8] != 0:
        raise Error("InvalidMetadata")
    return PixelDimensions(Int(be32(bytes, start)), Int(be32(bytes, start + 4)), unit)


def parse_exif(bytes: List[UInt8], start: Int, end: Int, max_bytes: Int) raises -> List[UInt8]:
    var n = end - start
    if n > max_bytes:
        raise err_memory(n, max_bytes)
    var out = List[UInt8](capacity=n)
    for i in range(start, end):
        out.append(bytes[i])
    return out^


enum ParseMode(Copyable, ImplicitlyCopyable, Equatable):
    case Full
    case Stream
    case Apng


struct ParsedPng(Copyable):
    var info: PngInfo
    var idat_run: ChunkRun
    var iter: ChunkIter
    var peeked: Optional[ChunkSpan]

    def __init__(
        out self, var info: PngInfo, idat_run: ChunkRun, iter: ChunkIter, peeked: Optional[ChunkSpan]
    ):
        self.info = info^
        self.idat_run = idat_run
        self.iter = iter
        self.peeked = peeked


def parse_png(
    bytes: List[UInt8], limits: DecodeLimits, mut scratch: InflateScratch, mode: ParseMode
) raises -> ParsedPng:
    """Parses `IHDR` (enforcing `limits.check_dimensions`), metadata chunks, and the `IDAT` run."""
    var iter = ChunkIter.new(bytes)
    var first_opt = iter.next_chunk(bytes)
    if not first_opt:
        raise Error("MissingData")
    var first = first_opt.value()
    if first.kind != K_IHDR:
        raise Error("InvalidHeader")
    var header = parse_ihdr(bytes, first.start, first.end)
    _ = limits.check_dimensions(header.width, header.height)

    var info = PngInfo(header)
    var idat_run = ChunkRun.empty(K_IDAT, 0)
    var idat_state = 0  # 0 Before, 1 In, 2 After
    var saw_iend = False
    var peeked = Optional[ChunkSpan](None)

    while True:
        var next_is_idat = iter.peek_kind(bytes) == Int(K_IDAT)
        if mode == ParseMode.Apng and next_is_idat and not info.actl:
            raise Error("MissingData")
        var verify_crc = not (mode == ParseMode.Stream and next_is_idat)
        var chunk_opt = iter.next_chunk_with_crc(bytes, verify_crc)
        if not chunk_opt:
            break
        var chunk = chunk_opt.value()
        if chunk.kind == K_IDAT:
            if idat_state == 2:
                raise Error("InvalidChunk")
            if idat_state == 0:
                if info.color_type == ColorType.Indexed and not info.palette:
                    raise Error("MissingData")
                idat_state = 1
            idat_run.record(chunk, chunk.start, chunk.end)
            continue
        if idat_state == 1:
            idat_state = 2
            if mode == ParseMode.Apng:
                if chunk.kind != K_IEND:
                    peeked = Optional[ChunkSpan](chunk)
                break
        var before_idat = idat_state == 0
        var before_plte = before_idat and not info.palette
        var kind = chunk.kind
        if kind == K_IEND:
            saw_iend = True
            break
        elif kind == K_IHDR:
            raise Error("InvalidChunk")
        elif kind == K_PLTE and before_idat and not info.palette and not info.trns:
            info.palette = Optional[List[UInt8]](
                parse_plte(bytes, chunk.start, chunk.end, info.color_type, info.bit_depth, limits.max_bytes)
            )
        elif kind == K_TRNS and before_idat and not info.trns:
            var plen = -1
            if info.palette:
                plen = len(info.palette.value()) // 3
            info.trns = Optional[Transparency](
                parse_trns(bytes, chunk.start, chunk.end, info.color_type, plen, limits.max_bytes)
            )
        elif kind == K_ICCP and before_plte and not info.iccp:
            info.iccp = Optional[IccProfile](
                parse_iccp(bytes, chunk.start, chunk.end, limits.max_bytes, scratch)
            )
        elif kind == K_SRGB and before_plte and not info.srgb:
            info.srgb = Optional[SrgbIntent](parse_srgb(bytes, chunk.start, chunk.end))
        elif kind == K_CICP and before_plte and not info.cicp:
            info.cicp = Optional[Cicp](parse_cicp(bytes, chunk.start, chunk.end))
        elif kind == K_GAMA and before_plte and not info.gamma:
            if chunk.end - chunk.start != 4:
                raise Error("InvalidMetadata")
            info.gamma = Optional[Int](Int(be32(bytes, chunk.start)))
        elif kind == K_CHRM and before_plte and not info.chrm:
            info.chrm = Optional[Chromaticities](parse_chrm(bytes, chunk.start, chunk.end))
        elif kind == K_PHYS and before_idat and not info.phys:
            info.phys = Optional[PixelDimensions](parse_phys(bytes, chunk.start, chunk.end))
        elif kind == K_EXIF and not info.exif:
            info.exif = Optional[List[UInt8]](
                parse_exif(bytes, chunk.start, chunk.end, limits.max_bytes)
            )
        elif (
            kind == K_PLTE
            or kind == K_TRNS
            or kind == K_ICCP
            or kind == K_SRGB
            or kind == K_CICP
            or kind == K_GAMA
            or kind == K_CHRM
            or kind == K_PHYS
            or kind == K_EXIF
        ):
            raise Error("InvalidChunk")
        elif kind == K_ACTL:
            if (not before_idat) or info.actl or chunk.end - chunk.start != 8:
                raise Error("InvalidAnimation")
            var num_frames = Int(be32(bytes, chunk.start))
            var num_plays = Int(be32(bytes, chunk.start + 4))
            if num_frames == 0:
                raise Error("InvalidAnimation")
            info.actl = Optional[AnimationControl](AnimationControl(num_frames, num_plays))
        elif kind == K_FCTL:
            if before_idat:
                if info.default_frame_control:
                    raise Error("InvalidAnimation")
                var fc = parse_fctl(bytes, chunk.start, chunk.end, info.width, info.height)
                if (
                    fc.width != info.width
                    or fc.height != info.height
                    or fc.x_offset != 0
                    or fc.y_offset != 0
                    or fc.sequence_number != 0
                ):
                    raise Error("InvalidAnimation")
                info.default_frame_control = Optional[FrameControl](fc)
        elif kind == K_FDAT and before_idat:
            raise Error("InvalidAnimation")
        else:
            if is_critical(kind):
                raise err_critical(kind)

    if idat_state == 0:
        raise Error("MissingData")
    if mode != ParseMode.Apng and not saw_iend:
        raise Error("UnexpectedEof")
    return ParsedPng(info^, idat_run, iter, peeked)


def slice_bytes(bytes: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](unsafe_uninit_length=end - start)
    var sp = bytes.unsafe_ptr()
    var dp = out.unsafe_ptr().unsafe_mut_cast[True]().unsafe_origin_cast[MutAnyOrigin]()
    var n = end - start
    var i = 0
    while i + 32 <= n:
        dp.unsafe_store(i, sp.unsafe_load[width=32](start + i))
        i += 32
    while i < n:
        dp.unsafe_store(i, sp.unsafe_load(start + i))
        i += 1
    return out^


def inflate_run(
    bytes: List[UInt8],
    run: ChunkRun,
    expected_len: Int,
    limits: DecodeLimits,
    mut scratch: InflateScratch,
) raises -> List[UInt8]:
    """Inflates the zlib datastream across a `ChunkRun` with strict output-size checking."""
    var inflated = List[UInt8]()
    inflate_run_into(bytes, run, expected_len, limits, scratch, inflated)
    return inflated^


def inflate_run_into(
    bytes: List[UInt8],
    run: ChunkRun,
    expected_len: Int,
    limits: DecodeLimits,
    mut scratch: InflateScratch,
    mut inflated: List[UInt8],
) raises:
    """Like `inflate_run`, but fills the caller's buffer (cleared first, capacity kept)."""
    inflated.clear()
    if run.is_empty():
        raise Error("UnexpectedEof")
    var cap_limit = min(expected_len, limits.max_bytes)
    var init_cap = min(max(run.total_bytes * 4, 4096), cap_limit)
    if init_cap > cap_limit:
        raise err_memory(init_cap, cap_limit)
    if run.non_empty_count == 1:
        var compressed = slice_bytes(bytes, run.first_start, run.first_end)
        inflated.reserve(init_cap)
        var consumed: Int
        try:
            consumed = decompress_zlib_with_scratch(compressed, inflated, expected_len, scratch)
        except e:
            raise map_deflate_err(e, cap_limit)
        if consumed != len(compressed):
            raise Error("TrailingData")
        if len(inflated) != expected_len:
            raise Error("UnexpectedEof")
        return

    inflated.resize(unsafe_uninit_length=expected_len)
    var written = 0
    var inflater = ZlibInflater(expected_len)
    var cursor = ChunkCursor(run, False)
    while True:
        var r = cursor.next_payload_range(bytes)
        if not r.found:
            break
        if inflater.is_done():
            raise Error("TrailingData")
        var consumed = _pump(inflater, bytes, r.start, r.end, inflated, written, cap_limit)
        if inflater.is_done() and r.start + consumed < r.end:
            raise Error("TrailingData")
    if not inflater.is_done():
        _ = _pump(inflater, bytes, 0, 0, inflated, written, cap_limit)
    if not inflater.is_done():
        raise Error("UnexpectedEof")
    if inflater.buffered_input() > 0:
        raise Error("TrailingData")
    if written != expected_len:
        raise Error("UnexpectedEof")


def _pump(
    mut inflater: ZlibInflater,
    bytes: List[UInt8],
    start: Int,
    end: Int,
    mut out: List[UInt8],
    mut written: Int,
    cap_limit: Int,
) raises -> Int:
    """Feeds `bytes[start:end]` to the inflater until done or no progress; returns bytes consumed."""
    var pos = start
    while True:
        try:
            var p = inflater.decompress(bytes, pos, end, out, written, len(out))
            written += p.written
            pos += p.consumed
            if p.done or (p.consumed == 0 and p.written == 0):
                return pos - start
        except e:
            raise map_deflate_err(e, cap_limit)
