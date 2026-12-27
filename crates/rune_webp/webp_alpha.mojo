# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/alpha.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ALPH chunk decoding: raw or VP8L-compressed alpha plane with the four prediction filters.
Operates on RGBA byte lists (`dst`), writing byte 3 of each pixel."""

from rune_webp.webp_error import DecodeLimits, err_invalid_buffer_length
from rune_webp.webp_vp8 import sub_bytes
from rune_webp.webp_vp8l import decode_payload_pixels, pixels_to_rgba8

comptime ALPHA_RAW: Int = 0
comptime ALPHA_LOSSLESS: Int = 1


struct ParsedAlpha(Copyable):
    var kind: Int
    var filter: Int
    var payload: List[UInt8]

    def __init__(out self):
        self.kind = ALPHA_RAW
        self.filter = 0
        self.payload = List[UInt8]()


def parse_alpha(chunk: List[UInt8], width: Int, height: Int, limits: DecodeLimits) raises -> ParsedAlpha:
    if len(chunk) == 0:
        raise Error("UnexpectedEof")
    var header = Int(chunk[0])
    var compression = header & 0x03
    var filter = (header >> 2) & 0x03
    var preprocessing = (header >> 4) & 0x03
    if (header & 0xC0) != 0 or preprocessing > 1:
        raise Error("InvalidAlpha")
    var count = limits.check_image_bytes(width, height, 1)
    var payload = sub_bytes(chunk, 1, len(chunk))
    var res = ParsedAlpha()
    res.filter = filter
    if compression == 0:
        if len(payload) < count:
            raise Error("UnexpectedEof")
        res.kind = ALPHA_RAW
        res.payload = sub_bytes(payload, 0, count)
        return res^
    elif compression == 1:
        res.kind = ALPHA_LOSSLESS
        res.payload = payload^
        return res^
    raise Error("UnsupportedFormat")


def decode_alpha_into_rgba8(
    chunk: List[UInt8], width: Int, height: Int, limits: DecodeLimits, mut dst: List[UInt8]
) raises:
    var parsed = parse_alpha(chunk, width, height, limits)
    var expected = limits.check_image_bytes(width, height, 4)
    if len(dst) != expected:
        raise err_invalid_buffer_length(expected, len(dst))
    if parsed.kind == ALPHA_RAW:
        apply_raw_alpha_rgba8(dst, width, height, parsed.filter, parsed.payload)
    else:
        var px = decode_payload_pixels(parsed.payload, width, height, limits)
        dst = pixels_to_rgba8(px)
        extract_and_unfilter_rgba8(dst, width, height, parsed.filter)


def validate_alpha_grid(dst_len: Int, w: Int, h: Int, filter: Int) raises -> Int:
    if filter > 3:
        raise Error("InvalidAlpha")
    if w != 0 and h > Int.max // w:
        raise Error("InvalidAlpha")
    var count = w * h
    if count > Int.max // 4:
        raise Error("InvalidAlpha")
    var expected = count * 4
    if dst_len != expected:
        raise err_invalid_buffer_length(expected, dst_len)
    return count


@always_inline
def gradient_pred(left: Int, top: Int, top_left: Int) -> Int:
    var v = left + top - top_left
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def apply_raw_alpha_rgba8(
    mut dst: List[UInt8], w: Int, h: Int, filter: Int, payload: List[UInt8]
) raises:
    var count = validate_alpha_grid(len(dst), w, h, filter)
    if len(payload) < count:
        raise Error("UnexpectedEof")
    if count == 0:
        return
    if filter == 0:
        for i in range(count):
            dst[i * 4 + 3] = payload[i]
    elif filter == 1:
        var col0 = 0
        for y in range(h):
            var row = y * w
            var acc = (col0 + Int(payload[row])) & 0xFF
            dst[row * 4 + 3] = UInt8(acc)
            col0 = acc
            for x in range(1, w):
                acc = (acc + Int(payload[row + x])) & 0xFF
                dst[(row + x) * 4 + 3] = UInt8(acc)
    elif filter == 2:
        var acc = 0
        for x in range(w):
            acc = (acc + Int(payload[x])) & 0xFF
            dst[x * 4 + 3] = UInt8(acc)
        for y in range(1, h):
            var row = y * w
            for x in range(w):
                dst[(row + x) * 4 + 3] = UInt8(
                    (Int(payload[row + x]) + Int(dst[(row - w + x) * 4 + 3])) & 0xFF
                )
    elif filter == 3:
        var acc = 0
        for x in range(w):
            acc = (acc + Int(payload[x])) & 0xFF
            dst[x * 4 + 3] = UInt8(acc)
        for y in range(1, h):
            var row = y * w
            var top_left = Int(dst[(row - w) * 4 + 3])
            var left = (Int(payload[row]) + top_left) & 0xFF
            dst[row * 4 + 3] = UInt8(left)
            for x in range(1, w):
                var top = Int(dst[(row - w + x) * 4 + 3])
                var val = (Int(payload[row + x]) + gradient_pred(left, top, top_left)) & 0xFF
                dst[(row + x) * 4 + 3] = UInt8(val)
                top_left = top
                left = val
    else:
        raise Error("InvalidAlpha")


def extract_and_unfilter_rgba8(mut dst: List[UInt8], w: Int, h: Int, filter: Int) raises:
    var count = validate_alpha_grid(len(dst), w, h, filter)
    if count == 0:
        return
    if filter == 0:
        for i in range(count):
            dst[i * 4 + 3] = dst[i * 4 + 1]
    elif filter == 1:
        var col0 = 0
        for y in range(h):
            var row = y * w
            var acc = (col0 + Int(dst[row * 4 + 1])) & 0xFF
            dst[row * 4 + 3] = UInt8(acc)
            col0 = acc
            for x in range(1, w):
                acc = (acc + Int(dst[(row + x) * 4 + 1])) & 0xFF
                dst[(row + x) * 4 + 3] = UInt8(acc)
    elif filter == 2:
        var acc = 0
        for x in range(w):
            acc = (acc + Int(dst[x * 4 + 1])) & 0xFF
            dst[x * 4 + 3] = UInt8(acc)
        for y in range(1, h):
            var row = y * w
            for x in range(w):
                dst[(row + x) * 4 + 3] = UInt8(
                    (Int(dst[(row + x) * 4 + 1]) + Int(dst[(row - w + x) * 4 + 3])) & 0xFF
                )
    elif filter == 3:
        var acc = 0
        for x in range(w):
            acc = (acc + Int(dst[x * 4 + 1])) & 0xFF
            dst[x * 4 + 3] = UInt8(acc)
        for y in range(1, h):
            var row = y * w
            var top_left = Int(dst[(row - w) * 4 + 3])
            var left = (Int(dst[row * 4 + 1]) + top_left) & 0xFF
            dst[row * 4 + 3] = UInt8(left)
            for x in range(1, w):
                var top = Int(dst[(row - w + x) * 4 + 3])
                var val = (Int(dst[(row + x) * 4 + 1]) + gradient_pred(left, top, top_left)) & 0xFF
                dst[(row + x) * 4 + 3] = UInt8(val)
                top_left = top
                left = val
    else:
        raise Error("InvalidAlpha")
