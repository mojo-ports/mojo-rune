# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/raster_tests.rs (step 69.10).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (16 of 21 upstream tests, no threads or unwinding):
#   fill_bounded_rejects_short_slices_and_fixed_point_overflow_coordinates (the usize::MAX width case is omitted)
#   flatten_without_leading_move_to_uses_transformed_origin
#   scan_row_crossing_probe_cap_preserves_in_bounds_coverage
#   scan_row_y_event_limit_preserves_in_bounds_coverage
#   axis_aligned_rect_alpha_and_fractional_placement
#   bottom_left_origin_places_top_above_baseline
#   overlapping_half_pixel_rects_respect_nonzero_and_evenodd
#   fill_nonzero_vs_evenodd_concentric_squares
#   gentle_quadratic_curve_never_disappears_or_clips_extrema
#   subpixel_format_applies_energy_conserving_lcd_fir_filter
#   stroke_caps_joins_dashes_transform_and_embolden
#   post_close_line_to_continues_from_closed_contour_start
#   offset_and_render_offset_semantics
#   extreme_coordinates_budgets_and_crisp_edges
#   curves_transform_offset_and_scratch_reuse_parity (heap_bytes and reset checks not ported)
#   empty_and_non_finite_paths_return_empty_without_panicking
#
# Not ported yet: the 9 tests that call fill_bounded, fill_bounded_with_scratch,
# fill_tight_with_scratch, the scan_row probes or the STACK_* stack/heap variants. Those are
# the scratch-reusing fill variants of aaa/mod.mojo, which are not in this crate yet.

from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_svg.aaa.flatten import BoundsAcc, FlatSeg, flatten_commands, flatten_path_buf
from rune_svg.aaa.mod import RULE_EVENODD, RULE_NONZERO, fill_bounded
from rune_svg.aaa.scan import RenderPlan, ScanScratch, Segment, rasterize_segments
from rune_svg.aaa.raster import (
    MaskOpts,
    MaskStyle,
    Scratch,
    embolden_style,
    fill_style,
    mask_opts,
    render_into,
    render_vec,
    source_commands,
    source_path,
    STYLE_STROKE,
    stroke_style,
)
from rune_svg.geom import (
    CAP_ROUND,
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    FILL_EVEN_ODD,
    FILL_NON_ZERO,
    FORMAT_ALPHA,
    FORMAT_SUBPIXEL,
    JOIN_ROUND,
    ORIGIN_BOTTOM_LEFT,
    ORIGIN_TOP_LEFT,
    Command,
    Placement,
    Point,
    Transform,
)
from rune_svg.path_data import VERB_CLOSE, VERB_LINE, PathBuf, PathBuilder
from rune_svg.path_stroke.stroker.mod import Stroke


def _cmd(kind: Int, p0: Point, p1: Point, p2: Point) -> Command:
    return Command(kind, p0, p1, p2)


