# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8l/transform_tests.rs and transform_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported VP8L transform unit tests (4 + 5). Run: `pixi run mojo run --Werror -I webp webp/test_webp_transform.mojo`.
Deviation: the SWAR pair helpers (`add_pixels2`, `average2_2`) have no Mojo equivalent, so that test checks the
scalar `add_pixels`/`average2` against per-channel arithmetic instead."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.webp_vp8l_transform import (
    OPAQUE_BLACK,
    TRANSFORM_PREDICTOR,
    TRANSFORM_SUBTRACT_GREEN,
    Transform,
    add_pixels,
    average2,
    chan,
    clamp_add_subtract_full,
    clamp_add_subtract_half,
    color_transform_delta,
    inverse_color_indexing,
    inverse_cross_color,
    inverse_predictor,
    inverse_subtract_green,
    s8,
    select_predictor,
    subsample_size,
    tile_end,
)


def next_u32(mut state: UInt64) -> UInt32:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return UInt32((x >> 16) & 0xFFFFFFFF)


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt32:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return UInt32((x >> 16) & 0xFFFFFFFF)


def make_pixels(count: Int, seed: UInt64) -> List[UInt32]:
    var r = Rng(seed | 1)
    var out = List[UInt32]()
    for _ in range(count):
        out.append(r.next())
    return out^


def px(r: Int, g: Int, b: Int, a: Int) -> UInt32:
    return UInt32(r & 255) | (UInt32(g & 255) << 8) | (UInt32(b & 255) << 16) | (UInt32(a & 255) << 24)


def fill_px(n: Int, p: UInt32) -> List[UInt32]:
    return List[UInt32](length=n, fill=p)


def ref_inverse_predictor(
    mut pixels: List[UInt32], width: Int, height: Int, sb: Int, block_w: Int, data: List[UInt32]
) -> Bool:
    """True when Ok, False for InvalidBitstream."""
    if width == 0 or height == 0:
        return True
    pixels[0] = add_pixels(pixels[0], OPAQUE_BLACK)
    for x in range(1, width):
        pixels[x] = add_pixels(pixels[x], pixels[x - 1])
    for y in range(1, height):
        var row = y * width
        pixels[row] = add_pixels(pixels[row], pixels[row - width])
        var mode_row = (y >> sb) * block_w
        for x in range(1, width):
            var idx = row + x
            var mode = chan(data[mode_row + (x >> sb)], 1)
            var left = pixels[idx - 1]
            var top = pixels[idx - width]
            var top_right = pixels[idx - width + 1]
            var top_left = pixels[idx - width - 1]
            var pred: UInt32
            if mode == 0:
                pred = OPAQUE_BLACK
            elif mode == 1:
                pred = left
            elif mode == 2:
                pred = top
            elif mode == 3:
                pred = top_right
            elif mode == 4:
                pred = top_left
            elif mode == 5:
                pred = average2(average2(left, top_right), top)
            elif mode == 6:
                pred = average2(left, top_left)
            elif mode == 7:
                pred = average2(left, top)
            elif mode == 8:
                pred = average2(top_left, top)
            elif mode == 9:
                pred = average2(top, top_right)
            elif mode == 10:
                pred = average2(average2(left, top_left), average2(top, top_right))
            elif mode == 11:
                pred = select_predictor(left, top, top_left)
            elif mode == 12:
                pred = clamp_add_subtract_full(left, top, top_left)
            elif mode == 13:
                pred = clamp_add_subtract_half(average2(left, top), top_left)
            else:
                return False
            pixels[idx] = add_pixels(pixels[idx], pred)
    return True


def run_pred(mut pixels: List[UInt32], w: Int, h: Int, sb: Int, bw: Int, data: List[UInt32]) raises -> Bool:
    try:
        inverse_predictor(pixels, w, h, sb, bw, data)
    except e:
        assert_equal(String(e), "InvalidBitstream")
        return False
    return True


def ref_inverse_cross_color(
    mut pixels: List[UInt32], width: Int, height: Int, sb: Int, block_w: Int, data: List[UInt32]
):
    for y in range(height):
        var row = y * width
        var tile_row = (y >> sb) * block_w
        for x in range(width):
            var cte = data[tile_row + (x >> sb)]
            var g_to_r = s8(chan(cte, 2))
            var g_to_b = s8(chan(cte, 1))
            var r_to_b = s8(chan(cte, 0))
            var p = pixels[row + x]
            var gs = s8(chan(p, 1))
            var r = (chan(p, 0) + color_transform_delta(g_to_r, gs)) & 255
            var b = (chan(p, 2) + color_transform_delta(g_to_b, gs) + color_transform_delta(r_to_b, s8(r))) & 255
            pixels[row + x] = px(r, chan(p, 1), b, chan(p, 3))


