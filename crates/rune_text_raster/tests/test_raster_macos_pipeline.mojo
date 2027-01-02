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
from rune_svg.geom import (
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    FILL_NON_ZERO,
    FORMAT_ALPHA,
    ORIGIN_BOTTOM_LEFT,
    Command,
    Point as SvgPoint,
)
from rune_svg.aaa.raster import (
    Scratch as MaskScratch,
    fill_style,
    mask_opts,
    render_vec,
    source_commands,
)
from rune_text_raster.atlas.mod import Atlas, Rasterized
from rune_text_raster.raster.macos.mask import SmoothingInk, smoothed_glyph
from rune_text_raster.raster.macos.smoothing import (
    Job,
    PipelineState,
    Smoothing,
    color_bucket,
    dilate_into,
    mask,
    prepare_outline,
    radius_for_bucket,
    resolve_path,
    SmoothingScratch,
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


def _append_path(mut dst: List[Cmd], src: List[Cmd]):
    for cmd in src:
        dst.append(cmd)


def _to_svg(path: List[Cmd]) -> List[Command]:
    var cmds = List[Command]()
    for cmd in path:
        match cmd:
            case Cmd.Move(point):
                cmds.append(
                    Command(
                        CMD_MOVE_TO,
                        SvgPoint(Float32(point[0]), Float32(point[1])),
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                    )
                )
            case Cmd.Line(point):
                cmds.append(
                    Command(
                        CMD_LINE_TO,
                        SvgPoint(Float32(point[0]), Float32(point[1])),
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                    )
                )
            case Cmd.Quad(a, b):
                cmds.append(
                    Command(
                        CMD_QUAD_TO,
                        SvgPoint(Float32(a[0]), Float32(a[1])),
                        SvgPoint(Float32(b[0]), Float32(b[1])),
                        SvgPoint.zero(),
                    )
                )
            case Cmd.Cubic(a, b, c):
                cmds.append(
                    Command(
                        CMD_CURVE_TO,
                        SvgPoint(Float32(a[0]), Float32(a[1])),
                        SvgPoint(Float32(b[0]), Float32(b[1])),
                        SvgPoint(Float32(c[0]), Float32(c[1])),
                    )
                )
            case Cmd.Close():
                cmds.append(
                    Command(
                        CMD_CLOSE,
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                        SvgPoint.zero(),
                    )
                )
    return cmds^


def _exact_nonzero(path: List[Cmd]) -> Tuple[List[UInt8], Placement]:
    var cmds = _to_svg(path)
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.format = FORMAT_ALPHA
    opts.origin = ORIGIN_BOTTOM_LEFT
    opts.cell_accumulation = False
    var raster = MaskScratch()
    var pixels = List[UInt8]()
    var source = source_commands(cmds.copy())
    var at = render_vec(source, opts, raster, pixels)
    return (pixels^, at)


def _assert_masks_close(
    got: Tuple[List[UInt8], Placement],
    want: Tuple[List[UInt8], Placement],
    tolerance: Int,
) raises:
    assert_equal(got[1].left, want[1].left)
    assert_equal(got[1].top, want[1].top)
    assert_equal(got[1].width, want[1].width)
    assert_equal(got[1].height, want[1].height)
    assert_equal(len(got[0]), len(want[0]))
    var max_diff = 0
    for i in range(len(got[0])):
        max_diff = max(max_diff, abs(Int(got[0][i]) - Int(want[0][i])))
    assert_true(max_diff <= tolerance)


def _dilated(path: List[Cmd], radius: Float64) -> List[Cmd]:
    var scratch = SmoothingScratch()
    scratch.path_a = path.copy()
    dilate_into(scratch, radius, radius)
    return scratch.path_a.copy()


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


def test_opposite_winding_overlap_unites_without_coverage_seams() raises:
    var ppem = 24.0
    var radius = radius_for_bucket(ppem, UInt8(0))
    var flipped = _rect_cw(0.0, 0.0, 20.0, 16.0)
    _append_path(flipped, _rect_ccw(2.0, 2.0, 18.0, 14.0))
    _append_path(flipped, _rect_ccw(2.0, 2.0, 18.0, 14.0))
    var got = mask(
        prepare_outline(
            flipped, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
        )
    )
    _assert_masks_close(got, _exact_nonzero(_dilated(flipped, radius)), 1)
    assert_equal(_pixel(got, -1, 8), UInt8(0))
    assert_equal(_pixel(got, 0, 8), UInt8(220))
    assert_equal(_pixel(got, 19, 8), UInt8(220))
    assert_equal(_pixel(got, 20, 8), UInt8(0))
    for x in range(1, 19):
        assert_equal(_pixel(got, Int32(x), 8), UInt8(255))

    var abutting = _rect_ccw(0.0, 0.0, 10.0, 16.0)
    _append_path(abutting, _rect_cw(10.0, 0.0, 20.0, 16.0))
    var joined = mask(
        prepare_outline(
            abutting, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
        )
    )
    _assert_masks_close(joined, _exact_nonzero(_dilated(abutting, radius)), 1)
    assert_equal(_pixel(joined, 10, 8), UInt8(255))


def test_zero_area_contours_drop_but_figure_eight_is_kept() raises:
    var ppem = 24.0
    var radius = radius_for_bucket(ppem, UInt8(0))
    var clean = _rect_ccw(0.0, 0.0, 20.0, 16.0)
    _append_path(clean, _rect_cw(4.0, 4.0, 16.0, 12.0))
    var with_collapsed = clean.copy()
    _append_path(with_collapsed, _rect_cw(10.0, 5.0, 10.0, 11.0))
    _append_path(with_collapsed, _rect_cw(5.0, 8.0, 15.0, 8.0))
    var got = mask(
        prepare_outline(
            with_collapsed,
            ApplePipeline.SMOOTHED,
            ppem,
            radius,
            (0.0, 0.0),
            None,
        )
    )
    var want = mask(
        prepare_outline(
            clean, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
        )
    )
    _assert_same_mask(got, want)

    var bowtie = List[Cmd]()
    bowtie.append(Cmd.Move((0.0, 0.0)))
    bowtie.append(Cmd.Line((10.0, 10.0)))
    bowtie.append(Cmd.Line((10.0, 0.0)))
    bowtie.append(Cmd.Line((0.0, 10.0)))
    bowtie.append(Cmd.Close())
    var figure_eight = mask(
        prepare_outline(
            bowtie, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
        )
    )
    assert_true(figure_eight[1].width >= 10)
    assert_true(figure_eight[1].height >= 10)
    assert_equal(_pixel(figure_eight, 2, 5), UInt8(255))
    assert_equal(_pixel(figure_eight, 7, 5), UInt8(255))


def test_unsmoothed_crossing_winding_uses_nonzero_coverage() raises:
    var path = _rect_ccw(0.0, 0.0, 10.0, 10.0)
    path.append(Cmd.Move((6.25, 5.0)))
    path.append(Cmd.Line((11.0, 9.75)))
    path.append(Cmd.Line((15.75, 5.0)))
    path.append(Cmd.Line((11.0, 0.25)))
    path.append(Cmd.Close())
    var got = mask(
        prepare_outline(
            path, ApplePipeline.UNSMOOTHED, 24.0, 0.0, (0.0, 0.0), None
        )
    )
    _assert_masks_close(got, _exact_nonzero(path), 1)


def test_same_winding_overlaps_are_counted_once() raises:
    var ppem = 24.0
    var radius = radius_for_bucket(ppem, UInt8(0))
    var single = _rect_ccw(0.35, 0.25, 11.65, 9.75)
    var doubled = single.copy()
    _append_path(doubled, _rect_ccw(0.35, 0.25, 11.65, 9.75))
    _assert_same_mask(
        mask(
            prepare_outline(
                doubled, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
        mask(
            prepare_outline(
                single, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
    )

    var cross = _rect_ccw(0.4, 3.35, 11.6, 6.65)
    _append_path(cross, _rect_ccw(4.35, 0.25, 7.65, 9.75))
    var crossed = mask(
        prepare_outline(
            cross, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
        )
    )
    _assert_masks_close(crossed, _exact_nonzero(_dilated(cross, radius)), 1)

    var self_overlap = List[Cmd]()
    self_overlap.append(Cmd.Move((0.35, 0.25)))
    self_overlap.append(Cmd.Line((11.65, 0.25)))
    self_overlap.append(Cmd.Line((11.65, 9.75)))
    self_overlap.append(Cmd.Line((0.35, 9.75)))
    self_overlap.append(Cmd.Line((0.35, 3.5)))
    self_overlap.append(Cmd.Line((4.5, 3.5)))
    self_overlap.append(Cmd.Line((4.5, 6.5)))
    self_overlap.append(Cmd.Line((0.35, 6.5)))
    self_overlap.append(Cmd.Close())
    var folded = mask(
        prepare_outline(
            self_overlap, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
        )
    )
    _assert_masks_close(
        folded, _exact_nonzero(_dilated(self_overlap, radius)), 1
    )


def test_touching_contours_trigger_union_only_before_dilation() raises:
    var ppem = 24.0
    var radius = radius_for_bucket(ppem, UInt8(0))
    var stacked = _rect_ccw(1.35, 1.0, 9.65, 6.0)
    _append_path(stacked, _rect_ccw(1.35, 6.0, 9.65, 11.0))
    var tall = _rect_ccw(1.35, 1.0, 9.65, 11.0)
    _assert_masks_close(
        mask(
            prepare_outline(
                stacked, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
        mask(
            prepare_outline(
                tall, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
        2,
    )

    var beside = _rect_ccw(1.0, 1.35, 6.0, 9.65)
    _append_path(beside, _rect_ccw(6.0, 1.35, 11.0, 9.65))
    var wide = _rect_ccw(1.0, 1.35, 11.0, 9.65)
    _assert_masks_close(
        mask(
            prepare_outline(
                beside, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
        mask(
            prepare_outline(
                wide, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
        2,
    )

    var diagonal = List[Cmd]()
    diagonal.append(Cmd.Move((1.35, 1.25)))
    diagonal.append(Cmd.Line((9.65, 1.25)))
    diagonal.append(Cmd.Line((9.65, 9.75)))
    diagonal.append(Cmd.Close())
    diagonal.append(Cmd.Move((1.35, 1.25)))
    diagonal.append(Cmd.Line((9.65, 9.75)))
    diagonal.append(Cmd.Line((1.35, 9.75)))
    diagonal.append(Cmd.Close())
    var resolved = List[Cmd]()
    assert_false(resolve_path(diagonal, False, resolved))
    _assert_masks_close(
        mask(
            prepare_outline(
                diagonal, ApplePipeline.SMOOTHED, ppem, radius, (0.0, 0.0), None
            )
        ),
        _exact_nonzero(_dilated(diagonal, radius)),
        2,
    )

    var collapsed_touch = _rect_ccw(1.0, 1.0, 9.0, 9.0)
    _append_path(collapsed_touch, _rect_ccw(9.0, 1.0, 9.0, 9.0))
    var base = _rect_ccw(1.0, 1.0, 9.0, 9.0)
    var cleaned = List[Cmd]()
    assert_true(resolve_path(collapsed_touch, False, cleaned))
    assert_equal(len(cleaned), len(base))
    _assert_same_mask(mask(cleaned), mask(base))

    var touching_unsmoothed = _rect_ccw(1.0, 1.0, 9.0, 5.0)
    _append_path(touching_unsmoothed, _rect_ccw(1.0, 5.0, 9.0, 9.0))
    var untouched = List[Cmd]()
    assert_true(resolve_path(touching_unsmoothed, True, untouched))
    assert_equal(len(untouched), len(touching_unsmoothed))
    _assert_same_mask(mask(untouched), mask(touching_unsmoothed))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
