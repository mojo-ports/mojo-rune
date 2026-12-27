# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/apng.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming APNG (`acTL` / `fcTL` / `fdAT`) decoder.

`ApngDecoder` owns its encoded bytes (covers both Rust's `ApngDecoder<'a>` and
`OwnedApngDecoder<B>`). Failures latch as the error text.
"""

from rune_deflate.inflate import InflateScratch
from rune_codecs.codecs_error import AlphaMode, DecodeLimits, err_critical
from rune_codecs.codecs_png_chunks import (
    ChunkIter,
    ChunkRun,
    ChunkSpan,
    ParseMode,
    be32,
    is_critical,
    parse_exif,
    parse_fctl,
    parse_png,
)
from rune_codecs.codecs_png_decode import decode_frame_into, make_ctx
from rune_codecs.codecs_png_pixel import PaletteLut, PixelCtx
from rune_codecs.codecs_png_types import (
    AnimationControl,
    ApngFrame,
    FrameControl,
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
    PngInfo,
)


struct ApngDecoder(Copyable):
    var bytes: List[UInt8]
    var info: PngInfo
    var actl: AnimationControl
    var limits: DecodeLimits
    var idat_run: ChunkRun
    var iter_pos: Int
    var iter_done: Bool
    var peeked: Optional[ChunkSpan]
    var ctx_straight: PixelCtx
    var ctx_premul: PixelCtx
    var scratch: InflateScratch
    var decoded_frames: Int
    var expected_seq: Int
    var default_is_frame_zero: Bool
    var finished: Bool
    var failed: Optional[String]

    def __init__(out self, var bytes: List[UInt8], limits: DecodeLimits) raises:
        """Opens an APNG stream; `MissingData` if the PNG has no `acTL` chunk."""
        var scratch = InflateScratch()
        var parsed = parse_png(bytes, limits, scratch, ParseMode.Apng)
        var info = parsed.info.copy()
        if not info.actl:
            raise Error("MissingData")
        var actl = info.actl.value()
        var pal_s = PaletteLut.from_info(info, AlphaMode.Straight)
        var pal_p = PaletteLut.from_info(info, AlphaMode.Premultiplied)
        self.ctx_straight = make_ctx(info, pal_s, AlphaMode.Straight)
        self.ctx_premul = make_ctx(info, pal_p, AlphaMode.Premultiplied)
        self.default_is_frame_zero = Bool(info.default_frame_control)
        self.expected_seq = 1 if self.default_is_frame_zero else 0
        self.iter_pos = parsed.iter.pos
        self.iter_done = parsed.iter.done
        self.peeked = parsed.peeked
        self.idat_run = parsed.idat_run
        self.actl = actl
        self.limits = limits
        self.scratch = scratch^
        self.decoded_frames = 0
        self.finished = False
        self.failed = None
        self.info = info^
        self.bytes = bytes^

    def animation_control(self) -> AnimationControl:
        return self.actl

    def has_default_image_only(self) -> Bool:
        return not self.default_is_frame_zero

    def _ctx(self, alpha: AlphaMode) -> PixelCtx:
        if alpha == AlphaMode.Straight:
            return self.ctx_straight.copy()
        return self.ctx_premul.copy()

    def _decode_frame(
        mut self, run: ChunkRun, w: Int, h: Int, alpha: AlphaMode, mut dst: List[UInt8]
    ) raises:
        var ctx = self._ctx(alpha)
        decode_frame_into(
            self.bytes, run, self.info, ctx, w, h, self.limits, alpha, 4, self.scratch, dst
        )

    def read_default_image(mut self, alpha: AlphaMode) raises -> List[UInt8]:
        """Decodes the PNG's default `IDAT` image into packed RGBA8."""
        var run = self.idat_run
        var w = self.info.width
        var h = self.info.height
        var pixels = List[UInt8]()
        self._decode_frame(run, w, h, alpha, pixels)
        return pixels^

    def next_frame(mut self, alpha: AlphaMode) raises -> Optional[ApngFrame]:
        var pixels = List[UInt8]()
        var control = self.next_frame_into(alpha, pixels)
        if not control:
            return None
        return Optional[ApngFrame](ApngFrame(control.value(), pixels^))

    def next_frame_into(
        mut self, alpha: AlphaMode, mut out: List[UInt8]
    ) raises -> Optional[FrameControl]:
        """Decodes the next frame into `out`; `None` once all frames and `IEND` are validated."""
        if self.failed:
            out.clear()
            raise Error(self.failed.value())
        try:
            return self._next_frame_inner(alpha, out)
        except e:
            out.clear()
            self.failed = Optional[String](String(e))
            raise e^

    def _next_frame_inner(
        mut self, alpha: AlphaMode, mut out: List[UInt8]
    ) raises -> Optional[FrameControl]:
        if self.finished:
            return None
        if self.decoded_frames == self.actl.num_frames:
            self._verify_trailing_chunks()
            self.finished = True
            return None
        if self.decoded_frames == 0 and self.default_is_frame_zero:
            if not self.info.default_frame_control:
                raise Error("InvalidAnimation")
            var control0 = self.info.default_frame_control.value()
            var run0 = self.idat_run
            self._decode_frame(run0, control0.width, control0.height, alpha, out)
            self.decoded_frames = 1
            return Optional[FrameControl](control0)

        var control: FrameControl
        while True:
            var chunk_opt = self._take_chunk()
            if not chunk_opt:
                raise Error("InvalidAnimation")
            var chunk = chunk_opt.value()
            if chunk.kind == K_FCTL:
                var fc = parse_fctl(self.bytes, chunk.start, chunk.end, self.info.width, self.info.height)
                if fc.sequence_number != self.expected_seq:
                    raise Error("InvalidAnimation")
                self.expected_seq += 1
                control = fc
                break
            elif chunk.kind == K_FDAT or chunk.kind == K_IEND:
                raise Error("InvalidAnimation")
            else:
                self._handle_post_idat_chunk(chunk)

        var frame_run = ChunkRun.empty(K_FDAT, 4)
        var saw_fdat = False
        while True:
            var chunk_opt = self._take_chunk()
            if not chunk_opt:
                break
            var chunk = chunk_opt.value()
            if chunk.kind == K_FDAT:
                if chunk.end - chunk.start < 4:
                    raise Error("InvalidAnimation")
                var seq = Int(be32(self.bytes, chunk.start))
                if seq != self.expected_seq:
                    raise Error("InvalidAnimation")
                self.expected_seq += 1
                saw_fdat = True
                frame_run.record(chunk, chunk.start + 4, chunk.end)
            elif chunk.kind == K_FCTL:
                if not saw_fdat:
                    raise Error("InvalidAnimation")
                self.peeked = Optional[ChunkSpan](chunk)
                break
            elif chunk.kind == K_IEND:
                if not saw_fdat:
                    raise Error("InvalidAnimation")
                break
            else:
                self._handle_post_idat_chunk(chunk)

        if not saw_fdat:
            raise Error("InvalidAnimation")
        self._decode_frame(frame_run, control.width, control.height, alpha, out)
        self.decoded_frames += 1
        return Optional[FrameControl](control)

    def _take_chunk(mut self) raises -> Optional[ChunkSpan]:
        if self.peeked:
            var c = self.peeked.value()
            self.peeked = None
            return Optional[ChunkSpan](c)
        var iter = ChunkIter(self.iter_pos, self.iter_done)
        var res: Optional[ChunkSpan]
        try:
            res = iter.next_chunk(self.bytes)
        except e:
            self.iter_pos = iter.pos
            self.iter_done = iter.done
            raise e^
        self.iter_pos = iter.pos
        self.iter_done = iter.done
        return res

    def _handle_post_idat_chunk(mut self, chunk: ChunkSpan) raises:
        var k = chunk.kind
        if (
            k == K_IHDR
            or k == K_PLTE
            or k == K_IDAT
            or k == K_TRNS
            or k == K_ICCP
            or k == K_SRGB
            or k == K_CICP
            or k == K_GAMA
            or k == K_CHRM
            or k == K_PHYS
        ):
            raise Error("InvalidChunk")
        if k == K_ACTL:
            raise Error("InvalidAnimation")
        if k == K_EXIF:
            if self.info.exif:
                raise Error("InvalidChunk")
            self.info.exif = Optional[List[UInt8]](
                parse_exif(self.bytes, chunk.start, chunk.end, self.limits.max_bytes)
            )
            return
        if is_critical(k):
            raise err_critical(k)

    def _verify_trailing_chunks(mut self) raises:
        while True:
            var chunk_opt = self._take_chunk()
            if not chunk_opt:
                break
            var chunk = chunk_opt.value()
            if chunk.kind == K_IEND:
                return
            if chunk.kind == K_FCTL or chunk.kind == K_FDAT:
                raise Error("InvalidAnimation")
            self._handle_post_idat_chunk(chunk)
        if self.iter_done:
            return
        raise Error("UnexpectedEof")