def test_predictor_matches_scalar_across_modes_and_dimensions() raises:
    var widths: List[Int] = [1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 33]
    var heights: List[Int] = [1, 2, 3, 5, 9]
    var seed = Rng(0x123456789ABCDEF1)
    for sb in range(11):
        for w in widths:
            var bw = subsample_size(w, sb)
            for h in heights:
                var bh = subsample_size(h, sb)
                var base = make_pixels(w * h, UInt64(seed.next()))
                for mode in range(14):
                    var tiles = fill_px(bw * bh, px(0xAA, mode, 0x55, 0xFF))
                    var got = base.copy()
                    var expected = base.copy()
                    assert_true(run_pred(got, w, h, sb, bw, tiles))
                    assert_true(ref_inverse_predictor(expected, w, h, sb, bw, tiles))
                    assert_true(got == expected)
                var mixed = make_pixels(bw * bh, UInt64(seed.next()))
                for i in range(len(mixed)):
                    var p = mixed[i]
                    mixed[i] = px(chan(p, 0), chan(p, 1) % 14, chan(p, 2), chan(p, 3))
                var got = base.copy()
                var expected = base.copy()
                assert_true(run_pred(got, w, h, sb, bw, mixed))
                assert_true(ref_inverse_predictor(expected, w, h, sb, bw, mixed))
                assert_true(got == expected)


def test_predictor_right_edge_wrap_uses_updated_row_start() raises:
    var orig = make_pixels(10, 0xFEEDFACE)
    var tiles: List[UInt32] = [px(0, 0, 0, 255), px(0, 3, 0, 255)]
    var got = orig.copy()
    assert_true(run_pred(got, 5, 2, 2, 2, tiles))
    var expected_row0 = add_pixels(orig[5], add_pixels(orig[0], OPAQUE_BLACK))
    assert_equal(got[5], expected_row0)
    assert_equal(got[9], add_pixels(orig[9], expected_row0))
    for sb in range(5):
        for w in [2, 3, 4, 5, 9]:
            var bw = subsample_size(w, sb)
            var bh = subsample_size(3, sb)
            var base = make_pixels(w * 3, UInt64((sb + 1) * 97 + w))
            for mode in range(14):
                var data = fill_px(bw * bh, px(0, mode, 0, 255))
                var actual = base.copy()
                var expected = base.copy()
                assert_true(run_pred(actual, w, 3, sb, bw, data))
                assert_true(ref_inverse_predictor(expected, w, 3, sb, bw, data))
                assert_true(actual == expected)


def test_predictor_invalid_mode_order_and_unreachable_tiles() raises:
    var bads: List[Int] = [14, 255]
    var cases: List[List[Int]] = [[2, 9, 5, 1, 1], [0, 5, 3, 2, 4], [3, 17, 9, 0, 2]]
    for bad in bads:
        for c in cases:
            var sb = c[0]
            var w = c[1]
            var h = c[2]
            var bw = subsample_size(w, sb)
            var bh = subsample_size(h, sb)
            var tiles = fill_px(bw * bh, px(0, 10, 0, 255))
            tiles[c[3] * bw + c[4]] = px(0, bad, 0, 255)
            var base = make_pixels(w * h, 0x0BADC0DE)
            var got = base.copy()
            var expected = base.copy()
            assert_true(not run_pred(got, w, h, sb, bw, tiles))
            assert_true(not ref_inverse_predictor(expected, w, h, sb, bw, tiles))
            assert_true(got == expected)

    var padded = fill_px(12, px(0, 14, 0, 255))
    for ty in range(2):
        for tx in range(2):
            padded[ty * 4 + tx] = px(0, 7, 0, 255)
    var base = make_pixels(25, 0x55AA)
    var got = base.copy()
    var expected = base.copy()
    assert_true(run_pred(got, 5, 5, 2, 4, padded))
    assert_true(ref_inverse_predictor(expected, 5, 5, 2, 4, padded))
    assert_true(got == expected)

    var all_bad = fill_px(16, px(0, 14, 0, 255))
    var col = make_pixels(5, 7)
    var col_ref = col.copy()
    assert_true(run_pred(col, 1, 5, 2, 1, all_bad))
    assert_true(ref_inverse_predictor(col_ref, 1, 5, 2, 1, all_bad))
    assert_true(col == col_ref)
    var row = make_pixels(9, 11)
    var row_ref = row.copy()
    assert_true(run_pred(row, 9, 1, 2, 3, all_bad))
    assert_true(ref_inverse_predictor(row_ref, 9, 1, 2, 3, all_bad))
    assert_true(row == row_ref)

    var sb0_tiles = fill_px(15, px(0, 5, 0, 255))
    sb0_tiles[0] = px(0, 14, 0, 255)
    sb0_tiles[5] = px(0, 14, 0, 255)
    sb0_tiles[10] = px(0, 14, 0, 255)
    var sb0 = make_pixels(15, 13)
    var sb0_ref = sb0.copy()
    assert_true(run_pred(sb0, 5, 3, 0, 5, sb0_tiles))
    assert_true(ref_inverse_predictor(sb0_ref, 5, 3, 0, 5, sb0_tiles))
    assert_true(sb0 == sb0_ref)

    var empty = fill_px(2, 0x09090909)
    var no_tiles = List[UInt32]()
    assert_true(run_pred(empty, 0, 2, 2, 0, no_tiles))
    assert_true(run_pred(empty, 2, 0, 2, 1, no_tiles))
    assert_true(empty == fill_px(2, 0x09090909))

    assert_equal(tile_end(1, 63, Int.max), Int.max)
    assert_equal(tile_end(0, 64, 17), 17)
    var wide = make_pixels(15, 19)
    var wide_ref = wide.copy()
    var single: List[UInt32] = [px(0, 9, 0, 255)]
    assert_true(run_pred(wide, 5, 3, 63, 1, single))
    assert_true(ref_inverse_predictor(wide_ref, 5, 3, 63, 1, single))
    assert_true(wide == wide_ref)


