# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/{hint,flatten,smoothing,overlap}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreGraphics hint transform and curve-flattening tests."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from std.math import isfinite, nan
from rune_font.sfnt import FontRef
from rune_text_raster.raster.macos.flatten import flatten, flatten_into
from rune_text_raster.raster.macos.hint import HintMetrics, autohint, eligible
from rune_text_raster.raster.macos.mod import Cmd
from rune_svg.geom import Placement
from rune_text_raster.atlas.mod import Atlas, Rasterized
from rune_text_raster.raster.macos.mask import SmoothingInk, smoothed_glyph
from rune_text_raster.raster.macos.smoothing import (
    Job,
    PipelineState,
    Smoothing,
    color_bucket,
    mask,
    prepare_outline,
    radius_for_bucket,
)
from rune_text_types.tt_raster import ApplePipeline
from rune_text_types.tt_span import Span
from rune_core.color import Color


def test_autohint_only_accepts_integer_small_sizes_and_finite_metrics() raises:
    assert_true(eligible(7.0))
    assert_true(eligible(18.0))
    assert_false(eligible(6.0))
    assert_false(eligible(19.0))
    assert_false(eligible(12.5))
    var metrics = HintMetrics(1000.0, 500.0, 700.0, 900.0, 0.0)
    var hinted = autohint(metrics, 12.0, 0.15)
    assert_true(Bool(hinted))
    assert_equal(hinted.value().values[0], -0.15)
    assert_true(isfinite(hinted.value().values[8]))
    assert_true(isfinite(hinted.value().values[9]))
    var bad = HintMetrics(0.0, 500.0, 700.0, 900.0, 0.0)
    assert_false(Bool(autohint(bad, 12.0, 0.15)))


def test_flatten_emits_only_moves_lines_and_closes() raises:
    var path = List[Cmd]()
    path.append(Cmd.Move((0.0, 0.0)))
    path.append(Cmd.Cubic((1.0, 0.0), (2.0, 0.0), (3.0, 0.0)))
    path.append(Cmd.Close())
    var flat = flatten(path)
    assert_equal(len(flat), 3)
    match flat[0]:
        case Cmd.Move(point):
            assert_equal(point, (0.0, 0.0))
        case _:
            assert_true(False)
    match flat[1]:
        case Cmd.Line(point):
            assert_equal(point, (3.0, 0.0))
        case _:
            assert_true(False)
    match flat[2]:
        case Cmd.Close():
            pass
        case _:
            assert_true(False)


def test_flatten_clears_output_on_non_finite_points() raises:
    var path = List[Cmd]()
    path.append(Cmd.Move((0.0, 0.0)))
    path.append(Cmd.Line((nan[DType.float64](), 1.0)))
    var out = List[Cmd]()
    out.append(Cmd.Close())
    flatten_into(path, out)
    assert_equal(len(out), 0)


def test_smoothing_resolves_pipeline_and_tracks_element_ink() raises:
    var smoothing = Smoothing()
    smoothing.set_state(PipelineState.Deferred())
    match smoothing.state():
        case PipelineState.Deferred():
            pass
        case _:
            assert_true(False)
    _ = smoothing.key()
    match smoothing.state():
        case PipelineState.Resolved(_):
            pass
        case _:
            assert_true(False)
    var white = Color.WHITE()
    var spans = List[Span]()
    smoothing.set_inks(white, spans)
    assert_equal(smoothing.bucket(0), color_bucket(white))
    assert_equal(color_bucket(Color.BLACK()), UInt8(0))
    assert_equal(color_bucket(white), UInt8(4))
    assert_true(smoothing.radius(0, 12.0) >= 0.0)
    assert_equal(radius_for_bucket(100.0, UInt8(4)), Float64(Float32(0.3)))


def _rect_ccw(x0: Float64, y0: Float64, x1: Float64, y1: Float64) -> List[Cmd]:
    var path = List[Cmd]()
    path.append(Cmd.Move((x0, y0)))
    path.append(Cmd.Line((x1, y0)))
    path.append(Cmd.Line((x1, y1)))
    path.append(Cmd.Line((x0, y1)))
    path.append(Cmd.Close())
    return path^


def _rect_cw(x0: Float64, y0: Float64, x1: Float64, y1: Float64) -> List[Cmd]:
    var path = List[Cmd]()
    path.append(Cmd.Move((x0, y0)))
    path.append(Cmd.Line((x0, y1)))
    path.append(Cmd.Line((x1, y1)))
    path.append(Cmd.Line((x1, y0)))
    path.append(Cmd.Close())
    return path^


