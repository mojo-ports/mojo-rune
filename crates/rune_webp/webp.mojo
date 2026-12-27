# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure WebP decoder (VP8, VP8L, VP8X, ALPH, ANIM/ANMF): public entry points.

Errors are raised as `Error(<Rust Debug text of WebpError>)`. `Result<_, _>` becomes `raises`.
`AlphaMode` is `ALPHA_STRAIGHT` (0) / `ALPHA_PREMULTIPLIED` (1). Buffers are `List[UInt8]` (RGBA8 or RGB8).
Deviation: `*_into` functions take `mut dst: List[UInt8]` which must have exactly the expected length.
"""

from rune_webp.webp_core import (
    ALPHA_PREMULTIPLIED,
    ALPHA_STRAIGHT,
    decode_bitstream_rgba8,
    decode_bitstream_rgba8_alloc,
    premultiply_channel,
    premultiply_rgba8,
    premultiply_rgba8_into,
)
from rune_webp.webp_anim import AnimDecoder, decode_first_frame
from rune_webp.webp_error import DecodeLimits, err_invalid_buffer_length
from rune_webp.webp_riff import (
    BS_VP8,
    BS_VP8L,
    PAYLOAD_ANIMATED,
    PAYLOAD_STILL,
    ParsedWebp,
    WebpInfo,
    parse_container,
)
from rune_webp.webp_vp8 import decode_rgb8_alloc as vp8_decode_rgb8_alloc
from rune_webp.webp_vp8 import decode_planes
from rune_webp.webp_vp8l import decode_payload_pixels, parse_header as vp8l_parse_header


struct DecodedWebp(Copyable):
    var info: WebpInfo
    var pixels: List[UInt8]

    def __init__(out self, var info: WebpInfo, var pixels: List[UInt8]):
        self.info = info^
        self.pixels = pixels^


def decode_info(bytes: List[UInt8], limits: DecodeLimits) raises -> WebpInfo:
    return parse_container(bytes, limits, True).info.copy()


def decode_rgba8(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedWebp:
    return decode_with_alpha(bytes, limits, ALPHA_STRAIGHT)


def decode_premul_rgba8(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedWebp:
    return decode_with_alpha(bytes, limits, ALPHA_PREMULTIPLIED)


def decode_with_alpha(bytes: List[UInt8], limits: DecodeLimits, alpha_mode: Int) raises -> DecodedWebp:
    var parsed = parse_container(bytes, limits, True)
    _ = limits.check_image_bytes(parsed.info.width, parsed.info.height, 4)
    var pixels = decode_parsed_rgba8_alloc(parsed, limits, alpha_mode)
    return DecodedWebp(parsed.info.copy(), pixels^)


def decode_rgba8_into(bytes: List[UInt8], mut dst: List[UInt8], limits: DecodeLimits) raises -> WebpInfo:
    var parsed = parse_container(bytes, limits, False)
    decode_parsed_rgba8(parsed, limits, ALPHA_STRAIGHT, dst)
    return parsed.info.copy()


def decode_premul_rgba8_into(
    bytes: List[UInt8], mut dst: List[UInt8], limits: DecodeLimits
) raises -> WebpInfo:
    var parsed = parse_container(bytes, limits, False)
    decode_parsed_rgba8(parsed, limits, ALPHA_PREMULTIPLIED, dst)
    return parsed.info.copy()


def decode_rgba8_pixels(bytes: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var parsed = parse_container(bytes, limits, False)
    _ = limits.check_image_bytes(parsed.info.width, parsed.info.height, 4)
    return decode_parsed_rgba8_alloc(parsed, limits, ALPHA_STRAIGHT)


def decode_first_frame_rgba8(
    bytes: List[UInt8], background: List[UInt8], limits: DecodeLimits
) raises -> List[UInt8]:
    var parsed = parse_container(bytes, limits, False)
    _ = limits.check_image_bytes(parsed.info.width, parsed.info.height, 4)
    if parsed.payload_kind == PAYLOAD_STILL:
        return decode_bitstream_rgba8_alloc(parsed.still, parsed.info.width, parsed.info.height, limits)
    return decode_first_frame(
        parsed.info.width,
        parsed.info.height,
        background,
        ALPHA_STRAIGHT,
        parsed.body,
        limits,
        parsed.after_vp8x_budget,
        False,
    )


def decode_rgb8_pixels(bytes: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var parsed = parse_container(bytes, limits, False)
    return decode_parsed_rgb8_alloc(parsed, limits)


def decode_rgb8(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedWebp:
    var parsed = parse_container(bytes, limits, True)
    var pixels = decode_parsed_rgb8_alloc(parsed, limits)
    return DecodedWebp(parsed.info.copy(), pixels^)


def decode_rgb8_into(bytes: List[UInt8], mut dst: List[UInt8], limits: DecodeLimits) raises -> WebpInfo:
    var parsed = parse_container(bytes, limits, False)
    decode_parsed_rgb8(parsed, limits, dst)
    return parsed.info.copy()


def decode_parsed_rgba8(
    parsed: ParsedWebp, limits: DecodeLimits, alpha_mode: Int, mut dst: List[UInt8]
) raises:
    var info_w = parsed.info.width
    var info_h = parsed.info.height
    var expected = limits.check_image_bytes(info_w, info_h, 4)
    if len(dst) != expected:
        raise err_invalid_buffer_length(expected, len(dst))
    if parsed.payload_kind == PAYLOAD_STILL:
        var maybe_alpha = parsed.info.has_alpha or parsed.still.kind == BS_VP8L
        decode_bitstream_rgba8(parsed.still, info_w, info_h, limits, dst)
        if alpha_mode == ALPHA_PREMULTIPLIED and maybe_alpha:
            premultiply_rgba8(dst)
    else:
        var out = decode_first_frame(
            info_w,
            info_h,
            parsed.info.background_color,
            alpha_mode,
            parsed.body,
            limits,
            parsed.after_vp8x_budget,
            True,
        )
        for i in range(len(out)):
            dst[i] = out[i]


def decode_parsed_rgba8_alloc(
    parsed: ParsedWebp, limits: DecodeLimits, alpha_mode: Int
) raises -> List[UInt8]:
    if parsed.payload_kind == PAYLOAD_STILL:
        var maybe_alpha = parsed.info.has_alpha or parsed.still.kind == BS_VP8L
        var pixels = decode_bitstream_rgba8_alloc(
            parsed.still, parsed.info.width, parsed.info.height, limits
        )
        if alpha_mode == ALPHA_PREMULTIPLIED and maybe_alpha:
            premultiply_rgba8(pixels)
        return pixels^
    return decode_first_frame(
        parsed.info.width,
        parsed.info.height,
        parsed.info.background_color,
        alpha_mode,
        parsed.body,
        limits,
        parsed.after_vp8x_budget,
        False,
    )


def rgba_to_rgb(rgba: List[UInt8], len_rgb: Int) -> List[UInt8]:
    var out = List[UInt8](length=len_rgb, fill=0)
    var n = len_rgb // 3
    for i in range(n):
        out[i * 3] = rgba[i * 4]
        out[i * 3 + 1] = rgba[i * 4 + 1]
        out[i * 3 + 2] = rgba[i * 4 + 2]
    return out^


def decode_parsed_rgb8_alloc(parsed: ParsedWebp, limits: DecodeLimits) raises -> List[UInt8]:
    var length = limits.check_image_bytes(parsed.info.width, parsed.info.height, 3)
    if parsed.payload_kind == PAYLOAD_STILL:
        if parsed.still.kind == BS_VP8:
            return vp8_decode_rgb8_alloc(parsed.still.data, limits)
        var hdr = vp8l_parse_header(parsed.still.data, limits)
        var l2 = limits.check_image_bytes(hdr.width, hdr.height, 3)
        var payload = List[UInt8](length=len(parsed.still.data) - 5, fill=0)
        for i in range(len(payload)):
            payload[i] = parsed.still.data[5 + i]
        var px = decode_payload_pixels(payload, hdr.width, hdr.height, limits)
        var rgb = List[UInt8](length=l2, fill=0)
        for i in range(len(px)):
            rgb[i * 3] = UInt8(px[i] & 0xFF)
            rgb[i * 3 + 1] = UInt8((px[i] >> 8) & 0xFF)
            rgb[i * 3 + 2] = UInt8((px[i] >> 16) & 0xFF)
        return rgb^
    var rgba = decode_first_frame(
        parsed.info.width,
        parsed.info.height,
        parsed.info.background_color,
        ALPHA_STRAIGHT,
        parsed.body,
        limits,
        parsed.after_vp8x_budget,
        False,
    )
    return rgba_to_rgb(rgba, length)


def decode_parsed_rgb8(parsed: ParsedWebp, limits: DecodeLimits, mut dst: List[UInt8]) raises:
    var expected = limits.check_image_bytes(parsed.info.width, parsed.info.height, 3)
    if len(dst) != expected:
        raise err_invalid_buffer_length(expected, len(dst))
    if parsed.payload_kind == PAYLOAD_STILL:
        if parsed.still.kind == BS_VP8:
            var planes = decode_planes(parsed.still.data, limits)
            planes.write_rgb(3, False, dst)
            return
        var hdr = vp8l_parse_header(parsed.still.data, limits)
        var l2 = limits.check_image_bytes(hdr.width, hdr.height, 3)
        if len(dst) != l2:
            raise err_invalid_buffer_length(l2, len(dst))
        var payload = List[UInt8](length=len(parsed.still.data) - 5, fill=0)
        for i in range(len(payload)):
            payload[i] = parsed.still.data[5 + i]
        var px = decode_payload_pixels(payload, hdr.width, hdr.height, limits)
        for i in range(len(px)):
            dst[i * 3] = UInt8(px[i] & 0xFF)
            dst[i * 3 + 1] = UInt8((px[i] >> 8) & 0xFF)
            dst[i * 3 + 2] = UInt8((px[i] >> 16) & 0xFF)
        return
    var rgba = decode_first_frame(
        parsed.info.width,
        parsed.info.height,
        parsed.info.background_color,
        ALPHA_STRAIGHT,
        parsed.body,
        limits,
        parsed.after_vp8x_budget,
        False,
    )
    var n = len(dst) // 3
    for i in range(n):
        dst[i * 3] = rgba[i * 4]
        dst[i * 3 + 1] = rgba[i * 4 + 1]
        dst[i * 3 + 2] = rgba[i * 4 + 2]
