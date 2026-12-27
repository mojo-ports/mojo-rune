# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/tables.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 7932 command, block-length, window-bits, and distance tables."""

from rune_brotli.brotli_bit import BitReader

comptime WINDOW_GAP: Int = 16
comptime NUM_DISTANCE_SHORT_CODES: Int = 16
comptime MAX_ALLOWED_DISTANCE: Int = 0x7FFF_FFFC
comptime NUM_BLOCK_LENGTH_CODES: Int = 26
comptime NUM_LITERAL_CODES: Int = 256
comptime NUM_INSERT_AND_COPY_CODES: Int = 704

# Initial distance ring buffer [16, 15, 11, 4] where 4 is the most recent distance.
comptime INITIAL_DIST_RB0: Int = 16
comptime INITIAL_DIST_RB1: Int = 15
comptime INITIAL_DIST_RB2: Int = 11
comptime INITIAL_DIST_RB3: Int = 4

def block_len_nbits(code: Int) -> Int:
    """Extra-bit count of block-length prefix code `code` (RFC 7932 section 6)."""
    if code < 4:
        return 2
    if code < 8:
        return 3
    if code < 12:
        return 4
    if code < 16:
        return 5
    if code < 18:
        return 6
    if code == 18:
        return 7
    if code < 25:
        return code - 11
    return 24


def block_len_offset(code: Int) -> Int:
    """Base block length of prefix code `code` (1, 5, 9, 13, 17, 25, ... 16625)."""
    var off = 1
    for i in range(code):
        off += 1 << block_len_nbits(i)
    return off


comptime CMD_INSERT_OFFSET_SHIFT: Int = 0
comptime CMD_COPY_OFFSET_SHIFT: Int = 16
comptime CMD_INSERT_EXTRA_SHIFT: Int = 32
comptime CMD_COPY_EXTRA_SHIFT: Int = 40
comptime CMD_IMPLICIT_SHIFT: Int = 48
comptime CMD_DIST_CONTEXT_SHIFT: Int = 52


def build_cmd_lut() -> List[Int]:
    """Decoded insert-and-copy command entries (RFC 7932 section 5), packed into one Int each:
    insert_offset | copy_offset << 16 | insert_extra << 32 | copy_extra << 40 | implicit << 48 |
    dist_context << 52."""
    var ins_base: List[Int] = [
        0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114,
        6210, 22594,
    ]
    var ins_extra: List[Int] = [
        0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24,
    ]
    var copy_base: List[Int] = [
        2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094,
        2118,
    ]
    var copy_extra: List[Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24,
    ]
    var range_ins: List[Int] = [0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16]
    var range_copy: List[Int] = [0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16]
    var lut = List[Int](capacity=NUM_INSERT_AND_COPY_CODES)
    for code in range(NUM_INSERT_AND_COPY_CODES):
        var band = code >> 6
        var ins_idx = range_ins[band] + ((code >> 3) & 7)
        var copy_idx = range_copy[band] + (code & 7)
        var copy_offset = copy_base[copy_idx]
        var dist_context = 3 if copy_offset >= 5 else copy_offset - 2
        var implicit = 1 if code < 128 else 0
        lut.append(
            ins_base[ins_idx]
            | (copy_offset << CMD_COPY_OFFSET_SHIFT)
            | (ins_extra[ins_idx] << CMD_INSERT_EXTRA_SHIFT)
            | (copy_extra[copy_idx] << CMD_COPY_EXTRA_SHIFT)
            | (implicit << CMD_IMPLICIT_SHIFT)
            | (dist_context << CMD_DIST_CONTEXT_SHIFT)
        )
    return lut^


def decode_window_bits(mut bits: BitReader) raises -> Int:
    """RFC 7932 section 9.1 WBITS in 10..=24, rejecting reserved 0x11."""
    if bits.read_bits(1) == 0:
        return 16
    var hi = bits.read_bits(3)
    if hi != 0:
        return 17 + hi
    var lo = bits.read_bits(3)
    if lo == 0:
        return 17
    if lo == 1:
        raise Error("InvalidWindowBits")
    return 8 + lo


@always_inline
def distance_alphabet_size(npostfix: Int, ndirect: Int) -> Int:
    """Standard RFC 7932 section 4 distance alphabet size (MAXNBITS = 24)."""
    return NUM_DISTANCE_SHORT_CODES + ndirect + (48 << npostfix)
