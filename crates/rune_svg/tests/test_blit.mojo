# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/tests.rs (inline tests).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Step 69.14: all 13 upstream tests have a Mojo test (14 in this file). Partial ports, with what is missing:
#   use_ancestor_cycles_and_element_coord_extent_guards: the <image> clause needs raster_header_check and
#     raster_decode closures (SvgOptions has a decode_rasters flag only).
#   mask_bounds_pattern_bbox_and_decoded_image_budget_guards: part 4 (resolve_image_href with decode closures) not ported.
#   svg_dimensions_and_cover_reject_scale_and_translation_overflow: preflight_svg_dimensions,
#     preflight_compiled_svg_dimensions, render_svg_cover and CompiledSvg.render are not ported.
#   canvas_export_guards_and_pixmap_linear_slice_safety: to_canvas_ops is not ported; only part 4
#     (to_linear_premul_into) is.
#   bounded_dirty_rect_...: parts 1-3 and 6 and the sentinel half of 4; the full_mask, ensure_zeroed_mask,
#     clear_mask_rect and apply_rect_clip clauses are covered by test_blit_scratch or not ported.
from std.math import nan, inf, pi, sin, cos, isfinite
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.pattern import PatternSampler, PreparedPattern, prepare_pattern
from rune_svg.blit.pixmap import Pixmap, Rgba
from rune_svg.blit.mod import render_compiled, render_compiled_svg_pixmap, render_svg_rgba
from rune_svg.compile_ir import CompiledSvg, DrawCmd, PatternPlan
from rune_svg.compile_marker import MARKER_MID, MARKER_START, marker_transform, path_marker_placements, MarkerPlacement
from rune_svg.compile_mod import compile_svg
from rune_svg.css_color import RGBA, display_p3_to_srgb, parse_color
from rune_svg.aaa.raster import Scratch
from rune_svg.blit.mask import RULE_NONZERO, apply_rendered_mask, rasterize_path_mask_bounded
from rune_svg.blit.gradient import GradientLut, GradientSampler
from rune_svg.blit.pixmap import scale_premul, src_over_pixel
from rune_svg.compile_defs import (
    GRAD_LINEAR, GRAD_RADIAL, MASK_ALPHA, SPREAD_PAD, SPREAD_REFLECT, SPREAD_REPEAT, UNITS_USER_SPACE,
    DefsTable, GradientDef, GradientStop,
)
from rune_svg.compile_resources import OwnedDoc, PendingLayer, ResourceGuard, prepare_mask_level, record_bbox
from rune_svg.compile_shapes import build_circle, build_ellipse, build_line, build_rect, parse_transform, viewport_diag
from rune_svg.compile_style import InheritedStyle, LocalProps
from rune_svg.css_mod import ResolvedProps, Stylesheet
from rune_svg.css_props import PROP_STROKE_WIDTH
from rune_svg.xml_mod import LEN_EM, LEN_NUMBER, LEN_PERCENT, Length
from rune_svg.geom import Point, Transform
from rune_svg.limits import CompileBudget, SvgOptions
from rune_svg.path_data import PathBuilder
from rune_svg.xml_mod import XmlDoc


def assert_rgb(got: Tuple[UInt8, UInt8, UInt8], r: UInt8, g: UInt8, b: UInt8) raises:
    assert_equal(got[0], r)
    assert_equal(got[1], g)
    assert_equal(got[2], b)


def assert_none_color(raw: String) raises:
    var got = parse_color(raw, RGBA(0, 0, 0, 0))
    assert_true(not got)


def assert_rgba(got: Rgba, r: UInt8, g: UInt8, b: UInt8, a: UInt8) raises:
    assert_equal(got[0], r)
    assert_equal(got[1], g)
    assert_equal(got[2], b)
    assert_equal(got[3], a)


def make_two_pixel_pixmap() raises -> Pixmap:
    var data = List[UInt8]()
    for v in [10, 20, 30, 255, 100, 120, 140, 255]:
        data.append(UInt8(v))
    var opt = Pixmap.from_premul_vec(UInt32(2), UInt32(1), data^)
    if not opt:
        raise Error("bad pixmap")
    return opt.take()


def test_sample_bilinear_guards_non_finite_and_extreme_coords() raises:
    var pm = make_two_pixel_pixmap()
    var bads = List[Float32]()
    bads.append(nan[DType.float32]())
    bads.append(inf[DType.float32]())
    bads.append(-inf[DType.float32]())
    for i in range(len(bads)):
        var bad = bads[i]
        assert_rgba(pm.sample_bilinear(bad, 0.5), 0, 0, 0, 0)
        assert_rgba(pm.sample_bilinear(0.5, bad), 0, 0, 0, 0)
    var fmin = Float32(-3.4028234663852886e38)
    var fmax = Float32(3.4028234663852886e38)
    assert_rgba(pm.sample_bilinear(fmin, fmin), 10, 20, 30, 255)
    assert_rgba(pm.sample_bilinear(-1e30, 0.5), 10, 20, 30, 255)
    assert_rgba(pm.sample_bilinear(fmax, fmax), 100, 120, 140, 255)
    assert_rgba(pm.sample_bilinear(1e30, 0.5), 100, 120, 140, 255)


def test_display_p3_and_hue_guard_extreme_and_non_finite_inputs() raises:
    assert_rgb(display_p3_to_srgb(1e200, 1e200, 0.0), 255, 255, 0)
    assert_rgb(display_p3_to_srgb(inf[DType.float64](), inf[DType.float64](), 0.0), 255, 255, 0)
    assert_rgb(display_p3_to_srgb(nan[DType.float64](), 1.0, 0.0), 0, 255, 0)
    assert_none_color("hsl(1e308turn, 100%, 50%)")
    assert_none_color("hsl(-1e308turn, 100%, 50%)")
    assert_none_color("hsl(1e308rad, 100%, 50%)")


def is_identity(t: Transform) -> Bool:
    return t.xx == 1.0 and t.xy == 0.0 and t.yx == 0.0 and t.yy == 1.0 and t.x == 0.0 and t.y == 0.0


