# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/tests.rs (step 68.4, render halves).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (render-half upstream tests, no threads or unwinding):
#   mask_type_alpha_vs_luminance_distinction
#   non_scaling_stroke_is_unaffected_by_render_stroke_scale
#   live filter budget half of fragment_enforces_max_bytes_and_live_filter_budget_enforces_max_alloc
#   object_bounding_box_unitless_lengths_and_root_svg_layer
#   nested_clip_path_intersects_child_and_parent_clips_instead_of_unioning
#   marker_viewbox_clips_in_viewport_space_for_positive_and_negative_origins
#   filter_feimage_cycle_is_broken_by_shared_guard (render half)
#   filter_runs_before_clip_path_and_mask (render half)
# Not ported here:
#   fragment_and_parameterized_render_options_reuse_compiled_doc: uses SvgDocument::from_fragment and
#     render_rgba, which have no Mojo entry point yet (compile_icon_plan is the closest).
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.mod import render_svg_rgba
from rune_svg.limits import SvgOptions


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _px(rgba: List[UInt8], w: Int, x: Int, y: Int) -> SIMD[DType.uint8, 4]:
    var idx = (y * w + x) * 4
    return SIMD[DType.uint8, 4](rgba[idx], rgba[idx + 1], rgba[idx + 2], rgba[idx + 3])


def test_mask_type_alpha_vs_luminance_distinction() raises:
    # A pure black opaque rect in a mask: under mask-type alpha the red rect is fully visible;
    # under the default luminance mask-type black has zero luminance and the rect is invisible.
    var alpha_svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<defs><mask id=\"m\" style=\"mask-type:alpha\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"16\" height=\"16\">"
        + "<rect width=\"16\" height=\"16\" fill=\"#000000\"/></mask></defs>"
        + "<g mask=\"url(#m)\"><rect width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    var lum_svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<defs><mask id=\"m\" mask-type=\"luminance\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"16\" height=\"16\">"
        + "<rect width=\"16\" height=\"16\" fill=\"#000000\"/></mask></defs>"
        + "<g mask=\"url(#m)\"><rect width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    var ra = render_svg_rgba(_bytes(alpha_svg), 16, SvgOptions.default())
    var rl = render_svg_rgba(_bytes(lum_svg), 16, SvgOptions.default())
    assert_equal(_px(ra[3], 16, 8, 8), SIMD[DType.uint8, 4](255, 0, 0, 255))
    assert_equal(_px(rl[3], 16, 8, 8), SIMD[DType.uint8, 4](0, 0, 0, 0))


def test_non_scaling_stroke_is_unaffected_by_render_stroke_scale() raises:
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\">"
        + "<line x1=\"2\" y1=\"12\" x2=\"22\" y2=\"12\" stroke=\"#ffffff\" stroke-width=\"2\" vector-effect=\"non-scaling-stroke\"/></svg>"
    )
    var o1 = SvgOptions.default()
    o1.stroke_scale = 1.0
    var o3 = SvgOptions.default()
    o3.stroke_scale = 3.0
    var s1 = render_svg_rgba(_bytes(svg), 24, o1)
    var s3 = render_svg_rgba(_bytes(svg), 24, o3)
    assert_true(s1[3] == s3[3], "non-scaling-stroke must ignore stroke_scale")


def test_live_filter_budget_refuses_blur_alloc() raises:
    # Render half of fragment_enforces_max_bytes_and_live_filter_budget_enforces_max_alloc: a tight
    # max_alloc_bytes (room for 2 planes, not canvas + layer + blur scratch) refuses the blur group.
    var tight = SvgOptions.default()
    tight.budget.max_alloc_bytes = 32 * 32 * 4 * 2
    var blur_svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<defs><filter id=\"b\"><feGaussianBlur stdDeviation=\"2\"/></filter></defs>"
        + "<g filter=\"url(#b)\"><rect width=\"32\" height=\"32\" fill=\"#f00\"/></g></svg>"
    )
    var refused = False
    try:
        _ = render_svg_rgba(_bytes(blur_svg), 32, tight)
    except:
        refused = True
    assert_true(refused, "render must refuse the blur allocation under max_alloc_bytes")


