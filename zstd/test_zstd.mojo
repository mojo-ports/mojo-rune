# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/tests/rfc8878.rs, src/fse_tests.rs, src/codec_fast_tests.rs, src/huffman.rs and src/block.rs tests
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests ported from upstream. Not ported: streaming Encoder/Decoder tests (std::io adapters), buffer-reuse /
capacity tests and the seq_fast_tests fast-path internals (those paths do not exist in the Mojo port).

Run from the repo root: `pixi run mojo run --Werror -I zstd zstd/test_zstd.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true
from zstd_block import FrameState, _decode_sequences
from zstd_decode import (
    DecodeScratch,
    decompress,
    decompress_into,
    decompress_limit,
    decompress_single_frame,
    decompress_with_limits,
    is_zstd,
    parse_frame_header,
)
from zstd_encode import (
    EncodeOptions,
    EncodeScratch,
    compress,
    compress_with_options,
    compress_with_scratch,
    is_all_same_byte,
    match_len,
)
from zstd_error import DecodeLimits, INT_MAX, error_kind
from zstd_fse import (
    CodeTables,
    FseEntry,
    RevBitReader,
    RevBitWriter,
    fse_from_probs,
    fse_read,
    ll_code_and_extra,
    ml_code_and_extra,
    of_code_and_extra,
    predef_ll,
    predef_ml,
    predef_of,
)
from zstd_huffman import HuffTable
from zstd_xxhash64 import XxHash64, xxhash64


# ---------------------------------------------------------------- helpers
def bytes_of(s: String) -> List[UInt8]:
    var r = List[UInt8]()
    for b in s.as_bytes():
        r.append(b)
    return r^


def rep_str(s: String, n: Int) -> List[UInt8]:
    var r = List[UInt8]()
    for _ in range(n):
        for b in s.as_bytes():
            r.append(b)
    return r^


def extend(mut a: List[UInt8], b: List[UInt8]):
    for x in b:
        a.append(x)


def le32(v: Int) -> List[UInt8]:
    var r = List[UInt8]()
    for i in range(4):
        r.append(UInt8((v >> (8 * i)) & 0xFF))
    return r^


def make_prng_bytes(length: Int, seed_in: UInt64) -> List[UInt8]:
    var seed = seed_in
    var out = List[UInt8]()
    for _ in range(length):
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        out.append(UInt8(seed & 0xFF))
    return out^


def make_skewed_500() -> List[UInt8]:
    var alpha = bytes_of("eeeeeeeeetttttttaaaaaaoooooonnnnnniiiiiiirrrrrssssshhhhdlcu")
    var seed: UInt32 = 0xCAFEBABE
    var out = List[UInt8]()
    for _ in range(500):
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        out.append(alpha[Int(seed) % len(alpha)])
    return out^


def make_skippable(magic: Int, payload: List[UInt8]) -> List[UInt8]:
    var out = le32(magic)
    extend(out, le32(len(payload)))
    extend(out, payload)
    return out^


def push_block_header(mut out: List[UInt8], last: Bool, kind: Int, size: Int):
    var bh = (1 if last else 0) | (kind << 1) | (size << 3)
    out.append(UInt8(bh & 0xFF))
    out.append(UInt8((bh >> 8) & 0xFF))
    out.append(UInt8((bh >> 16) & 0xFF))


def expect_err(src: List[UInt8], kind: String) raises:
    try:
        _ = decompress(src)
    except e:
        assert_equal(error_kind(e), kind)
        return
    assert_true(False, "expected error " + kind)


def expect_err_limit(src: List[UInt8], limit: Int, kind: String) raises:
    try:
        _ = decompress_limit(src, limit)
    except e:
        assert_equal(error_kind(e), kind)
        return
    assert_true(False, "expected error " + kind)


def expect_err_msg(src: List[UInt8], msg: String) raises:
    try:
        _ = decompress(src)
    except e:
        assert_equal(String(e), msg)
        return
    assert_true(False, "expected error " + msg)


def canonical_empty() -> List[UInt8]:
    return [0x28, 0xB5, 0x2F, 0xFD, 0x20, 0x00, 0x01, 0x00, 0x00]


def frame_with_compressed(blk: List[UInt8]) -> List[UInt8]:
    var s: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00]
    push_block_header(s, True, 2, len(blk))
    extend(s, blk)
    return s^


# ---------------------------------------------------------------- xxhash64
def test_xxhash64_known_vectors_and_streaming() raises:
    var PRIME_SEED: UInt64 = 0x9E3779B1
    var empty = List[UInt8]()
    assert_equal(xxhash64(empty, 0), 0xEF46DB3751D8E999)
    assert_equal(xxhash64(empty, PRIME_SEED), 0xAC75FDA2929B17EF)
    assert_equal(xxhash64(bytes_of("abc"), 0), 0x44BC2CF5AD770999)
    assert_equal(xxhash64(bytes_of("hello"), 0), 0x26C7827D889F6DA3)

    var sanity = List[UInt8]()
    var bg: UInt32 = 0x9E3779B1
    for _ in range(222):
        sanity.append(UInt8(bg >> 24))
        bg = bg * bg
    assert_equal(xxhash64(sanity, 0, 0, 1), 0x4FCE394CC88952D8)
    assert_equal(xxhash64(sanity, 0, 0, 14), 0xCFFA8DB881BC3A3D)
    assert_equal(xxhash64(sanity, 0), 0x9DD507880DEBB03D)
    assert_equal(xxhash64(sanity, PRIME_SEED), 0xDC515172B8EE0600)

    var seq = List[UInt8]()
    for i in range(100):
        seq.append(UInt8((i * 37 + 13) & 0xFF))
    assert_equal(xxhash64(seq, 0, 0, 31), 0xE75EF4C7A20167B1)
    assert_equal(xxhash64(seq, 0, 0, 32), 0xF1F274CEAEEE9C72)
    assert_equal(xxhash64(seq, 0, 0, 33), 0xA13F6F362E2E0ABA)
    assert_equal(xxhash64(seq, 0), 0x7D536BF19F02ADAC)

    var steps: List[Int] = [1, 3, 7, 15, 31, 32, 33, 64]
    for step in steps:
        var h = XxHash64(PRIME_SEED)
        var p = 0
        while p < len(sanity):
            h.update(sanity, p, min(p + step, len(sanity)))
            p += step
        assert_equal(h.finish(), 0xDC515172B8EE0600)
        assert_equal(h.checksum(), UInt32(0xB8EE0600))
        h.reset()
        assert_equal(h.finish(), 0xAC75FDA2929B17EF)


# ---------------------------------------------------------------- frames
def test_empty_frame_and_header_parsing() raises:
    var ce = canonical_empty()
    assert_true(is_zstd(ce))
    assert_true(not is_zstd(bytes_of("not zstd")))
    assert_true(compress(List[UInt8](), 3) == ce)
    assert_equal(len(decompress(ce)), 0)

    var parsed = parse_frame_header(ce)
    assert_equal(parsed[1], 6)
    assert_equal(parsed[0].window_size, 0)
    assert_true(parsed[0].has_content_size)
    assert_equal(parsed[0].content_size, 0)
    assert_true(parsed[0].single_segment)
    assert_true(not parsed[0].has_checksum)
    assert_equal(parsed[0].dictionary_id, 0)

    var with_cs = compress_with_options(List[UInt8](), EncodeOptions.new(3).with_checksum(True))
    assert_equal(len(with_cs), 13)
    var tail = List[UInt8]()
    for i in range(9, 13):
        tail.append(with_cs[i])
    assert_true(tail == le32(0x51D8E999))
    assert_equal(len(decompress(with_cs)), 0)

    var unused_bit = ce.copy()
    unused_bit[4] = 0x30
    assert_equal(len(decompress(unused_bit)), 0)
    var reserved_bit = ce.copy()
    reserved_bit[4] = 0x28
    expect_err(reserved_bit, "ReservedHeaderBit")

    var zero_dict: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x21, 0x00, 0x00, 0x01, 0x00, 0x00]
    assert_equal(len(decompress(zero_dict)), 0)
    var nonzero_dict: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x21, 0x07, 0x00, 0x01, 0x00, 0x00]
    expect_err(nonzero_dict, "UnsupportedDictionary")

    var rle_zero: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x20, 0x00, 0x03, 0x00, 0x00, 0x41]
    assert_equal(len(decompress(rle_zero)), 0)


def libzstd_fox_20() -> List[UInt8]:
    return [
        40, 181, 47, 253, 96, 132, 2, 181, 1, 0, 212, 2, 84, 104, 101, 32, 113, 117, 105, 99, 107, 32,
        98, 114, 111, 119, 110, 32, 102, 111, 120, 32, 106, 117, 109, 112, 115, 32, 111, 118, 101, 114,
        32, 116, 104, 101, 32, 108, 97, 122, 121, 32, 100, 111, 103, 46, 32, 1, 0, 165, 10, 43, 85, 6,
    ]


def libzstd_skewed_6() -> List[UInt8]:
    return [
        40, 181, 47, 253, 96, 74, 0, 125, 1, 0, 232, 97, 97, 97, 97, 97, 98, 98, 98, 99, 99, 100, 95,
        101, 102, 102, 102, 103, 103, 104, 95, 105, 106, 106, 106, 107, 107, 108, 95, 95, 6, 32, 208,
        98, 62, 16, 90, 101, 88, 80, 8, 96, 148, 25, 92, 208, 191,
    ]


def libzstd_prose() -> List[UInt8]:
    return [
        40, 181, 47, 253, 32, 162, 221, 2, 0, 100, 3, 97, 108, 112, 104, 97, 32, 98, 101, 116, 97, 32,
        103, 97, 109, 109, 97, 32, 100, 101, 108, 116, 97, 32, 101, 112, 115, 105, 108, 111, 110, 32,
        122, 101, 116, 104, 105, 111, 107, 97, 112, 112, 97, 32, 108, 97, 109, 98, 100, 98, 103, 97,
        109, 109, 97, 13, 0, 107, 216, 162, 41, 226, 86, 39, 226, 112, 65, 84, 14, 78, 24, 192, 82,
        130, 141, 98, 136, 21, 14, 166, 6, 72, 53, 128, 157, 18, 213, 120, 54, 1,
    ]


def libzstd_huff_500() -> List[UInt8]:
    return [
        40, 181, 47, 253, 96, 244, 0, 237, 7, 0, 182, 220, 54, 13, 208, 21, 14, 233, 136, 100, 106, 6,
        73, 13, 0, 224, 34, 49, 0, 50, 0, 49, 0, 21, 110, 21, 25, 89, 142, 169, 62, 118, 83, 143, 34,
        252, 28, 203, 89, 90, 6, 173, 28, 63, 246, 8, 255, 236, 192, 157, 131, 186, 97, 251, 228, 173,
        33, 190, 44, 249, 233, 57, 179, 7, 216, 68, 159, 17, 42, 35, 24, 44, 163, 112, 33, 22, 50, 181,
        93, 36, 155, 229, 9, 46, 51, 10, 235, 241, 174, 64, 222, 74, 193, 231, 50, 23, 187, 139, 146,
        123, 206, 104, 140, 155, 38, 130, 172, 12, 160, 142, 204, 4, 27, 148, 145, 46, 253, 4, 36, 193,
        83, 94, 223, 37, 194, 73, 215, 38, 139, 121, 57, 138, 253, 67, 100, 141, 119, 220, 147, 110,
        195, 65, 186, 78, 224, 203, 106, 157, 159, 201, 39, 216, 135, 21, 176, 207, 111, 156, 131, 34,
        95, 12, 253, 83, 164, 226, 18, 142, 107, 173, 1, 19, 39, 99, 10, 148, 38, 162, 240, 57, 83, 32,
        68, 115, 132, 225, 185, 235, 112, 77, 218, 52, 221, 128, 137, 9, 238, 248, 210, 89, 176, 2,
        227, 127, 204, 69, 112, 194, 97, 16, 10, 119, 116, 243, 127, 68, 19, 69, 55, 38, 202, 7, 10, 0,
        114, 200, 40, 198, 13, 104, 137, 80, 49, 27, 165, 158, 133, 211, 91, 160, 194, 17, 197, 126,
        34, 226, 200, 44, 64, 191, 130, 112, 6,
    ]


def custom_fse_repeat_frame() -> List[UInt8]:
    return [
        40, 181, 47, 253, 0, 0, 92, 2, 0, 32, 65, 66, 67, 68, 2, 168, 81, 16, 99, 140, 49, 198, 24, 99,
        12, 33, 196, 24, 99, 102, 102, 134, 70, 146, 4, 0, 32, 132, 16, 66, 102, 70, 68, 68, 68, 68,
        36, 73, 2, 0, 33, 20, 196, 24, 99, 140, 33, 132, 16, 66, 8, 33, 132, 16, 66, 8, 33, 68, 68, 68,
        68, 68, 68, 68, 68, 36, 9, 0, 0, 184, 0, 224, 46, 17, 53, 0, 0, 0, 1, 252, 4, 14, 8,
    ]


def test_raw_rle_compressed_and_libzstd_vectors() raises:
    var uniform = List[UInt8](length=4096, fill=0x5A)
    var rle_frame = compress(uniform, 0)
    assert_true(len(rle_frame) < 16)
    assert_true(decompress(rle_frame) == uniform)

    var fox = rep_str("The quick brown fox jumps over the lazy dog. ", 20)
    assert_true(decompress(libzstd_fox_20()) == fox)
    var our_fox = compress(fox, 3)
    assert_true(len(our_fox) < len(fox) // 4)
    assert_true(decompress(our_fox) == fox)

    var skewed = rep_str("aaaaabbbccd_eeeeefffggh_iiiiijjjkkl_aaaabbbcc_eeeeffgg_", 6)
    assert_true(decompress(libzstd_skewed_6()) == skewed)

    var prose = bytes_of(
        "alpha beta gamma delta alpha beta epsilon zeta alpha beta gamma alpha delta theta iota alpha beta alpha gamma alpha beta delta kappa lambda alpha beta alpha gamma"
    )
    assert_true(decompress(libzstd_prose()) == prose)
    assert_true(decompress(libzstd_huff_500()) == make_skewed_500())
    assert_true(decompress(custom_fse_repeat_frame()) == bytes_of("ABCDABCDABCDABCDDDDDDDDD"))


def test_repeat_offsets_rfc8878_rules() raises:
    var f: List[UInt8] = [
        40, 181, 47, 253, 0, 0, 213, 0, 0, 80, 65, 66, 67, 68, 69, 70, 71, 72, 120, 121, 6, 0, 47, 0,
        46, 0, 0, 0, 23, 56, 0, 176, 192, 141, 3,
    ]
    assert_true(decompress(f) == bytes_of("ABCDEFGHABCxEFGyyyyxEFyxEyxE"))
    var z: List[UInt8] = [40, 181, 47, 253, 0, 0, 32, 0, 0, 65, 65, 65, 65, 61, 0, 0, 0, 1, 84, 0, 1, 0, 3]
    expect_err(z, "InvalidOffset")


def test_huffman_one_stream_four_stream_fse_weights_and_treeless() raises:
    var fse_huff: List[UInt8] = [
        40, 181, 47, 253, 32, 16, 117, 0, 0, 2, 129, 2, 5, 176, 216, 3, 208, 24, 31, 116, 7, 13, 0,
    ]
    var want1: List[UInt8] = [4, 0, 1, 3, 4, 4, 0, 4, 4, 0, 1, 3, 4, 4, 4, 4]
    assert_true(decompress(fse_huff) == want1)
    var treeless4: List[UInt8] = [
        40, 181, 47, 253, 32, 24, 140, 0, 0, 6, 65, 3, 131, 33, 1, 1, 0, 1, 0, 1, 0, 31, 55, 99, 103,
        0, 53, 0, 0, 131, 128, 0, 143, 41, 0,
    ]
    var want2: List[UInt8] = [4, 4, 4, 4, 4, 0, 4, 4, 4, 1, 4, 4, 4, 3, 4, 4, 0, 3, 4, 1, 4, 4, 4, 4]
    assert_true(decompress(treeless4) == want2)
    var regen5: List[UInt8] = [
        40, 181, 47, 253, 0, 0, 133, 0, 0, 86, 0, 3, 128, 16, 1, 0, 1, 0, 1, 0, 1, 1, 1, 1, 0,
    ]
    expect_err(regen5, "InvalidLiterals")

    var treeless_first: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00, 0x2D, 0x00, 0x00, 0x43, 0x40, 0x00, 0x01, 0x00]
    expect_err(treeless_first, "MissingHuffmanTable")
    var huff_w2: List[UInt8] = [
        0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00, 0x3D, 0x00, 0x00, 0x02, 0xC0, 0x00, 0x80, 0x20, 0x01, 0x00,
    ]
    expect_err(huff_w2, "InvalidHuffmanTable")
    var huff_w222: List[UInt8] = [
        0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00, 0x45, 0x00, 0x00, 0x02, 0x00, 0x01, 0x82, 0x22, 0x20, 0x01, 0x00,
    ]
    expect_err(huff_w222, "InvalidHuffmanTable")
    var repeat_first: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00, 0x25, 0x00, 0x00, 0x00, 0x01, 0xFC, 0x01]
    expect_err(repeat_first, "MissingSequenceTable")


def test_skippable_frames_and_concatenated_multi_frame() raises:
    var skip_lo = make_skippable(0x184D2A50, bytes_of("meta-header"))
    var skip_hi = make_skippable(0x184D2A5F, List[UInt8]())
    var f1 = compress_with_options(bytes_of("first-frame-"), EncodeOptions.new(3).with_checksum(True))
    var f2 = compress(bytes_of("second-frame"), 0)
    assert_equal(len(decompress(skip_lo)), 0)

    var concat = List[UInt8]()
    extend(concat, skip_lo)
    extend(concat, f1)
    extend(concat, skip_hi)
    extend(concat, f2)
    extend(concat, make_skippable(0x184D2A55, bytes_of("tail")))
    assert_true(decompress(concat) == bytes_of("first-frame-second-frame"))

    var out = List[UInt8]()
    var scratch = DecodeScratch()
    var consumed = decompress_single_frame(concat, out, DecodeLimits.default(), scratch)
    assert_true(out == bytes_of("first-frame-"))
    assert_equal(consumed, len(skip_lo) + len(f1))

    var cross = List[UInt8]()
    extend(cross, compress(bytes_of("ABCDEFGH"), 0))
    var hdr: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00]
    extend(cross, hdr)
    var blk: List[UInt8] = [0x08, 0x5A, 0x01, 0x54, 0x01, 0x03, 0x00, 0x08]
    push_block_header(cross, True, 2, len(blk))
    extend(cross, blk)
    expect_err(cross, "InvalidOffset")


def test_round_trip_across_sizes_levels_and_windows() raises:
    var enc_scratch = EncodeScratch()
    var dec_scratch = DecodeScratch()
    var sizes: List[Int] = [
        0, 1, 2, 3, 7, 15, 16, 31, 32, 63, 255, 256, 1023, 1024, 1025, 4096, 16384, 65791,
        65792, 131071, 131072, 131073, 200000,
    ]
    var phrase = bytes_of("rune-zstd/rfc8878/round-trip-payload-0123456789 ")
    for size in sizes:
        var data = List[UInt8]()
        while len(data) < size:
            if (len(data) // 256) % 5 == 4:
                var take = min(64, size - len(data))
                for _ in range(take):
                    data.append(0xCC)
            else:
                var take = min(len(phrase), size - len(data))
                for k in range(take):
                    data.append(phrase[k])
        var opts = EncodeOptions.new(3).with_checksum(size % 2 == 1)
        var comp = List[UInt8]()
        compress_with_scratch(data, opts, comp, enc_scratch)
        var out = List[UInt8]()
        var used = decompress_into(comp, out, DecodeLimits.new(size), dec_scratch)
        assert_equal(used, len(comp))
        assert_true(out == data, "mismatch at size " + String(size))

    var sample = rep_str("alpha-beta-gamma-delta-", 400)
    var levels: List[Int] = [-1, 0, 1, 3, 6, 12, 19, 22, 99]
    for level in levels:
        assert_true(decompress(compress(sample, level)) == sample)

    var noise = make_prng_bytes(140000, 0x123456789ABCDEF0)
    assert_true(decompress(compress(noise, 6)) == noise)

    var small = compress_with_options(sample, EncodeOptions.new(6).with_window_log(10).with_checksum(True))
    var hp = parse_frame_header(small)
    assert_true(not hp[0].single_segment)
    assert_equal(hp[0].window_size, 1024)
    assert_true(decompress(small) == sample)


def test_truncation_bad_checksum_and_bomb_rejection() raises:
    expect_err(List[UInt8](), "UnexpectedEof")
    var junk: List[UInt8] = [1, 2, 3, 4]
    expect_err_msg(junk, "InvalidMagic magic=" + String(0x04030201))

    var payload = rep_str("repeat-me-for-truncation-and-checksum-", 20)
    var frame = compress_with_options(payload, EncodeOptions.new(3).with_checksum(True))
    for cut in range(len(frame)):
        var part = List[UInt8]()
        for i in range(cut):
            part.append(frame[i])
        expect_err(part, "UnexpectedEof")
    for byte_idx in range(len(frame) - 4, len(frame)):
        var bad = frame.copy()
        bad[byte_idx] ^= 1
        expect_err(bad, "ChecksumMismatch")

    var bad_bt: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x20, 0x00, 0x07, 0x00, 0x00]
    expect_err(bad_bt, "InvalidBlockType")
    var bad_ns0: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00, 0x25, 0x00, 0x00, 0x08, 0x41, 0x00, 0x00]
    expect_err(bad_ns0, "InvalidSequences")

    var tiny_fcs: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0xE0]
    extend(tiny_fcs, le32(512 * 1024 * 1024))
    extend(tiny_fcs, le32(0))
    expect_err_limit(tiny_fcs, 1024, "OutputLimitExceeded")
    expect_err(tiny_fcs, "WindowSizeTooLarge")
    var wide = DecodeLimits.new(INT_MAX).with_window_log_max(30)
    try:
        _ = decompress_with_limits(tiny_fcs, wide)
        assert_true(False)
    except e:
        assert_equal(error_kind(e), "UnexpectedEof")

    var win24: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, (24 - 10) << 3, 0x01, 0x00, 0x00]
    var lim23 = DecodeLimits.default().with_window_log_max(23)
    try:
        _ = decompress_with_limits(win24, lim23)
        assert_true(False)
    except e:
        assert_equal(error_kind(e), "WindowSizeTooLarge")

    var rle_bomb: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x50]
    push_block_header(rle_bomb, True, 1, 128 * 1024)
    rle_bomb.append(0)
    expect_err_limit(rle_bomb, 1024, "OutputLimitExceeded")

    # Single compressed block expanding past 128 KiB and past window_size (1024).
    var ok_bits: List[UInt8] = [UInt8(65532 & 0xFF), UInt8(65532 >> 8), 0x04]
    var ok_128k = _make_expand(0x50, 52, ok_bits)
    assert_equal(len(decompress_limit(ok_128k, 256 * 1024)), 128 * 1024)
    var over_bits: List[UInt8] = [UInt8(65533 & 0xFF), UInt8(65533 >> 8), 0x04]
    expect_err_limit(_make_expand(0x50, 52, over_bits), 256 * 1024, "BlockSizeTooLarge")
    var over1k_bits: List[UInt8] = [UInt8(509 & 0xFF), UInt8(((509 >> 8) & 1) | 0x08)]
    expect_err_limit(_make_expand(0x00, 45, over1k_bits), 4096, "BlockSizeTooLarge")

    var empties = List[UInt8]()
    for _ in range(65):
        extend(empties, canonical_empty())
    expect_err(empties, "TooManyFrames")

    var short_fcs: List[UInt8] = [
        0x28, 0xB5, 0x2F, 0xFD, 0x80, 0x00, 4, 0, 0, 0, 0x29, 0x00, 0x00, 0x68, 0x65, 0x6C, 0x6C, 0x6F,
    ]
    expect_err_msg(short_fcs, "ContentSizeMismatch expected=4 actual=5")
    var long_fcs: List[UInt8] = [
        0x28, 0xB5, 0x2F, 0xFD, 0x80, 0x00, 6, 0, 0, 0, 0x29, 0x00, 0x00, 0x68, 0x65, 0x6C, 0x6C, 0x6F,
    ]
    expect_err_msg(long_fcs, "ContentSizeMismatch expected=6 actual=5")


def _make_expand(wd: Int, ml_code: Int, bits: List[UInt8]) -> List[UInt8]:
    var s: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, UInt8(wd)]
    var blk: List[UInt8] = [0x08, 0x41, 0x01, 0x54, 0x01, 0x02, UInt8(ml_code)]
    extend(blk, bits)
    push_block_header(s, True, 2, len(blk))
    extend(s, blk)
    return s^


def _check_blocks(blks: List[List[UInt8]], kind: String) raises:
    for i in range(len(blks)):
        expect_err(frame_with_compressed(blks[i]), kind)


def test_intra_block_overruns_report_format_errors_not_unexpected_eof() raises:
    var outer_trunc: List[UInt8] = [0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00]
    push_block_header(outer_trunc, True, 2, 4)
    outer_trunc.append(0)
    outer_trunc.append(0)
    expect_err(outer_trunc, "UnexpectedEof")

    var lit: List[List[UInt8]] = [
        [],
        [0x04],
        [0x0C, 0x00],
        [0x18, 0x41],
        [0x09],
        [0x02, 0x00],
        [0x0A, 0x00, 0x00],
        [0x0E, 0x00, 0x00, 0x00],
        [0x02, 0x00, 0x01, 0x00],
    ]
    _check_blocks(lit, "InvalidLiterals")

    var hufh: List[List[UInt8]] = [
        [0x02, 0x00, 0x00],
        [0x02, 0x80, 0x00, 0x82, 0x10],
        [0x02, 0x80, 0x00, 0x05, 0x00],
        [0x02, 0x00, 0x01, 0x03, 176, 216, 3],
        [0x02, 0x40, 0x01, 0x04, 176, 216, 3, 0x01],
        [0x02, 0x40, 0x01, 0x04, 176, 216, 3, 0x20],
    ]
    _check_blocks(hufh, "InvalidHuffmanTable")

    var fse: List[List[UInt8]] = [
        [0x02, 0x80, 0x00, 0x01, 0x00],
        [0x00, 0x01, 0x80],
        [0x00, 0x01, 0x80, 0x00],
        [0x00, 0x01, 0x80, 0x10, 0x7E],
    ]
    _check_blocks(fse, "InvalidFseTable")

    var base_zero_jump: List[UInt8] = [
        0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x00, 0x85, 0x00, 0x00, 0x66, 0x00, 0x03, 0x80, 0x10, 0x01,
        0x00, 0x01, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x01, 0x00,
    ]
    var offsets: List[Int] = [14, 16, 18]
    for zo in offsets:
        var zj = base_zero_jump.copy()
        zj[zo] = 0
        expect_err(zj, "InvalidLiterals")

    var seqs: List[List[UInt8]] = [
        [0x00],
        [0x00, 0x80],
        [0x00, 0xFF, 0x00],
        [0x00, 0x01],
        [0x00, 0x01, 0x40],
    ]
    _check_blocks(seqs, "InvalidSequences")

    var mal: List[List[UInt8]] = [
        [0x02, 0x80, 0x00, 0x80, 0x10],
        [0x00, 0x01, 0x00],
        [0x00, 0x01, 0x00, 0x01],
        [0x00, 0x01, 0x54, 16, 1, 0, 0x01],
    ]
    _check_blocks(mal, "MalformedBitstream")


# ---------------------------------------------------------------- fse_tests.rs
def extract_ref(data: List[UInt8], lo: Int, n: Int) -> Int:
    var byte = lo // 8
    var shift = lo % 8
    var v = 0
    var take = min(len(data) - byte, 8)
    for i in range(take):
        v |= Int(data[byte + i]) << (i * 8)
    return (v >> shift) & ((1 << n) - 1)


def test_rev_bit_reader_rejects_empty_and_zero_sentinel() raises:
    var cases: List[List[UInt8]] = [[], [0x00], [0xFF, 0x00], [1, 2, 3, 4, 5, 6, 7, 8, 0]]
    for i in range(len(cases)):
        try:
            _ = RevBitReader(cases[i])
            assert_true(False)
        except e:
            assert_equal(String(e), "MalformedBitstream")


def test_rev_bit_reader_all_sentinels_and_refill_boundaries() raises:
    var widths: List[Int] = [0, 1, 2, 5, 8, 11, 16, 24, 31, 32]
    for length in range(1, 25):
        for shift in range(8):
            var data = List[UInt8](length=length, fill=0)
            for i in range(length - 1):
                data[i] = UInt8((i * 53 + shift * 17) & 0xFF)
            var sentinel = 1 << shift
            data[length - 1] = UInt8(sentinel | ((length * 29) & (sentinel - 1)))
            var br = RevBitReader(data)
            var pos = (length - 1) * 8 + shift
            assert_equal(br.remaining(), pos)
            assert_equal(br.is_empty(), pos == 0)
            assert_equal(br.peek_padded(0), 0)
            assert_equal(br.read_bits(0), 0)
            br.consume(0)
            for step in range(48):
                var w = widths[step % len(widths)]
                if w == 0:
                    assert_equal(br.read_bits(0), 0)
                    continue
                var expected_peek: Int
                if pos >= w:
                    expected_peek = extract_ref(data, pos - w, w)
                elif pos == 0:
                    expected_peek = 0
                else:
                    expected_peek = extract_ref(data, 0, pos) << (w - pos)
                assert_equal(br.peek_padded(w), expected_peek)
                if w <= pos:
                    pos -= w
                    assert_equal(br.read_bits(w), extract_ref(data, pos, w))
                else:
                    try:
                        _ = br.read_bits(w)
                        assert_true(False)
                    except e:
                        assert_equal(String(e), "MalformedBitstream")
                    try:
                        br.consume(w)
                        assert_true(False)
                    except e:
                        assert_equal(String(e), "MalformedBitstream")
                assert_equal(br.remaining(), pos)
            while pos > 0:
                var st = min(pos, 32)
                pos -= st
                assert_equal(br.read_bits(st), extract_ref(data, pos, st))
            assert_true(br.is_empty())
            assert_equal(br.peek_padded(11), 0)
            try:
                _ = br.read_bits(1)
                assert_true(False)
            except e:
                assert_equal(String(e), "MalformedBitstream")


def test_fse_read_matches_from_probs() raises:
    var hdr: List[UInt8] = [0x10, 0x3F]
    var rd = fse_read(hdr, 12, 6)
    assert_equal(rd.accuracy_log, 5)
    assert_equal(rd.consumed, 2)
    assert_equal(len(rd.entries), 32)
    # Predefined tables build and have the expected sizes.
    assert_equal(len(fse_from_probs(predef_ll(), 6)), 64)
    assert_equal(len(fse_from_probs(predef_of(), 5)), 32)
    assert_equal(len(fse_from_probs(predef_ml(), 6)), 64)
    # LL predefined table: first entries of RFC 8878 Appendix (state 0: symbol 0, 4 bits, baseline 0).
    var ll = fse_from_probs(predef_ll(), 6)
    assert_equal(ll[0].symbol, 0)
    assert_equal(ll[0].nb_bits, 4)
    assert_equal(ll[0].baseline, 0)


# ---------------------------------------------------------------- codec_fast_tests.rs
def test_match_len_alignments_mismatches_and_overlap() raises:
    var empty = List[UInt8]()
    assert_equal(match_len(empty, 0, 0, 0), 0)
    var buf = List[UInt8](length=360, fill=0x3C)
    for align in range(33):
        var a = align
        var b = 33 + (align * 3) % 33
        for i in range(360):
            buf[i] = 0x3C
        assert_equal(match_len(buf, a, a, 266), 266)
        assert_equal(match_len(buf, a, b, 266), 266)
        for diff in range(266):
            buf[b + diff] ^= 0x81
            assert_equal(match_len(buf, a, b, 266), diff)
            assert_equal(match_len(buf, a, b, diff), diff)
            buf[b + diff] = 0x3C


def test_is_all_same_byte_alignments_lengths_and_flips() raises:
    var buf = List[UInt8](length=300, fill=0)
    assert_true(is_all_same_byte(buf, 0, 0))
    var fills: List[Int] = [0x00, 0x5A, 0xFF]
    for fill in fills:
        for i in range(300):
            buf[i] = UInt8(fill)
        for start in range(33):
            for length in range(41):
                assert_true(is_all_same_byte(buf, start, start + length))
                for pos in range(length):
                    buf[start + pos] ^= 0x80
                    assert_equal(is_all_same_byte(buf, start, start + length), length == 1)
                    buf[start + pos] = UInt8(fill)


def encode_stream(codes: List[Int], syms: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var out = List[UInt8]()
    var bw = RevBitWriter()
    var i = b - 1
    while i >= a:
        var c = codes[Int(syms[i])]
        bw.write_bits(out, c >> 8, c & 0xFF)
        i -= 1
    bw.finish(out)
    return out^


def encode_four(codes: List[Int], msg: List[UInt8]) -> List[UInt8]:
    var chunk = (len(msg) + 3) // 4
    var n = len(msg)
    var b0 = encode_stream(codes, msg, 0, min(chunk, n))
    var b1 = encode_stream(codes, msg, min(chunk, n), min(chunk * 2, n))
    var b2 = encode_stream(codes, msg, min(chunk * 2, n), min(chunk * 3, n))
    var b3 = encode_stream(codes, msg, min(chunk * 3, n), n)
    var out = List[UInt8]()
    out.append(UInt8(len(b0) & 0xFF))
    out.append(UInt8(len(b0) >> 8))
    out.append(UInt8(len(b1) & 0xFF))
    out.append(UInt8(len(b1) >> 8))
    out.append(UInt8(len(b2) & 0xFF))
    out.append(UInt8(len(b2) >> 8))
    extend(out, b0)
    extend(out, b1)
    extend(out, b2)
    extend(out, b3)
    return out^


def test_huffman_tables_streams_boundaries() raises:
    var table = HuffTable()
    assert_true(table.is_empty())
    var w11: List[Int] = [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    table.build_from_weights(w11)
    assert_equal(table.max_bits, 11)
    var direct: List[UInt8] = [129, 0x11]
    assert_equal(table.read_into(direct), 2)
    assert_equal(table.max_bits, 2)
    var direct_entries = table.entries.copy()
    var none_w = List[Int]()
    try:
        table.build_from_weights(none_w)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidHuffmanTable")
    assert_equal(table.max_bits, 2)
    var fse_hdr: List[UInt8] = [0x04, 0x10, 0x3F, 0x63, 0x04]
    assert_equal(table.read_into(fse_hdr), 5)
    assert_true(table.entries == direct_entries)

    var sets: List[List[Int]] = [[1, 1], [1, 1, 2, 3, 4], [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]]
    for si in range(len(sets)):
        table.build_from_weights(sets[si])
        var codes = table.build_codes()
        var sym_count = len(sets[si]) + 1
        var lens: List[Int] = [0, 1, 2, 3, 7, 8, 9, 15, 16, 17, 63, 64, 65, 257]
        for length in lens:
            var msg = List[UInt8]()
            for i in range(length):
                msg.append(UInt8((i * 7 + 3) % sym_count))
            var enc = encode_stream(codes, msg, 0, len(msg))
            var out = List[UInt8]()
            table.decode_stream(enc, out, length)
            assert_true(out == msg)
        var regens: List[Int] = [6, 7, 8, 9, 10, 11, 12, 13, 31, 32, 33, 63, 64, 65, 200, 513]
        for regen in regens:
            var msg = List[UInt8]()
            for i in range(regen):
                msg.append(UInt8((i * 11 + 5) % sym_count))
            var enc = encode_four(codes, msg)
            var out = List[UInt8]()
            table.decode_four_streams(enc, out, regen)
            assert_true(out == msg)


def test_huffman_rejects_corrupt_and_uninitialized_streams() raises:
    var empty = HuffTable()
    var out = List[UInt8]()
    var one: List[UInt8] = [0x01]
    try:
        empty.decode_stream(one, out, 0)
        assert_true(False)
    except e:
        assert_equal(String(e), "MissingHuffmanTable")
    var table = HuffTable()
    var w: List[Int] = [1, 1]
    table.build_from_weights(w)
    var s_zero: List[UInt8] = [0x00]
    try:
        table.decode_stream(s_zero, out, 0)
        assert_true(False)
    except e:
        assert_equal(String(e), "MalformedBitstream")
    var s_mid: List[UInt8] = [0x02]
    try:
        table.decode_stream(s_mid, out, 1)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidHuffmanTable")
    var s_extra: List[UInt8] = [0x07]
    try:
        table.decode_stream(s_extra, out, 1)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidHuffmanTable")
    var j1: List[UInt8] = [1, 0, 1, 0, 1, 0, 1, 1, 1, 1]
    try:
        table.decode_four_streams(j1, out, 5)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidLiterals")
    var j2: List[UInt8] = [0, 0, 1, 0, 1, 0, 1, 1, 1, 1]
    try:
        table.decode_four_streams(j2, out, 6)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidLiterals")
    var j3: List[UInt8] = [1, 0, 1, 0, 1, 0, 0x07, 0x07, 0x07, 0x00]
    try:
        table.decode_four_streams(j3, out, 6)
        assert_true(False)
    except e:
        assert_equal(String(e), "MalformedBitstream")

    # Unrolled-path style checks: 64-symbol stream with wrong expected counts.
    var t11 = HuffTable()
    var w11: List[Int] = [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    t11.build_from_weights(w11)
    var c11 = t11.build_codes()
    var syms64 = List[UInt8]()
    for i in range(64):
        syms64.append(UInt8(i & 1))
    var s64 = encode_stream(c11, syms64, 0, 64)
    try:
        t11.decode_stream(s64, out, 63)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidHuffmanTable")
    try:
        t11.decode_stream(s64, out, 65)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidHuffmanTable")


def test_encode_decode_roundtrip_and_eof_match_boundaries() raises:
    var cases = List[List[UInt8]]()
    cases.append(List[UInt8]())
    cases.append([0x42])
    cases.append([0x42, 0x42])
    cases.append([0x42, 0x43])
    cases.append(List[UInt8](length=15, fill=0x5A))
    cases.append(List[UInt8](length=16, fill=0x5A))
    cases.append(List[UInt8](length=128, fill=0x5A))
    cases.append(List[UInt8](length=4096, fill=0x5A))
    var flip_first = List[UInt8](length=128, fill=0x5A)
    flip_first[0] = 0x41
    cases.append(flip_first^)
    var flip_last = List[UInt8](length=128, fill=0x5A)
    flip_last[127] = 0x41
    cases.append(flip_last^)
    cases.append(bytes_of("ABCD1!ABCD123456!ABCD1234567890123456!ABCD1234567890123456"))
    var overlap = List[UInt8]()
    overlap.append(0x78)
    for _ in range(600):
        overlap.append(0x61)
    overlap.append(0x79)
    cases.append(overlap^)
    var rle_lit = List[UInt8](length=48, fill=0x52)
    extend(rle_lit, bytes_of("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"))
    cases.append(rle_lit^)
    var state: UInt32 = 0x12345678
    var pseudo = List[UInt8]()
    for _ in range(1024):
        state = state * 1664525 + 1013904223
        pseudo.append(UInt8(state >> 24))
    cases.append(pseudo^)
    var plens: List[Int] = [4, 7, 8, 9, 16, 20, 32, 64]
    for pl in plens:
        var phrase = List[UInt8]()
        for i in range(pl):
            phrase.append(UInt8(97 + i % 23))
        var s = phrase.copy()
        extend(s, bytes_of("###"))
        extend(s, phrase)
        cases.append(s^)
    var levels: List[Int] = [-1, 0, 1, 3, 6, 12, 22]
    for ci in range(len(cases)):
        for level in levels:
            assert_true(decompress(compress(cases[ci], level)) == cases[ci])

    var multi = List[UInt8]()
    for i in range(3072):
        multi.append(0x51 if i % 64 < 32 else UInt8(i % 29))
    var opts = EncodeOptions.new(6).with_window_log(10).with_checksum(True)
    assert_true(decompress(compress_with_options(multi, opts)) == multi)


# ---------------------------------------------------------------- block.rs tests
def rle_seq_section(lit_len: Int, offset: Int, match_len_: Int, extra_zero_bits: Int) -> List[UInt8]:
    var t = CodeTables()
    var ll = ll_code_and_extra(t, lit_len)
    var of = of_code_and_extra(offset + 3)
    var ml = ml_code_and_extra(t, match_len_)
    var section: List[UInt8] = [1, (1 << 6) | (1 << 4) | (1 << 2), UInt8(ll.code), UInt8(of.code), UInt8(ml.code)]
    var bw = RevBitWriter()
    if extra_zero_bits > 0:
        bw.write_bits(section, 0, extra_zero_bits)
    bw.write_bits(section, ll.extra, ll.bits)
    bw.write_bits(section, ml.extra, ml.bits)
    bw.write_bits(section, of.extra, of.bits)
    bw.finish(section)
    return section^


def test_rle_and_periodic_overlap_match_copy() raises:
    var lens: List[Int] = [3, 4, 5, 7, 8, 15, 16, 17, 31, 32, 64, 127, 259, 1024, 4099]
    for offset in range(1, 17):
        var literals = List[UInt8]()
        for i in range(offset):
            literals.append(UInt8((i * 29 + 3) & 0xFF))
        literals.append(0xEE)
        literals.append(0xFF)
        for ml in lens:
            var section = rle_seq_section(offset, offset, ml, 0)
            var state = FrameState()
            var out = List[UInt8]()
            var emitted = _decode_sequences(section, 0, literals, state, 0, 65536, 128 * 1024, 0, INT_MAX, out)
            assert_equal(emitted, offset + ml + 2)
            var expected = List[UInt8]()
            for i in range(offset):
                expected.append(literals[i])
            for k in range(ml):
                expected.append(expected[k])
            expected.append(0xEE)
            expected.append(0xFF)
            assert_true(out == expected)


def test_sequences_reject_trailing_and_truncated_bitstreams() raises:
    var literals: List[UInt8] = [0xAA]
    var state = FrameState()
    var out = List[UInt8]()
    var trailing = rle_seq_section(1, 1, 5, 1)
    try:
        _ = _decode_sequences(trailing, 0, literals, state, 0, 1024, 1024, 0, 1024, out)
        assert_true(False)
    except e:
        assert_equal(String(e), "TrailingBitstream")
    var truncated = rle_seq_section(1, 1, 5, 0)
    while len(truncated) > 5:
        _ = truncated.pop()
    truncated.append(0x01)
    try:
        _ = _decode_sequences(truncated, 0, literals, state, 0, 1024, 1024, 0, 1024, out)
        assert_true(False)
    except e:
        assert_equal(String(e), "MalformedBitstream")
    var zero_sentinel = rle_seq_section(1, 1, 5, 0)
    zero_sentinel[len(zero_sentinel) - 1] = 0
    try:
        _ = _decode_sequences(zero_sentinel, 0, literals, state, 0, 1024, 1024, 0, 1024, out)
        assert_true(False)
    except e:
        assert_equal(String(e), "MalformedBitstream")


def test_sequences_enforce_limits() raises:
    var literals: List[UInt8] = [0x42]
    var section = rle_seq_section(1, 1, 9, 0)
    var state = FrameState()
    var out = List[UInt8]()
    try:
        _ = _decode_sequences(section, 0, literals, state, 0, 1024, 9, 0, 4096, out)
        assert_true(False)
    except e:
        assert_equal(String(e), "BlockSizeTooLarge block_size=10 max_block_size=9")
    out.clear()
    try:
        _ = _decode_sequences(section, 0, literals, state, 0, 1024, 1024, 1000000, 1000009, out)
        assert_true(False)
    except e:
        assert_equal(String(e), "OutputLimitExceeded needed=1000010")
    var unreserved = List[UInt8]()
    var st2 = FrameState()
    var emitted = _decode_sequences(section, 0, literals, st2, 0, 1024, 1024, 1000000, 1000010, unreserved)
    assert_equal(emitted, 10)
    assert_true(unreserved == List[UInt8](length=10, fill=0x42))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