def _rect(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[Command]:
    var c = List[Command]()
    c.append(_cmd(CMD_MOVE_TO, Point(x0, y0), Point.zero(), Point.zero()))
    c.append(_cmd(CMD_LINE_TO, Point(x1, y0), Point.zero(), Point.zero()))
    c.append(_cmd(CMD_LINE_TO, Point(x1, y1), Point.zero(), Point.zero()))
    c.append(_cmd(CMD_LINE_TO, Point(x0, y1), Point.zero(), Point.zero()))
    c.append(_cmd(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))
    return c^


def _two_dashes() -> List[Float32]:
    var d = List[Float32]()
    d.append(4.0)
    d.append(4.0)
    return d^


def _cat(a: List[Command], b: List[Command]) -> List[Command]:
    var c = a.copy()
    for i in range(len(b)):
        c.append(b[i])
    return c^


def _render(cmds: List[Command], opts: MaskOpts) -> Tuple[List[UInt8], Placement]:
    var sc = Scratch()
    var out = List[UInt8]()
    var p = render_vec(source_commands(cmds), opts, sc, out)
    return (out^, p)


def _at(p: Placement, left: Int, top: Int, width: Int, height: Int) raises:
    assert_equal(Int(p.left), left)
    assert_equal(Int(p.top), top)
    assert_equal(Int(p.width), width)
    assert_equal(Int(p.height), height)


def _u8(v: Float64) -> Int:
    return Int(v + 0.5)


def test_axis_aligned_rect_alpha_and_fractional_placement() raises:
    var cmds = _rect(0.5, 0.25, 2.5, 2.25)
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.format = FORMAT_ALPHA
    opts.origin = ORIGIN_TOP_LEFT
    var r = _render(cmds, opts)
    var data = r[0].copy()
    _at(r[1], 0, 0, 3, 3)
    assert_equal(Int(data[0]), _u8(0.375 * 255.0))
    assert_equal(Int(data[1]), _u8(0.75 * 255.0))
    assert_equal(Int(data[2]), _u8(0.375 * 255.0))
    assert_equal(Int(data[3]), 128)
    assert_equal(Int(data[4]), 255)
    assert_equal(Int(data[5]), 128)
    assert_equal(Int(data[6]), _u8(0.125 * 255.0))
    assert_equal(Int(data[7]), _u8(0.25 * 255.0))
    assert_equal(Int(data[8]), _u8(0.125 * 255.0))


def test_bottom_left_origin_places_top_above_baseline() raises:
    var cmds = _rect(2.0, -1.5, 4.0, 3.25)
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.origin = ORIGIN_BOTTOM_LEFT
    var r = _render(cmds, opts)
    var data = r[0].copy()
    _at(r[1], 2, 4, 2, 6)
    assert_equal(Int(data[0]), 64)
    assert_equal(Int(data[1]), 64)
    for row in range(1, 5):
        assert_equal(Int(data[row * 2]), 255)
        assert_equal(Int(data[row * 2 + 1]), 255)
    assert_equal(Int(data[10]), 128)
    assert_equal(Int(data[11]), 128)


def test_overlapping_half_pixel_rects_respect_nonzero_and_evenodd() raises:
    var cmds = _cat(_rect(0.0, 0.0, 0.5, 1.0), _rect(0.0, 0.0, 0.5, 1.0))
    var nz_opts = mask_opts(fill_style(FILL_NON_ZERO))
    nz_opts.has_size = True
    nz_opts.width = 1
    nz_opts.height = 1
    var eo_opts = mask_opts(fill_style(FILL_EVEN_ODD))
    eo_opts.has_size = True
    eo_opts.width = 1
    eo_opts.height = 1
    var nz = _render(cmds, nz_opts)
    var eo = _render(cmds, eo_opts)
    _at(nz[1], 0, 0, 1, 1)
    _at(eo[1], 0, 0, 1, 1)
    assert_equal(Int(nz[0][0]), 128)
    assert_equal(Int(eo[0][0]), 0)

    var tall = _cat(_rect(0.0, 0.0, 1.0, 0.5), _rect(0.0, 0.0, 1.0, 0.5))
    var nz_t = _render(tall, nz_opts)
    var eo_t = _render(tall, eo_opts)
    assert_equal(Int(nz_t[0][0]), 128)
    assert_equal(Int(eo_t[0][0]), 0)


def test_fill_nonzero_vs_evenodd_concentric_squares() raises:
    var cmds = _cat(_rect(0.0, 0.0, 8.0, 8.0), _rect(2.0, 2.0, 6.0, 6.0))
    var nz = _render(cmds, mask_opts(fill_style(FILL_NON_ZERO)))
    var eo = _render(cmds, mask_opts(fill_style(FILL_EVEN_ODD)))
    assert_equal(Int(nz[1].width), Int(eo[1].width))
    assert_equal(Int(nz[1].height), Int(eo[1].height))
    assert_equal(Int(nz[0][4 * 8 + 4]), 255)
    assert_equal(Int(eo[0][4 * 8 + 4]), 0)
    assert_equal(Int(eo[0][0]), 255)


def test_gentle_quadratic_curve_never_disappears_or_clips_extrema() raises:
    var cmds = List[Command]()
    cmds.append(_cmd(CMD_MOVE_TO, Point(0.0, 1.0), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_QUAD_TO, Point(5.0, 1.125), Point(10.0, 1.0), Point.zero()))
    cmds.append(_cmd(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.origin = ORIGIN_TOP_LEFT
    var r = _render(cmds, opts)
    _at(r[1], 0, 1, 10, 1)
    var any_nonzero = False
    for i in range(len(r[0])):
        if r[0][i] > 0:
            any_nonzero = True
    assert_true(any_nonzero)
    assert_true(r[0][4] > 0 and r[0][5] > 0)


def test_subpixel_format_applies_energy_conserving_lcd_fir_filter() raises:
    var cmds = _rect(1.0 / 3.0, 0.0, 4.0 / 3.0, 1.0)
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.format = FORMAT_SUBPIXEL
    opts.origin = ORIGIN_TOP_LEFT
    var r = _render(cmds, opts)
    var data = r[0].copy()
    _at(r[1], -1, 0, 4, 1)
    assert_equal(len(data), 12)
    var sum_r = 0
    var sum_g = 0
    var sum_b = 0
    for px in range(4):
        sum_r += Int(data[px * 3])
        sum_g += Int(data[px * 3 + 1])
        sum_b += Int(data[px * 3 + 2])
    assert_true(abs(sum_r - 255) <= 2)
    assert_true(abs(sum_g - 255) <= 2)
    assert_true(abs(sum_b - 255) <= 2)
    for px in range(4):
        var a = Int(data[px * 3])
        var b = Int(data[px * 3 + 1])
        var c = Int(data[px * 3 + 2])
        assert_true(abs(a - b) < 200 and abs(b - c) < 200)

    var wide = _rect(0.0, 0.0, 4.0, 1.0)
    var wopts = mask_opts(fill_style(FILL_NON_ZERO))
    wopts.format = FORMAT_SUBPIXEL
    wopts.has_size = True
    wopts.width = 4
    wopts.height = 1
    var w = _render(wide, wopts)
    assert_equal(Int(w[1].width), 4)
    for k in range(3, 9):
        assert_equal(Int(w[0][k]), 255)


def test_stroke_caps_joins_dashes_transform_and_embolden() raises:
    var line = List[Command]()
    line.append(_cmd(CMD_MOVE_TO, Point(2.0, 5.0), Point.zero(), Point.zero()))
    line.append(_cmd(CMD_LINE_TO, Point(14.0, 5.0), Point.zero(), Point.zero()))

    var round = Stroke(4.0)
    round.cap = CAP_ROUND
    round.join = JOIN_ROUND
    var butt_opts = mask_opts(stroke_style(Stroke(4.0)))
    var round_opts = mask_opts(stroke_style(round))
    var butt = _render(line, butt_opts)
    var rnd = _render(line, round_opts)
    assert_true(rnd[1].width > butt[1].width)
    assert_true(UInt8(255) in butt[0])
    assert_true(UInt8(255) in rnd[0])

    var scaled_opts = mask_opts(stroke_style(Stroke(2.0)))
    scaled_opts.has_tf = True
    scaled_opts.tf = Transform.scale(2.0, 2.0)
    var scaled = _render(line, scaled_opts)
    assert_equal(Int(scaled[1].height), 4)

    var dash_opts = mask_opts(MaskStyle(STYLE_STROKE, FILL_NON_ZERO, Stroke(2.0), _two_dashes(), 0.0))
    dash_opts.has_size = True
    dash_opts.width = 16
    dash_opts.height = 10
    var dashed = _render(line, dash_opts)
    assert_equal(Int(dashed[1].width), 16)
    assert_equal(Int(dashed[1].height), 10)
    assert_equal(Int(dashed[0][5 * 16 + 4]), 255)
    assert_equal(Int(dashed[0][5 * 16 + 8]), 0)
    assert_equal(Int(dashed[0][5 * 16 + 12]), 255)

    var glyph = _rect(2.0, 2.0, 8.0, 8.0)
    var fill_opts = mask_opts(fill_style(FILL_NON_ZERO))
    fill_opts.origin = ORIGIN_BOTTOM_LEFT
    var bold_opts = mask_opts(embolden_style(2.0))
    bold_opts.origin = ORIGIN_BOTTOM_LEFT
    var fill_r = _render(glyph, fill_opts)
    var bold_r = _render(glyph, bold_opts)
    var fa = fill_r[1]
    var ba = bold_r[1]
    assert_true(ba.width > fa.width and ba.height > fa.height)
    var dx = Int(fa.left) - Int(ba.left)
    var dy = Int(ba.top) - Int(fa.top)
    var fw = Int(fa.width)
    var bw = Int(ba.width)
    for r in range(Int(fa.height)):
        for c in range(fw):
            var f = Int(fill_r[0][r * fw + c])
            var b = Int(bold_r[0][(r + dy) * bw + (c + dx)])
            assert_true(b >= f)


def test_post_close_line_to_continues_from_closed_contour_start() raises:
    var cmds = List[Command]()
    cmds.append(_cmd(CMD_MOVE_TO, Point(0.0, 0.0), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 0.0), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 4.0), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_LINE_TO, Point(0.0, 4.0), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 4.0), Point.zero(), Point.zero()))
    cmds.append(_cmd(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.has_size = True
    opts.width = 4
    opts.height = 4
    var r = _render(cmds, opts)
    assert_equal(Int(r[1].width), 4)
    assert_equal(Int(r[1].height), 4)
    assert_equal(Int(r[0][3 * 4]), 255)
    assert_equal(Int(r[0][3]), 255)


def test_offset_and_render_offset_semantics() raises:
    var cmds = _rect(0.0, 0.0, 2.0, 2.0)
    var base = _render(cmds, mask_opts(fill_style(FILL_NON_ZERO)))
    var o1 = mask_opts(fill_style(FILL_NON_ZERO))
    o1.offset = Point(10.0, 5.0)
    var moved = _render(cmds, o1)
    assert_equal(Int(moved[1].left), Int(base[1].left) + 10)
    assert_equal(Int(moved[1].top), Int(base[1].top) + 5)
    assert_equal(len(base[0]), len(moved[0]))
    for i in range(len(base[0])):
        assert_equal(Int(base[0][i]), Int(moved[0][i]))

    var o2 = mask_opts(fill_style(FILL_NON_ZERO))
    o2.has_size = True
    o2.width = 6
    o2.height = 4
    o2.offset = Point(1.0, 0.0)
    o2.render_offset = Point(2.0, 1.0)
    var d2 = _render(cmds, o2)
    assert_equal(Int(d2[0][6 + 3]), 255)
    assert_equal(Int(d2[0][6 + 2]), 0)


def test_extreme_coordinates_budgets_and_crisp_edges() raises:
    var huge = _rect(-100000.0, -100000.0, 100000.0, 100000.0)
    var sc = Scratch()
    var sized = mask_opts(fill_style(FILL_NON_ZERO))
    sized.has_size = True
    sized.width = 32
    sized.height = 32
    var out = List[UInt8]()
    for _ in range(32 * 32):
        out.append(UInt8(0))
    var at = render_into(source_commands(huge), sized, sc, out, 0)
    _at(at, 0, 0, 32, 32)
    for i in range(len(out)):
        assert_equal(Int(out[i]), 255)

    var auto_opts = mask_opts(fill_style(FILL_NON_ZERO))
    var auto_r = render_vec(source_commands(huge), auto_opts, sc, out)
    assert_equal(len(out), 0)
    _at(auto_r, 0, 0, 0, 0)

    var small = _rect(0.0, 0.0, 2.0, 2.0)
    var oom_opts = mask_opts(fill_style(FILL_NON_ZERO))
    oom_opts.has_size = True
    oom_opts.width = 100000
    oom_opts.height = 100000
    var oom = _render(small, oom_opts)
    assert_equal(len(oom[0]), 0)
    _at(oom[1], 0, 0, 0, 0)

    var rgb_opts = mask_opts(fill_style(FILL_NON_ZERO))
    rgb_opts.format = FORMAT_SUBPIXEL
    rgb_opts.has_size = True
    rgb_opts.width = 5000
    rgb_opts.height = 5000
    var oom_rgb = _render(small, rgb_opts)
    assert_equal(len(oom_rgb[0]), 0)
    _at(oom_rgb[1], 0, 0, 0, 0)

    var half = _rect(0.25, 0.0, 2.75, 2.0)
    var crisp_opts = mask_opts(fill_style(FILL_NON_ZERO))
    crisp_opts.has_size = True
    crisp_opts.width = 3
    crisp_opts.height = 2
    crisp_opts.crisp_edges = True
    var crisp = _render(half, crisp_opts)
    for i in range(len(crisp[0])):
        assert_true(crisp[0][i] == 0 or crisp[0][i] == 255)
    assert_equal(Int(crisp[0][0]), 255)
    assert_equal(Int(crisp[0][1]), 255)
    assert_equal(Int(crisp[0][2]), 255)


def test_curves_transform_offset_and_scratch_reuse_parity() raises:
    var pb = PathBuilder()
    pb.push_circle(16.0, 16.0, 12.0)
    var circle = pb^.finish().value().copy()

    var sc = Scratch()
    var size_opts = mask_opts(fill_style(FILL_NON_ZERO))
    size_opts.has_size = True
    size_opts.width = 32
    size_opts.height = 32
    var a_buf = List[UInt8]()
    var pa = render_vec(source_path(circle), size_opts, sc, a_buf)
    assert_equal(Int(a_buf[16 * 32 + 16]), 255)
    assert_equal(Int(a_buf[0]), 0)
    assert_equal(Int(pa.width), 32)

    var cubic = List[Command]()
    cubic.append(_cmd(CMD_MOVE_TO, Point(0.0, 0.0), Point.zero(), Point.zero()))
    cubic.append(_cmd(CMD_CURVE_TO, Point(0.0, 10.0), Point(10.0, 10.0), Point(10.0, 0.0)))
    cubic.append(_cmd(CMD_QUAD_TO, Point(5.0, -4.0), Point(0.0, 0.0), Point.zero()))
    cubic.append(_cmd(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))
    var tf = Transform.translation(1.25, -0.5).then(Transform.scale(1.5, 1.5))
    var copts = mask_opts(fill_style(FILL_NON_ZERO))
    copts.has_tf = True
    copts.tf = tf
    copts.origin = ORIGIN_BOTTOM_LEFT
    copts.offset = Point(0.25, 0.0)
    var fresh = _render(cubic, copts)
    var reused_buf = List[UInt8]()
    var sc2 = Scratch()
    var pr = render_vec(source_commands(cubic), copts, sc2, reused_buf)
    assert_equal(Int(fresh[1].left), Int(pr.left))
    assert_equal(Int(fresh[1].top), Int(pr.top))
    assert_equal(Int(fresh[1].width), Int(pr.width))
    assert_equal(Int(fresh[1].height), Int(pr.height))
    assert_equal(len(fresh[0]), len(reused_buf))
    for i in range(len(reused_buf)):
        assert_equal(Int(fresh[0][i]), Int(reused_buf[i]))


def test_empty_and_non_finite_paths_return_empty_without_panicking() raises:
    var empty = List[Command]()
    var r = _render(empty, mask_opts(fill_style(FILL_NON_ZERO)))
    assert_equal(len(r[0]), 0)
    _at(r[1], 0, 0, 0, 0)

    var nan_cmds = _rect(nan[DType.float32](), 0.0, 10.0, 10.0)
    var r2 = _render(nan_cmds, mask_opts(fill_style(FILL_NON_ZERO)))
    assert_equal(len(r2[0]), 0)
    _at(r2[1], 0, 0, 0, 0)


def _rect_path(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> PathBuf:
    var pb = PathBuilder()
    pb.move_to(x0, y0)
    pb.line_to(x1, y0)
    pb.line_to(x1, y1)
    pb.line_to(x0, y1)
    pb.close()
    var done = pb^.finish()
    return done.value().copy()


def _zeros(n: Int, fill: UInt8) -> List[UInt8]:
    var v = List[UInt8]()
    for _ in range(n):
        v.append(fill)
    return v^


def _is_some(r: Optional[Tuple[Int, Int, Int, Int]]) -> Bool:
    return Bool(r)


def test_fill_bounded_rejects_short_slices_and_fixed_point_overflow_coordinates() raises:
    var small = _rect_path(2.0, 2.0, 6.0, 6.0)

    var short = _zeros(63, 0xA5)
    assert_false(_is_some(fill_bounded(small, RULE_NONZERO, 8, 8, short)))
    for i in range(len(short)):
        assert_equal(Int(short[i]), 0xA5)

    var empty = List[UInt8]()
    assert_false(_is_some(fill_bounded(small, RULE_NONZERO, 0, 8, empty)))
    assert_false(_is_some(fill_bounded(small, RULE_NONZERO, 8, 0, empty)))

    var padded = _zeros(70, 0xA5)
    var r = fill_bounded(small, RULE_NONZERO, 8, 8, padded)
    assert_true(Bool(r))
    assert_equal(r.value()[0], 2)
    assert_equal(r.value()[1], 2)
    assert_equal(r.value()[2], 6)
    assert_equal(r.value()[3], 6)
    for y in range(8):
        for x in range(8):
            var inside = x >= 2 and x < 6 and y >= 2 and y < 6
            assert_equal(Int(padded[y * 8 + x]), 255 if inside else 0xA5)
    for i in range(64, 70):
        assert_equal(Int(padded[i]), 0xA5)

    var at_limit = _rect_path(8180.0, 0.0, 8191.0, 4.0)
    var wide = _zeros(8192 * 4, 0)
    var rl = fill_bounded(at_limit, RULE_NONZERO, 8192, 4, wide)
    assert_true(Bool(rl))
    assert_equal(rl.value()[0], 8180)
    assert_equal(rl.value()[2], 8191)
    assert_equal(Int(wide[8185]), 255)
    assert_equal(Int(wide[8179]), 0)

    var over_limit = _rect_path(8180.0, 0.0, 8192.0, 4.0)
    var wide_guard = _zeros(8192 * 4, 0x5A)
    assert_false(_is_some(fill_bounded(over_limit, RULE_NONZERO, 8192, 4, wide_guard)))
    var frac_over = _rect_path(8180.0, 0.0, 8191.5, 4.0)
    assert_false(_is_some(fill_bounded(frac_over, RULE_NONZERO, 8192, 4, wide_guard)))
    for i in range(len(wide_guard)):
        assert_equal(Int(wide_guard[i]), 0x5A)

    var bads = List[Float32]()
    bads.append(nan[DType.float32]())
    bads.append(inf[DType.float32]())
    bads.append(-inf[DType.float32]())
    bads.append(8192.0)
    bads.append(-8192.0)
    for k in range(len(bads)):
        var mutated = _rect_path(1.0, 1.0, 5.0, 5.0)
        mutated.points[0].x = bads[k]
        var buf = _zeros(64, 0x5A)
        assert_false(_is_some(fill_bounded(mutated, RULE_NONZERO, 8, 8, buf)))
        for i in range(len(buf)):
            assert_equal(Int(buf[i]), 0x5A)


def test_flatten_without_leading_move_to_uses_transformed_origin() raises:
    var tf = Transform.translation(10.0, 20.0)
    var zero = Point.zero()
    var implicit_cmds = List[Command]()
    implicit_cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 0.0), zero, zero))
    implicit_cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 4.0), zero, zero))
    implicit_cmds.append(_cmd(CMD_LINE_TO, Point(0.0, 4.0), zero, zero))
    implicit_cmds.append(_cmd(CMD_CLOSE, zero, zero, zero))
    var explicit_cmds = List[Command]()
    explicit_cmds.append(_cmd(CMD_MOVE_TO, zero, zero, zero))
    explicit_cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 0.0), zero, zero))
    explicit_cmds.append(_cmd(CMD_LINE_TO, Point(4.0, 4.0), zero, zero))
    explicit_cmds.append(_cmd(CMD_LINE_TO, Point(0.0, 4.0), zero, zero))
    explicit_cmds.append(_cmd(CMD_CLOSE, zero, zero, zero))
    var imp_segs = List[FlatSeg]()
    var exp_segs = List[FlatSeg]()
    var imp_bounds = BoundsAcc()
    var exp_bounds = BoundsAcc()
    assert_true(flatten_commands(implicit_cmds, True, tf, imp_segs, imp_bounds))
    assert_true(flatten_commands(explicit_cmds, True, tf, exp_segs, exp_bounds))
    assert_equal(len(imp_segs), len(exp_segs))
    for i in range(len(exp_segs)):
        assert_equal(imp_segs[i].x0, exp_segs[i].x0)
        assert_equal(imp_segs[i].y0, exp_segs[i].y0)
        assert_equal(imp_segs[i].x1, exp_segs[i].x1)
        assert_equal(imp_segs[i].y1, exp_segs[i].y1)
    var ib = imp_bounds.finish().value()
    assert_equal(ib[0], 10.0)
    assert_equal(ib[1], 20.0)
    assert_equal(ib[2], 14.0)
    assert_equal(ib[3], 24.0)

    var path = PathBuf()
    path.verbs.append(VERB_LINE)
    path.verbs.append(VERB_LINE)
    path.verbs.append(VERB_LINE)
    path.verbs.append(VERB_CLOSE)
    path.points.append(Point(4.0, 0.0))
    path.points.append(Point(4.0, 4.0))
    path.points.append(Point(0.0, 4.0))
    var pb_segs = List[FlatSeg]()
    var pb_bounds = BoundsAcc()
    assert_true(flatten_path_buf(path, True, tf, pb_segs, pb_bounds))
    assert_equal(len(pb_segs), len(exp_segs))
    for i in range(len(exp_segs)):
        assert_equal(pb_segs[i].x0, exp_segs[i].x0)
        assert_equal(pb_segs[i].y1, exp_segs[i].y1)
    var pbb = pb_bounds.finish().value()
    assert_equal(pbb[2], 14.0)
    assert_equal(pbb[3], 24.0)


