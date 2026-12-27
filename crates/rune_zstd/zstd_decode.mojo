# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 8878 frame header parsing and one-shot / multi-frame decompression.
Deviations: `content_size` is `has_content_size` + Int (values >= 2^62 are clamped to 2^62); `FrameHeader`
`dictionary_id` is parsed but non-zero ids are rejected (UnsupportedDictionary) as in Rust; errors are
`Error("<Variant> [payload]")`, see zstd_error."""

from rune_zstd.zstd_block import BlockHeader, FrameState, decode_block
from rune_zstd.zstd_error import DecodeLimits, INT_MAX, MAX_BLOCK_SIZE, NO_LIMIT
from rune_zstd.zstd_huffman import HuffTable
from rune_zstd.zstd_xxhash64 import xxhash64

comptime ZSTD_MAGIC: Int = 0xFD2FB528
comptime SKIPPABLE_MAGIC_MIN: Int = 0x184D2A50
comptime SKIPPABLE_MAGIC_MAX: Int = 0x184D2A5F
comptime CONTENT_SIZE_CLAMP: Int = 1 << 62


def zstd_magic_bytes() -> List[UInt8]:
    return [0x28, 0xB5, 0x2F, 0xFD]


def is_zstd(bytes: List[UInt8]) -> Bool:
    return (
        len(bytes) >= 4
        and bytes[0] == 0x28
        and bytes[1] == 0xB5
        and bytes[2] == 0x2F
        and bytes[3] == 0xFD
    )


@fieldwise_init
struct FrameHeader(Copyable, ImplicitlyCopyable):
    var window_size: Int
    var has_content_size: Bool
    var content_size: Int
    var single_segment: Bool
    var has_checksum: Bool
    var dictionary_id: Int


struct DecodeScratch(Copyable):
    var literals: List[UInt8]
    var huff: HuffTable
    var fast: Bool

    def __init__(out self, fast: Bool = True):
        self.literals = List[UInt8]()
        self.huff = HuffTable()
        self.fast = fast

    def clear(mut self):
        self.literals.clear()
        self.huff.clear()


def header_body_len(fhd: Int) -> Int:
    var fcs_flag = (fhd >> 6) & 3
    var single_segment = ((fhd >> 5) & 1) != 0
    var dict_flag = fhd & 3
    var wd_len = 0 if single_segment else 1
    var dict_len: Int
    if dict_flag == 0:
        dict_len = 0
    elif dict_flag == 1:
        dict_len = 1
    elif dict_flag == 2:
        dict_len = 2
    else:
        dict_len = 4
    var fcs_len: Int
    if fcs_flag == 0:
        fcs_len = 1 if single_segment else 0
    elif fcs_flag == 1:
        fcs_len = 2
    elif fcs_flag == 2:
        fcs_len = 4
    else:
        fcs_len = 8
    return wd_len + dict_len + fcs_len


def _le(src: List[UInt8], p: Int, n: Int) -> Int:
    var v = 0
    for i in range(n):
        v |= Int(src[p + i]) << (8 * i)
    return v


def parse_header_body(fhd: Int, body: List[UInt8]) raises -> FrameHeader:
    if (fhd & 0x08) != 0:
        raise Error("ReservedHeaderBit")
    var fcs_flag = (fhd >> 6) & 3
    var single_segment = ((fhd >> 5) & 1) != 0
    var has_checksum = ((fhd >> 2) & 1) != 0
    var dict_flag = fhd & 3
    var pos = 0
    var blen = len(body)
    var window_size = 0
    if not single_segment:
        if pos >= blen:
            raise Error("UnexpectedEof")
        var wd = Int(body[pos])
        pos += 1
        var exp = wd >> 3
        var mant = wd & 7
        var base = 1 << (10 + exp)
        window_size = base + (base >> 3) * mant

    var dictionary_id = 0
    if dict_flag != 0:
        var dn = 1 if dict_flag == 1 else (2 if dict_flag == 2 else 4)
        if pos + dn > blen:
            raise Error("UnexpectedEof")
        dictionary_id = _le(body, pos, dn)
        pos += dn

    var has_cs = False
    var content_size = 0
    if fcs_flag == 0:
        if single_segment:
            if pos >= blen:
                raise Error("UnexpectedEof")
            has_cs = True
            content_size = Int(body[pos])
    elif fcs_flag == 1:
        if pos + 2 > blen:
            raise Error("UnexpectedEof")
        has_cs = True
        content_size = _le(body, pos, 2) + 256
    elif fcs_flag == 2:
        if pos + 4 > blen:
            raise Error("UnexpectedEof")
        has_cs = True
        content_size = _le(body, pos, 4)
    else:
        if pos + 8 > blen:
            raise Error("UnexpectedEof")
        has_cs = True
        var hi = _le(body, pos + 4, 4)
        var lo = _le(body, pos, 4)
        if hi >= (1 << 30):
            content_size = CONTENT_SIZE_CLAMP
        else:
            content_size = (hi << 32) | lo

    if single_segment:
        window_size = content_size if has_cs else 0
    return FrameHeader(window_size, has_cs, content_size, single_segment, has_checksum, dictionary_id)


def parse_frame_header(input: List[UInt8]) raises -> Tuple[FrameHeader, Int]:
    """Parses the header at input[0] (including the magic); returns (header, header_byte_len)."""
    if len(input) < 4:
        raise Error("UnexpectedEof")
    var magic = _le(input, 0, 4)
    if magic != ZSTD_MAGIC:
        raise Error("InvalidMagic magic=" + String(magic))
    if len(input) < 5:
        raise Error("UnexpectedEof")
    var fhd = Int(input[4])
    if (fhd & 0x08) != 0:
        raise Error("ReservedHeaderBit")
    var body_len = header_body_len(fhd)
    if 5 + body_len > len(input):
        raise Error("UnexpectedEof")
    var body = List[UInt8]()
    for i in range(5, 5 + body_len):
        body.append(input[i])
    var header = parse_header_body(fhd, body)
    return (header, 5 + body_len)


def validate_header(header: FrameHeader, total_emitted: Int, limits: DecodeLimits) raises -> Int:
    if header.dictionary_id != 0:
        raise Error("UnsupportedDictionary")
    if header.has_content_size:
        var needed = total_emitted + header.content_size
        if needed > limits.max_output_bytes:
            raise Error("OutputLimitExceeded needed=" + String(needed))
    if header.window_size > limits.max_window_bytes:
        raise Error(
            "WindowSizeTooLarge window_size="
            + String(header.window_size)
            + " max_window_bytes="
            + String(limits.max_window_bytes)
        )
    return min(MAX_BLOCK_SIZE, header.window_size)


def check_frame_counts(
    mut frames: Int, mut empty_frames: Int, emitted: Int, limits: DecodeLimits
) raises:
    frames += 1
    if limits.max_frames != NO_LIMIT:
        if frames > limits.max_frames:
            raise Error("TooManyFrames")
    if emitted == 0:
        empty_frames += 1
        if limits.max_consecutive_empty_frames != NO_LIMIT:
            if empty_frames > limits.max_consecutive_empty_frames:
                raise Error("TooManyFrames")
    else:
        empty_frames = 0


struct FrameResult(Copyable):
    var pos: Int
    var emitted: Int

    def __init__(out self, pos: Int, emitted: Int):
        self.pos = pos
        self.emitted = emitted


def _decode_frame_slice(
    src: List[UInt8],
    start_pos: Int,
    mut out: List[UInt8],
    limits: DecodeLimits,
    mut scratch: DecodeScratch,
) raises -> FrameResult:
    var pos = start_pos
    if pos >= len(src):
        raise Error("UnexpectedEof")
    var fhd = Int(src[pos])
    pos += 1
    if (fhd & 0x08) != 0:
        raise Error("ReservedHeaderBit")
    var body_len = header_body_len(fhd)
    if pos + body_len > len(src):
        raise Error("UnexpectedEof")
    var body = List[UInt8]()
    for i in range(pos, pos + body_len):
        body.append(src[i])
    pos += body_len
    var header = parse_header_body(fhd, body)
    var max_block_size = validate_header(header, len(out), limits)

    var frame_start = len(out)
    var frame_emitted = 0
    var state = FrameState(scratch.fast)
    swap(state.huff, scratch.huff)
    while True:
        if pos + 3 > len(src):
            raise Error("UnexpectedEof")
        var bh = BlockHeader.parse(src[pos], src[pos + 1], src[pos + 2], max_block_size)
        pos += 3
        var pay_len = bh.payload_len()
        var end = pos + pay_len
        if end > len(src):
            raise Error("UnexpectedEof")
        var payload = List[UInt8]()
        for i in range(pos, end):
            payload.append(src[i])
        pos = end
        var prior_total = len(out)
        var emitted = decode_block(
            bh,
            payload,
            header.window_size,
            max_block_size,
            frame_start,
            prior_total,
            limits.max_output_bytes,
            state,
            scratch.literals,
            out,
        )
        frame_emitted += emitted
        if header.has_content_size:
            if frame_emitted > header.content_size:
                raise Error(
                    "ContentSizeMismatch expected="
                    + String(header.content_size)
                    + " actual="
                    + String(frame_emitted)
                )
        if bh.last:
            break

    if header.has_content_size:
        if frame_emitted != header.content_size:
            raise Error(
                "ContentSizeMismatch expected="
                + String(header.content_size)
                + " actual="
                + String(frame_emitted)
            )
    if header.has_checksum:
        if pos + 4 > len(src):
            raise Error("UnexpectedEof")
        var expected = _le(src, pos, 4)
        pos += 4
        var actual = Int(xxhash64(out, 0, frame_start, len(out)) & 0xFFFFFFFF)
        if actual != expected:
            raise Error("ChecksumMismatch expected=" + String(expected) + " actual=" + String(actual))
    state.huff.clear()
    swap(state.huff, scratch.huff)
    return FrameResult(pos, frame_emitted)


def _decode_stream(
    src: List[UInt8],
    mut out: List[UInt8],
    limits: DecodeLimits,
    mut scratch: DecodeScratch,
    single_frame: Bool,
) raises -> Int:
    if len(out) > limits.max_output_bytes:
        raise Error("OutputLimitExceeded needed=" + String(len(out)))
    if len(src) == 0:
        raise Error("UnexpectedEof")
    var pos = 0
    var frames = 0
    var empty_frames = 0
    while pos < len(src):
        if limits.max_frames != NO_LIMIT:
            if frames >= limits.max_frames:
                raise Error("TooManyFrames")
        if pos + 4 > len(src):
            raise Error("UnexpectedEof")
        var magic = _le(src, pos, 4)
        pos += 4
        if magic >= SKIPPABLE_MAGIC_MIN and magic <= SKIPPABLE_MAGIC_MAX:
            if pos + 4 > len(src):
                raise Error("UnexpectedEof")
            var skip = _le(src, pos, 4)
            var next = pos + 4 + skip
            if next > len(src):
                raise Error("UnexpectedEof")
            pos = next
            check_frame_counts(frames, empty_frames, 0, limits)
            continue
        if magic != ZSTD_MAGIC:
            raise Error("InvalidMagic magic=" + String(magic))
        var r = _decode_frame_slice(src, pos, out, limits, scratch)
        pos = r.pos
        check_frame_counts(frames, empty_frames, r.emitted, limits)
        if single_frame:
            return pos
    if single_frame:
        raise Error("UnexpectedEof")
    return pos


def decompress(src: List[UInt8]) raises -> List[UInt8]:
    return decompress_limit(src, INT_MAX)


def decompress_limit(src: List[UInt8], max_output_bytes: Int) raises -> List[UInt8]:
    return decompress_with_limits(src, DecodeLimits.new(max_output_bytes))


def decompress_with_limits(src: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var out = List[UInt8]()
    var scratch = DecodeScratch()
    _ = decompress_into(src, out, limits, scratch)
    return out^


def decompress_into(
    src: List[UInt8], mut out: List[UInt8], limits: DecodeLimits, mut scratch: DecodeScratch
) raises -> Int:
    """Appends all frames of `src` to `out`; returns the byte count consumed."""
    return _decode_stream(src, out, limits, scratch, False)


def decompress_single_frame(
    src: List[UInt8], mut out: List[UInt8], limits: DecodeLimits, mut scratch: DecodeScratch
) raises -> Int:
    """Skips leading skippable frames, decodes one frame; returns the offset just after it."""
    return _decode_stream(src, out, limits, scratch, True)