def same_px(a: Rgba, b: Rgba) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def px_at(data: List[UInt8], w: Int, x: Int, y: Int) -> Rgba:
    var i = (y * w + x) * 4
    return Rgba(data[i], data[i + 1], data[i + 2], data[i + 3])


def render_budget(compiled: CompiledSvg, size: UInt32, mut budget: CompileBudget) raises -> Pixmap:
    var fsize = Float32(size)
    return render_compiled(
        compiled, size, size, Transform.identity(), SIMD[DType.float32, 2](fsize, fsize),
        SIMD[DType.uint8, 4](0, 0, 0, 255), 1.0, budget,
    )


def render_fails(compiled: CompiledSvg, size: UInt32, mut budget: CompileBudget) -> Bool:
    try:
        _ = render_budget(compiled, size, budget)
        return False
    except e:
        return True


def test_offscreen_and_small_pattern_shapes_charge_only_dirty_submask_bytes() raises:
    comptime ROOT_CHARGE: UInt64 = 256 * 256 * 4
    comptime TILE_CHARGE: UInt64 = 4 * 4 * 4
    var opts = SvgOptions.default()

    var offscreen_svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">
        <defs>
            <pattern id="p" width="4" height="4" patternUnits="userSpaceOnUse">
                <rect width="4" height="4" fill="#ff0000"/>
            </pattern>
        </defs>
        <rect x="500" y="500" width="40" height="40" fill="url(#p)" stroke="none"/>
    </svg>'''
    var offscreen = compile_svg(List[UInt8](offscreen_svg.as_bytes()), opts)
    var off_budget = CompileBudget.root()
    var off_pm = render_budget(offscreen, 256, off_budget)
    assert_equal(off_budget.alloc_bytes_used, ROOT_CHARGE)
    assert_equal(off_budget.peak_alloc_bytes, ROOT_CHARGE)
    assert_equal(off_budget.live_alloc_bytes, ROOT_CHARGE)
    for i in range(len(off_pm.data)):
        assert_equal(off_pm.data[i], UInt8(0))

    var small_svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">
        <defs>
            <pattern id="p" width="4" height="4" patternUnits="userSpaceOnUse">
                <rect width="4" height="4" fill="#ff0000"/>
            </pattern>
        </defs>
        <rect x="100" y="120" width="10" height="12" fill="url(#p)" stroke="none"/>
    </svg>'''
    var small = compile_svg(List[UInt8](small_svg.as_bytes()), opts)
    var dirty_bytes: UInt64 = 10 * 12
    var expected_total = ROOT_CHARGE + TILE_CHARGE + dirty_bytes

    var small_budget = CompileBudget.root()
    var small_pm = render_budget(small, 256, small_budget)
    assert_equal(small_budget.alloc_bytes_used, expected_total)
    assert_equal(small_budget.peak_alloc_bytes, expected_total)
    assert_equal(small_budget.live_alloc_bytes, ROOT_CHARGE)
    assert_true(same_px(px_at(small_pm.data, 256, 105, 125), Rgba(255, 0, 0, 255)))
    assert_true(same_px(px_at(small_pm.data, 256, 0, 0), Rgba(0, 0, 0, 0)))

    # Fits when max_alloc_bytes equals root + tile + dirty sub-mask (far below a full 256x256 mask).
    var tight = CompileBudget.root()
    tight.max_alloc_bytes = expected_total
    _ = render_budget(small, 256, tight)

    var too_tight = CompileBudget.root()
    too_tight.max_alloc_bytes = expected_total - 1
    assert_true(render_fails(small, 256, too_tight))

    # Partially clipped pattern shape charges only its clipped intersection (6 * 8 = 48 bytes).
    var partial_svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">
        <defs>
            <pattern id="p" width="4" height="4" patternUnits="userSpaceOnUse">
                <rect width="4" height="4" fill="#00ff00"/>
            </pattern>
        </defs>
        <rect x="250" y="248" width="20" height="20" fill="url(#p)" stroke="none"/>
    </svg>'''
    var partial = compile_svg(List[UInt8](partial_svg.as_bytes()), opts)
    var partial_budget = CompileBudget.root()
    var partial_pm = render_budget(partial, 256, partial_budget)
    assert_equal(partial_budget.alloc_bytes_used, ROOT_CHARGE + TILE_CHARGE + 6 * 8)
    assert_equal(partial_budget.live_alloc_bytes, ROOT_CHARGE)
    assert_true(same_px(px_at(partial_pm.data, 256, 255, 255), Rgba(0, 255, 0, 255)))
    assert_true(same_px(px_at(partial_pm.data, 256, 249, 248), Rgba(0, 0, 0, 0)))


def test_filter_sub_render_charge_failure_releases_paused_filter_bytes() raises:
    comptime PLANE: UInt64 = 4 * 4 * 4
    var svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4">
        <defs>
            <rect id="tile" width="4" height="4" fill="#00ff00"/>
            <filter id="f" x="0" y="0" width="4" height="4" filterUnits="userSpaceOnUse">
                <feFlood flood-color="#ff0000" result="a"/>
                <feImage href="#tile" result="img"/>
                <feComposite in="img" in2="a" operator="over"/>
            </filter>
        </defs>
        <g filter="url(#f)">
            <rect width="4" height="4" fill="#0000ff"/>
        </g>
    </svg>'''
    var compiled = compile_svg(List[UInt8](svg.as_bytes()), SvgOptions.default())

    var ok_budget = CompileBudget.root()
    _ = render_budget(compiled, 4, ok_budget)
    assert_equal(ok_budget.live_alloc_bytes, PLANE)

    # Allow root + layer + live named "a" = 3 planes, then fail allocating the paused
    # <feImage> sub-render's 4th plane. Paused filter extra bytes and the popped layer charge
    # must all be released, leaving only the root surface charged.
    var tight = CompileBudget.root()
    tight.max_alloc_bytes = PLANE * 3
    assert_true(render_fails(compiled, 4, tight))
    assert_equal(tight.peak_alloc_bytes, PLANE * 3)
    assert_equal(tight.live_alloc_bytes, PLANE)


