# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/context.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 7932 section 7 literal context lookup tables and context-map decoding.

Lookup table values match the RFC 7932 specification and Google's Brotli reference implementation
(Copyright 2013 Google Inc., MIT license).
"""

from rune_brotli.brotli_bit import BitReader
from rune_brotli.brotli_huffman import HuffmanTable

comptime LITERAL_CONTEXT_BITS: Int = 6
comptime DISTANCE_CONTEXT_BITS: Int = 2


def _signed_bucket(byte: Int) -> Int:
    if byte == 0:
        return 0
    if byte <= 15:
        return 1
    if byte <= 63:
        return 2
    if byte <= 127:
        return 3
    if byte <= 191:
        return 4
    if byte <= 239:
        return 5
    if byte <= 254:
        return 6
    return 7


def build_context_lut() -> List[UInt8]:
    """Four 512-entry tables (modes 0..=3) concatenated: entry `mode * 512 + i`."""
    var utf8_p1: List[Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 4, 0, 0, 4, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        8, 12, 16, 12, 12, 20, 12, 16, 24, 28, 12, 12, 32, 12, 36, 12,
        44, 44, 44, 44, 44, 44, 44, 44, 44, 44, 32, 32, 24, 40, 28, 12,
        12, 48, 52, 52, 52, 48, 52, 52, 52, 48, 52, 52, 52, 52, 52, 48,
        52, 52, 52, 52, 52, 48, 52, 52, 52, 52, 52, 24, 12, 28, 12, 12,
        12, 56, 60, 60, 60, 56, 60, 60, 60, 56, 60, 60, 60, 60, 60, 56,
        60, 60, 60, 60, 60, 56, 60, 60, 60, 60, 60, 24, 12, 28, 12, 0,
    ]
    var utf8_p2: List[Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
        2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1,
        1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
        2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1,
        1, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
        3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 1, 1, 1, 1, 0,
    ]
    var lut = List[UInt8](length=4 * 512, fill=0)
    for i in range(256):
        # Mode 0: LSB6.
        lut[i] = UInt8(i & 63)
        # Mode 1: MSB6.
        lut[512 + i] = UInt8(i >> 2)
        # Mode 2: UTF8.
        if i < 128:
            lut[1024 + i] = UInt8(utf8_p1[i])
        elif i < 192:
            lut[1024 + i] = UInt8(i & 1)
        else:
            lut[1024 + i] = UInt8(2 | (i & 1))
        if i < 128:
            lut[1024 + 256 + i] = UInt8(utf8_p2[i])
        elif i < 224:
            lut[1024 + 256 + i] = 0
        else:
            lut[1024 + 256 + i] = 2
        # Mode 3: SIGNED.
        var bucket = _signed_bucket(i)
        lut[1536 + i] = UInt8(bucket << 3)
        lut[1536 + 256 + i] = UInt8(bucket)
    return lut^


def decode_context_map(mut bits: BitReader, size: Int, mut map: List[UInt8]) raises -> Int:
    """Decodes a literal or distance context map of length `size` into `map`; returns num_trees."""
    var num_trees = bits.decode_var_len_uint8() + 1
    map = List[UInt8](length=size, fill=0)
    if num_trees == 1:
        return 1

    var rle_max = 0
    if bits.read_bits(1) != 0:
        rle_max = bits.read_bits(4) + 1
    var tree = HuffmanTable.read(bits, num_trees + rle_max)

    var idx = 0
    while idx < size:
        var code = tree.decode(bits)
        if code == 0:
            idx += 1
        elif code <= rle_max:
            var extra = bits.read_bits(code)
            var reps = (1 << code) + extra
            if reps > size - idx:
                raise Error("InvalidContextMap")
            idx += reps
        else:
            map[idx] = UInt8(code - rle_max)
            idx += 1

    if bits.read_bits(1) != 0:
        _inverse_move_to_front(map)
    return num_trees


def _inverse_move_to_front(mut map: List[UInt8]):
    var mtf = List[UInt8](length=256, fill=0)
    for i in range(256):
        mtf[i] = UInt8(i)
    for k in range(len(map)):
        var index = Int(map[k])
        var value = mtf[index]
        map[k] = value
        if index != 0:
            var j = index
            while j > 0:
                mtf[j] = mtf[j - 1]
                j -= 1
            mtf[0] = value
