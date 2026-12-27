# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/anim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Animation: ANMF frame decoding and canvas compositing.

Deviations: `Option<Result<T, E>>` iterators become `Optional[T]` plus `raises`; the first-frame scatter is
done as "fill canvas with background, then composite" (same bytes, no in-place row moves); `frame_scratch`
is tracked only by its length (`scratch_len`) because that decides the into/alloc decode path (and therefore
which error is reported first on corrupt input).
"""

from rune_webp.webp_core import (
    ALPHA_PREMULTIPLIED,
    decode_bitstream_rgba8,
    decode_bitstream_rgba8_alloc,
    premultiply_rgba8,
    premultiply_rgba8_into,
)
from rune_webp.webp_error import ChunkBudget, DecodeLimits, err_invalid_buffer_length
from rune_webp.webp_riff import (
    BS_VP8,
    BS_VP8L,
    Bitstream,
    Chunk,
    ChunkIter,
    PAYLOAD_ANIMATED,
    WebpInfo,
    fcc,
    parse_container,
    validate_anmf_bounds,
)
from rune_webp.webp_vp8 import parse_header as vp8_parse_header
from rune_webp.webp_vp8l import parse_header as vp8l_parse_header

comptime BLEND_ALPHA: Int = 0
comptime BLEND_NONE: Int = 1
comptime DISPOSE_NONE: Int = 0
comptime DISPOSE_BACKGROUND: Int = 1

comptime STATE_START: Int = 0
comptime STATE_READY: Int = 1
comptime STATE_PENDING_DISPOSE: Int = 2
comptime STATE_DONE: Int = 3


@fieldwise_init
struct FrameInfo(Copyable, ImplicitlyCopyable):
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var duration_ms: Int
    var blend: Int
    var dispose: Int


struct DecodedFrame(Copyable):
    var info: FrameInfo
    var pixels: List[UInt8]

    def __init__(out self, info: FrameInfo, var pixels: List[UInt8]):
        self.info = info
        self.pixels = pixels^


struct CompositedFrame(Copyable):
    var width: Int
    var height: Int
    var duration_ms: Int
    var pixels: List[UInt8]

    def __init__(out self, width: Int, height: Int, duration_ms: Int, var pixels: List[UInt8]):
        self.width = width
        self.height = height
        self.duration_ms = duration_ms
        self.pixels = pixels^


@always_inline
def is_zero4(c: List[UInt8]) -> Bool:
    return c[0] == 0 and c[1] == 0 and c[2] == 0 and c[3] == 0


def fill_rgba(mut buf: List[UInt8], start: Int, end: Int, color: List[UInt8]):
    var i = start
    while i + 4 <= end:
        buf[i] = color[0]
        buf[i + 1] = color[1]
        buf[i + 2] = color[2]
        buf[i + 3] = color[3]
        i += 4


def blend_over(mut dst: List[UInt8], di: Int, src: List[UInt8], si: Int):
    var sa = Int(src[si + 3])
    if sa == 0:
        return
    if sa == 255:
        for k in range(4):
            dst[di + k] = src[si + k]
        return
    var da = Int(dst[di + 3])
    if da == 0:
        for k in range(4):
            dst[di + k] = src[si + k]
        return
    var sa_255 = sa * 255
    var inv_sa = 255 - sa
    if da == 255:
        var da_eff = 255 * inv_sa
        for k in range(3):
            dst[di + k] = UInt8((Int(src[si + k]) * sa_255 + Int(dst[di + k]) * da_eff + 32512) // 65025)
        dst[di + 3] = 255
        return
    var da_eff = da * inv_sa
    var out_a_255 = sa_255 + da_eff
    var out_a = (out_a_255 + 127) // 255
    var half = out_a_255 // 2
    for k in range(3):
        dst[di + k] = UInt8((Int(src[si + k]) * sa_255 + Int(dst[di + k]) * da_eff + half) // out_a_255)
    dst[di + 3] = UInt8(out_a)


def composite_rect(mut canvas: List[UInt8], canvas_w: Int, info: FrameInfo, src: List[UInt8]):
    var cw = canvas_w
    var fw = info.width
    for row in range(info.height):
        var dst_start = ((info.y + row) * cw + info.x) * 4
        var src_start = row * fw * 4
        if info.blend == BLEND_NONE:
            for i in range(fw * 4):
                canvas[dst_start + i] = src[src_start + i]
        else:
            for px in range(fw):
                blend_over(canvas, dst_start + px * 4, src, src_start + px * 4)


def fill_canvas(len_bytes: Int, color: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](length=len_bytes, fill=0)
    if not is_zero4(color):
        fill_rgba(out, 0, len_bytes, color)
    return out^


def parse_anmf_bitstream(
    sub: List[UInt8], width: Int, height: Int, limits: DecodeLimits, mut budget: ChunkBudget
) raises -> Bitstream:
    var it = ChunkIter(sub.copy())
    var have_alpha = False
    var alpha = List[UInt8]()
    var have_stream = False
    var stream = Bitstream()
    var chunk = Chunk(0, List[UInt8]())
    while it.next_chunk(budget, chunk):
        var f = chunk.fourcc
        if f == fcc("ALPH"):
            if have_alpha or have_stream:
                raise Error("InvalidAnimation")
            have_alpha = True
            alpha = chunk.payload.copy()
        elif f == fcc("VP8 "):
            if have_stream:
                raise Error("InvalidAnimation")
            var hdr = vp8_parse_header(chunk.payload, limits)
            if hdr.width != width or hdr.height != height:
                raise Error("InvalidDimensions")
            var bs = Bitstream()
            bs.kind = BS_VP8
            bs.has_alpha_chunk = have_alpha
            if have_alpha:
                bs.alpha = alpha.copy()
            have_alpha = False
            bs.data = chunk.payload.copy()
            stream = bs^
            have_stream = True
        elif f == fcc("VP8L"):
            if have_stream or have_alpha:
                raise Error("InvalidAnimation")
            var hdr = vp8l_parse_header(chunk.payload, limits)
            if hdr.width != width or hdr.height != height:
                raise Error("InvalidDimensions")
            var bs = Bitstream()
            bs.kind = BS_VP8L
            bs.data = chunk.payload.copy()
            stream = bs^
            have_stream = True
    if have_alpha:
        raise Error("InvalidAnimation")
    if not have_stream:
        raise Error("MissingData")
    return stream^


def decode_anmf_payload(
    sub: List[UInt8], width: Int, height: Int, limits: DecodeLimits, mut budget: ChunkBudget
) raises -> List[UInt8]:
    """Into-variant: the destination is a fresh `width*height*4` buffer."""
    var bs = parse_anmf_bitstream(sub, width, height, limits, budget)
    var dst = List[UInt8](length=width * height * 4, fill=0)
    decode_bitstream_rgba8(bs, width, height, limits, dst)
    return dst^


def decode_anmf_payload_alloc(
    sub: List[UInt8], width: Int, height: Int, limits: DecodeLimits, mut budget: ChunkBudget
) raises -> List[UInt8]:
    var bs = parse_anmf_bitstream(sub, width, height, limits, budget)
    return decode_bitstream_rgba8_alloc(bs, width, height, limits)


def pull_next_anmf_from(
    mut it: ChunkIter,
    canvas_w: Int,
    canvas_h: Int,
    limits: DecodeLimits,
    mut budget: ChunkBudget,
    mut info: FrameInfo,
    mut payload: List[UInt8],
) raises -> Bool:
    var chunk = Chunk(0, List[UInt8]())
    while it.next_chunk(budget, chunk):
        if chunk.fourcc != fcc("ANMF"):
            continue
        var b = validate_anmf_bounds(chunk.payload, canvas_w, canvas_h, limits)
        var blend = BLEND_NONE if (b.flags & 0x02) != 0 else BLEND_ALPHA
        var dispose = DISPOSE_BACKGROUND if (b.flags & 0x01) != 0 else DISPOSE_NONE
        info = FrameInfo(b.x, b.y, b.w, b.h, b.duration_ms, blend, dispose)
        var p = List[UInt8](length=len(chunk.payload) - 16, fill=0)
        for i in range(len(p)):
            p[i] = chunk.payload[16 + i]
        payload = p^
        return True
    return False


def decode_first_frame(
    width: Int,
    height: Int,
    background: List[UInt8],
    alpha_mode: Int,
    body: List[UInt8],
    limits: DecodeLimits,
    budget_in: ChunkBudget,
    use_into: Bool,
) raises -> List[UInt8]:
    """`decode_first_frame_into` (use_into) / `decode_first_frame_alloc`: the canvas with frame 0 applied."""
    var budget = budget_in
    if not use_into:
        _ = limits.check_image_bytes(width, height, 4)
    var it = ChunkIter(body.copy())
    var info = FrameInfo(0, 0, 0, 0, 0, 0, 0)
    var payload = List[UInt8]()
    if not pull_next_anmf_from(it, width, height, limits, budget, info, payload):
        raise Error("MissingData")
    _ = limits.check_image_bytes(info.width, info.height, 4)
    var frame: List[UInt8]
    if use_into:
        frame = decode_anmf_payload(payload, info.width, info.height, limits, budget)
    else:
        frame = decode_anmf_payload_alloc(payload, info.width, info.height, limits, budget)
    var full_canvas = info.x == 0 and info.y == 0 and info.width == width and info.height == height
    var out: List[UInt8]
    if full_canvas and info.blend == BLEND_NONE:
        out = frame^
    else:
        out = fill_canvas(width * height * 4, background)
        composite_rect(out, width, info, frame)
    if alpha_mode == ALPHA_PREMULTIPLIED:
        premultiply_rgba8(out)
    return out^


struct AnimDecoder(Copyable):
    var info: WebpInfo
    var limits: DecodeLimits
    var chunk_budget: ChunkBudget
    var iter: ChunkIter
    var background: List[UInt8]
    var canvas: List[UInt8]
    var scratch_len: Int
    var state: Int
    var rect_x: Int
    var rect_y: Int
    var rect_w: Int
    var rect_h: Int

    def __init__(out self):
        self.info = WebpInfo()
        self.limits = DecodeLimits.default()
        self.chunk_budget = ChunkBudget(0, 0)
        self.iter = ChunkIter(List[UInt8]())
        self.background = List[UInt8](length=4, fill=0)
        self.canvas = List[UInt8]()
        self.scratch_len = 0
        self.state = STATE_START
        self.rect_x = 0
        self.rect_y = 0
        self.rect_w = 0
        self.rect_h = 0

    @staticmethod
    def new(bytes: List[UInt8], limits: DecodeLimits) raises -> AnimDecoder:
        var parsed = parse_container(bytes, limits, True)
        if parsed.payload_kind != PAYLOAD_ANIMATED:
            raise Error("InvalidAnimation")
        var d = AnimDecoder()
        d.background = parsed.info.background_color.copy()
        d.limits = limits
        d.chunk_budget = parsed.after_vp8x_budget
        d.info = parsed.info.copy()
        d.iter = ChunkIter(parsed.body.copy())
        return d^

    def set_background_color(mut self, rgba: List[UInt8]):
        self.background = rgba.copy()

    def pull_next_anmf(mut self, mut info: FrameInfo, mut payload: List[UInt8]) raises -> Bool:
        return pull_next_anmf_from(
            self.iter,
            self.info.width,
            self.info.height,
            self.limits,
            self.chunk_budget,
            info,
            payload,
        )

    def next_frame(mut self) raises -> Optional[DecodedFrame]:
        """`None` at the end; errors are raised (and end the stream)."""
        if self.state == STATE_DONE:
            return None
        var frame_info = FrameInfo(0, 0, 0, 0, 0, 0, 0)
        var payload = List[UInt8]()
        var got: Bool
        try:
            got = self.pull_next_anmf(frame_info, payload)
        except e:
            self.state = STATE_DONE
            raise e^
        if not got:
            self.state = STATE_DONE
            return None
        try:
            _ = self.limits.check_image_bytes(frame_info.width, frame_info.height, 4)
        except e:
            self.state = STATE_DONE
            raise e^
        var pixels: List[UInt8]
        try:
            pixels = decode_anmf_payload_alloc(
                payload, frame_info.width, frame_info.height, self.limits, self.chunk_budget
            )
        except e:
            self.state = STATE_DONE
            raise e^
        return DecodedFrame(frame_info, pixels^)

    def read_frame_into(mut self, mut dst: List[UInt8], alpha_mode: Int) raises -> Int:
        """Returns the frame duration in ms, or -1 when there are no more frames."""
        if self.state == STATE_DONE:
            return -1
        var canvas_len: Int
        try:
            canvas_len = self.limits.check_image_bytes(self.info.width, self.info.height, 4)
        except e:
            self.state = STATE_DONE
            raise e^
        if len(dst) != canvas_len:
            raise err_invalid_buffer_length(canvas_len, len(dst))
        var dur: Int
        try:
            dur = self.composite_next_frame(canvas_len)
        except e:
            self.state = STATE_DONE
            raise e^
        if dur >= 0:
            self.copy_canvas_to(dst, alpha_mode)
        return dur

    def composite_next_frame(mut self, canvas_len: Int) raises -> Int:
        """Returns the duration, or -1 at the end."""
        var frame_info = FrameInfo(0, 0, 0, 0, 0, 0, 0)
        var payload = List[UInt8]()
        if not self.pull_next_anmf(frame_info, payload):
            self.state = STATE_DONE
            return -1

        var frame_len = self.limits.check_image_bytes(frame_info.width, frame_info.height, 4)
        var frame: List[UInt8]
        if self.scratch_len >= frame_len:
            frame = decode_anmf_payload(
                payload, frame_info.width, frame_info.height, self.limits, self.chunk_budget
            )
        else:
            frame = decode_anmf_payload_alloc(
                payload, frame_info.width, frame_info.height, self.limits, self.chunk_budget
            )
            self.scratch_len = frame_len

        var copied_full = False
        if len(self.canvas) == 0:
            var full_overwrite = (
                frame_info.x == 0
                and frame_info.y == 0
                and frame_info.width == self.info.width
                and frame_info.height == self.info.height
                and frame_info.blend == BLEND_NONE
            )
            if full_overwrite:
                self.canvas = frame.copy()
                copied_full = True
            else:
                self.canvas = fill_canvas(canvas_len, self.background)
        elif self.state == STATE_PENDING_DISPOSE:
            for row in range(self.rect_h):
                var start = ((self.rect_y + row) * self.info.width + self.rect_x) * 4
                fill_rgba(self.canvas, start, start + self.rect_w * 4, self.background)

        if not copied_full:
            composite_rect(self.canvas, self.info.width, frame_info, frame)

        if frame_info.dispose == DISPOSE_NONE:
            self.state = STATE_READY
        else:
            self.state = STATE_PENDING_DISPOSE
            self.rect_x = frame_info.x
            self.rect_y = frame_info.y
            self.rect_w = frame_info.width
            self.rect_h = frame_info.height
        return frame_info.duration_ms

    def copy_canvas_to(self, mut dst: List[UInt8], alpha_mode: Int):
        if alpha_mode == ALPHA_PREMULTIPLIED:
            premultiply_rgba8_into(self.canvas, dst)
        else:
            for i in range(len(self.canvas)):
                dst[i] = self.canvas[i]

    def next_composited(mut self, alpha_mode: Int) raises -> Optional[CompositedFrame]:
        if self.state == STATE_DONE:
            return None
        var canvas_len: Int
        try:
            canvas_len = self.limits.check_image_bytes(self.info.width, self.info.height, 4)
        except e:
            self.state = STATE_DONE
            raise e^
        var dur: Int
        try:
            dur = self.composite_next_frame(canvas_len)
        except e:
            self.state = STATE_DONE
            raise e^
        if dur < 0:
            return None
        var pixels = self.canvas.copy()
        if alpha_mode == ALPHA_PREMULTIPLIED:
            premultiply_rgba8_into(self.canvas, pixels)
        return CompositedFrame(self.info.width, self.info.height, dur, pixels^)
