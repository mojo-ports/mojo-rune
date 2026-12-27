# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/riff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RIFF/WebP container parsing. FourCC codes are `Int`s (`fcc("VP8 ")`); payloads are copied out of the
input (`List[UInt8]`), so there are no borrowed slices. `Option<Vec<u8>>` metadata is a flag plus a list."""

from rune_webp.webp_error import ChunkBudget, DecodeLimits, err_memory_limit
from rune_webp.webp_vp8 import parse_header as vp8_parse_header, sub_bytes
from rune_webp.webp_vp8l import parse_header as vp8l_parse_header

comptime KIND_LOSSY: Int = 0
comptime KIND_LOSSLESS: Int = 1
comptime KIND_EXTENDED: Int = 2

comptime BS_VP8: Int = 0
comptime BS_VP8L: Int = 1

comptime PAYLOAD_STILL: Int = 0
comptime PAYLOAD_ANIMATED: Int = 1


@always_inline
def fcc(s: StringLiteral) -> Int:
    var b = s.as_bytes()
    return Int(b[0]) | (Int(b[1]) << 8) | (Int(b[2]) << 16) | (Int(b[3]) << 24)


struct WebpInfo(Copyable):
    var width: Int
    var height: Int
    var kind: Int
    var has_alpha: Bool
    var is_animated: Bool
    var num_frames: Int
    var loop_forever: Bool  # LoopCount::Forever, else Times(loop_times)
    var loop_times: Int
    var background_color: List[UInt8]  # [r, g, b, a]
    var has_icc: Bool
    var icc_profile: List[UInt8]
    var has_exif: Bool
    var exif: List[UInt8]

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.kind = KIND_LOSSY
        self.has_alpha = False
        self.is_animated = False
        self.num_frames = 1
        self.loop_forever = False
        self.loop_times = 1
        self.background_color = List[UInt8](length=4, fill=0)
        self.has_icc = False
        self.icc_profile = List[UInt8]()
        self.has_exif = False
        self.exif = List[UInt8]()


struct Bitstream(Copyable):
    var kind: Int
    var has_alpha_chunk: Bool
    var alpha: List[UInt8]
    var data: List[UInt8]

    def __init__(out self):
        self.kind = BS_VP8
        self.has_alpha_chunk = False
        self.alpha = List[UInt8]()
        self.data = List[UInt8]()


struct ParsedWebp(Copyable):
    var info: WebpInfo
    var payload_kind: Int
    var still: Bitstream
    var body: List[UInt8]  # Animated: bytes after the VP8X chunk
    var after_vp8x_budget: ChunkBudget

    def __init__(out self):
        self.info = WebpInfo()
        self.payload_kind = PAYLOAD_STILL
        self.still = Bitstream()
        self.body = List[UInt8]()
        self.after_vp8x_budget = ChunkBudget(0, 0)


struct Chunk(Copyable):
    var fourcc: Int
    var payload: List[UInt8]

    def __init__(out self, fourcc: Int, var payload: List[UInt8]):
        self.fourcc = fourcc
        self.payload = payload^


struct ChunkIter(Copyable):
    var data: List[UInt8]
    var pos: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0

    def next_chunk(mut self, mut budget: ChunkBudget, mut out: Chunk) raises -> Bool:
        """Returns False at the end of data; otherwise fills `out`."""
        if self.pos >= len(self.data):
            return False
        budget.take()
        var hdr_end = self.pos + 8
        if hdr_end > len(self.data):
            raise Error("UnexpectedEof")
        var fourcc = (
            Int(self.data[self.pos])
            | (Int(self.data[self.pos + 1]) << 8)
            | (Int(self.data[self.pos + 2]) << 16)
            | (Int(self.data[self.pos + 3]) << 24)
        )
        var size = (
            Int(self.data[self.pos + 4])
            | (Int(self.data[self.pos + 5]) << 8)
            | (Int(self.data[self.pos + 6]) << 16)
            | (Int(self.data[self.pos + 7]) << 24)
        )
        var data_end = hdr_end + size
        if data_end > len(self.data):
            raise Error("UnexpectedEof")
        var payload = sub_bytes(self.data, hdr_end, data_end)
        var nxt = data_end
        if (size & 1) == 1:
            if data_end >= len(self.data):
                raise Error("UnexpectedEof")
            if self.data[data_end] != 0:
                raise Error("InvalidChunk")
            nxt = data_end + 1
        self.pos = nxt
        out = Chunk(fourcc, payload^)
        return True


@always_inline
def read_u24_le(b0: UInt8, b1: UInt8, b2: UInt8) -> Int:
    return Int(b0) | (Int(b1) << 8) | (Int(b2) << 16)


def parse_vp8x(payload: List[UInt8], limits: DecodeLimits, mut width: Int, mut height: Int) raises -> Int:
    """Returns flags; fills width/height."""
    if len(payload) < 10:
        raise Error("InvalidHeader")
    var flags = Int(payload[0])
    width = read_u24_le(payload[4], payload[5], payload[6]) + 1
    height = read_u24_le(payload[7], payload[8], payload[9]) + 1
    var pixels = limits.check_dimensions(width, height)
    if pixels > 0xFFFFFFFF:
        raise Error("InvalidDimensions")
    return flags


def copy_metadata(has: Bool, data: List[UInt8], limits: DecodeLimits) raises -> Bool:
    """Rust: try_alloc_vec(len, max_metadata_bytes); returns `has` (the data is copied by the caller)."""
    if not has:
        return False
    var cap = limits.max_metadata_bytes()
    if len(data) > cap:
        raise err_memory_limit(len(data), True, cap)
    return True


def drain_simple_trailing(mut it: ChunkIter, mut budget: ChunkBudget) raises:
    var chunk = Chunk(0, List[UInt8]())
    while it.next_chunk(budget, chunk):
        var f = chunk.fourcc
        if (
            f == fcc("VP8 ")
            or f == fcc("VP8L")
            or f == fcc("VP8X")
            or f == fcc("ALPH")
            or f == fcc("ANIM")
            or f == fcc("ANMF")
        ):
            raise Error("InvalidChunk")


def starts_with_riff(bytes: List[UInt8]) -> Bool:
    if len(bytes) < 4:
        return False
    return bytes[0] == 82 and bytes[1] == 73 and bytes[2] == 70 and bytes[3] == 70


def parse_container(
    bytes: List[UInt8], limits: DecodeLimits, include_metadata: Bool
) raises -> ParsedWebp:
    if len(bytes) < 12:
        if len(bytes) == 0 or starts_with_riff(bytes):
            raise Error("UnexpectedEof")
        raise Error("InvalidSignature")
    if not starts_with_riff(bytes) or not (
        bytes[8] == 87 and bytes[9] == 69 and bytes[10] == 66 and bytes[11] == 80
    ):
        raise Error("InvalidSignature")
    var riff_size = (
        Int(bytes[4]) | (Int(bytes[5]) << 8) | (Int(bytes[6]) << 16) | (Int(bytes[7]) << 24)
    )
    if riff_size < 4:
        raise Error("InvalidChunk")
    var riff_end = riff_size + 8
    if riff_end > len(bytes):
        raise Error("UnexpectedEof")

    var body = sub_bytes(bytes, 12, riff_end)
    var budget = ChunkBudget.new(limits.max_chunks)
    var it = ChunkIter(body.copy())
    var first = Chunk(0, List[UInt8]())
    if not it.next_chunk(budget, first):
        raise Error("MissingData")

    var res = ParsedWebp()
    if first.fourcc == fcc("VP8 "):
        var hdr = vp8_parse_header(first.payload, limits)
        drain_simple_trailing(it, budget)
        res.info.width = hdr.width
        res.info.height = hdr.height
        res.info.kind = KIND_LOSSY
        res.info.has_alpha = False
        res.payload_kind = PAYLOAD_STILL
        res.still.kind = BS_VP8
        res.still.data = first.payload.copy()
        return res^
    elif first.fourcc == fcc("VP8L"):
        var hdr = vp8l_parse_header(first.payload, limits)
        drain_simple_trailing(it, budget)
        res.info.width = hdr.width
        res.info.height = hdr.height
        res.info.kind = KIND_LOSSLESS
        res.info.has_alpha = hdr.has_alpha
        res.payload_kind = PAYLOAD_STILL
        res.still.kind = BS_VP8L
        res.still.data = first.payload.copy()
        return res^
    elif first.fourcc == fcc("VP8X"):
        return parse_extended(first.payload, body, it.pos, limits, budget, include_metadata)
    raise Error("InvalidChunk")


def parse_extended(
    vp8x_payload: List[UInt8],
    body: List[UInt8],
    after_vp8x: Int,
    limits: DecodeLimits,
    after_vp8x_budget: ChunkBudget,
    include_metadata: Bool,
) raises -> ParsedWebp:
    var width = 0
    var height = 0
    var flags = parse_vp8x(vp8x_payload, limits, width, height)
    var has_icc_flag = (flags & (1 << 5)) != 0
    var has_alpha_flag = (flags & (1 << 4)) != 0
    var has_exif_flag = (flags & (1 << 3)) != 0
    var is_animated = (flags & (1 << 1)) != 0

    var tail = sub_bytes(body, after_vp8x, len(body))
    var budget = after_vp8x_budget
    var it = ChunkIter(tail.copy())

    var have_icc = False
    var icc = List[UInt8]()
    var have_exif = False
    var exif = List[UInt8]()
    var have_alpha = False
    var alpha = List[UInt8]()
    var have_still = False
    var still = Bitstream()
    var have_anim = False
    var anim_bg = List[UInt8](length=4, fill=0)
    var anim_forever = False
    var anim_times = 1
    var num_frames = 0

    var chunk = Chunk(0, List[UInt8]())
    while it.next_chunk(budget, chunk):
        var f = chunk.fourcc
        if f == fcc("ICCP"):
            if has_icc_flag and not have_icc and not have_still and num_frames == 0:
                have_icc = True
                icc = chunk.payload.copy()
        elif f == fcc("EXIF"):
            if has_exif_flag and not have_exif:
                have_exif = True
                exif = chunk.payload.copy()
        elif f == fcc("XMP "):
            pass
        elif f == fcc("ANIM"):
            if not is_animated:
                continue
            if len(chunk.payload) != 6 or have_anim:
                raise Error("InvalidAnimation")
            var p = chunk.payload.copy()
            anim_bg = [p[2], p[1], p[0], p[3]]
            var raw_loop = Int(p[4]) | (Int(p[5]) << 8)
            if raw_loop == 0:
                anim_forever = True
            else:
                anim_forever = False
                anim_times = raw_loop
            have_anim = True
        elif f == fcc("ANMF"):
            if not is_animated:
                continue
            if not have_anim:
                raise Error("InvalidAnimation")
            if len(chunk.payload) < 16:
                raise Error("InvalidAnimation")
            _ = validate_anmf_bounds(chunk.payload, width, height, limits)
            num_frames += 1
        elif f == fcc("ALPH"):
            if is_animated or have_still or have_alpha:
                raise Error("InvalidChunk")
            have_alpha = True
            alpha = chunk.payload.copy()
        elif f == fcc("VP8 "):
            if is_animated or have_still:
                raise Error("InvalidChunk")
            var hdr = vp8_parse_header(chunk.payload, limits)
            if hdr.width != width or hdr.height != height:
                raise Error("InvalidDimensions")
            var bs = Bitstream()
            bs.kind = BS_VP8
            bs.has_alpha_chunk = have_alpha
            if have_alpha:
                bs.alpha = alpha.copy()
            have_alpha = False  # alpha_slice.take()
            bs.data = chunk.payload.copy()
            still = bs^
            have_still = True
        elif f == fcc("VP8L"):
            if is_animated or have_still or have_alpha:
                raise Error("InvalidChunk")
            var hdr = vp8l_parse_header(chunk.payload, limits)
            if hdr.width != width or hdr.height != height:
                raise Error("InvalidDimensions")
            var bs = Bitstream()
            bs.kind = BS_VP8L
            bs.data = chunk.payload.copy()
            still = bs^
            have_still = True

    var has_icc_out = False
    var has_exif_out = False
    if include_metadata:
        has_icc_out = copy_metadata(have_icc, icc, limits)
        has_exif_out = copy_metadata(have_exif, exif, limits)

    var res = ParsedWebp()
    res.info.width = width
    res.info.height = height
    res.info.kind = KIND_EXTENDED
    res.info.has_icc = has_icc_out
    if has_icc_out:
        res.info.icc_profile = icc^
    res.info.has_exif = has_exif_out
    if has_exif_out:
        res.info.exif = exif^

    if is_animated:
        if not have_anim:
            raise Error("MissingData")
        if num_frames == 0:
            raise Error("MissingData")
        res.info.has_alpha = has_alpha_flag or Int(anim_bg[3]) < 255
        res.info.is_animated = True
        res.info.num_frames = num_frames
        res.info.loop_forever = anim_forever
        res.info.loop_times = anim_times
        res.info.background_color = anim_bg^
        res.payload_kind = PAYLOAD_ANIMATED
        res.body = tail^
        res.after_vp8x_budget = after_vp8x_budget
        return res^
    if have_alpha:
        raise Error("InvalidChunk")
    if not have_still:
        raise Error("MissingData")
    var stream_alpha: Bool
    if still.kind == BS_VP8:
        stream_alpha = still.has_alpha_chunk
    else:
        stream_alpha = vp8l_parse_header(still.data, limits).has_alpha
    res.info.has_alpha = has_alpha_flag or stream_alpha
    res.info.is_animated = False
    res.info.num_frames = 1
    res.payload_kind = PAYLOAD_STILL
    res.still = still^
    return res^


@fieldwise_init
struct AnmfBounds(Copyable, ImplicitlyCopyable):
    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var duration_ms: Int
    var flags: Int


def validate_anmf_bounds(
    payload: List[UInt8], canvas_w: Int, canvas_h: Int, limits: DecodeLimits
) raises -> AnmfBounds:
    if len(payload) < 16:
        raise Error("InvalidAnimation")
    var x = read_u24_le(payload[0], payload[1], payload[2]) * 2
    var y = read_u24_le(payload[3], payload[4], payload[5]) * 2
    var w = read_u24_le(payload[6], payload[7], payload[8]) + 1
    var h = read_u24_le(payload[9], payload[10], payload[11]) + 1
    var duration_ms = read_u24_le(payload[12], payload[13], payload[14])
    var flags = Int(payload[15])
    _ = limits.check_dimensions(w, h)
    var right = x + w
    var bottom = y + h
    if right > canvas_w or bottom > canvas_h:
        raise Error("InvalidAnimation")
    return AnmfBounds(x, y, w, h, duration_ms, flags)