def test_object_bounding_box_unitless_lengths_and_root_svg_layer() raises:
    # Unitless x="0.25" width="0.5" under objectBoundingBox covers [8..24] on a 32x32 rect; the root
    # <svg opacity="0.5"> halves the alpha inside that span.
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\" opacity=\"0.5\">"
        + "<defs><mask id=\"m\" maskUnits=\"objectBoundingBox\" x=\"0.25\" y=\"0\" width=\"0.5\" height=\"1\">"
        + "<rect x=\"0\" y=\"0\" width=\"32\" height=\"32\" fill=\"#ffffff\"/></mask></defs>"
        + "<rect x=\"0\" y=\"0\" width=\"32\" height=\"32\" fill=\"#ff0000\" mask=\"url(#m)\"/></svg>"
    )
    var r = render_svg_rgba(_bytes(svg), 32, SvgOptions.default())
    var rgba = r[3].copy()
    assert_equal(_px(rgba, 32, 4, 16)[3], 0)
    assert_equal(_px(rgba, 32, 28, 16)[3], 0)
    var a = Int(_px(rgba, 32, 16, 16)[3])
    assert_true(a >= 120 and a <= 136, "expected root opacity ~0.5")


def test_nested_clip_path_intersects_child_and_parent_clips() raises:
    # A child of <clipPath id="outer"> with its own clip-path intersects the two clips; siblings union.
    var nested = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<defs><clipPath id=\"inner\"><rect x=\"0\" y=\"0\" width=\"8\" height=\"16\"/></clipPath>"
        + "<clipPath id=\"outer\"><rect x=\"0\" y=\"0\" width=\"16\" height=\"8\" clip-path=\"url(#inner)\"/></clipPath></defs>"
        + "<rect width=\"16\" height=\"16\" fill=\"#00ff00\" clip-path=\"url(#outer)\"/></svg>"
    )
    var r = render_svg_rgba(_bytes(nested), 16, SvgOptions.default())
    assert_equal((r[0], r[1]), (UInt32(16), UInt32(16)))
    var rgba = r[3].copy()
    assert_equal(_px(rgba, 16, 4, 4), SIMD[DType.uint8, 4](0, 255, 0, 255))
    assert_equal(_px(rgba, 16, 12, 4)[3], 0)
    assert_equal(_px(rgba, 16, 4, 12)[3], 0)
    assert_equal(_px(rgba, 16, 12, 12)[3], 0)

    var sibling = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<defs><clipPath id=\"left\"><rect x=\"0\" y=\"0\" width=\"8\" height=\"16\"/></clipPath>"
        + "<clipPath id=\"combo\"><rect x=\"0\" y=\"0\" width=\"16\" height=\"8\" clip-path=\"url(#left)\"/>"
        + "<rect x=\"8\" y=\"8\" width=\"8\" height=\"8\"/></clipPath></defs>"
        + "<rect width=\"16\" height=\"16\" fill=\"#00ff00\" clip-path=\"url(#combo)\"/></svg>"
    )
    var r2 = render_svg_rgba(_bytes(sibling), 16, SvgOptions.default())
    var rgba2 = r2[3].copy()
    assert_equal(_px(rgba2, 16, 4, 4), SIMD[DType.uint8, 4](0, 255, 0, 255))
    assert_equal(_px(rgba2, 16, 12, 12), SIMD[DType.uint8, 4](0, 255, 0, 255))
    assert_equal(_px(rgba2, 16, 12, 4)[3], 0)
    assert_equal(_px(rgba2, 16, 4, 12)[3], 0)


