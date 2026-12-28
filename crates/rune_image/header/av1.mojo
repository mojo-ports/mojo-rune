# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header/av1.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AV1 sequence and frame header checks for AVIF image items (`check_bitstream`).

Deviation: `check_dimensions`, `invalid` and `read_u8` live here, not in `header/bmff.mojo`, because
Rust `av1.rs` imports them from `bmff.rs` while `bmff.rs` imports `check_bitstream` from here; Mojo
has no cyclic module imports, so the shared helpers sit on the av1 side of the cycle.
Errors are raised as `Error("ImageError(\"AVIF: ...\")")`, matching `header/common.mojo`.
"""

from rune_image.lib import ImageError
from rune_image.limits import ImageLimits, fits


comptime ADAPTIVE_OFF: Int = 0
comptime ADAPTIVE_ON: Int = 1
comptime ADAPTIVE_ADAPTIVE: Int = 2


def avif_invalid(msg: String) -> Error:
    """Rust `invalid(msg)`: `ImageError("AVIF: {msg}")`."""
    return Error("ImageError(\"AVIF: " + msg + "\")")


def avif_too_large_error() -> Error:
    """Rust `avif_too_large()` as a raised error."""
    return Error("ImageError(\"AVIF is too large\")")


def avif_check_dimensions(w: Int, h: Int, bpp: Int, limits: ImageLimits) raises:
    """Rust `check_dimensions` (bmff.rs): `limits.fits(w, h, bpp)` or the AVIF over-budget error."""
    if not fits(limits, w, h, bpp):
        raise avif_too_large_error()


@fieldwise_init
struct OpPoint(Copyable, Movable):
    var idc: Int
    var decoder_model: Bool


@fieldwise_init
struct SeqHdr(Copyable, Movable):
    var reduced: Bool
    var decoder_model_info_present: Bool
    var equal_picture_interval: Bool
    var buffer_removal_delay_length: Int
    var frame_presentation_delay_length: Int
    var operating_points: List[OpPoint]
    var width_bits: Int
    var height_bits: Int
    var max_width: Int
    var max_height: Int
    var frame_id_numbers_present: Bool
    var delta_frame_id_bits: Int
    var frame_id_bits: Int
    var order_hint: Bool
    var order_hint_bits: Int
    var screen_content_tools: Int
    var force_integer_mv: Int
    var high_bit_depth: Bool
    var monochrome: Bool


struct Bits(Copyable, Movable):
    """MSB-first bit reader over a copied payload (Rust `Bits`)."""

    var b: List[UInt8]
    var bit_pos: Int

    def __init__(out self, var b: List[UInt8]):
        self.b = b^
        self.bit_pos = 0

    def read_bit(mut self) raises -> Bool:
        var idx = self.bit_pos // 8
        if idx >= len(self.b):
            raise avif_invalid("truncated AV1 header")
        var byte = Int(self.b[idx])
        var bit = ((byte >> (7 - (self.bit_pos % 8))) & 1) != 0
        self.bit_pos += 1
        return bit

    def read_u32(mut self, n: Int) raises -> Int:
        var v = 0
        for _ in range(n):
            v = (v << 1) | (1 if self.read_bit() else 0)
        return v

    def skip(mut self, n: Int) raises:
        var next_pos = self.bit_pos + n
        if next_pos > len(self.b) * 8:
            raise avif_invalid("truncated AV1 header")
        self.bit_pos = next_pos

    def read_uvlc(mut self) raises -> Int:
        var zeros = 0
        while not self.read_bit():
            zeros += 1
            if zeros >= 32:
                raise avif_invalid("invalid AV1 uvlc")
        var val = self.read_u32(zeros)
        return val + ((1 << zeros) - 1)


def avif_check_bitstream(data: List[UInt8], is_alpha: Bool, has_alpha: Bool, limits: ImageLimits) raises:
    """Rust `check_bitstream`: walks the OBUs of one AV1 payload, bounding every sequence and frame size."""
    var pos = 0
    var n = len(data)
    var has_seq = False
    var seq_hdr = SeqHdr(
        False, False, False, 0, 0, List[OpPoint](), 0, 0, 0, 0, False, 0, 0, False, 0, ADAPTIVE_OFF, ADAPTIVE_OFF, False, False
    )
    var seq_bpp = 0
    while pos < n:
        var b0 = Int(data[pos])
        pos += 1
        if (b0 & 0x80) != 0:
            raise avif_invalid("invalid AV1 OBU forbidden bit")
        var obu_type = (b0 >> 3) & 0x0F
        var has_extension = (b0 & 0x04) != 0
        var has_size = (b0 & 0x02) != 0
        var temporal_id = 0
        var spatial_id = 0
        if has_extension:
            if pos >= n:
                raise avif_invalid("unexpected EOF")
            var ext = Int(data[pos])
            pos += 1
            temporal_id = (ext >> 5) & 0x07
            spatial_id = (ext >> 3) & 0x03
        var obu_size: Int
        if has_size:
            var leb = read_leb128(data, pos)
            obu_size = leb[0]
            pos = leb[1]
        else:
            obu_size = n - pos
        if obu_size > n - pos:
            raise avif_invalid("truncated AV1 OBU")
        var payload = List[UInt8]()
        for i in range(obu_size):
            payload.append(data[pos + i])
        pos += obu_size

        if obu_type == 1:
            var hdr = parse_seq_hdr(payload^)
            var sample_bytes = 2 if hdr.high_bit_depth else 1
            # Budget the planes the AV1 decoder actually allocates: an alpha item is mono by spec but
            # may declare 4:2:0/4:2:2/4:4:4, which costs three samples a pixel at its bit depth, and
            # the primary carries one more plane when an alpha item exists.
            var plane_channels = 1 if hdr.monochrome else 3
            var bpp: Int
            if is_alpha:
                bpp = plane_channels * sample_bytes
            else:
                var alpha_extra = 1 if has_alpha else 0
                bpp = (plane_channels + alpha_extra) * sample_bytes
                if bpp < 4:
                    bpp = 4
            avif_check_dimensions(hdr.max_width, hdr.max_height, bpp, limits)
            seq_hdr = hdr^
            seq_bpp = bpp
            has_seq = True
        elif obu_type == 3 or obu_type == 6 or obu_type == 7:
            if not has_seq:
                raise avif_invalid("AV1 frame before sequence header")
            check_frame_hdr(payload^, seq_hdr, temporal_id, spatial_id, seq_bpp, limits)
    if not has_seq:
        raise avif_invalid("missing AV1 sequence header")


def read_leb128(data: List[UInt8], start: Int) raises -> Tuple[Int, Int]:
    """Rust `read_leb128`: returns `(value, next_pos)`."""
    var val = 0
    var pos = start
    for i in range(8):
        if pos >= len(data):
            raise avif_invalid("unexpected EOF")
        var b = Int(data[pos])
        pos += 1
        val = val | ((b & 0x7F) << (7 * i))
        if (b & 0x80) == 0:
            if val > 4294967295:
                raise avif_invalid("AV1 OBU size overflow")
            return (val, pos)
    raise avif_invalid("unterminated AV1 LEB128")


def parse_seq_hdr(var payload: List[UInt8]) raises -> SeqHdr:
    var b = Bits(payload^)
    var profile = b.read_u32(3)
    if profile > 2:
        raise avif_invalid("invalid AV1 profile")
    var still_picture = b.read_bit()
    var reduced = b.read_bit()
    if reduced and not still_picture:
        raise avif_invalid("invalid AV1 reduced still header")

    var decoder_model_info_present = False
    var equal_picture_interval = False
    var buffer_removal_delay_length = 0
    var frame_presentation_delay_length = 0
    var operating_points = List[OpPoint]()
    var buffer_delay_length = 0
    if reduced:
        b.skip(5)
    else:
        if b.read_bit():
            b.skip(64)
            equal_picture_interval = b.read_bit()
            if equal_picture_interval:
                _ = b.read_uvlc()
            decoder_model_info_present = b.read_bit()
            if decoder_model_info_present:
                buffer_delay_length = b.read_u32(5) + 1
                b.skip(32)
                buffer_removal_delay_length = b.read_u32(5) + 1
                frame_presentation_delay_length = b.read_u32(5) + 1
        var display_model_info_present = b.read_bit()
        var op_count = b.read_u32(5) + 1
        for _ in range(op_count):
            var idc = b.read_u32(12)
            var level = b.read_u32(5)
            if level > 7:
                b.skip(1)
            var op_decoder_model = b.read_bit() if decoder_model_info_present else False
            if op_decoder_model:
                b.skip(buffer_delay_length * 2 + 1)
            if display_model_info_present:
                if b.read_bit():
                    b.skip(4)
            operating_points.append(OpPoint(idc, op_decoder_model))

    var width_bits = b.read_u32(4) + 1
    var height_bits = b.read_u32(4) + 1
    var max_width = b.read_u32(width_bits) + 1
    var max_height = b.read_u32(height_bits) + 1

    var frame_id_numbers_present = False
    var delta_frame_id_bits = 0
    var frame_id_bits = 0
    if not reduced:
        if b.read_bit():
            delta_frame_id_bits = b.read_u32(4) + 2
            frame_id_bits = b.read_u32(3) + delta_frame_id_bits + 1
            frame_id_numbers_present = True
    b.skip(3)
    var order_hint = False
    var order_hint_bits = 0
    var screen_content_tools = ADAPTIVE_ADAPTIVE
    var force_integer_mv = ADAPTIVE_ADAPTIVE
    if not reduced:
        b.skip(4)
        order_hint = b.read_bit()
        if order_hint:
            b.skip(2)
        var sct: Int
        if b.read_bit():
            sct = ADAPTIVE_ADAPTIVE
        elif b.read_bit():
            sct = ADAPTIVE_ON
        else:
            sct = ADAPTIVE_OFF
        screen_content_tools = sct
        var fimv = ADAPTIVE_ADAPTIVE
        if sct != ADAPTIVE_OFF:
            if b.read_bit():
                fimv = ADAPTIVE_ADAPTIVE
            elif b.read_bit():
                fimv = ADAPTIVE_ON
            else:
                fimv = ADAPTIVE_OFF
        force_integer_mv = fimv
        if order_hint:
            order_hint_bits = b.read_u32(3) + 1
    b.skip(3)
    var hbd = 1 if b.read_bit() else 0
    if profile == 2 and hbd != 0:
        if b.read_bit():
            hbd += 1
    var monochrome = False
    if profile != 1:
        monochrome = b.read_bit()

    return SeqHdr(
        reduced,
        decoder_model_info_present,
        equal_picture_interval,
        buffer_removal_delay_length,
        frame_presentation_delay_length,
        operating_points^,
        width_bits,
        height_bits,
        max_width,
        max_height,
        frame_id_numbers_present,
        delta_frame_id_bits,
        frame_id_bits,
        order_hint,
        order_hint_bits,
        screen_content_tools,
        force_integer_mv,
        hbd != 0,
        monochrome,
    )


def check_frame_hdr(
    var payload: List[UInt8], seq: SeqHdr, temporal_id: Int, spatial_id: Int, bpp: Int, limits: ImageLimits
) raises:
    """Checks an AV1 frame header's `frame_size_override` dimensions: `dav1d` reads `width_bits` /
    `height_bits` without clamping against the sequence header's `max_width` / `max_height`."""
    if seq.reduced:
        return
    var b = Bits(payload^)
    if b.read_bit():
        return
    var frame_type = b.read_u32(2)
    var show_frame = b.read_bit()
    if show_frame:
        if seq.decoder_model_info_present and not seq.equal_picture_interval:
            b.skip(seq.frame_presentation_delay_length)
    else:
        b.skip(1)
    var error_resilient = (frame_type == 0 and show_frame) or frame_type == 3 or b.read_bit()
    b.skip(1)
    var allow_screen_content: Bool
    if seq.screen_content_tools == ADAPTIVE_ADAPTIVE:
        allow_screen_content = b.read_bit()
    elif seq.screen_content_tools == ADAPTIVE_ON:
        allow_screen_content = True
    else:
        allow_screen_content = False
    if allow_screen_content and seq.force_integer_mv == ADAPTIVE_ADAPTIVE:
        b.skip(1)
    if seq.frame_id_numbers_present:
        b.skip(seq.frame_id_bits)
    var frame_size_override = True if frame_type == 3 else b.read_bit()
    if not frame_size_override:
        return

    if seq.order_hint:
        b.skip(seq.order_hint_bits)
    var is_inter_or_switch = frame_type == 1 or frame_type == 3
    if not error_resilient and is_inter_or_switch:
        b.skip(3)
    if seq.decoder_model_info_present and b.read_bit():
        for op in seq.operating_points:
            var idc = op.idc
            if op.decoder_model and (
                idc == 0
                or ((((idc >> temporal_id) & 1) != 0) and (((idc >> (spatial_id + 8)) & 1) != 0))
            ):
                b.skip(seq.buffer_removal_delay_length)
    if not is_inter_or_switch:
        var refresh = 0xFF if (frame_type == 0 and show_frame) else b.read_u32(8)
        if refresh != 0xFF and error_resilient and seq.order_hint:
            b.skip(8 * seq.order_hint_bits)
    else:
        if frame_type != 3:
            b.skip(8)
        if error_resilient and seq.order_hint:
            b.skip(8 * seq.order_hint_bits)
        var short_signaling = seq.order_hint and b.read_bit()
        if short_signaling:
            b.skip(6)
        for _ in range(7):
            if not short_signaling:
                b.skip(3)
            if seq.frame_id_numbers_present:
                b.skip(seq.delta_frame_id_bits)
        if not error_resilient:
            for _ in range(7):
                if b.read_bit():
                    return
    var w = b.read_u32(seq.width_bits) + 1
    var h = b.read_u32(seq.height_bits) + 1
    avif_check_dimensions(w, h, bpp, limits)
