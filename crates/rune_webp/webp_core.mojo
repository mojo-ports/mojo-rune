# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/lib.rs (decode_bitstream_*, premultiply)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared decode plumbing: alpha modes, premultiplication and the still-bitstream decoders."""

from rune_webp.webp_alpha import (
    ALPHA_RAW,
    apply_raw_alpha_rgba8,
    decode_alpha_into_rgba8,
    extract_and_unfilter_rgba8,
    parse_alpha,
)
from rune_webp.webp_error import DecodeLimits, err_invalid_buffer_length
from rune_webp.webp_riff import BS_VP8, BS_VP8L, Bitstream
from rune_webp.webp_vp8 import decode_planes, decode_rgba8_alloc as vp8_decode_rgba8_alloc
from rune_webp.webp_vp8l import decode_payload_pixels, decode_rgba8_alloc as vp8l_decode_rgba8_alloc, pixels_to_rgba8
from rune_webp.webp_vp8l import parse_header as vp8l_parse_header

comptime ALPHA_STRAIGHT: Int = 0
comptime ALPHA_PREMULTIPLIED: Int = 1


@always_inline
def premultiply_channel(c: Int, a: Int) -> Int:
    var t = c * a + 128
    return (t + (t >> 8)) >> 8


def premultiply_rgba8(mut rgba: List[UInt8]):
    var n = len(rgba) // 4
    for i in range(n):
        var o = i * 4
        var a = Int(rgba[o + 3])
        if a == 0:
            rgba[o] = 0
            rgba[o + 1] = 0
            rgba[o + 2] = 0
        elif a != 255:
            rgba[o] = UInt8(premultiply_channel(Int(rgba[o]), a))
            rgba[o + 1] = UInt8(premultiply_channel(Int(rgba[o + 1]), a))
            rgba[o + 2] = UInt8(premultiply_channel(Int(rgba[o + 2]), a))


def premultiply_rgba8_into(src: List[UInt8], mut dst: List[UInt8]):
    var length = len(src)
    if len(dst) < length:
        length = len(dst)
    var n = length // 4
    for i in range(n):
        var o = i * 4
        var a = Int(src[o + 3])
        if a == 255:
            for k in range(4):
                dst[o + k] = src[o + k]
        elif a == 0:
            for k in range(4):
                dst[o + k] = 0
        else:
            dst[o] = UInt8(premultiply_channel(Int(src[o]), a))
            dst[o + 1] = UInt8(premultiply_channel(Int(src[o + 1]), a))
            dst[o + 2] = UInt8(premultiply_channel(Int(src[o + 2]), a))
            dst[o + 3] = UInt8(a)


def decode_bitstream_rgba8(
    bs: Bitstream, width: Int, height: Int, limits: DecodeLimits, mut dst: List[UInt8]
) raises:
    """Rust `decode_bitstream_rgba8` (the `*_into` variant); `dst` must already have the exact length."""
    if bs.kind == BS_VP8 and not bs.has_alpha_chunk:
        var planes = decode_planes(bs.data, limits)
        planes.write_rgb(4, False, dst)
    elif bs.kind == BS_VP8:
        var planes = decode_planes(bs.data, limits)
        if planes.width != width or planes.height != height:
            raise Error("InvalidDimensions")
        decode_alpha_into_rgba8(bs.alpha, width, height, limits, dst)
        planes.write_rgb(4, True, dst)
    else:
        var hdr = vp8l_parse_header(bs.data, limits)
        var payload = List[UInt8](length=len(bs.data) - 5, fill=0)
        for i in range(len(payload)):
            payload[i] = bs.data[5 + i]
        var expected = limits.check_image_bytes(hdr.width, hdr.height, 4)
        if len(dst) != expected:
            raise err_invalid_buffer_length(expected, len(dst))
        dst = pixels_to_rgba8(decode_payload_pixels(payload, hdr.width, hdr.height, limits))


def decode_bitstream_rgba8_alloc(
    bs: Bitstream, width: Int, height: Int, limits: DecodeLimits
) raises -> List[UInt8]:
    if bs.kind == BS_VP8 and not bs.has_alpha_chunk:
        return vp8_decode_rgba8_alloc(bs.data, limits)
    elif bs.kind == BS_VP8:
        var expected = limits.check_image_bytes(width, height, 4)
        var planes = decode_planes(bs.data, limits)
        if planes.width != width or planes.height != height:
            raise Error("InvalidDimensions")
        var parsed = parse_alpha(bs.alpha, width, height, limits)
        if parsed.kind == ALPHA_RAW:
            var dst = List[UInt8](length=expected, fill=0)
            planes.write_rgb(4, False, dst)
            apply_raw_alpha_rgba8(dst, width, height, parsed.filter, parsed.payload)
            return dst^
        var dst2 = pixels_to_rgba8(decode_payload_pixels(parsed.payload, width, height, limits))
        extract_and_unfilter_rgba8(dst2, width, height, parsed.filter)
        planes.write_rgb(4, True, dst2)
        return dst2^
    return vp8l_decode_rgba8_alloc(bs.data, limits)