def test_marker_viewbox_clips_in_viewport_space() raises:
    # Positive viewBox origin (10,10,20,20) in a 10x10 viewport centred at (20,20): overflow clips.
    var pos = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"40\" viewBox=\"0 0 40 40\">"
        + "<defs><marker id=\"pos\" viewBox=\"10 10 20 20\" refX=\"20\" refY=\"20\" markerWidth=\"10\" markerHeight=\"10\" markerUnits=\"userSpaceOnUse\">"
        + "<rect x=\"10\" y=\"10\" width=\"20\" height=\"20\" fill=\"#ff0000\"/>"
        + "<rect x=\"30\" y=\"10\" width=\"10\" height=\"20\" fill=\"#00ff00\"/></marker></defs>"
        + "<path d=\"M 10 20 L 20 20\" fill=\"none\" stroke=\"none\" marker-end=\"url(#pos)\"/></svg>"
    )
    var rp = render_svg_rgba(_bytes(pos), 40, SvgOptions.default())
    assert_equal((rp[0], rp[1]), (UInt32(40), UInt32(40)))
    var pr = rp[3].copy()
    assert_equal(_px(pr, 40, 20, 20), SIMD[DType.uint8, 4](255, 0, 0, 255))
    assert_equal(_px(pr, 40, 16, 16), SIMD[DType.uint8, 4](255, 0, 0, 255))
    assert_equal(_px(pr, 40, 23, 23), SIMD[DType.uint8, 4](255, 0, 0, 255))
    assert_equal(_px(pr, 40, 27, 20)[3], 0)

    # Negative viewBox origin (-10,-10,20,20): both quadrants visible, overflow clipped.
    var neg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"40\" viewBox=\"0 0 40 40\">"
        + "<defs><marker id=\"neg\" viewBox=\"-10 -10 20 20\" refX=\"0\" refY=\"0\" markerWidth=\"10\" markerHeight=\"10\" markerUnits=\"userSpaceOnUse\">"
        + "<rect x=\"-10\" y=\"-10\" width=\"20\" height=\"20\" fill=\"#0000ff\"/>"
        + "<rect x=\"-20\" y=\"-10\" width=\"10\" height=\"20\" fill=\"#00ff00\"/></marker></defs>"
        + "<path d=\"M 10 20 L 20 20\" fill=\"none\" stroke=\"none\" marker-end=\"url(#neg)\"/></svg>"
    )
    var rn = render_svg_rgba(_bytes(neg), 40, SvgOptions.default())
    var nr = rn[3].copy()
    assert_equal(_px(nr, 40, 17, 17), SIMD[DType.uint8, 4](0, 0, 255, 255))
    assert_equal(_px(nr, 40, 23, 23), SIMD[DType.uint8, 4](0, 0, 255, 255))
    assert_equal(_px(nr, 40, 12, 20)[3], 0)

    # Percentage lengths resolve against the marker's inner viewBox [20,20], not the 40x40 canvas.
    var pct = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"40\" viewBox=\"0 0 40 40\">"
        + "<defs><marker id=\"pct\" viewBox=\"0 0 20 20\" refX=\"10\" refY=\"10\" markerWidth=\"10\" markerHeight=\"10\" markerUnits=\"userSpaceOnUse\">"
        + "<rect x=\"0\" y=\"0\" width=\"50%\" height=\"100%\" fill=\"#ff00ff\"/></marker></defs>"
        + "<path d=\"M 10 20 L 20 20\" fill=\"none\" stroke=\"none\" marker-end=\"url(#pct)\"/></svg>"
    )
    var rq = render_svg_rgba(_bytes(pct), 40, SvgOptions.default())
    var qr = rq[3].copy()
    assert_equal(_px(qr, 40, 17, 20), SIMD[DType.uint8, 4](255, 0, 255, 255))
    assert_equal(_px(qr, 40, 23, 20)[3], 0)


def test_filter_feimage_cycle_is_broken_by_shared_guard() raises:
    # A cyclic <filter>/<feImage>/<g> must break cleanly: render returns a 32x32 RGBA buffer.
    var cyclic = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<defs><filter id=\"f\"><feImage href=\"#g\"/></filter></defs>"
        + "<g id=\"g\" filter=\"url(#f)\"><rect width=\"32\" height=\"32\" fill=\"#22c55e\"/></g></svg>"
    )
    var r = render_svg_rgba(_bytes(cyclic), 32, SvgOptions.default())
    assert_equal(len(r[3]), 32 * 32 * 4)


def test_filter_runs_before_clip_path_and_mask() raises:
    # Filter runs BEFORE clip-path (SVG 1.1): blur must not bleed outside the clip boundary.
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<defs><filter id=\"b\"><feGaussianBlur stdDeviation=\"3\"/></filter>"
        + "<clipPath id=\"c\"><rect x=\"10\" y=\"10\" width=\"12\" height=\"12\"/></clipPath></defs>"
        + "<g filter=\"url(#b)\" clip-path=\"url(#c)\"><rect x=\"8\" y=\"8\" width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    var r = render_svg_rgba(_bytes(svg), 32, SvgOptions.default())
    var rgba = r[3].copy()
    assert_true(_px(rgba, 32, 16, 16)[0] > 200)
    assert_equal(_px(rgba, 32, 8, 16)[3], 0)
    assert_equal(_px(rgba, 32, 24, 16)[3], 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
