# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/gather_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests verifying planar gather parity against naive per-pixel reads.

Not ported: the `append_rgba_f32` / `append_rgb_f32` / `append_rgba_f16` tests (Mojo has no append-gather
API, and List capacity identity is not part of the public behaviour), and the stale-capacity case of
`reorder_into`. The value checks of those tests are covered by the write_* and reorder_into comparisons.
"""

from std.testing import assert_equal, assert_true, TestSuite
from rune_exr.exr_compress import interleave, reorder_into
from rune_exr.exr_decode import ChannelPlan, ColorMapping, build_channel_mapping, write_f32, write_rgba_f16
from rune_exr.exr_decode import decode_display_f32, decode_rgba_f16, decode_rgba_f32
from rune_exr.exr_encode import (
    EncodeOptions,
    encode_rgb_f32_with_options,
    encode_rgba_f16_with_options,
    encode_rgba_f32_with_options,
)
from rune_exr.exr_error import ExrLimits
from rune_exr.exr_f16 import F16_ONE, F16_ZERO, f16_to_f32, f32_to_f16, f32_to_bits, f32_from_bits
from rune_exr.exr_types import Box2i, Channel, Compression, LineOrder, PixelType


def lcg(mut state: UInt64) -> UInt64:
    state = state * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407
    return state


def le_u32(line: List[UInt8], off: Int) -> Int:
    return Int(line[off]) | (Int(line[off + 1]) << 8) | (Int(line[off + 2]) << 16) | (Int(line[off + 3]) << 24)


def ref_f32(line: List[UInt8], plan: ChannelPlan, x: Int) -> Float32:
    var off = plan.byte_offset + x * plan.pixel_type.byte_size()
    if plan.pixel_type == PixelType.Half:
        return f16_to_f32(Int(line[off]) | (Int(line[off + 1]) << 8))
    if plan.pixel_type == PixelType.Float:
        return f32_from_bits(UInt32(le_u32(line, off)))
    return Float32(le_u32(line, off))


def ref_f16(line: List[UInt8], plan: ChannelPlan, x: Int) -> Int:
    if plan.pixel_type == PixelType.Half:
        var off = plan.byte_offset + x * 2
        return Int(line[off]) | (Int(line[off + 1]) << 8)
    return f32_to_f16(ref_f32(line, plan, x))


def make_channels(spec: List[Tuple[String, PixelType]]) -> List[Channel]:
    var out = List[Channel]()
    for i in range(len(spec)):
        out.append(Channel(spec[i][0], spec[i][1], False, 1, 1))
    return out^


def specs() -> List[List[Tuple[String, PixelType]]]:
    var h = PixelType.Half
    var f = PixelType.Float
    var u = PixelType.Uint
    var out = List[List[Tuple[String, PixelType]]]()
    out.append([("A", h), ("B", h), ("G", h), ("R", h)])
    out.append([("B", h), ("G", h), ("R", h)])
    out.append([("A", f), ("B", f), ("G", f), ("R", f)])
    out.append([("B", f), ("G", f), ("R", f)])
    out.append([("A", u), ("B", f), ("G", h), ("R", u)])
    out.append([("A", h), ("R", f), ("Z", f)])
    out.append([("G", h)])
    out.append([("Y", h)])
    out.append([("A", h), ("Y", f)])
    out.append([("A", f), ("Y", u)])
    return out^


def bits32(v: Float32) -> UInt32:
    return f32_to_bits(v)


def test_planar_gather_matches_scalar_across_layouts_and_odd_widths() raises:
    var spec_list = specs()
    var seed = UInt64(0xCAFE_1234_5678_9ABC)
    var widths: List[Int] = [1, 3, 7, 17, 33]
    for spec in spec_list:
        var channels = make_channels(spec)
        for width in widths:
            var built = build_channel_mapping(channels, width)
            var mapping = built[0]
            var row_bytes = built[1]
            var line = List[UInt8](length=row_bytes, fill=0)
            for i in range(row_bytes):
                line[i] = UInt8(lcg(seed) >> 56)
            var starts: List[Int] = [0, 1, width // 2]
            for start_x in starts:
                if start_x >= width:
                    continue
                var count = width - start_x
                var got_rgba32 = List[Float32](length=count * 4, fill=-1.0)
                var got_rgb32 = List[Float32](length=count * 3, fill=-1.0)
                var got_rgba16 = List[UInt16](length=count * 4, fill=0xBEEF)
                write_f32(got_rgba32, 0, count, 4, line, 0, mapping, start_x)
                write_f32(got_rgb32, 0, count, 3, line, 0, mapping, start_x)
                write_rgba_f16(got_rgba16, 0, count, line, 0, mapping, start_x)

                for k in range(count):
                    var x = start_x + k
                    var e32 = List[Float32]()
                    var e16 = List[Int]()
                    if mapping.is_luma:
                        var l32 = ref_f32(line, mapping.r, x)
                        var l16 = ref_f16(line, mapping.r, x)
                        e32.append(l32)
                        e32.append(l32)
                        e32.append(l32)
                        e16.append(l16)
                        e16.append(l16)
                        e16.append(l16)
                        if mapping.a.present:
                            e32.append(ref_f32(line, mapping.a, x))
                            e16.append(ref_f16(line, mapping.a, x))
                        else:
                            e32.append(1.0)
                            e16.append(F16_ONE)
                    else:
                        var planes = List[ChannelPlan]()
                        planes.append(mapping.r)
                        planes.append(mapping.g)
                        planes.append(mapping.b)
                        for p in range(3):
                            var pl = planes[p]
                            if pl.present:
                                e32.append(ref_f32(line, pl, x))
                                e16.append(ref_f16(line, pl, x))
                            else:
                                e32.append(0.0)
                                e16.append(F16_ZERO)
                        if mapping.a.present:
                            e32.append(ref_f32(line, mapping.a, x))
                            e16.append(ref_f16(line, mapping.a, x))
                        else:
                            e32.append(1.0)
                            e16.append(F16_ONE)
                    for lane in range(4):
                        assert_equal(bits32(got_rgba32[k * 4 + lane]), bits32(e32[lane]))
                        assert_equal(got_rgba16[k * 4 + lane], UInt16(e16[lane]))
                    for lane in range(3):
                        assert_equal(bits32(got_rgb32[k * 3 + lane]), bits32(e32[lane]))


def test_reorder_into_matches_scalar_reference_even_and_odd() raises:
    var seed = UInt64(0x517C_C1B7_2722_0A95)
    var lens: List[Int] = [0, 1, 2, 3, 255, 256, 257, 1024, 1025]
    for n in lens:
        var raw = List[UInt8](length=n, fill=0)
        for i in range(n):
            raw[i] = UInt8(lcg(seed) >> 56)
        var half = (n + 1) // 2
        var expected = List[UInt8](length=n, fill=0)
        var i = 0
        var k = 0
        while i + 1 < n:
            expected[k] = raw[i]
            expected[half + k] = raw[i + 1]
            i += 2
            k += 1
        if i < n:
            expected[k] = raw[i]

        var exact = List[UInt8]()
        reorder_into(raw, exact)
        assert_equal(len(exact), n)
        for j in range(n):
            assert_equal(exact[j], expected[j], "reorder len " + String(n))

        var roundtrip = List[UInt8](length=n, fill=0)
        interleave(exact, roundtrip)
        for j in range(n):
            assert_equal(roundtrip[j], raw[j], "interleave len " + String(n))


def test_decode_dense_scanline_overscan_and_decreasing_y_round_trip() raises:
    var w = 260
    var h = 19
    var seed = UInt64(0x1020_3040_5060_7080)
    var rgba32 = List[Float32]()
    for _ in range(w * h * 4):
        rgba32.append(Float32(Int(lcg(seed) >> 40)) * 0.001 - 10.0)
    rgba32[0] = -0.0
    var rgba16 = List[UInt16]()
    for _ in range(w * h * 4):
        rgba16.append(UInt16(Int(lcg(seed) >> 48)))
    rgba16[0] = 0x7E2A
    rgba16[1] = 0xFE55
    var rgb32 = List[Float32]()
    for _ in range(w * h * 3):
        rgb32.append(Float32(Int(lcg(seed) >> 40)) * 0.002 - 5.0)

    var limits = ExrLimits.default()
    var comps: List[Compression] = [Compression.Zip, Compression.Rle]
    for compression in comps:
        var opts = EncodeOptions()
        opts.compression = compression
        opts.line_order = LineOrder.DecreasingY

        var bytes32 = encode_rgba_f32_with_options(w, h, rgba32, opts)
        var dec32 = decode_rgba_f32(bytes32, limits)
        assert_equal(len(dec32.pixels), len(rgba32))
        for i in range(len(rgba32)):
            assert_equal(bits32(dec32.pixels[i]), bits32(rgba32[i]), "f32 " + String(i))

        var bytes16 = encode_rgba_f16_with_options(w, h, rgba16, opts)
        var dec16 = decode_rgba_f16(bytes16, limits)
        assert_equal(len(dec16.pixels), len(rgba16))
        for i in range(len(rgba16)):
            assert_equal(dec16.pixels[i], rgba16[i], "f16 " + String(i))

    # Covering overscan (`dx_off = -2, dy_off = -2`, `disp_w = 257 > 256`, `disp_h = 15`).
    var over_opts = EncodeOptions()
    over_opts.compression = Compression.Zip
    over_opts.line_order = LineOrder.DecreasingY
    over_opts.data_window_origin_x = -2
    over_opts.data_window_origin_y = -2
    over_opts.has_display_window = True
    over_opts.display_window = Box2i(0, 0, 256, 14)
    var over_rgb = encode_rgb_f32_with_options(w, h, rgb32, over_opts)
    var dec_over = decode_display_f32(over_rgb, limits)
    assert_true(not dec_over.has_alpha)
    assert_equal(dec_over.width, 257)
    assert_equal(dec_over.height, 15)
    for dy in range(15):
        for dx in range(257):
            var dst = (dy * 257 + dx) * 3
            var src = ((dy + 2) * w + (dx + 2)) * 3
            for c in range(3):
                assert_equal(bits32(dec_over.pixels[dst + c]), bits32(rgb32[src + c]))

    var over_rgba = encode_rgba_f32_with_options(w, h, rgba32, over_opts)
    var dec_over_rgba = decode_display_f32(over_rgba, limits)
    assert_true(dec_over_rgba.has_alpha)
    assert_equal(dec_over_rgba.width, 257)
    assert_equal(dec_over_rgba.height, 15)
    for c in range(4):
        assert_equal(bits32(dec_over_rgba.pixels[c]), bits32(rgba32[(2 * w + 2) * 4 + c]))
        assert_equal(
            bits32(dec_over_rgba.pixels[(14 * 257 + 256) * 4 + c]),
            bits32(rgba32[(16 * w + 258) * 4 + c]),
        )

    # Non-covering window (`dx_off = 2, dy_off = 1`) keeps zero-filled borders.
    var pad_opts = EncodeOptions()
    pad_opts.compression = Compression.Zip
    pad_opts.data_window_origin_x = 2
    pad_opts.data_window_origin_y = 1
    pad_opts.has_display_window = True
    pad_opts.display_window = Box2i(0, 0, 263, 20)
    var pad_rgba = encode_rgba_f32_with_options(w, h, rgba32, pad_opts)
    var dec_pad = decode_display_f32(pad_rgba, limits)
    assert_true(dec_pad.has_alpha)
    assert_equal(dec_pad.width, 264)
    assert_equal(dec_pad.height, 21)
    for c in range(4):
        assert_equal(bits32(dec_pad.pixels[c]), bits32(Float32(0.0)))
    var inside_dst = (264 + 2) * 4
    assert_equal(bits32(dec_pad.pixels[inside_dst]), bits32(rgba32[0]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
