# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/mask_cache/codec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Version and shape checks for the persistent mask-cache wire reader."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_raster.atlas.mask_cache.codec import decode, decode_or_empty
from rune_text_raster.atlas.mask_cache.mod import ENTRY_BYTES, FORMAT, KEY_BYTES, StableKey
from rune_text_raster.shared.glyph_key import GlyphKey


def _u32(mut out: List[UInt8], value: UInt32):
    for shift in range(0, 32, 8):
        out.append(UInt8((value >> UInt32(shift)) & UInt32(0xFF)))


def _u64(mut out: List[UInt8], value: UInt64):
    for shift in range(0, 64, 8):
        out.append(UInt8((value >> UInt64(shift)) & UInt64(0xFF)))


def _key_bytes(mut out: List[UInt8], stable: StableKey):
    var key = stable.key
    _u64(out, key.font)
    _u64(out, key.coords)
    _u32(out, key.index())
    _u32(out, key.glyph())
    _u32(out, key.size)
    _u32(out, key.dilation)
    out.append(key.subpx())
    out.append(key.subpy())
    out.append(key.apple())
    out.append(key.skew())
    out.append(UInt8(key.bold()))
    out.append(UInt8(key.color()))
    out.append(0)
    out.append(0)


def _header(stamp: UInt64, count: UInt32) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(0x52))
    out.append(UInt8(0x55))
    out.append(UInt8(0x4E))
    out.append(UInt8(0x45))
    out.append(UInt8(0x4D))
    out.append(UInt8(0x53))
    out.append(UInt8(0x4B))
    out.append(UInt8(0x31))
    _u32(out, FORMAT)
    _u64(out, stamp)
    _u32(out, count)
    return out^


def _key(font: UInt64, glyph: UInt32) -> StableKey:
    var key = GlyphKey.new(
        font,
        UInt32(0),
        glyph,
        UInt32(16),
        UInt64(0),
        UInt8(1),
        UInt8(0),
        UInt32(0),
        UInt8(0),
        UInt8(0),
        False,
    )
    return StableKey.of(key, font)


def test_decode_accepts_blank_and_colour_payloads_with_exact_stamp() raises:
    var stamp = UInt64(0x1122334455667788)
    var bytes = _header(stamp, 2)
    _key_bytes(bytes, _key(UInt64(7), UInt32(65)))
    _u32(bytes, UInt32(0))
    _u32(bytes, UInt32(0))
    _u32(bytes, UInt32(0))
    _u32(bytes, UInt32(0))
    _key_bytes(bytes, StableKey.color(_key(UInt64(9), UInt32(66)).key, UInt64(99)))
    _u32(bytes, UInt32(0x40000001))
    _u32(bytes, UInt32(1))
    _u32(bytes, UInt32(2))
    _u32(bytes, UInt32(3))
    bytes.append(1)
    bytes.append(2)
    bytes.append(3)
    bytes.append(4)

    var cache = decode(bytes, Optional[UInt64](stamp))
    assert_true(Bool(cache))
    assert_equal(cache.value().len(), 2)
    assert_true(cache.value().color)
    var expected = List[UInt8]()
    expected.append(1)
    expected.append(2)
    expected.append(3)
    expected.append(4)
    assert_equal(cache.value().data, expected)


def test_decode_rejects_wrong_stamp_version_truncation_and_trailing_data() raises:
    var stamp = UInt64(18)
    var valid = _header(stamp, 0)
    assert_false(Bool(decode(valid, None)))
    assert_false(Bool(decode(valid, Optional[UInt64](19))))

    var wrong_format = valid.copy()
    wrong_format[8] = UInt8(3)
    assert_false(Bool(decode(wrong_format, Optional[UInt64](stamp))))

    var truncated = valid.copy()
    truncated[20] = UInt8(1)
    assert_false(Bool(decode(truncated, Optional[UInt64](stamp))))

    valid.append(0)
    assert_false(Bool(decode(valid, Optional[UInt64](stamp))))
    assert_true(decode_or_empty(valid, Optional[UInt64](stamp)).is_empty())


def test_decode_drops_poisoned_masks_and_rejects_oversized_rectangles() raises:
    var stamp = UInt64(5)
    var poisoned = _header(stamp, 1)
    _key_bytes(poisoned, _key(UInt64(12), UInt32(1)))
    _u32(poisoned, UInt32(0x80000001))
    _u32(poisoned, UInt32(1))
    _u32(poisoned, UInt32(0))
    _u32(poisoned, UInt32(0))
    poisoned.append(0)
    var cache = decode(poisoned, Optional[UInt64](stamp))
    assert_true(Bool(cache))
    assert_true(cache.value().is_empty())

    var oversized = _header(stamp, 1)
    _key_bytes(oversized, _key(UInt64(12), UInt32(1)))
    _u32(oversized, UInt32(2049))
    _u32(oversized, UInt32(1))
    _u32(oversized, UInt32(0))
    _u32(oversized, UInt32(0))
    assert_false(Bool(decode(oversized, Optional[UInt64](stamp))))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
