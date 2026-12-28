# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/huffman.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MP3 bit reader and Huffman tests from upstream `src/mp3/huffman.rs`.

Ported: `bit_reader_reservoir_matches_reference_across_alignments` (as
`test_bit_reader_matches_reference_across_alignments`).

Partly ported: `huffman_root_luts_match_tree_walk_and_bounds` as
`test_huffman_tree_walk_matches_reference_and_bounds`. It checks the tree walk of `decode_sym`
against the bit-at-a-time reference, over every big_values tree and both quad tables, with the
`part3_bits` bounds. Not ported from it:
- The root LUT checks (`LUT_BITS`, `LUT_DEEP_BIT`, `QUAD_A_LUT`, `QUAD_B_LUT`, the per-select LUT
  from `big_values_tree`, and the `lut[prefix]` expectations): `mp3/huffman.mojo` has no root LUT
  (it walks the tree only), and `decode_sym` takes no LUT argument.
- The `Result<_, Mp3Error>` assertions become `assert_raises(contains=<Mp3Error variant name>)`
  or the `-1` "partition ended" return of `decode_sym`.
"""

from std.testing import TestSuite, assert_equal, assert_raises

from rune_audio.mp3.bits import BitReader
from rune_audio.mp3.huffman import LEAF_BIT, decode_sym, huff_tree, tree_id_for_select


def fill_data() -> List[UInt8]:
    """40 bytes: `(i * 73 + 0x2D) mod 256`, as in the Rust test."""
    var d = List[UInt8]()
    for i in range(40):
        d.append(UInt8((i * 73 + 0x2D) & 0xFF))
    return d^


def bit_at(data: List[UInt8], pos: Int) -> Int:
    return (Int(data[pos >> 3]) >> (7 - (pos & 7))) & 1


def read_ref(data: List[UInt8], mut pos: Int, count: Int) -> Int:
    """MSB-first reference read of `count` bits; advances `pos`."""
    var val = 0
    for _ in range(count):
        val = (val << 1) | bit_at(data, pos)
        pos += 1
    return val


def decode_ref(data: List[UInt8], mut pos: Int, end: Int, tree: List[Int], mut left: Int) -> Int:
    """Bit-at-a-time tree walk; returns the symbol, or -1 when the budget or `end` runs out."""
    var idx = 0
    while True:
        var entry = tree[idx]
        if (entry & LEAF_BIT) != 0:
            return entry & 0xFF
        if left == 0 or pos >= end:
            return -1
        if bit_at(data, pos) != 0:
            idx = entry
        else:
            idx += 1
        pos += 1
        left -= 1


def test_bit_reader_matches_reference_across_alignments() raises:
    var data = fill_data()
    var widths = [0, 1, 7, 8, 3, 32, 13, 29, 5, 16, 1, 31, 4, 9, 2]
    for start in range(10):
        var end = start + 247
        var br = BitReader(data.copy(), start, end)
        var pos = start
        for w in widths:
            assert_equal(br.remaining(), end - pos)
            assert_equal(br.read_bits(w), read_ref(data, pos, w))
        br.skip_bits(64)
        br.skip_bits(11)
        pos += 75
        while pos < end:
            assert_equal(br.read_bit(), bit_at(data, pos) != 0)
            pos += 1
        assert_equal(br.remaining(), 0)
        with assert_raises(contains="UnexpectedEof"):
            _ = br.read_bit()
        with assert_raises(contains="UnexpectedEof"):
            br.skip_bits(1)

    # Start past end: an empty reader.
    var empty = BitReader(data.copy(), 12, 5)
    assert_equal(empty.remaining(), 0)
    assert_equal(empty.read_bits(0), 0)
    with assert_raises(contains="UnexpectedEof"):
        _ = empty.read_bits(33)


def check_tree(data: List[UInt8], tree: List[Int]) raises:
    """Tree walk of `decode_sym` against `decode_ref` for several `part3_bits` budgets."""
    for part3 in [0, 1, 5, 8, 9, 15, 64, 200]:
        var br = BitReader(data.copy(), 3, 193)
        var pos = 3
        var read = 0
        var left = part3
        while True:
            var got = decode_sym(br, tree, read, part3)
            var want = decode_ref(data, pos, 193, tree, left)
            assert_equal(got, want)
            assert_equal(br.remaining(), 193 - pos)
            if got < 0:
                break


def test_huffman_tree_walk_matches_reference_and_bounds() raises:
    var data = List[UInt8]()
    for i in range(32):
        data.append(UInt8((i * 131 + 0x5A) & 0xFF))
    for sel in [1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 15, 16, 24]:
        var tree = huff_tree(tree_id_for_select(sel))
        assert_equal(len(tree) > 0, True)
        check_tree(data, tree)
    check_tree(data, huff_tree(100))
    check_tree(data, huff_tree(101))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
