# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/scaled_tests.rs (pure parts)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the scaled_tests.rs cases that need only the row resampler, the web preflight target and
the PNG scaled decode: `row_downsampler_matches_full_buffer_area_filter_for_rgb_and_rgba`,
`row_downsampler_push_rgb_into_rgba_matches_expanded_rgba`, `row_downsampler_skips_zero_weight_rows_and_preserves_flushing`,
`web_scaled_preflight_and_resize_target_respect_source_and_output_limits` (resize-target part).

Added here (not in the Rust file): a streamed PNG scaled decode checked against `raster_rgba_contain`,
and the indexed-row validity and orientation helpers.

Not ported: the tests that go through `ImageCache`, `load_scaled`, `file_scaled`, `load_resized`,
the JPEG decode path (`decode_jpeg_alive`, `decode.rs`), SVG and ICC conversion (step 73).
The `header::check_with_limits` assertions are not ported (the Mojo header module has `probe_with_limits`).
Oracle deviation: the Rust test compares the RGB row path with `downsample_rgb_to_rgba`, which is not
in the Mojo crate; the Mojo test uses `downsample_rgba` on the same pixels expanded to opaque RGBA.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_codecs.codecs_error import AlphaMode
from rune_codecs.codecs_png_encode import EncodeOptions, encode_rgba8_with_options
from rune_image.contain import raster_rgba_contain
from rune_image.decode.orient import Orientation
from rune_image.limits import limits_new
from rune_image.mips.area.mod import AxisSpan, AxisWeights, downsample_rgba
from rune_image.mips.resize import resize_max_square
from rune_image.png_encode import encode_png_rgba8
from rune_image.scaled import (
    RowDownsampler,
    apply_orientation_rgba,
    decode_png_scaled,
    indexed_row_valid,
    web_resize_target,
)


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("scaled check failed: " + msg)