def _single_row_plan() -> RenderPlan:
    return RenderPlan(
        Placement(Int32(0), Int32(0), UInt32(8), UInt32(1)),
        FORMAT_ALPHA,
        ORIGIN_TOP_LEFT,
        FILL_NON_ZERO,
        0.0,
        0.0,
        False,
        False,
        False,
    )


def _seg(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> Segment:
    return Segment(x0, y0, x1, y1)


def test_scan_row_crossing_probe_cap_preserves_in_bounds_coverage() raises:
    var plan = _single_row_plan()
    var scan = ScanScratch()
    var hourglass = List[Segment]()
    hourglass.append(_seg(2.0, 0.0, 4.0, 1.0))
    hourglass.append(_seg(2.0, 1.0, 4.0, 0.0))
    var base = _zeros(8, 0)
    rasterize_segments(hourglass.copy(), plan, scan, base, 0)
    assert_true(base[2] > 0 and base[2] == base[3])

    # Steep canceling pair extrapolates past x = 1000 so later disjoint edges trigger
    # backward probing until MAX_ROW_CROSSING_PROBES stops the inner scan.
    var segs = hourglass.copy()
    segs.append(_seg(10.0, 0.0, 260.0, 0.25))
    segs.append(_seg(260.0, 0.25, 10.0, 0.0))
    for k in range(250):
        var x = 12.0 + Float32(k) * 0.5
        segs.append(_seg(x, 0.5, x, 1.0))
        segs.append(_seg(x, 1.0, x, 0.5))
    var out = _zeros(8, 0)
    rasterize_segments(segs, plan, scan, out, 0)
    for i in range(8):
        assert_equal(Int(out[i]), Int(base[i]))


def test_scan_row_y_event_limit_preserves_in_bounds_coverage() raises:
    var plan = _single_row_plan()
    var scan = ScanScratch()
    var hourglass = List[Segment]()
    hourglass.append(_seg(2.0, 0.0, 4.0, 1.0))
    hourglass.append(_seg(2.0, 1.0, 4.0, 0.0))
    var base = _zeros(8, 0)
    rasterize_segments(hourglass.copy(), plan, scan, base, 0)
    assert_true(base[2] > 0 and base[2] == base[3])

    # 8 canceling pairs crossing near (32, 0.5) give 112 pairwise crossings, which hits
    # MAX_ROW_Y_EVENTS before MAX_ROW_CROSSING_PROBES.
    var segs = hourglass.copy()
    for k in range(8):
        var dx = Float32(k)
        segs.append(_seg(16.0 + dx, 0.0, 48.0 - dx, 1.0))
        segs.append(_seg(48.0 - dx, 1.0, 16.0 + dx, 0.0))
    var out = _zeros(8, 0)
    rasterize_segments(segs, plan, scan, out, 0)
    for i in range(8):
        assert_equal(Int(out[i]), Int(base[i]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