def test_pattern_prepare_and_sample_guard_overflow_and_non_finite_coords() raises:
    var budget = CompileBudget.root()
    var tiny = PatternPlan(SIMD[DType.float32, 4](0.0, 0.0, 1e-40, 1.0), Transform.identity(), List[DrawCmd]())
    var tiny_prep = prepare_pattern(tiny, Transform.identity(), 1.0, budget)
    assert_true(not tiny_prep)
    assert_equal(budget.alloc_bytes_used, 0)
    assert_equal(budget.live_alloc_bytes, 0)

    var overflow = PatternPlan(SIMD[DType.float32, 4](0.0, 0.0, 1e-36, 1.0), Transform.scale(1e38, 1.0), List[DrawCmd]())
    var overflow_failed = False
    try:
        _ = prepare_pattern(overflow, Transform.identity(), 1.0, budget)
    except e:
        overflow_failed = True
    assert_true(overflow_failed)
    assert_equal(budget.alloc_bytes_used, 0)
    assert_equal(budget.live_alloc_bytes, 0)

    # 2e38 - (-2e38) overflows f32 to +inf, so f64 rem_euclid is required to wrap cleanly.
    var wrapped = _make_sampler(Transform(1.0, 0.0, 0.0, 1.0, 2e38, -2e38), 0.25)
    assert_true(same_px(wrapped.sample(0, 0), Rgba(200, 100, 50, 255)))
    var non_finite_map = _make_sampler(Transform(3.4028234663852886e38, 0.0, 0.0, 1.0, 3.4028234663852886e38, 0.0), 0.25)
    assert_true(same_px(non_finite_map.sample(0, 0), Rgba(0, 0, 0, 0)))
    var nan_map = _make_sampler(Transform(1.0, 0.0, 0.0, 1.0, nan[DType.float32](), 0.0), 0.25)
    assert_true(same_px(nan_map.sample(0, 0), Rgba(0, 0, 0, 0)))
    var inf_scale = _make_sampler(Transform.identity(), inf[DType.float32]())
    assert_true(same_px(inf_scale.sample(0, 0), Rgba(0, 0, 0, 0)))


def _make_sampler(inv_tf: Transform, scale_x: Float32) raises -> PatternSampler:
    var data = List[UInt8]()
    for v in [200, 100, 50, 255]:
        data.append(UInt8(v))
    var tile_opt = Pixmap.from_premul_vec(UInt32(1), UInt32(1), data^)
    var tile = tile_opt.take()
    var prep = PreparedPattern(
        1, 1, 0, Transform.identity(), inv_tf, -2e38, 2e38, 4.0, 4.0, scale_x, 0.25, 255,
    )
    return PatternSampler(prep^, tile^)


def test_marker_orient_overflow_and_large_coordinate_bisect() raises:
    var pb = PathBuilder()
    pb.move_to(0.0, 0.0)
    pb.line_to(1e20, 0.0)
    pb.line_to(1e20, 1e20)
    var path_opt = pb^.finish()
    var path = path_opt.take()
    var placements = path_marker_placements(path)
    assert_equal(len(placements), 3)
    assert_equal(placements[1].pos, MARKER_MID)
    assert_true(abs(placements[1].angle_rad - pi / 4.0) < 1e-5)

    var placement = MarkerPlacement(MARKER_MID, Point.zero(), 0.0)
    for raw in ["1e38turn", "1e38rad", "1e40deg", "1e40grad", "NaN", "inf", "-inf"]:
        var budget = CompileBudget.root()
        var xml = '<marker orient="' + raw + '" markerWidth="4" markerHeight="4"/>'
        var doc = XmlDoc.parse(xml, budget)
        var mt_opt = marker_transform(doc, doc.root, placement, 1.0, SIMD[DType.float32, 2](10.0, 10.0), 12.0)
        var mt = mt_opt.take()
        assert_true(is_identity(mt.tf), "orient=" + raw)

    var grad_budget = CompileBudget.root()
    var doc_grad = XmlDoc.parse('<marker orient="100grad" markerWidth="4" markerHeight="4"/>', grad_budget)
    var mt_grad_opt = marker_transform(doc_grad, doc_grad.root, placement, 1.0, SIMD[DType.float32, 2](10.0, 10.0), 12.0)
    var mt_grad = mt_grad_opt.take()
    var sin90 = Float32(sin(pi / 2.0))
    var cos90 = Float32(cos(pi / 2.0))
    assert_true(abs(mt_grad.tf.xx - cos90) < 1e-5 and abs(mt_grad.tf.xy - sin90) < 1e-5)
    assert_true(abs(mt_grad.tf.yx + sin90) < 1e-5 and abs(mt_grad.tf.yy - cos90) < 1e-5)
    assert_equal(mt_grad.tf.x, 0.0)
    assert_equal(mt_grad.tf.y, 0.0)

    var budget = CompileBudget.root()
    var doc = XmlDoc.parse('<marker orient="auto" markerWidth="4" markerHeight="4"/>', budget)
    for bad in [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]:
        var bad_place = MarkerPlacement(MARKER_START, Point.zero(), bad)
        var mt_bad_opt = marker_transform(doc, doc.root, bad_place, 1.0, SIMD[DType.float32, 2](10.0, 10.0), 12.0)
        var mt_bad = mt_bad_opt.take()
        assert_true(is_identity(mt_bad.tf))


def svg_bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def ncmds(svg: String, opts: SvgOptions) raises -> Int:
    return len(compile_svg(svg_bytes(svg), opts).cmds)


