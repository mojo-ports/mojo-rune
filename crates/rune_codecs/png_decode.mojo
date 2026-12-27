# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/{decode,filter}.rs and crates/rune-deflate/src/zlib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode non-interlaced RGB8, RGBA8, and indexed PNG with zlib-compressed image data."""

from rune_deflate.container import decompress_zlib_limit

comptime _SIGNATURE = UInt64(0x89504E470D0A1A0A)
comptime _IHDR = UInt32(0x49484452)
comptime _PLTE = UInt32(0x504C5445)
comptime _IDAT = UInt32(0x49444154)
comptime _IEND = UInt32(0x49454E44)
comptime _TRNS = UInt32(0x74524E53)
comptime _ACTL = UInt32(0x6163544C)
comptime _FCTL = UInt32(0x6663544C)
comptime _FDAT = UInt32(0x66644154)


@fieldwise_init
struct DecodedPng(Movable):
    var width: Int
    var height: Int
    var rgba: List[UInt8]


def _be32(data: List[UInt8], start: Int) -> UInt32:
    var value = UInt32(0)
    for i in range(start, start + 4):
        value = (value << 8) | UInt32(data[i])
    return value


def _crc_table() -> List[UInt32]:
    var table = List[UInt32](capacity=256)
    for i in range(256):
        var crc = UInt32(i)
        for _ in range(8):
            var mask = 0xFFFFFFFF if (crc & 1) != 0 else UInt32(0)
            crc = (crc >> 1) ^ (mask & 0xEDB88320)
        table.append(crc)
    return table^


def _chunk_crc(data: List[UInt8], start: Int, end: Int, table: List[UInt32]) -> UInt32:
    var crc = UInt32(0xFFFFFFFF)
    for i in range(start, end):
        crc = (crc >> 8) ^ table[Int((crc ^ UInt32(data[i])) & 255)]
    return crc ^ 0xFFFFFFFF


def _inflate_scanlines(data: List[UInt8], size: Int) raises -> List[UInt8]:
    var output: List[UInt8]
    try:
        output = decompress_zlib_limit(data, size)
    except error:
        var reason = String(error)
        if reason == "OutputLimitExceeded":
            raise Error("PNG inflated data exceeds expected size")
        if reason == "InvalidHeader" or reason == "UnsupportedPresetDict":
            raise Error("Invalid PNG zlib header")
        if reason == "ChecksumMismatch":
            raise Error("Invalid PNG Adler-32")
        if reason == "UnexpectedEof":
            raise Error("Truncated PNG zlib stream")
        if reason == "InvalidStoredLength":
            raise Error("Invalid PNG stored DEFLATE block length")
        if reason == "TrailingData":
            raise Error("PNG inflated data has the wrong size")
        raise Error("Invalid PNG DEFLATE stream")
    if len(output) != size:
        raise Error("PNG inflated data has the wrong size")
    return output^


def _paeth_predictor(a: Int, b: Int, c: Int) -> Int:
    var p = a + b - c
    var pa = abs(p - a)
    var pb = abs(p - b)
    var pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


enum _Filter(Copyable, Equatable):
    case None_
    case Sub
    case Up
    case Average
    case Paeth


def _decode_filter(value: UInt8) raises -> _Filter:
    match value:
        case 0:
            return _Filter.None_
        case 1:
            return _Filter.Sub
        case 2:
            return _Filter.Up
        case 3:
            return _Filter.Average
        case 4:
            return _Filter.Paeth
        case _:
            raise Error("Invalid PNG row filter")


def _unfilter(mut rows: List[UInt8], row_bytes: Int, height: Int, pixel_bytes: Int) raises:
    var stride = row_bytes + 1
    for y in range(height):
        var start = y * stride
        var filter = _decode_filter(rows[start])
        if filter == _Filter.None_:
            continue
        for x in range(row_bytes):
            var pos = start + x + 1
            var left = Int(rows[pos - pixel_bytes]) if x >= pixel_bytes else 0
            var up = Int(rows[pos - stride]) if y > 0 else 0
            var prediction = 0
            match filter:
                case _Filter.None_:
                    pass
                case _Filter.Sub:
                    prediction = left
                case _Filter.Up:
                    prediction = up
                case _Filter.Average:
                    prediction = (left + up) // 2
                case _Filter.Paeth:
                    var upper_left = Int(rows[pos - stride - pixel_bytes]) if x >= pixel_bytes and y > 0 else 0
                    prediction = _paeth_predictor(left, up, upper_left)
            rows[pos] = UInt8((Int(rows[pos]) + prediction) & 255)