def same(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def slice_of(src: List[UInt8], start: Int, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(src[start + i])
    return out^


def test_row_downsampler_matches_full_buffer_area_filter_for_rgb_and_rgba() raises:
    var w = 37
    var h = 23
    var nw = 11
    var nh = 7
    var rgba = List[UInt8]()
    var rgb = List[UInt8]()
    var opaque_rgba = List[UInt8]()
    for y in range(h):
        for x in range(w):
            var r = UInt8((x * 7 + y * 3) % 256)
            var g = UInt8((x * 11 + y * 13) % 256)
            var b = UInt8((x * 5 + y * 17) % 256)
            var a = UInt8(0) if (x + y) % 5 == 0 else UInt8((x * 19 + y * 23) % 256)
            rgba.append(r)
            rgba.append(g)
            rgba.append(b)
            rgba.append(a)
            rgb.append(r)
            rgb.append(g)
            rgb.append(b)
            opaque_rgba.append(r)
            opaque_rgba.append(g)
            opaque_rgba.append(b)
            opaque_rgba.append(255)

    var expected_rgba = downsample_rgba(w, h, rgba.copy(), nw, nh)
    var ds_rgba = RowDownsampler(w, h, nw, nh, False)
    for y in range(h):
        ds_rgba.push_rgba_row(slice_of(rgba, y * w * 4, w * 4))
    var got_rgba = ds_rgba.finish()
    check(got_rgba[0] == nw and got_rgba[1] == nh, "RGBA dims")
    check(same(got_rgba[2], expected_rgba), "RowDownsampler RGBA must match the full-buffer area filter")

    var expected_rgb = downsample_rgba(w, h, opaque_rgba.copy(), nw, nh)
    var ds_rgb = RowDownsampler(w, h, nw, nh, True)
    for y in range(h):
        ds_rgb.push_rgb_row(slice_of(rgb, y * w * 3, w * 3))
    var got_rgb = ds_rgb.finish()
    check(got_rgb[0] == nw and got_rgb[1] == nh, "RGB dims")
    check(same(got_rgb[2], expected_rgb), "RowDownsampler RGB must match the opaque area filter")


def test_row_downsampler_push_rgb_into_rgba_matches_expanded_rgba() raises:
    var cases: List[Tuple[Int, Int, Int, Int]] = [(37, 23, 11, 7), (15, 9, 4, 3), (8, 8, 2, 2), (1, 1, 1, 1)]
    for c in cases:
        var w = c[0]
        var h = c[1]
        var nw = c[2]
        var nh = c[3]
        var ds_rgb = RowDownsampler(w, h, nw, nh, False)
        var ds_ref = RowDownsampler(w, h, nw, nh, False)
        var ds_mix = RowDownsampler(w, h, nw, nh, False)
        var ds_mix_ref = RowDownsampler(w, h, nw, nh, False)
        for y in range(h):
            var rgb = List[UInt8]()
            var rgba_op = List[UInt8]()
            var rgba_tr = List[UInt8]()
            for x in range(w):
                var r = UInt8((x * 7 + y * 13) % 256)
                var g = UInt8((x * 11 + y * 5 + 31) % 256)
                var b = UInt8((x * 19 + y * 3 + 97) % 256)
                var a = UInt8(0) if (x + y) % 3 == 0 else UInt8((x * 29 + y * 17) % 256)
                rgb.append(r)
                rgb.append(g)
                rgb.append(b)
                rgba_op.append(r)
                rgba_op.append(g)
                rgba_op.append(b)
                rgba_op.append(255)
                rgba_tr.append(r)
                rgba_tr.append(g)
                rgba_tr.append(b)
                rgba_tr.append(a)
            ds_rgb.push_rgb_row(rgb.copy())
            ds_ref.push_rgba_row(rgba_op.copy())
            if y % 2 == 0:
                ds_mix.push_rgb_row(rgb.copy())
                ds_mix_ref.push_rgba_row(rgba_op.copy())
            else:
                ds_mix.push_rgba_row(rgba_tr.copy())
                ds_mix_ref.push_rgba_row(rgba_tr.copy())
        var a1 = ds_rgb.finish()
        var b1 = ds_ref.finish()
        check(same(a1[2], b1[2]) and a1[0] == b1[0] and a1[1] == b1[1], "rgb into rgba must equal expanded rgba")
        var a2 = ds_mix.finish()
        var b2 = ds_mix_ref.finish()
        check(same(a2[2], b2[2]), "mixed rows must equal the reference")


def make_rgb(c: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(6):
        out.append(c[0])
        out.append(c[1])
        out.append(c[2])
    return out^


def make_rgba(c: List[UInt8], a: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(6):
        out.append(c[0])
        out.append(c[1])
        out.append(c[2])
        out.append(a)
    return out^


def concat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = a.copy()
    for i in range(len(b)):
        out.append(b[i])
    return out^


def test_row_downsampler_skips_zero_weight_rows_and_preserves_flushing() raises:
    comptime S: Int = 1 << 24
    comptime H: Int = S // 2
    # y spans: output 0 = source rows 0..5 with weights [0, H, 0, H, 0]; output 1 = row 6 (S);
    # output 2 = rows 6..7 with weights [S, 0]. Same layout as Rust `from_rows_for_test`.
    var y_spans: List[AxisSpan] = [AxisSpan(0, 0, 5), AxisSpan(6, 5, 1), AxisSpan(6, 6, 2)]
    var y_weights_flat: List[Int] = [0, H, 0, H, 0, S, S, 0]
    var rgb_rows: List[List[UInt8]] = [
        [255, 0, 255],
        [240, 20, 40],
        [0, 255, 255],
        [20, 200, 120],
        [255, 255, 0],
        [128, 0, 255],
        [40, 80, 220],
        [255, 128, 0],
    ]
    var alphas: List[UInt8] = [0, 255, 128, 120, 64, 192, 200, 32]

    var pair_op = concat(make_rgba(rgb_rows[1], 255), make_rgba(rgb_rows[3], 255))
    var ref_row0_op = downsample_rgba(6, 2, pair_op.copy(), 2, 1)
    var ref_row1_op = downsample_rgba(6, 1, make_rgba(rgb_rows[6], 255), 2, 1)
    var pair_tr = concat(make_rgba(rgb_rows[1], alphas[1]), make_rgba(rgb_rows[3], alphas[3]))
    var ref_row0_tr = downsample_rgba(6, 2, pair_tr.copy(), 2, 1)
    var ref_row1_tr = downsample_rgba(6, 1, make_rgba(rgb_rows[6], alphas[6]), 2, 1)

    for opaque in [True, False]:
        var ds_rgb = RowDownsampler(6, 8, 2, 3, opaque)
        ds_rgb.set_y_weights_for_test(AxisWeights(y_spans.copy(), y_weights_flat.copy()))
        var ds_rgba = RowDownsampler(6, 8, 2, 3, opaque)
        ds_rgba.set_y_weights_for_test(AxisWeights(y_spans.copy(), y_weights_flat.copy()))
        for y in range(8):
            var r = make_rgb(rgb_rows[y])
            var ra = make_rgba(rgb_rows[y], alphas[y])
            if y == 0 or y == 4 or y == 5 or y == 7:
                var short_rgb = slice_of(r, 0, 17)
                var short_rgba = slice_of(ra, 0, 23)
                var failed = False
                try:
                    ds_rgb.push_rgb_row(short_rgb)
                except:
                    failed = True
                check(failed, "short RGB row must be rejected")
                failed = False
                try:
                    ds_rgba.push_rgba_row(short_rgba)
                except:
                    failed = True
                check(failed, "short RGBA row must be rejected")
            ds_rgb.push_rgb_row(r)
            ds_rgba.push_rgba_row(ra)
        var extra_rgb = make_rgb([0, 0, 0])
        var extra_rgba = make_rgba([0, 0, 0], 255)
        var extra_failed = False
        try:
            ds_rgb.push_rgb_row(extra_rgb)
        except:
            extra_failed = True
        check(extra_failed, "row past src_h must be rejected (RGB)")
        extra_failed = False
        try:
            ds_rgba.push_rgba_row(extra_rgba)
        except:
            extra_failed = True
        check(extra_failed, "row past src_h must be rejected (RGBA)")
        var out_rgb = ds_rgb.finish()
        var out_rgba = ds_rgba.finish()
        check(out_rgb[0] == 2 and out_rgb[1] == 3, "RGB output dims")
        check(out_rgba[0] == 2 and out_rgba[1] == 3, "RGBA output dims")
        var rgb_px = out_rgb[2].copy()
        check(same(slice_of(rgb_px, 0, 8), ref_row0_op), "RGB row 0 must match the reference")
        check(same(slice_of(rgb_px, 8, 8), ref_row1_op), "RGB row 1 must match the reference")
        check(same(slice_of(rgb_px, 16, 8), ref_row1_op), "RGB row 2 (flush) must match the reference")
        var want0 = ref_row0_op.copy() if opaque else ref_row0_tr.copy()
        var want1 = ref_row1_op.copy() if opaque else ref_row1_tr.copy()
        var rgba_px = out_rgba[2].copy()
        check(same(slice_of(rgba_px, 0, 8), want0), "RGBA row 0 must match the reference")
        check(same(slice_of(rgba_px, 8, 8), want1), "RGBA row 1 must match the reference")
        check(same(slice_of(rgba_px, 16, 8), want1), "RGBA row 2 (flush) must match the reference")


def jpeg_sof_fixture() -> List[UInt8]:
    """SOI + SOF0 (9000 x 6000, one component) + EOI. Same bytes as the Rust web preflight test."""
    var j: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 8, 0x17, 0x70, 0x23, 0x28, 1, 1, 0x11, 0, 0xFF, 0xD9]
    return j^


def inject_jpeg_exif_orientation(jpeg: List[UInt8], orient: Int) -> List[UInt8]:
    """Inserts an APP1 EXIF segment (little-endian TIFF, one Orientation tag) after SOI."""
    var tiff = List[UInt8]()
    for b in [0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0]:
        tiff.append(UInt8(b))
    tiff.append(UInt8(orient))
    tiff.append(0)
    for b in [0, 0, 0, 0, 0, 0]:
        tiff.append(UInt8(b))
    var payload = List[UInt8]()
    for b in [0x45, 0x78, 0x69, 0x66, 0, 0]:
        payload.append(UInt8(b))
    for b in tiff:
        payload.append(b)
    var seg_len = len(payload) + 2
    var out = List[UInt8]()
    out.append(jpeg[0])
    out.append(jpeg[1])
    out.append(0xFF)
    out.append(0xE1)
    out.append(UInt8(seg_len >> 8))
    out.append(UInt8(seg_len & 0xFF))
    for b in payload:
        out.append(b)
    for i in range(2, len(jpeg)):
        out.append(jpeg[i])
    return out^


def test_web_scaled_resize_target_respects_source_and_output_limits() raises:
    var jpeg = jpeg_sof_fixture()
    var raised = limits_new()
    raised.max_source_side_v = 16384
    raised.has_max_source_side = True

    var t1 = web_resize_target(jpeg, 1600, raised)
    check(t1.__bool__() and t1.value()[0] == 1600 and t1.value()[1] == 1067, "exact 1600 x 1067 target")

    var rotated = inject_jpeg_exif_orientation(jpeg, 6)
    var t2 = web_resize_target(rotated, 1600, raised)
    check(t2.__bool__() and t2.value()[0] == 1067 and t2.value()[1] == 1600, "Rotate90 swaps the target")

    var tight = raised
    tight.max_side = 512
    var refused = False
    try:
        _ = web_resize_target(jpeg, 1600, tight)
    except:
        refused = True
    check(refused, "target above max_side must be refused")
    var t3 = web_resize_target(jpeg, 512, tight)
    check(t3.__bool__() and t3.value()[0] == 512 and t3.value()[1] == 341, "512 x 341 target")


def test_decode_png_scaled_matches_contain_path() raises:
    """Extra: streamed PNG scaled decode (RGBA, straight alpha) equals the general contain path."""
    var w = 40
    var h = 30
    var rgba = List[UInt8]()
    for y in range(h):
        for x in range(w):
            rgba.append(UInt8((x * 9 + y * 3) % 256))
            rgba.append(UInt8((x * 5 + y * 11) % 256))
            rgba.append(UInt8((x * 13 + y * 7) % 256))
            rgba.append(UInt8(0) if (x + y) % 4 == 0 else UInt8((x * 17 + y * 19) % 256))
    var png = encode_png_rgba8(w, h, rgba)
    var got = decode_png_scaled(png.copy(), limits_new(), resize_max_square(10))
    check(got.__bool__(), "streamed PNG path must not fall back for 40x30 to 10")
    var r = got.value().copy()
    var refc = raster_rgba_contain(png, 10, 10, limits_new())
    check(r.width == refc[0] and r.height == refc[1], "scaled dims equal the contain path")
    check(same(r.rgba, refc[2]), "streamed PNG scaled pixels equal the contain path")


def test_indexed_row_valid_and_orientation_helpers() raises:
    var row4: List[UInt8] = [0x12, 0x30]  # 4-bit: indices 1,2,3,0
    check(indexed_row_valid(4, 4, 3, row4), "4-bit indices below 4 are valid")
    check(not indexed_row_valid(4, 3, 4, row4), "index 3 is out of a 3-entry palette")
    var rgba: List[UInt8] = [1, 2, 3, 255, 4, 5, 6, 255]  # 2x1
    var rot = apply_orientation_rgba(2, 1, rgba.copy(), Orientation.Rotate90)
    check(rot[0] == 1 and rot[1] == 2, "Rotate90 swaps the axes")
    check(rot[2][0] == 1 and rot[2][4] == 4, "Rotate90 places pixels upright")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