def test_use_ancestor_cycles_and_element_coord_extent_guards() raises:
    var opts = SvgOptions.default()
    var shallow = SvgOptions.default()
    shallow.budget.max_xml_depth = 8

    var self_group = """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <g id="a"><rect x="0" y="0" width="8" height="8" fill="#ff0000"/><use href="#a" x="8"/></g>
        <use id="u" href="#u"/>
    </svg>"""
    assert_equal(ncmds(self_group, shallow), 1)
    var r1 = render_svg_rgba(svg_bytes(self_group), 16, opts)
    assert_true(same_px(px_at(r1[3], 16, 4, 4), Rgba(255, 0, 0, 255)))
    assert_true(same_px(px_at(r1[3], 16, 12, 4), Rgba(0, 0, 0, 0)))

    var nested_anc = """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <g id="outer"><g><rect width="4" height="4" fill="#0000ff"/><use href="#outer" x="8"/></g></g>
    </svg>"""
    var r2 = render_svg_rgba(svg_bytes(nested_anc), 16, shallow)
    assert_true(same_px(px_at(r2[3], 16, 2, 2), Rgba(0, 0, 255, 255)))
    assert_true(same_px(px_at(r2[3], 16, 10, 2), Rgba(0, 0, 0, 0)))

    var root_use = """<svg id="root" xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <rect width="8" height="8" fill="#ff0000"/><use href="#root" x="8"/>
    </svg>"""
    var r3 = render_svg_rgba(svg_bytes(root_use), 16, shallow)
    assert_true(same_px(px_at(r3[3], 16, 12, 4), Rgba(0, 0, 0, 0)))

    var sibling_use = """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <g id="s"><rect width="4" height="4" fill="#00ff00"/></g><use href="#s" x="8"/>
    </svg>"""
    var r4 = render_svg_rgba(svg_bytes(sibling_use), 16, opts)
    assert_true(same_px(px_at(r4[3], 16, 2, 2), Rgba(0, 255, 0, 255)))
    assert_true(same_px(px_at(r4[3], 16, 10, 2), Rgba(0, 255, 0, 255)))

    var bad_nested = """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" font-size="1e30">
        <svg x="1e20em" width="4" height="4"><rect width="4" height="4" fill="#f00"/></svg>
        <svg x="3e38" width="3e38" height="4"><rect width="4" height="4" fill="#f00"/></svg>
        <svg y="3e38" width="4" height="3e38"><rect width="4" height="4" fill="#f00"/></svg>
        <defs>
            <rect id="r" width="4" height="4" fill="#f00"/>
            <symbol id="sym" viewBox="0 0 4 4"><rect width="4" height="4" fill="#f00"/></symbol>
        </defs>
        <use href="#r" x="1e20em"/><use href="#sym" x="3e38" width="3e38" height="4"/>
        <use href="#sym" y="3e38" width="4" height="3e38"/><use href="#sym" width="0" height="4"/>
    </svg>"""
    assert_equal(ncmds(bad_nested, opts), 0)


def test_pixmap_to_linear_premul_into_linear_slice_safety() raises:
    var data = List[UInt8]()
    for v in [10, 20, 30, 255, 40, 80, 120, 128]:
        data.append(UInt8(v))
    var pm_opt = Pixmap.from_premul_vec(UInt32(2), UInt32(1), data^)
    var pm = pm_opt.take()
    var empty = List[UInt8]()
    assert_true(not pm.to_linear_premul_into(empty))
    var short = List[UInt8]()
    for _ in range(6):
        short.append(0xEE)
    assert_true(not pm.to_linear_premul_into(short))
    assert_equal(short[0], 10)
    assert_equal(short[1], 20)
    assert_equal(short[2], 30)
    assert_equal(short[3], 255)
    assert_equal(short[4], 0xEE)
    assert_equal(short[5], 0xEE)
    var long = List[UInt8]()
    for _ in range(12):
        long.append(0xEE)
    assert_true(pm.to_linear_premul_into(long))
    assert_equal(long[0], 10)
    assert_equal(long[3], 255)
    assert_equal(long[7], 128)
    for i in range(8, 12):
        assert_equal(long[i], 0xEE)


def num(v: Float32) -> Length:
    return Length(LEN_NUMBER, v)


def new_pm(w: UInt32, h: UInt32) raises -> Pixmap:
    var o = Pixmap.new(w, h)
    return o.take()


def fill_255(mut p: Pixmap):
    for i in range(len(p.data)):
        p.data[i] = 255


def all_zero(p: Pixmap) -> Bool:
    for i in range(len(p.data)):
        if p.data[i] != 0:
            return False
    return True