def test_cross_color_matches_scalar_and_skips_neutral_tiles() raises:
    var special: List[UInt32] = [
        px(0, 0, 0, 0), px(0, 0, 0, 255), px(0x80, 0x7F, 0x80, 0), px(0x7F, 0x80, 0x7F, 255),
        px(1, 0, 0, 0), px(0, 1, 0, 0), px(0, 0, 1, 0),
    ]
    var widths: List[Int] = [0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 33]
    var heights: List[Int] = [0, 1, 2, 3, 5, 9]
    var seed = Rng(0xCAFEBABE13370001)
    for sb in range(11):
        for w in widths:
            var bw = subsample_size(w, sb)
            for h in heights:
                var bh = subsample_size(h, sb)
                var tiles = make_pixels(bw * bh, UInt64(seed.next()))
                for i in range(len(tiles)):
                    if i % 3 == 0:
                        tiles[i] = special[Int(seed.next()) % len(special)]
                var base = make_pixels(w * h, UInt64(seed.next()))
                var got = base.copy()
                var expected = base.copy()
                inverse_cross_color(got, w, h, sb, bw, tiles)
                ref_inverse_cross_color(expected, w, h, sb, bw, tiles)
                assert_true(got == expected)

    var orig = make_pixels(17 * 5, 42)
    var got = orig.copy()
    inverse_cross_color(got, 17, 5, 2, 5, fill_px(10, px(0, 0, 0, 255)))
    assert_true(got == orig)

    var sentinel: UInt32 = px(0xDE, 0xAD, 0xBE, 0xEF)
    var padded = make_pixels(7 * 5 + 11, 99)
    for i in range(35, len(padded)):
        padded[i] = sentinel
    var expected_pred = List[UInt32]()
    for i in range(35):
        expected_pred.append(padded[i])
    var pred_tiles = fill_px(4, px(0, 10, 0, 255))
    var t1 = Transform(TRANSFORM_PREDICTOR)
    t1.width = 7
    t1.size_bits = 2
    t1.block_w = 2
    t1.data = pred_tiles.copy()
    t1.apply_inverse(padded, 5)
    assert_true(ref_inverse_predictor(expected_pred, 7, 5, 2, 2, pred_tiles))
    for i in range(35):
        assert_equal(padded[i], expected_pred[i])
    for i in range(35, 46):
        assert_equal(padded[i], sentinel)

    var cc_tiles = fill_px(4, px(0x80, 0, 0x7F, 255))
    var expected_cc = List[UInt32]()
    for i in range(35):
        expected_cc.append(padded[i])
    var t2 = Transform(1)
    t2.width = 7
    t2.size_bits = 2
    t2.block_w = 2
    t2.data = cc_tiles.copy()
    t2.apply_inverse(padded, 5)
    ref_inverse_cross_color(expected_cc, 7, 5, 2, 2, cc_tiles)
    for i in range(35):
        assert_equal(padded[i], expected_cc[i])
    for i in range(35, 46):
        assert_equal(padded[i], sentinel)


# ---- transform_fast_tests ----