def _assert_same_mask(
    a: Tuple[List[UInt8], Placement], b: Tuple[List[UInt8], Placement]
) raises:
    assert_equal(a[0], b[0])
    assert_equal(a[1].left, b[1].left)
    assert_equal(a[1].top, b[1].top)
    assert_equal(a[1].width, b[1].width)
    assert_equal(a[1].height, b[1].height)


def _pixel(
    mask_data: Tuple[List[UInt8], Placement], x: Int32, y_up: Int32
) -> UInt8:
    var col = x - mask_data[1].left
    var row = mask_data[1].top - 1 - y_up
    if (
        col < 0
        or row < 0
        or col >= Int32(mask_data[1].width)
        or row >= Int32(mask_data[1].height)
    ):
        return 0
    return mask_data[0][Int(row * Int32(mask_data[1].width) + col)]


def _put_u16(mut data: List[UInt8], offset: Int, value: UInt16):
    data[offset] = UInt8(value >> 8)
    data[offset + 1] = UInt8(value & 0xFF)


def _put_i16(mut data: List[UInt8], offset: Int, value: Int16):
    _put_u16(data, offset, UInt16(value))


def _put_u32(mut data: List[UInt8], offset: Int, value: UInt32):
    data[offset] = UInt8(value >> 24)
    data[offset + 1] = UInt8((value >> 16) & 0xFF)
    data[offset + 2] = UInt8((value >> 8) & 0xFF)
    data[offset + 3] = UInt8(value & 0xFF)


def _tiny_true_type_font() raises -> List[UInt8]:
    var glyph = List[UInt8](length=10 + 2 + 2 + 4 + 16, fill=0)
    _put_i16(glyph, 0, 1)
    _put_i16(glyph, 2, 0)
    _put_i16(glyph, 4, 0)
    _put_i16(glyph, 6, 500)
    _put_i16(glyph, 8, 700)
    _put_u16(glyph, 10, 3)
    _put_u16(glyph, 12, 0)
    for i in range(4):
        glyph[14 + i] = 1
    var deltas: List[Int16] = [0, 500, 0, -500, 0, 0, 700, 0]
    for i in range(8):
        _put_i16(glyph, 18 + i * 2, deltas[i])
    while len(glyph) % 4 != 0:
        glyph.append(0)

    var glyf = glyph.copy()
    var head = List[UInt8](length=54, fill=0)
    _put_u32(head, 0, UInt32(0x00010000))
    _put_u32(head, 12, UInt32(0x5F0F3CF5))
    _put_u16(head, 18, 1000)
    _put_i16(head, 36, 0)
    _put_i16(head, 38, 0)
    _put_i16(head, 40, 500)
    _put_i16(head, 42, 700)
    _put_i16(head, 50, 1)

    var hhea = List[UInt8](length=36, fill=0)
    _put_u32(hhea, 0, UInt32(0x00010000))
    _put_u16(hhea, 34, 1)
    var hmtx = List[UInt8](length=6, fill=0)
    _put_u16(hmtx, 0, 1000)

    var loca = List[UInt8](length=12, fill=0)
    _put_u32(loca, 8, UInt32(len(glyf)))
    var maxp = List[UInt8](length=32, fill=0)
    _put_u32(maxp, 0, UInt32(0x00010000))
    _put_u16(maxp, 4, 2)

    var tags: List[UInt32] = [
        UInt32(0x676C7966),
        UInt32(0x68656164),
        UInt32(0x68686561),
        UInt32(0x686D7478),
        UInt32(0x6C6F6361),
        UInt32(0x6D617870),
    ]
    var tables = List[List[UInt8]]()
    tables.append(glyf^)
    tables.append(head^)
    tables.append(hhea^)
    tables.append(hmtx^)
    tables.append(loca^)
    tables.append(maxp^)
    var offsets = List[Int]()
    var next_offset = 108
    for table in tables:
        offsets.append(next_offset)
        next_offset += (len(table) + 3) & ~3
    var font = List[UInt8](length=108, fill=0)
    _put_u32(font, 0, UInt32(0x00010000))
    _put_u16(font, 4, 6)
    _put_u16(font, 6, 64)
    _put_u16(font, 8, 2)
    _put_u16(font, 10, 32)
    for i in range(6):
        var record = 12 + i * 16
        _put_u32(font, record, tags[i])
        _put_u32(font, record + 8, UInt32(offsets[i]))
        _put_u32(font, record + 12, UInt32(len(tables[i])))
        for byte in tables[i]:
            font.append(byte)
        while len(font) % 4 != 0:
            font.append(0)
    return font^