def test_mask_bounds_pattern_bbox_and_decoded_image_budget_guards() raises:
    # 1. apply_rendered_mask clears on empty/negative/non-finite rects and uses half-open bounds.
    var mask = new_pm(4, 4)
    fill_255(mask)
    var empties = List[SIMD[DType.float32, 4]]()
    empties.append(SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0))
    empties.append(SIMD[DType.float32, 4](0.5, 0.5, 0.0, 0.0))
    empties.append(SIMD[DType.float32, 4](0.0, 0.0, -2.0, 4.0))
    empties.append(SIMD[DType.float32, 4](0.0, 0.0, nan[DType.float32](), 4.0))
    empties.append(SIMD[DType.float32, 4](inf[DType.float32](), 0.0, 4.0, 4.0))
    empties.append(SIMD[DType.float32, 4](3e38, 0.0, 3e38, 4.0))
    for i in range(len(empties)):
        var layer = new_pm(4, 4)
        fill_255(layer)
        apply_rendered_mask(layer, mask, MASK_ALPHA, True, empties[i], Transform.identity(), Transform.identity())
        assert_true(all_zero(layer), "expected cleared layer for case " + String(i))
    var half = new_pm(4, 4)
    fill_255(half)
    apply_rendered_mask(
        half, mask, MASK_ALPHA, True, SIMD[DType.float32, 4](0.5, 0.5, 1.0, 1.0),
        Transform.identity(), Transform.identity(),
    )
    assert_true(same_px(px_at(half.data, 4, 0, 0), Rgba(255, 255, 255, 255)))
    assert_true(same_px(px_at(half.data, 4, 1, 0), Rgba(0, 0, 0, 0)))
    assert_true(same_px(px_at(half.data, 4, 0, 1), Rgba(0, 0, 0, 0)))

    # 2. prepare_mask_level represents OBB-without-bbox and invalid regions as a zero rect.
    var budget = CompileBudget.root()
    var xml = """<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><defs>
        <mask id="obb"><rect width="8" height="8" fill="white"/></mask>
        <mask id="bad" maskUnits="userSpaceOnUse" x="1e20em" y="0" width="4" height="4"/>
        <mask id="ow" width="1e40" height="8"/><mask id="oh" width="8" height="1e40"/>
        <mask id="ox" x="1e40" width="8" height="8"/>
    </defs></svg>"""
    var doc = XmlDoc.parse(xml, budget)
    var sheet = Stylesheet.from_doc(doc, budget)
    var defs = DefsTable.build(doc)
    var owned = OwnedDoc(doc^, sheet^, defs^)
    var rguard = ResourceGuard()
    var bbox = SIMD[DType.float32, 4](0.0, 0.0, 8.0, 8.0)
    var ids = List[String]()
    ids.append("obb")
    ids.append("bad")
    ids.append("ow")
    ids.append("oh")
    ids.append("ox")
    for i in range(len(ids)):
        var has_ob = i >= 2
        var fs: Float32 = 12.0
        if i == 1:
            fs = 1e30
        var prep = prepare_mask_level(
            0, owned, ids[i], Transform.identity(), has_ob, bbox,
            SIMD[DType.float32, 2](8.0, 8.0), fs, budget, rguard,
        ).value().copy()
        assert_true(prep.rect_user == SIMD[DType.float32, 4](0.0), "mask=" + ids[i])
        rguard.exit()
    var p_def = prepare_mask_level(
        0, owned, "obb", Transform.identity(), True, bbox, SIMD[DType.float32, 2](8.0, 8.0), 12.0, budget, rguard,
    ).value().copy()
    assert_true(p_def.rect_user[2] > 9.0 and p_def.rect_user[3] > 9.0)
    rguard.exit()

    # 3. record_bbox skips non-finite inverse-transformed bbox_local; <pattern> skips non-finite origin.
    var pending = List[PendingLayer]()
    pending.append(PendingLayer(
        0, 0, Transform.scale(1e-5, 1e-5), SIMD[DType.float32, 2](10.0, 10.0), 12.0,
        SIMD[DType.uint8, 4](0), 0, False, "", False, "", False, "", False,
        SIMD[DType.float32, 4](0.0), False, SIMD[DType.float32, 4](0.0),
    ))
    record_bbox(pending, Transform.identity(), SIMD[DType.float32, 4](1e35, 0.0, 2e35, 10.0))
    assert_true(pending[0].has_bbox_root)
    assert_true(pending[0].bbox_root == SIMD[DType.float32, 4](1e35, 0.0, 2e35, 10.0))
    assert_true(not pending[0].has_bbox_local)

    var bad_pat = """<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8" font-size="1e30">
        <defs><pattern id="p" patternUnits="userSpaceOnUse" x="1e20em" width="4" height="4"><rect width="4" height="4" fill="#f00"/></pattern></defs>
        <rect width="8" height="8" fill="url(#p)"/>
    </svg>"""
    assert_equal(ncmds(bad_pat, SvgOptions.default()), 0)


def test_viewport_diag_gradient_f64_transform_and_shape_guards() raises:
    # 1. Normalized viewport diagonal stays finite for large f32 viewports.
    var d = viewport_diag(SIMD[DType.float32, 2](1e30, 1e30))
    assert_true(isfinite(d) and abs(d - 1e30) / 1e30 < 1e-5)
    assert_true(isfinite(viewport_diag(SIMD[DType.float32, 2](3.4028235e38, 3.4028235e38))))
    assert_true(not isfinite(viewport_diag(SIMD[DType.float32, 2](inf[DType.float32](), 1.0))))
    assert_true(not isfinite(viewport_diag(SIMD[DType.float32, 2](nan[DType.float32](), 1.0))))
    var big_vp = SIMD[DType.float32, 2](1e30, 1e30)
    assert_true(Bool(build_circle(Optional("0"), Optional("0"), Optional("10%"), big_vp, 12.0)))
    var stroke_props = ResolvedProps()
    stroke_props.set(PROP_STROKE_WIDTH, "10%")
    var style = InheritedStyle.root(SIMD[DType.uint8, 4](0, 0, 0, 255))
    var stroke_local = style.apply_props(stroke_props, Optional[LocalProps](), big_vp)
    assert_true(not stroke_local.display_none)
    assert_true(isfinite(style.stroke_width) and abs(style.stroke_width - 1e29) / 1e29 < 1e-5)

    # 3. parse_transform and basic shape builders reject non-finite values and overflowing extents.
    var bad_tfs = List[String]()
    bad_tfs.append("scale(1e25) scale(1e25)")
    bad_tfs.append("translate(3e38) translate(3e38)")
    bad_tfs.append("rotate(180, 3e38, 3e38)")
    bad_tfs.append("translate(10, NaN)")
    bad_tfs.append("translate(10, 1e40)")
    for i in range(len(bad_tfs)):
        assert_true(is_identity(parse_transform(bad_tfs[i])), "raw=" + bad_tfs[i])
    var ok_tf = parse_transform("translate(2, 3)")
    assert_true(ok_tf.xx == 1.0 and ok_tf.yy == 1.0 and ok_tf.x == 2.0 and ok_tf.y == 3.0)
    var nested_tf = """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><g transform="scale(1e25)"><g transform="scale(1e25)"><rect width="1" height="1" fill="#f00"/></g></g></svg>"""
    assert_equal(ncmds(nested_tf, SvgOptions.default()), 0)
    var vp = SIMD[DType.float32, 2](10.0, 10.0)
    var none_s = Optional[String]()
    assert_true(not build_rect(Optional("3e38"), Optional("0"), Optional("3e38"), Optional("4"), none_s, none_s, vp, 12.0))
    assert_true(not build_rect(Optional("1e20em"), Optional("0"), Optional("4"), Optional("4"), none_s, none_s, vp, 1e30))
    assert_true(not build_rect(Optional("0"), Optional("0"), Optional("10"), Optional("10"), Optional("1e20em"), none_s, vp, 1e30))
    assert_true(not build_circle(Optional("3e38"), Optional("0"), Optional("1e38"), vp, 12.0))
    assert_true(not build_circle(Optional("0"), Optional("0"), Optional("2e38"), vp, 12.0))
    assert_true(not build_ellipse(Optional("3e38"), Optional("0"), Optional("1e38"), Optional("4"), vp, 12.0))
    assert_true(not build_ellipse(Optional("0"), Optional("0"), Optional("2e38"), Optional("4"), vp, 12.0))
    assert_true(not build_line(Optional("1e20em"), Optional("0"), Optional("4"), Optional("4"), vp, 1e30))
    assert_true(not build_line(Optional("-3e38"), Optional("0"), Optional("3e38"), Optional("0"), vp, 12.0))