def ref_color_indexing(
    mut pixels: List[UInt32], unpacked_width: Int, packed_width: Int, height: Int, width_bits: Int, palette: List[UInt32]
):
    if width_bits == 0:
        for i in range(unpacked_width * height):
            var idx = chan(pixels[i], 1)
            pixels[i] = palette[idx] if idx < len(palette) else 0
        return
    var bpp = 8 >> width_bits
    var mask = (1 << bpp) - 1
    var sub_mask = (1 << width_bits) - 1
    for yy in range(height):
        var y = height - 1 - yy
        for xx in range(unpacked_width):
            var x = unpacked_width - 1 - xx
            var packed = chan(pixels[y * packed_width + (x >> width_bits)], 1)
            var shift = (x & sub_mask) * bpp
            var idx = (packed >> shift) & mask
            pixels[y * unpacked_width + x] = palette[idx] if idx < len(palette) else 0


def test_swar_pair_helpers_match_scalar_and_floor_average() raises:
    var edges: List[Int] = [0, 1, 2, 0x7F, 0x80, 0xFE, 0xFF]
    for a0 in edges:
        for b0 in edges:
            var a = px(a0, 0xFF, a0 ^ 0x55, 0x80)
            var b = px(b0, 0x01, 0xFF, 0x80)
            var s = add_pixels(a, b)
            for c in range(4):
                assert_equal(chan(s, c), (chan(a, c) + chan(b, c)) & 255)
    for x in range(256):
        for y in range(256):
            var avg = (x + y) // 2
            var got = average2(px(x, y, x, 255), px(y, x, y, 254))
            assert_equal(got, px(avg, avg, avg, 254))


def test_subtract_green_batches_lengths_wraparound_and_sentinel() raises:
    var seed = Rng(0x2468ACE013579BDF)
    for n in range(34):
        var got = make_pixels(n, UInt64(seed.next()))
        var expected = got.copy()
        for i in range(n):
            var p = expected[i]
            expected[i] = px(chan(p, 0) + chan(p, 1), chan(p, 1), chan(p, 2) + chan(p, 1), chan(p, 3))
        inverse_subtract_green(got, n)
        assert_true(got == expected)
    var sentinel: UInt32 = px(0xDE, 0xAD, 0xBE, 0xEF)
    var buf: List[UInt32] = [
        px(0xFF, 0xFF, 0x01, 0x7F), px(0x80, 0x80, 0xFF, 0x00), px(0x00, 0xFF, 0xFE, 0xAA),
        px(0xC8, 0x64, 0x96, 0x55), px(0x01, 0x00, 0xFF, 0x11), sentinel,
    ]
    var expected = List[UInt32]()
    for i in range(5):
        var p = buf[i]
        expected.append(px(chan(p, 0) + chan(p, 1), chan(p, 1), chan(p, 2) + chan(p, 1), chan(p, 3)))
    var t = Transform(TRANSFORM_SUBTRACT_GREEN)
    t.width = 5
    t.apply_inverse(buf, 1)
    for i in range(5):
        assert_equal(buf[i], expected[i])
    assert_equal(buf[5], sentinel)


def test_predictor_batched_modes_match_scalar_for_prime_widths() raises:
    var widths: List[Int] = [1, 2, 3, 7, 8, 9, 15, 16, 17, 31]
    var heights: List[Int] = [1, 2, 3, 5, 9]
    var seed = Rng(0x1020304050607081)
    for sb in range(5):
        for width in widths:
            var bw = subsample_size(width, sb)
            for height in heights:
                var bh = subsample_size(height, sb)
                var base = make_pixels(width * height, UInt64(seed.next()))
                for mode in range(14):
                    var tiles = fill_px(bw * bh, px(0x12, mode, 0x34, 0x56))
                    var got = base.copy()
                    var expected = base.copy()
                    assert_true(run_pred(got, width, height, sb, bw, tiles))
                    assert_true(ref_inverse_predictor(expected, width, height, sb, bw, tiles))
                    assert_true(got == expected)
    for mode in [3, 9]:
        var base = make_pixels(27, UInt64(0x55AA1234 + mode))
        var tiles: List[UInt32] = [px(0, 2, 0, 255), px(0, mode, 0, 255)]
        var got = base.copy()
        var expected = base.copy()
        assert_true(run_pred(got, 9, 3, 3, 2, tiles))
        assert_true(ref_inverse_predictor(expected, 9, 3, 3, 2, tiles))
        assert_true(got == expected)