def decode_png_rgba8(
    png: List[UInt8],
    max_decoded_bytes: Int = 64 * 1024 * 1024,
    max_encoded_bytes: Int = 80 * 1024 * 1024,
) raises -> DecodedPng:
    """Returns tightly packed straight RGBA bytes in top-to-bottom order.

    The decoded limit applies independently to the inflated scanlines and the RGBA buffer.
    RGB pixels gain opaque alpha. Indexed pixels use the palette and optional alpha table.
    Animation chunks and non-indexed transparency chunks are unsupported.
    """
    if len(png) > max_encoded_bytes:
        raise Error("PNG exceeds encoded byte limit")
    if len(png) < 33 or ((UInt64(_be32(png, 0)) << 32) | UInt64(_be32(png, 4))) != _SIGNATURE:
        raise Error("Invalid PNG signature or truncated header")
    if _be32(png, 8) != 13 or _be32(png, 12) != _IHDR:
        raise Error("PNG must begin with an IHDR chunk")
    var table = _crc_table()
    if _chunk_crc(png, 12, 29, table) != _be32(png, 29):
        raise Error("Invalid PNG IHDR CRC")

    var width = Int(_be32(png, 16))
    var height = Int(_be32(png, 20))
    if width <= 0 or height <= 0 or width > 0x7FFFFFFF or height > 0x7FFFFFFF:
        raise Error("Invalid PNG dimensions")
    var depth = Int(png[24])
    var color = png[25]
    var indexed = color == 3
    var indexed_depth = depth == 1 or depth == 2 or depth == 4 or depth == 8
    var direct_color = depth == 8 and (color == 2 or color == 6)
    if not (direct_color or (indexed and indexed_depth)) or png[26] != 0 or png[27] != 0 or png[28] != 0:
        raise Error("PNG decoder requires non-interlaced RGB8, RGBA8, or indexed color")
    var pixel_bytes = 1 if indexed else (3 if color == 2 else 4)
    var row_bytes = (width * depth + 7) // 8 if indexed else width * pixel_bytes
    if height > max_decoded_bytes // (row_bytes + 1) or height > max_decoded_bytes // (width * 4):
        raise Error("PNG exceeds decoded byte limit")

    var data = List[UInt8]()
    var cursor = 33
    var seen_data = False
    var data_ended = False
    var palette_start = 0
    var palette_entries = 0
    var alpha_start = 0
    var alpha_entries = 0
    var seen_end = False
    while len(png) - cursor >= 12:
        var size = Int(_be32(png, cursor))
        if size > 0x7FFFFFFF or size > len(png) - cursor - 12:
            raise Error("Invalid PNG chunk length")
        var kind = _be32(png, cursor + 4)
        var start = cursor + 8
        var end = start + size
        if _chunk_crc(png, cursor + 4, end, table) != _be32(png, end):
            raise Error("Invalid PNG chunk CRC")
        cursor = end + 4

        if kind == _IDAT:
            if data_ended:
                raise Error("PNG IDAT chunks must be consecutive")
            if indexed and palette_entries == 0:
                raise Error("Indexed PNG requires a PLTE chunk before IDAT")
            seen_data = True
            for i in range(start, end):
                data.append(png[i])
            continue
        if seen_data:
            data_ended = True
        if kind == _IEND:
            if size != 0 or not seen_data or cursor != len(png):
                raise Error("Invalid PNG IEND chunk")
            seen_end = True
            break
        if kind == _PLTE:
            if palette_entries != 0 or seen_data or size == 0 or size > 768 or size % 3 != 0:
                raise Error("Invalid PNG PLTE chunk")
            palette_entries = size // 3
            if indexed and palette_entries > (1 << depth):
                raise Error("Invalid PNG PLTE chunk")
            palette_start = start
            continue
        if kind == _TRNS and indexed:
            if seen_data or alpha_start != 0 or palette_entries == 0 or size > palette_entries:
                raise Error("Invalid indexed PNG tRNS chunk")
            alpha_start = start
            alpha_entries = size
            continue
        if kind == _TRNS or kind == _ACTL or kind == _FCTL or kind == _FDAT:
            raise Error("PNG transparency chunks and animation are unsupported")
        if (kind & 0x20000000) == 0:
            raise Error("Unknown or unexpected critical PNG chunk")
    if not seen_end:
        raise Error("Truncated PNG or missing IEND chunk")

    var rows = _inflate_scanlines(data, (row_bytes + 1) * height)
    _unfilter(rows, row_bytes, height, pixel_bytes)
    var rgba = List[UInt8](capacity=width * height * 4)
    if indexed:
        var mask = (1 << depth) - 1
        for y in range(height):
            var row = y * (row_bytes + 1) + 1
            for x in range(width):
                var bit = x * depth
                var shift = 8 - depth - (bit % 8)
                var index = (Int(rows[row + bit // 8]) >> shift) & mask
                if index >= palette_entries:
                    raise Error("PNG palette index is out of range")
                var entry = palette_start + index * 3
                rgba.append(png[entry])
                rgba.append(png[entry + 1])
                rgba.append(png[entry + 2])
                rgba.append(png[alpha_start + index] if index < alpha_entries else UInt8(255))
        return DecodedPng(width, height, rgba^)
    for y in range(height):
        var row = y * (row_bytes + 1) + 1
        for x in range(width):
            var i = row + x * pixel_bytes
            rgba.append(rows[i])
            rgba.append(rows[i + 1])
            rgba.append(rows[i + 2])
            rgba.append(rows[i + 3] if pixel_bytes == 4 else UInt8(255))
    return DecodedPng(width, height, rgba^)