def mk_lin(x1: Length, x2: Length, stops: List[GradientStop], tf: Transform, spread: Int) -> GradientDef:
    var z = num(0.0)
    return GradientDef(
        GRAD_LINEAR, x1, z, x2, z, z, z, z, z, z, False, False, z, UNITS_USER_SPACE, tf, spread, stops.copy(),
    )


def mk_rad(cx: Length, r: Length, fx: Optional[Float32], fr: Float32, stops: List[GradientStop], tf: Transform, spread: Int) -> GradientDef:
    var z = num(0.0)
    return GradientDef(
        GRAD_RADIAL, z, z, z, z, cx, z, r, num(fx.value() if fx else 0.0), z,
        Bool(fx), Bool(fx), num(fr), UNITS_USER_SPACE, tf, spread, stops.copy(),
    )


def sample_grad(g: GradientDef, vp: Float32, x: UInt32, y: UInt32) raises -> Rgba:
    var slot = GradientLut()
    var s = GradientSampler.new(
        g, SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0), Transform.identity(), 1.0, Rgba(0, 0, 0, 0),
        SIMD[DType.float32, 2](vp, vp), slot,
    ).value().copy()
    return s.sample(x, y)


def test_viewport_diag_gradient_f64_evaluation_guards() raises:
    var stops = List[GradientStop]()
    stops.append(GradientStop(0.0, Rgba(0, 0, 200, 255), False, 1.0))
    stops.append(GradientStop(1.0, Rgba(200, 0, 0, 255), False, 1.0))
    var id = Transform.identity()
    var lin_mid = sample_grad(mk_lin(num(-1e20), num(1e20), stops, id, SPREAD_PAD), 16.0, 0, 0)
    assert_true(abs(Int(lin_mid[0]) - 100) <= 2 and lin_mid[3] == 255)
    assert_true(same_px(sample_grad(mk_lin(Length(LEN_EM, 1e38), num(10.0), stops, id, SPREAD_PAD), 16.0, 0, 0), Rgba(200, 0, 0, 255)))
    var near_edge = sample_grad(mk_rad(num(0.0), num(10.0), Optional(Float32(1e20)), 0.0, stops, id, SPREAD_PAD), 16.0, 9, 0)
    assert_true(near_edge[2] > 150 and near_edge[0] < 50, "clamped focal near (10,0)")
    assert_true(same_px(sample_grad(mk_rad(num(0.0), Length(LEN_PERCENT, 0.1), None, 0.0, stops, id, SPREAD_PAD), 1e30, 0, 0), Rgba(0, 0, 200, 255)))
    assert_true(same_px(sample_grad(mk_rad(Length(LEN_EM, 1e38), num(10.0), None, 0.0, stops, id, SPREAD_PAD), 16.0, 0, 0), Rgba(200, 0, 0, 255)))