def test_color_indexing_lut_matches_scalar_and_in_place_origin() raises:
    var seed = Rng(0x9988776655443321)
    var pal_sizes: List[Int] = [0, 1, 2, 3, 5, 17, 255, 256, 260]
    var sentinel: UInt32 = px(0xCA, 0xFE, 0xBA, 0xBE)
    for wb in range(4):
        for unpacked_w in range(1, 26):
            var packed_w = subsample_size(unpacked_w, wb)
            var pal_len = pal_sizes[(unpacked_w + wb) % len(pal_sizes)]
            var palette = make_pixels(pal_len, UInt64(seed.next()))
            for height in [1, 2, 3, 5]:
                var got = fill_px(unpacked_w * height + 3, sentinel)
                var packed = make_pixels(packed_w * height, UInt64(seed.next()))
                for i in range(len(packed)):
                    got[i] = packed[i]
                var expected = got.copy()
                inverse_color_indexing(got, unpacked_w, packed_w, height, wb, palette)
                ref_color_indexing(expected, unpacked_w, packed_w, height, wb, palette)
                # The Mojo LUT clamps palettes to 256 entries; the reference indexes at most 255 anyway.
                assert_true(got == expected)
    var pal = make_pixels(16, 0x7777)
    var buf1: List[UInt32] = [px(0xFF, 0xA3, 0xFF, 0xFF), 0]
    inverse_color_indexing(buf1, 2, 1, 1, 1, pal)
    assert_true(buf1 == [pal[3], pal[10]])

    var buf2: List[UInt32] = [px(0xEE, 0b11100100, 0xEE, 0xEE), 0, 0, 0]
    var pal3 = List[UInt32]()
    for i in range(3):
        pal3.append(pal[i])
    inverse_color_indexing(buf2, 4, 1, 1, 2, pal3)
    assert_true(buf2 == [pal[0], pal[1], pal[2], 0])

    var buf3 = fill_px(8, 0)
    buf3[0] = px(0xDD, 0b10110100, 0xDD, 0xDD)
    var exp3 = buf3.copy()
    var pal2: List[UInt32] = [pal[0], pal[1]]
    inverse_color_indexing(buf3, 8, 1, 1, 3, pal2)
    ref_color_indexing(exp3, 8, 1, 1, 3, pal2)
    assert_true(buf3 == exp3)

    var empty = fill_px(2, sentinel)
    inverse_color_indexing(empty, 0, 0, 4, 2, pal)
    inverse_color_indexing(empty, 4, 1, 0, 2, pal)
    assert_true(empty == fill_px(2, sentinel))


def test_cross_color_handles_zero_and_nonzero_r_to_b_and_i8_extremes() raises:
    var coeffs: List[Int] = [-128, -127, -33, -32, -31, -1, 0, 1, 31, 32, 33, 126, 127]
    var r_to_bs: List[Int] = [0, -128, -1, 1, 127]
    var seed = Rng(0x0F1E2D3C4B5A6979)
    for g_to_r in coeffs:
        for g_to_b in coeffs:
            for r_to_b in r_to_bs:
                var tile: List[UInt32] = [px(r_to_b, g_to_b, g_to_r, 0x99)]
                var got = make_pixels(17, UInt64(seed.next()))
                got[0] = px(0x80, 0x80, 0x80, 0x01)
                got[1] = px(0x7F, 0x7F, 0x7F, 0xFE)
                got[16] = px(0xFF, 0x80, 0x00, 0x42)
                var expected = got.copy()
                for i in range(17):
                    var p = expected[i]
                    var gs = s8(chan(p, 1))
                    var r = (chan(p, 0) + color_transform_delta(g_to_r, gs)) & 255
                    var b = (chan(p, 2) + color_transform_delta(g_to_b, gs) + color_transform_delta(r_to_b, s8(r))) & 255
                    expected[i] = px(r, chan(p, 1), b, chan(p, 3))
                inverse_cross_color(got, 17, 1, 5, 1, tile)
                assert_true(got == expected)
    var all_g = List[UInt32]()
    for g in range(256):
        all_g.append(px(g * 3, g, g ^ 0x5A, g + 17))
    for r_to_b in [0, 0x80, 0x7F]:
        var tile: List[UInt32] = [px(r_to_b, 0x80, 0x7F, 0)]
        var got = all_g.copy()
        var expected = all_g.copy()
        for i in range(256):
            var p = expected[i]
            var gs = s8(chan(p, 1))
            var r = (chan(p, 0) + color_transform_delta(127, gs)) & 255
            var b = (chan(p, 2) + color_transform_delta(-128, gs) + color_transform_delta(s8(r_to_b), s8(r))) & 255
            expected[i] = px(r, chan(p, 1), b, chan(p, 3))
        inverse_cross_color(got, 256, 1, 8, 1, tile)
        assert_true(got == expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
