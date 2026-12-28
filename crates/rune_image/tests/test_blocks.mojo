# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/blocks.rs + decoded.rs (validation and geometry)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.lib import ColorGamut
from rune_image.limits import limits_new
from rune_image.blocks import Blocks, astc_format, bc7_format, level_byte_len, BlockFormat, BlockKind
from rune_image.decoded import decoded_from_block_levels, Decoded, Mip, mip_chain_from_mip0, mip_chain_from_mip0_only
from rune_image.mips.dims import mip_count_for, mip_dimensions, select_mip_level_for_size, pick_mip_level_for_size
from rune_image.place import ImageFilter


def levels_for(fmt: BlockFormat, w: Int, h: Int, n: Int) -> List[List[UInt8]]:
    var out = List[List[UInt8]]()
    var cw = w
    var ch = h
    for _ in range(n):
        var len = level_byte_len(fmt, cw, ch)
        var buf = List[UInt8]()
        for _ in range(len):
            buf.append(UInt8(0))
        out.append(buf^)
        cw = max(cw // 2, 1)
        ch = max(ch // 2, 1)
    return out^


def test_mip_geometry() raises:
    assert_equal(mip_count_for(1, 1), 1)
    assert_equal(mip_count_for(8, 2), 4)
    assert_equal(mip_count_for(0, 5), 0)
    var d = mip_dimensions(10, 3, 2)
    assert_equal(d[0], 2)
    assert_equal(d[1], 1)
    assert_equal(select_mip_level_for_size(16, 16, Float32(4.0), Float32(4.0)).value(), 2)


def test_level_byte_len() raises:
    assert_equal(level_byte_len(bc7_format(), 5, 5), 4 * 16)
    assert_equal(level_byte_len(astc_format(5, 4), 10, 9), 2 * 3 * 16)
    assert_equal(level_byte_len(astc_format(3, 3), 4, 4), -1)
    assert_equal(level_byte_len(bc7_format(), 0, 4), -1)


def test_from_blocks_ok() raises:
    var fmt = bc7_format()
    var lv = levels_for(fmt, 8, 8, 4)
    var b = Blocks(fmt, 8, 8, lv^, ColorGamut.DisplayP3, True, False)
    var d = decoded_from_block_levels(b^, limits_new())
    assert_true(d.has_blocks)
    assert_equal(d.mip_count(), 4)
    assert_equal(d.size().value()[0], 8)
    assert_equal(d.decoded_bytes(), (4 + 1 + 1 + 1) * 16)
    assert_true(d.gamut == ColorGamut.DisplayP3)


def test_from_blocks_errors() raises:
    var fmt = bc7_format()
    var caught = False
    try:
        _ = decoded_from_block_levels(Blocks(fmt, 8, 8, List[List[UInt8]](), ColorGamut.Srgb, False, False), limits_new())
    except e:
        caught = True
        assert_true("at least one mip level" in String(e))
    assert_true(caught)
    caught = False
    try:
        var lv = levels_for(fmt, 8, 8, 1)
        lv[0].append(UInt8(0))
        _ = decoded_from_block_levels(Blocks(fmt, 8, 8, lv^, ColorGamut.Srgb, False, False), limits_new())
    except e:
        caught = True
        assert_true("expected 64" in String(e))
    assert_true(caught)
    caught = False
    try:
        _ = decoded_from_block_levels(Blocks(astc_format(3, 3), 8, 8, levels_for(bc7_format(), 8, 8, 1), ColorGamut.Srgb, False, False), limits_new())
    except e:
        caught = True
        assert_true("unsupported block format: Astc { w: 3, h: 3 }" in String(e))
    assert_true(caught)


def test_mip_chain_single_level() raises:
    var m = Mip(4, 4, List[UInt8](length=64, fill=UInt8(0)))
    var c = mip_chain_from_mip0_only(m^)
    assert_equal(c.len(), 1)
    assert_false(c.get(1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