def test_gradient_lut_cache_and_composite_row_parity() raises:
    var s_a = List[GradientStop]()
    s_a.append(GradientStop(0.0, Rgba(240, 20, 40, 255), False, 1.0))
    s_a.append(GradientStop(0.5, Rgba(20, 220, 80, 200), False, 1.0))
    s_a.append(GradientStop(1.0, Rgba(10, 40, 250, 255), False, 1.0))
    var s_b = List[GradientStop]()
    s_b.append(GradientStop(0.0, Rgba(10, 20, 30, 255), False, 1.0))
    s_b.append(GradientStop(0.0, Rgba(0, 0, 0, 255), True, 0.75))
    s_b.append(GradientStop(1.0, Rgba(250, 240, 10, 180), False, 1.0))
    var s_short = List[GradientStop]()
    s_short.append(s_b[0])
    s_short.append(s_b[1])
    var s_pad_zero = List[GradientStop]()
    s_pad_zero.append(s_b[0])
    s_pad_zero.append(s_b[1])
    s_pad_zero.append(GradientStop(0.0, Rgba(0, 0, 0, 0), False, 1.0))
    var s_eight = List[GradientStop]()
    for i in range(8):
        s_eight.append(GradientStop(Float32(i) / 7.0, Rgba(UInt8(i * 30), UInt8(255 - i * 30), 90, 240), False, 1.0))
    var s_long = List[GradientStop]()
    for i in range(10):
        s_long.append(GradientStop(Float32(i) / 9.0, Rgba(UInt8(i * 25), UInt8(255 - i * 25), 128, 220), False, 1.0))

    var sk = Transform(0.8, 0.35, -0.45, 1.15, -3.25, 2.75)
    var id = Transform.identity()

    def lin(stops: List[GradientStop], x2: Float32, tf: Transform, spread: Int) -> GradientDef:
        return mk_lin(num(0.0), num(x2), stops, tf, spread)

    def rad(stops: List[GradientStop], fx: Float32, fr: Float32, tf: Transform, spread: Int) -> GradientDef:
        var z = num(0.0)
        return GradientDef(
            GRAD_RADIAL, z, z, z, z, num(8.0), num(6.0), num(10.0), num(fx), num(4.0), True, True,
            num(fr), UNITS_USER_SPACE, tf, spread, stops.copy(),
        )

    var defs = List[GradientDef]()
    var ops = List[Float32]()
    var ccs = List[Rgba]()

    def add(mut defs: List[GradientDef], mut ops: List[Float32], mut ccs: List[Rgba], d: GradientDef, op: Float32, cc: Rgba):
        defs.append(d.copy())
        ops.append(op)
        ccs.append(cc)

    var black = Rgba(0, 0, 0, 255)
    add(defs, ops, ccs, lin(s_a, 16.0, id, SPREAD_PAD), 1.0, black)
    add(defs, ops, ccs, lin(s_a, 16.0, sk, SPREAD_REFLECT), 1.0, Rgba(255, 0, 0, 255))
    add(defs, ops, ccs, lin(s_a, 0.0, id, SPREAD_PAD), 1.0, black)
    add(defs, ops, ccs, lin(s_a, 16.0, sk, SPREAD_REPEAT), 0.4, black)
    add(defs, ops, ccs, lin(s_b, 16.0, sk, SPREAD_PAD), 1.0, Rgba(10, 200, 240, 255))
    add(defs, ops, ccs, lin(s_b, 16.0, sk, SPREAD_PAD), 1.0, Rgba(200, 10, 90, 160))
    add(defs, ops, ccs, lin(s_short, 16.0, id, SPREAD_PAD), 0.7, Rgba(200, 10, 90, 160))
    add(defs, ops, ccs, lin(s_pad_zero, 16.0, id, SPREAD_PAD), 0.7, Rgba(200, 10, 90, 160))
    add(defs, ops, ccs, lin(s_eight, 16.0, id, SPREAD_PAD), 1.0, black)
    add(defs, ops, ccs, rad(s_long, 5.0, 1.5, sk, SPREAD_REPEAT), 0.85, black)
    add(defs, ops, ccs, lin(s_eight, 16.0, id, SPREAD_PAD), 1.0, black)
    add(defs, ops, ccs, rad(s_b, 6.0, 0.0, id, SPREAD_REFLECT), 0.6, Rgba(80, 160, 240, 200))
    add(defs, ops, ccs, rad(s_a, 8.0, 8.0, sk, SPREAD_PAD), 1.0, black)
    add(defs, ops, ccs, rad(s_a, 8.0, 10.0, sk, SPREAD_PAD), 1.0, black)

    var mask = List[UInt8]()
    for v in [0, 255, 1, 127, 128, 254, 0, 63, 255, 19, 255, 0]:
        mask.append(UInt8(v))
    var seed = List[UInt8]()
    for v in [0, 0, 0, 0, 40, 20, 10, 120, 200, 200, 200, 255, 15, 30, 45, 90]:
        seed.append(UInt8(v))
    var bbox = SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0)
    var vp = SIMD[DType.float32, 2](16.0, 16.0)
    var slot = GradientLut()
    var ys = List[UInt32]()
    ys.append(0)
    ys.append(5)
    ys.append(11)
    var xs = List[UInt32]()
    xs.append(0)
    xs.append(3)
    xs.append(7)
    for ci in range(len(defs)):
        var fresh = GradientLut()
        var exp = GradientSampler.new(defs[ci], bbox, id, ops[ci], ccs[ci], vp, fresh).value().copy()
        var act = GradientSampler.new(defs[ci], bbox, id, ops[ci], ccs[ci], vp, slot).value().copy()
        for k in range(3):
            var y = ys[k]
            var x0 = xs[k]
            var got = List[UInt8]()
            for i in range(len(mask) * 4):
                got.append(seed[i % len(seed)])
            var want = got.copy()
            act.composite_row(y, x0, mask, got, 0)
            for i in range(len(mask)):
                var cov = Int(mask[i])
                if cov != 0:
                    src_over_pixel(want, i * 4, scale_premul(exp.sample(x0 + UInt32(i), y), cov))
            for i in range(len(got)):
                assert_equal(got[i], want[i], "case=" + String(ci) + " y=" + String(y) + " i=" + String(i))

    var rs = List[UInt8]()
    rs.append(20)
    rs.append(200)
    rs.append(110)
    rs.append(250)
    for k in range(4):
        var r = rs[k]
        var tmp = List[GradientStop]()
        tmp.append(GradientStop(0.0, Rgba(r, 0, 0, 255), False, 1.0))
        tmp.append(GradientStop(1.0, Rgba(0, 0, r, 255), False, 1.0))
        var def_ = lin(tmp, 16.0, id, SPREAD_PAD)
        var fresh = GradientLut()
        var exp = GradientSampler.new(def_, bbox, id, 1.0, Rgba(0, 0, 0, 0), vp, fresh).value().copy()
        var act = GradientSampler.new(def_, bbox, id, 1.0, Rgba(0, 0, 0, 0), vp, slot).value().copy()
        assert_true(same_px(act.sample(0, 0), exp.sample(0, 0)), "r=" + String(r))

    var s0 = GradientSampler.new(defs[0], bbox, id, 1.0, Rgba(0, 0, 0, 0), vp, slot).value().copy()
    var short_dst = List[UInt8]()
    var want_short = List[UInt8]()
    for _ in range(10):
        short_dst.append(0xAA)
        want_short.append(0xAA)
    var short_mask = List[UInt8]()
    for v in [255, 128, 255, 255]:
        short_mask.append(UInt8(v))
    s0.composite_row(0, UInt32(4294967295), short_mask, short_dst, 0)
    src_over_pixel(want_short, 0, scale_premul(s0.sample(UInt32(4294967295), 0), 255))
    src_over_pixel(want_short, 4, scale_premul(s0.sample(UInt32(4294967295), 0), 128))
    for i in range(10):
        assert_equal(short_dst[i], want_short[i])


def rgba_of(d: List[UInt8], x: Int, y: Int) -> Rgba:
    return px_at(d, 64, x, y)


def assert_same_outside_and_inside(
    sub: List[UInt8], full: List[UInt8], x0: Int, x1: Int, y0: Int, y1: Int, what: String
) raises:
    for y in range(64):
        for x in range(64):
            var expected = Rgba(0, 0, 0, 0)
            if x >= x0 and x < x1 and y >= y0 and y < y1:
                expected = rgba_of(full, x, y)
            assert_true(same_px(rgba_of(sub, x, y), expected), what + " mismatch at " + String(x) + "," + String(y))