def test_smoothing_normalizes_outline_direction_before_dilation() raises:
    var ccw = prepare_outline(
        _rect_ccw(0.0, 0.0, 12.0, 8.0),
        ApplePipeline.SMOOTHED,
        24.0,
        0.15,
        (0.0, 0.0),
        None,
    )
    var cw = prepare_outline(
        _rect_cw(0.0, 0.0, 12.0, 8.0),
        ApplePipeline.SMOOTHED,
        24.0,
        0.15,
        (0.0, 0.0),
        None,
    )
    _assert_same_mask(mask(ccw), mask(cw))


def test_smoothing_drops_zero_width_contours_before_dilation() raises:
    var clean = _rect_ccw(0.0, 0.0, 12.0, 8.0)
    var collapsed = clean.copy()
    collapsed.append(Cmd.Move((2.0, 2.0)))
    collapsed.append(Cmd.Line((2.0, 6.0)))
    collapsed.append(Cmd.Line((2.0, 6.0)))
    collapsed.append(Cmd.Close())
    var a = prepare_outline(
        clean, ApplePipeline.SMOOTHED, 24.0, 0.15, (0.0, 0.0), None
    )
    var b = prepare_outline(
        collapsed, ApplePipeline.SMOOTHED, 24.0, 0.15, (0.0, 0.0), None
    )
    _assert_same_mask(mask(a), mask(b))


def test_mask_uses_nonzero_winding_for_opposite_contours() raises:
    var path = _rect_ccw(0.0, 0.0, 10.0, 8.0)
    var opposite = _rect_cw(5.0, 0.0, 15.0, 8.0)
    for cmd in opposite:
        path.append(cmd)
    var rendered = mask(path)
    assert_equal(_pixel(rendered, 2, 4), UInt8(255))
    assert_equal(_pixel(rendered, 7, 4), UInt8(0))
    assert_equal(_pixel(rendered, 12, 4), UInt8(255))


def test_smoothing_mask_rejects_font_without_head_table() raises:
    var bytes: List[UInt8] = [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var font = FontRef(bytes^)
    var key: Tuple[UInt64, UInt32, UInt64] = (1, 0, 0)
    var coords = List[Int16]()
    var job = Job(
        font.copy(),
        key,
        List[Int16](),
        UInt16(1),
        Float32(12.0),
        Float32(0.0),
        Float32(0.0),
        0.1,
        UInt8(0),
    )
    var smoothing = Smoothing()
    assert_false(Bool(smoothing.mask(job)))
    assert_false(
        Bool(smoothing.hint(font.copy(), key, coords.copy(), 12.0, 0.1))
    )
    assert_false(
        Bool(
            smoothing.hint_readonly(
                ApplePipeline.SMOOTHED,
                font.copy(),
                key,
                coords.copy(),
                12.0,
                0.1,
            )
        )
    )
    var job2 = Job(
        font.copy(),
        key,
        List[Int16](),
        UInt16(1),
        Float32(12.0),
        Float32(0.0),
        Float32(0.0),
        0.1,
        UInt8(0),
    )
    var atlas = Atlas()
    match smoothing.rasterize(atlas, job2):
        case Rasterized.Empty():
            pass
        case _:
            assert_true(False)
    var raw = List[UInt8](length=12, fill=0)
    raw[1] = 1
    assert_false(
        Bool(
            smoothed_glyph(
                raw.copy(),
                0,
                List[Int16](),
                1,
                12.0,
                0.0,
                SmoothingInk.of(Color.WHITE()),
            )
        )
    )
    assert_false(
        Bool(
            smoothed_glyph(
                raw.copy(),
                0,
                List[Int16](),
                1,
                0.0,
                0.0,
                SmoothingInk.of(Color.WHITE()),
            )
        )
    )


def test_smoothing_extracts_and_rasterizes_true_type_outline() raises:
    var font = FontRef(_tiny_true_type_font())
    var key: Tuple[UInt64, UInt32, UInt64] = (1, 0, 0)
    var job = Job(
        font.copy(),
        key,
        List[Int16](),
        UInt16(1),
        Float32(20.0),
        Float32(0.0),
        Float32(0.0),
        0.15,
        UInt8(0),
    )
    var smoothing = Smoothing()
    smoothing.set_pipeline(ApplePipeline.SMOOTHED)
    var result = smoothing.mask(job)
    assert_true(Bool(result))
    assert_true(result.value()[1].width > 0)
    assert_true(result.value()[1].height > 0)
    var nonzero = False
    for byte in result.value()[0]:
        if byte != 0:
            nonzero = True
            break
    assert_true(nonzero)
    var public_result = smoothed_glyph(
        _tiny_true_type_font(),
        0,
        List[Int16](),
        UInt16(1),
        Float32(20.0),
        Float32(0.0),
        SmoothingInk.of(Color.WHITE()),
    )
    assert_true(Bool(public_result))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
