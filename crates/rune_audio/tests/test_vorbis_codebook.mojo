# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/codebook.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis codebook tests (part 153.24): the inline test of `vorbis/codebook.rs`.

Deviations from upstream `vorbis/codebook.rs`:
- The port has no 10-bit lookup table (`build_lut`); `huffman_decode` walks the trie bit by bit. The
  test therefore checks the trie decoder against an independent bit-by-bit reference walk, which is
  the same comparison the upstream test makes against its LUT fast path.
- `Result<Option<u32>>` is `Int` with -1 for `None` (end of data); errors raise `Error`.
"""

from std.testing import TestSuite, assert_equal

from rune_audio.vorbis.bits import BitReader
from rune_audio.vorbis.codebook import huffman_decode, huffman_from_lengths


def walk_ref(nodes: List[Int], mut reader: BitReader) -> Int:
    """Reference walk over the flattened trie: the next symbol, or -1 at end of data."""
    var cursor = 0
    while True:
        var bit = reader.read_bit_or_eof()
        if bit < 0:
            return -1
        var nxt = nodes[2 * cursor + bit]
        if nxt < 0:
            return -nxt - 1
        cursor = nxt


def test_huffman_lut_matches_trie_walk_for_deep_and_single_trees() raises:
    var lengths: List[Int] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 16]
    var tree = huffman_from_lengths(lengths)
    var data: List[UInt8] = [
        0x00, 0x80, 0x00, 0xFF, 0x55, 0xAA, 0x01, 0x00, 0x00, 0x00, 0x80, 0x7F, 0x3C, 0xC3,
        0x0F, 0xF0, 0x12,
    ]
    var r_fast = BitReader(data.copy(), 0)
    var r_ref = BitReader(data.copy(), 0)
    while True:
        var got = huffman_decode(tree, r_fast)
        var exp = walk_ref(tree.nodes, r_ref)
        assert_equal(got, exp)
        if got < 0:
            break

    var single = huffman_from_lengths([0, 0, 1, 0])
    var rs = BitReader([UInt8(0x5A), UInt8(0xC3)], 0)
    for _ in range(16):
        assert_equal(huffman_decode(single, rs), 2)
    assert_equal(huffman_decode(single, rs), -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