def test_bounded_dirty_rect_solid_gradient_pattern_crisp_and_clip_preserve_exact_pixels() raises:
    # 1. Solid + currentColor + offscreen shape keep exact pixels.
    var solid_svg = """<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">
        <rect x="6" y="8" width="10" height="12" fill="#e02040"/>
        <rect x="30" y="14" width="8" height="6" fill="currentColor"/>
        <rect x="100" y="100" width="12" height="12" fill="#00ff00"/>
    </svg>"""
    var opts = SvgOptions.default()
    opts.current_color = SIMD[DType.uint8, 4](10, 200, 150, 255)
    var solid = render_svg_rgba(svg_bytes(solid_svg), 64, opts)[3].copy()
    for y in range(64):
        for x in range(64):
            var expected = Rgba(0, 0, 0, 0)
            if x >= 6 and x < 16 and y >= 8 and y < 20:
                expected = Rgba(0xE0, 0x20, 0x40, 255)
            elif x >= 30 and x < 38 and y >= 14 and y < 20:
                expected = Rgba(10, 200, 150, 255)
            assert_true(same_px(rgba_of(solid, x, y), expected), "solid mismatch at " + String(x) + "," + String(y))

    var default_opts = SvgOptions.default()

    # 2. Gradient sampling inside an offset dirty rect stays in full-surface coordinates.
    var grad_defs = """<defs>
            <linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="64" y2="0">
                <stop offset="0%" stop-color="#000000"/>
                <stop offset="100%" stop-color="#ff8040"/>
            </linearGradient>
        </defs>"""
    var head = """<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">"""
    var grad_full = render_svg_rgba(
        svg_bytes(head + grad_defs + """<rect x="0" y="0" width="64" height="64" fill="url(#g)"/></svg>"""), 64, default_opts
    )[3].copy()
    var grad_sub = render_svg_rgba(
        svg_bytes(head + grad_defs + """<rect x="28" y="14" width="18" height="12" fill="url(#g)"/></svg>"""), 64, default_opts
    )[3].copy()
    assert_true(rgba_of(grad_sub, 28, 14)[0] > 80)
    assert_same_outside_and_inside(grad_sub, grad_full, 28, 46, 14, 26, "gradient")

    # 3. Pattern compositing reads tight sub-mask bytes while sampling the tile at full-surface (x, y).
    var pat_defs = """<defs>
            <pattern id="p" width="8" height="8" patternUnits="userSpaceOnUse">
                <rect x="0" y="0" width="4" height="4" fill="#ff0000"/>
                <rect x="4" y="0" width="4" height="4" fill="#00ff00"/>
                <rect x="0" y="4" width="4" height="4" fill="#0000ff"/>
                <rect x="4" y="4" width="4" height="4" fill="#ffff00"/>
            </pattern>
        </defs>"""
    var pat_full = render_svg_rgba(
        svg_bytes(head + pat_defs + """<rect x="0" y="0" width="64" height="64" fill="url(#p)"/></svg>"""), 64, default_opts
    )[3].copy()
    var pat_sub = render_svg_rgba(
        svg_bytes(head + pat_defs + """<rect x="19" y="13" width="11" height="9" fill="url(#p)"/></svg>"""), 64, default_opts
    )[3].copy()
    assert_true(same_px(rgba_of(pat_sub, 19, 13), Rgba(0, 0, 255, 255)))
    assert_true(same_px(rgba_of(pat_sub, 24, 16), Rgba(255, 0, 0, 255)))
    assert_same_outside_and_inside(pat_sub, pat_full, 19, 30, 13, 22, "pattern")

    # 4. (sentinel part) bounded rasterization writes only inside the dirty rect.
    var scratch = Scratch()
    var bp = PathBuilder()
    bp.move_to(10.0, 12.0)
    bp.line_to(18.0, 12.0)
    bp.line_to(18.0, 20.0)
    bp.line_to(10.0, 20.0)
    bp.close()
    var box_path = bp^.finish().value().copy()
    for c in range(2):
        var sentinel = List[UInt8]()
        for _ in range(32 * 32):
            sentinel.append(0xAA)
        var dirty = rasterize_path_mask_bounded(box_path, RULE_NONZERO, 32, 32, c == 1, scratch, sentinel)
        assert_true(Bool(dirty))
        var r = dirty.value()
        assert_true(r[0] == 10 and r[1] == 12 and r[2] == 18 and r[3] == 20)
        for y in range(32):
            for x in range(32):
                var expected: UInt8 = 0xAA
                if x >= 10 and x < 18 and y >= 12 and y < 20:
                    expected = 255
                assert_equal(sentinel[y * 32 + x], expected)

    # 6. <clipPath> with disjoint and offscreen siblings unions cleanly.
    var clip_svg = head + """
        <defs>
            <clipPath id="c">
                <rect x="4" y="4" width="12" height="12"/>
                <rect x="200" y="200" width="10" height="10"/>
                <rect x="40" y="40" width="12" height="12"/>
            </clipPath>
        </defs>
        <g clip-path="url(#c)">
            <rect x="0" y="0" width="64" height="64" fill="#336699"/>
        </g>
    </svg>"""
    var clipped = render_svg_rgba(svg_bytes(clip_svg), 64, default_opts)[3].copy()
    assert_true(same_px(rgba_of(clipped, 8, 8), Rgba(0x33, 0x66, 0x99, 255)))
    assert_true(same_px(rgba_of(clipped, 46, 46), Rgba(0x33, 0x66, 0x99, 255)))
    assert_true(same_px(rgba_of(clipped, 24, 24), Rgba(0, 0, 0, 0)))
    assert_true(same_px(rgba_of(clipped, 46, 8), Rgba(0, 0, 0, 0)))


def raises_msg(svg: String, px: UInt32, opts: SvgOptions, expected: String) raises -> Bool:
    try:
        _ = render_svg_rgba(svg_bytes(svg), px, opts)
        return False
    except e:
        return String(e) == expected


def test_svg_dimensions_reject_scale_overflow_render_paths() raises:
    # Partial: preflight_svg_dimensions, preflight_compiled_svg_dimensions, render_svg_cover and
    # CompiledSvg.render (RenderOptions) are not ported, so only the render_svg_rgba and
    # render_compiled_svg_pixmap rejections are checked.
    var opts = SvgOptions.default()
    var expected = "SVG has invalid or zero dimensions"
    var tiny_svg = """<svg xmlns="http://www.w3.org/2000/svg" width="1e-40" height="1e-40"/>"""
    var tiny = compile_svg(svg_bytes(tiny_svg), opts)
    var failed = False
    try:
        _ = render_compiled_svg_pixmap(tiny, 0, opts)
    except e:
        failed = String(e) == expected
    assert_true(failed)
    assert_true(raises_msg("""<svg xmlns="http://www.w3.org/2000/svg" width="1e-38" height="1e-38"/>""", 100, opts, expected))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
