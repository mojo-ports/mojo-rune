# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/tests.rs (inline tests).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import nan, inf, pi, sin, cos
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.pattern import PatternSampler, PreparedPattern, prepare_pattern
from rune_svg.blit.pixmap import Pixmap, Rgba
from rune_svg.blit.mod import render_compiled
from rune_svg.compile_ir import CompiledSvg, DrawCmd, PatternPlan
from rune_svg.compile_marker import MARKER_MID, MARKER_START, marker_transform, path_marker_placements, MarkerPlacement
from rune_svg.compile_mod import compile_svg
from rune_svg.css_color import RGBA, display_p3_to_srgb, parse_color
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
