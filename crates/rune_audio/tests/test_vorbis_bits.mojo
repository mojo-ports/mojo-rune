# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/bits.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis bit reader tests (part 153.23): the two inline tests of `vorbis/bits.rs`.

Deviations from upstream `vorbis/bits.rs` tests:
- The port's `BitReader` is position-based (no 64-bit reservoir), so the reservoir-internal checks
  are translated to observable behaviour: `peek_u8` is a copy + `read_bits(8)`, `consume_buffered(n)`
  is `consume(n)`, and the cached-bit count `bits == 5` is the remaining bit count (`total - pos`),
  checked by reading from a copy.
- Errors are raised as `Error("<variant text>")`; `assert_raises(contains=...)` checks the variant.
- `read_bit_or_eof` returns -1 at end of data (Rust `None`).
"""

from std.testing import TestSuite, assert_equal, assert_raises

from rune_audio.vorbis.bits import BitReader


def make_data() -> List[UInt8]:
    """80 bytes, `data[i] = i * 59 + 0xA3` (mod 256), as in the upstream test."""
    var data = List[UInt8](capacity=80)
    for i in range(80):
        data.append(UInt8((i * 59 + 0xA3) & 0xFF))
    return data^


def read_ref(data: List[UInt8], mut bit_pos: Int, count: Int) -> Int:
    """Reference LSB-first bit reader: `count` bits starting at `bit_pos`, advancing it."""
    var acc = 0
    for shift in range(count):
        var bit = (Int(data[bit_pos >> 3]) >> (bit_pos & 7)) & 1
        acc |= bit << shift
        bit_pos += 1
    return acc


def test_bit_reader_reservoir_matches_reference_across_widths_and_tail() raises:
    var data = make_data()
    var br = BitReader(data.copy(), 3)
    var pos = 24
    with assert_raises(contains="InvalidPacket"):
        _ = br.read_bits(33)
    for w in range(33):
        var exp = read_ref(data, pos, w)
        assert_equal(br.read_bits(w), exp)

    var clone = br.copy()
    var exp17 = read_ref(data, pos, 17)
    assert_equal(clone.read_bits(17), exp17)
    pos -= 17
    var exp17b = read_ref(data, pos, 17)
    assert_equal(br.read_bits(17), exp17b)

    var total = len(data) * 8
    while total - pos >= 8:
        var exp8 = read_ref(data, pos, 8)
        var peek = br.copy()
        assert_equal(peek.read_bits(8), exp8)
        # Net effect of the upstream peek (8 bits) followed by `pos -= 5` and consume_buffered(3).
        br.consume(3)
        pos -= 5

    with assert_raises(contains="UnexpectedEof"):
        var tail = br.copy()
        _ = tail.read_bits(8)
    while pos < total:
        var exp1 = read_ref(data, pos, 1)
        assert_equal(br.read_bit_or_eof(), exp1)
    assert_equal(br.read_bit_or_eof(), -1)
    with assert_raises(contains="UnexpectedEof"):
        _ = br.read_bits(1)

    var past = BitReader(data.copy(), len(data) + 5)
    assert_equal(past.read_bit_or_eof(), -1)
    with assert_raises(contains="UnexpectedEof"):
        _ = past.read_bits(8)


def test_read_bits_drains_tail_on_eof_while_peek_preserves_it() raises:
    var data = List[UInt8]()
    data.append(0xFE)
    data.append(0xFF)
    data.append(0xFF)
    var br = BitReader(data.copy(), 0)
    assert_equal(br.read_bits(19), 0x7_FFFE)
    # Five bits remain; a failed read must not consume them.
    with assert_raises(contains="InvalidPacket"):
        _ = br.read_bits(33)
    with assert_raises(contains="UnexpectedEof"):
        var tail = br.copy()
        _ = tail.read_bits(8)
    var probe = br.copy()
    assert_equal(probe.read_bits(5), 0b1_1111)

    with assert_raises(contains="UnexpectedEof"):
        _ = br.read_bits(8)
    # The EOF drain moved the position to the end of the data.
    assert_equal(br.read_bit_or_eof(), -1)
    with assert_raises(contains="UnexpectedEof"):
        _ = br.read_bits(1)
    assert_equal(br.read_bits(0), 0)

    var short_data = List[UInt8]()
    short_data.append(0xAA)
    short_data.append(0x55)
    var short = BitReader(short_data.copy(), 0)
    with assert_raises(contains="UnexpectedEof"):
        _ = short.read_bits(20)
    assert_equal(short.read_bit_or_eof(), -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
