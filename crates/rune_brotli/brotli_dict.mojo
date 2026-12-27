# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/dict.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 7932 Appendix A static dictionary (122,784 bytes) and Appendix B transforms (121 entries).

The dictionary payload lives in `brotli_dict_data.mojo` as a hex string literal (the Rust crate uses
`include_bytes!("dict.bin")`). Transforms are `(prefix_offset, kind, suffix_offset)`:
`0` Identity, `1..=9` OmitLast1..9, `10` FermentFirst, `11` FermentAll, `12..=20` OmitFirst1..9.
"""

from rune_brotli.brotli_dict_data import DICTIONARY_HEX

comptime MIN_WORD_LEN: Int = 4
comptime MAX_WORD_LEN: Int = 24
# Maximum transformed dictionary word length is 37 bytes (24-byte base + 13-byte affixes).
comptime MAX_TRANSFORMED_WORD_LEN: Int = 40

comptime NUM_TRANSFORMS: Int = 121
comptime KIND_OMIT_LAST_MAX: Int = 9
comptime KIND_FERMENT_FIRST: Int = 10
comptime KIND_FERMENT_ALL: Int = 11
comptime KIND_OMIT_FIRST_1: Int = 12


def offsets_by_len() -> List[Int]:
    return [
        0, 0, 0, 0, 0, 4_096, 9_216, 21_504, 35_840, 44_032, 53_248, 63_488, 74_752, 87_040, 93_696,
        100_864, 104_704, 106_752, 108_928, 113_536, 115_968, 118_528, 119_872, 121_280, 122_016,
    ]


def size_bits_by_len() -> List[Int]:
    return [0, 0, 0, 0, 10, 10, 11, 11, 10, 10, 10, 10, 10, 9, 9, 8, 7, 7, 8, 7, 7, 6, 6, 5, 5]


def prefix_suffix() -> List[UInt8]:
    return [
        0x00, 0x20, 0x00, 0x2c, 0x20, 0x00, 0x20, 0x6f, 0x66, 0x20, 0x74, 0x68, 0x65, 0x20, 0x00, 0x20,
        0x6f, 0x66, 0x20, 0x00, 0x73, 0x20, 0x00, 0x2e, 0x00, 0x20, 0x61, 0x6e, 0x64, 0x20, 0x00, 0x20,
        0x69, 0x6e, 0x20, 0x00, 0x22, 0x00, 0x20, 0x74, 0x6f, 0x20, 0x00, 0x22, 0x3e, 0x00, 0x0a, 0x00,
        0x2e, 0x20, 0x00, 0x5d, 0x00, 0x20, 0x66, 0x6f, 0x72, 0x20, 0x00, 0x20, 0x61, 0x20, 0x00, 0x20,
        0x74, 0x68, 0x61, 0x74, 0x20, 0x00, 0x27, 0x00, 0x20, 0x77, 0x69, 0x74, 0x68, 0x20, 0x00, 0x20,
        0x66, 0x72, 0x6f, 0x6d, 0x20, 0x00, 0x20, 0x62, 0x79, 0x20, 0x00, 0x28, 0x00, 0x2e, 0x20, 0x54,
        0x68, 0x65, 0x20, 0x00, 0x20, 0x6f, 0x6e, 0x20, 0x00, 0x20, 0x61, 0x73, 0x20, 0x00, 0x20, 0x69,
        0x73, 0x20, 0x00, 0x69, 0x6e, 0x67, 0x20, 0x00, 0x0a, 0x09, 0x00, 0x3a, 0x00, 0x65, 0x64, 0x20,
        0x00, 0x3d, 0x22, 0x00, 0x20, 0x61, 0x74, 0x20, 0x00, 0x6c, 0x79, 0x20, 0x00, 0x2c, 0x00, 0x3d,
        0x27, 0x00, 0x2e, 0x63, 0x6f, 0x6d, 0x2f, 0x00, 0x2e, 0x20, 0x54, 0x68, 0x69, 0x73, 0x20, 0x00,
        0x20, 0x6e, 0x6f, 0x74, 0x20, 0x00, 0x65, 0x72, 0x20, 0x00, 0x61, 0x6c, 0x20, 0x00, 0x66, 0x75,
        0x6c, 0x20, 0x00, 0x69, 0x76, 0x65, 0x20, 0x00, 0x6c, 0x65, 0x73, 0x73, 0x20, 0x00, 0x65, 0x73,
        0x74, 0x20, 0x00, 0x69, 0x7a, 0x65, 0x20, 0x00, 0xc2, 0xa0, 0x00, 0x6f, 0x75, 0x73, 0x20, 0x00,
    ]


def transforms() -> List[Int]:
    """The 121 transforms, flattened as (prefix_off, kind, suffix_off) triples."""
    return [
        0, 0, 0, 0, 0, 1, 1, 0, 1, 0, 12, 0, 0, 10, 1, 0, 0, 9,
        1, 0, 0, 20, 0, 1, 0, 0, 15, 0, 10, 0, 0, 0, 25, 0, 13, 0,
        0, 1, 0, 3, 0, 1, 0, 0, 3, 1, 10, 1, 0, 0, 31, 0, 0, 38,
        12, 0, 1, 0, 0, 36, 0, 0, 23, 0, 0, 43, 0, 0, 46, 0, 3, 0,
        0, 0, 51, 0, 0, 53, 0, 14, 0, 0, 2, 0, 0, 0, 59, 0, 0, 63,
        1, 10, 0, 0, 0, 48, 23, 0, 0, 1, 0, 3, 0, 15, 0, 0, 0, 72,
        0, 0, 70, 0, 0, 79, 0, 0, 86, 0, 16, 0, 0, 17, 0, 9, 0, 0,
        0, 4, 0, 0, 0, 93, 0, 11, 0, 0, 0, 100, 0, 0, 105, 0, 0, 110,
        0, 7, 0, 0, 1, 115, 0, 0, 120, 0, 0, 123, 1, 0, 48, 0, 0, 125,
        0, 20, 0, 0, 18, 0, 0, 6, 0, 0, 0, 91, 0, 10, 3, 0, 8, 0,
        0, 0, 132, 0, 0, 137, 9, 0, 15, 0, 5, 0, 0, 9, 0, 1, 10, 3,
        0, 10, 36, 23, 0, 91, 0, 11, 1, 0, 10, 43, 0, 0, 129, 1, 0, 23,
        146, 0, 0, 9, 0, 6, 0, 10, 70, 0, 0, 152, 0, 0, 141, 23, 0, 1,
        0, 10, 91, 0, 10, 23, 0, 0, 160, 1, 0, 129, 0, 0, 166, 1, 11, 1,
        0, 0, 170, 1, 11, 0, 0, 0, 143, 0, 11, 36, 0, 10, 48, 1, 0, 91,
        0, 0, 174, 1, 10, 48, 0, 0, 179, 0, 0, 184, 0, 11, 70, 0, 0, 190,
        1, 10, 23, 0, 11, 43, 1, 0, 143, 0, 10, 141, 0, 0, 195, 0, 11, 23,
        200, 0, 0, 1, 0, 141, 0, 10, 129, 0, 11, 129, 0, 0, 203, 0, 11, 3,
        0, 10, 143, 1, 10, 141, 1, 11, 129, 1, 11, 3, 0, 11, 141, 0, 11, 91,
        0, 11, 48, 1, 11, 23, 0, 11, 143, 1, 11, 48, 1, 10, 129, 1, 11, 143,
        1, 10, 143,
    ]


struct DictTables(Movable):
    """Runtime copies of the dictionary tables, built once per decompression."""

    var offsets: List[Int]
    var size_bits: List[Int]
    var prefix_suffix: List[UInt8]
    var transforms: List[Int]

    def __init__(out self):
        self.offsets = offsets_by_len()
        self.size_bits = size_bits_by_len()
        self.prefix_suffix = prefix_suffix()
        self.transforms = transforms()


@always_inline
def _hexval(c: UInt8) -> Int:
    return Int((c & 0xF) + 9 * (c >> 6))


@always_inline
def dict_byte(idx: Int) -> UInt8:
    var s = DICTIONARY_HEX.as_bytes()
    return UInt8((_hexval(s[idx * 2]) << 4) | _hexval(s[idx * 2 + 1]))


def _copy_cstr(t: DictTables, mut dst: List[UInt8], idx_in: Int, offset: Int) -> Int:
    var idx = idx_in
    var i = offset
    while i < len(t.prefix_suffix):
        var byte = t.prefix_suffix[i]
        if byte == 0:
            break
        dst[idx] = byte
        idx += 1
        i += 1
    return idx


def _ferment_char(mut dst: List[UInt8], start: Int, end: Int) -> Int:
    """Case-folds one UTF-8 character at `dst[start..end]`; returns its width."""
    var first = dst[start]
    if first < 0xC0:
        if first >= 97 and first <= 122:
            dst[start] = first ^ 32
        return 1
    if first < 0xE0:
        if end - start >= 2:
            dst[start + 1] ^= 32
        return 2
    if end - start >= 3:
        dst[start + 2] ^= 5
    return 3


def _apply_transform(
    t: DictTables, mut dst: List[UInt8], word: List[UInt8], prefix_off: Int, kind: Int, suffix_off: Int
) -> Int:
    var idx = _copy_cstr(t, dst, 0, prefix_off)
    var wlen = len(word)
    var skip = 0
    if kind >= KIND_OMIT_FIRST_1:
        skip = min(kind - (KIND_OMIT_FIRST_1 - 1), wlen)
    var trim = 0
    if kind >= 1 and kind <= KIND_OMIT_LAST_MAX:
        trim = min(kind, wlen - skip)
    var core_len = wlen - trim - skip
    var word_start = idx
    for i in range(core_len):
        dst[idx + i] = word[skip + i]
    idx += core_len

    if kind == KIND_FERMENT_FIRST and core_len != 0:
        _ = _ferment_char(dst, word_start, idx)
    elif kind == KIND_FERMENT_ALL:
        var pos = word_start
        while pos < idx:
            pos += _ferment_char(dst, pos, idx)

    return _copy_cstr(t, dst, idx, suffix_off)


def decode_word(t: DictTables, word_len: Int, word_id: Int, mut dst: List[UInt8]) raises -> Int:
    """Decodes and transforms a static-dictionary word of length `word_len` (4..=24) into `dst`
    (a list of at least MAX_TRANSFORMED_WORD_LEN bytes); returns the number of emitted bytes."""
    var shift = t.size_bits[word_len]
    var word_idx = word_id & ((1 << shift) - 1)
    var transform_id = word_id >> shift
    if transform_id >= NUM_TRANSFORMS:
        raise Error("InvalidTransform")
    var start = t.offsets[word_len] + word_idx * word_len
    var word = List[UInt8](length=word_len, fill=0)
    for i in range(word_len):
        word[i] = dict_byte(start + i)
    if transform_id == 0:
        for i in range(word_len):
            dst[i] = word[i]
        return word_len
    return _apply_transform(
        t, dst, word, t.transforms[transform_id * 3], t.transforms[transform_id * 3 + 1], t.transforms[transform_id * 3 + 2]
    )
