# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_limits import SvgLimits
from rune_core.svg_structure import validate_svg_structure


def _valid(raw: String) -> Bool:
    var result = validate_svg_structure(raw, SvgLimits.default())
    if result:
        return False
    return True


def test_structure_accepts_geometry_and_metadata_text() raises:
    assert_equal(
        _valid("<svg><title lang='en' data-label='check'>A &amp; B</title><g><path d='M0 0'/></g></svg>"),
        True,
    )


def test_structure_rejects_unknown_nested_and_incomplete_documents() raises:
    var script = validate_svg_structure("<svg><script/></svg>", SvgLimits.default())
    assert_equal(script.value().display(), "disallowed element <script>")
    var nested = validate_svg_structure("<svg><svg/></svg>", SvgLimits.default())
    assert_equal(nested.value().display(), "nested <svg> is not allowed")
    var shape_child = validate_svg_structure("<svg><path><g/></path></svg>", SvgLimits.default())
    assert_equal(shape_child.value().display(), "nested element <g> inside shape tag")
    var no_shapes = validate_svg_structure("<svg><title>text</title></svg>", SvgLimits.default())
    assert_equal(no_shapes.value().display(), "SVG draws no geometry")
    var mismatch = validate_svg_structure("<svg><g></svg>", SvgLimits.default())
    assert_equal(mismatch.value().display(), "mismatched closing tag </svg> (expected </g>)")
    var unsafe = validate_svg_structure("<svg><path d='M0 0' href='#x'/></svg>", SvgLimits.default())
    assert_equal(unsafe.value().display(), "disallowed attribute \"href\" on <path>")
    var metadata_attr = validate_svg_structure("<svg><title style='color:red'>text</title><path/></svg>", SvgLimits.default())
    assert_equal(metadata_attr.value().display(), "disallowed attribute \"style\" on <title>")


def test_structure_enforces_element_depth_and_shape_budgets() raises:
    var defaults = SvgLimits.default()
    var shallow = SvgLimits(
        defaults.max_svg_bytes, defaults.max_output_bytes, 1, defaults.max_elements,
        defaults.max_shapes, defaults.max_layers, defaults.max_animations,
        defaults.max_attrs_per_tag, defaults.max_path_bytes, defaults.max_path_commands,
        defaults.max_points_numbers, defaults.max_keyframes, defaults.max_dash_entries,
        defaults.min_dash_sum, defaults.max_transform_ops, defaults.min_view_dim,
        defaults.max_view_dim, defaults.min_dur_secs, defaults.max_clock_secs,
        defaults.max_repeat_count, defaults.max_coord, defaults.max_stroke_width,
        defaults.max_scale, defaults.max_skew_deg, defaults.min_spline_y, defaults.max_spline_y,
    )
    var depth = validate_svg_structure("<svg><g><path/></g></svg>", shallow)
    assert_equal(depth.value().display(), "SVG exceeds nesting depth limit (1)")

    var few_shapes = SvgLimits.default()
    few_shapes.max_shapes = 1
    var shapes = validate_svg_structure("<svg><path/><circle/></svg>", few_shapes)
    assert_equal(shapes.value().display(), "SVG exceeds shape limit (1)")


def test_circle_and_ellipse_scalar_geometry_is_finite_and_bounded() raises:
    assert_equal(_valid("<svg><circle cx='-5px' cy='+2.5' r='3e1'/></svg>"), True)
    assert_equal(_valid("<svg><ellipse cx='1' cy='2' rx='3px' ry='4.5'/></svg>"), True)
    var invalid = validate_svg_structure("<svg><circle cx='oops' r='1'/></svg>", SvgLimits.default())
    assert_equal(invalid.value().display(), "invalid number \"oops\" in cx on <circle>")
    var negative = validate_svg_structure("<svg><circle r='-2'/></svg>", SvgLimits.default())
    assert_equal(negative.value().display(), "negative r \"-2\" on <circle>")
    var out_of_range = validate_svg_structure("<svg><circle r='5000'/></svg>", SvgLimits.default())
    assert_equal(out_of_range.value().display(), "r coordinate \"5000\" out of bounds on <circle>")
    var infinite = validate_svg_structure("<svg><circle r='1e39'/></svg>", SvgLimits.default())
    assert_equal(infinite.value().display(), "non-finite number \"1e39\" in r on <circle>")
    assert_equal(_valid("<svg><rect x='-2' y='3px' width='4' height='5'/><line x1='0' y1='1' x2='2' y2='3'/></svg>"), True)
    var negative_width = validate_svg_structure("<svg><rect width='-1'/></svg>", SvgLimits.default())
    assert_equal(negative_width.value().display(), "negative width \"-1\" on <rect>")
    var line_range = validate_svg_structure("<svg><line x1='5000'/></svg>", SvgLimits.default())
    assert_equal(line_range.value().display(), "x1 coordinate \"5000\" out of bounds on <line>")


def test_polyline_and_polygon_points_are_pairwise_bounded() raises:
    assert_equal(_valid("<svg><polyline points='0,0 10,0 10,10'/><polygon points='1 1 2 2'/></svg>"), True)
    var missing = validate_svg_structure("<svg><polyline/></svg>", SvgLimits.default())
    assert_equal(missing.value().display(), "<polyline> missing points attribute")
    var too_few = validate_svg_structure("<svg><polygon points='0 0 1'/></svg>", SvgLimits.default())
    assert_equal(too_few.value().display(), "invalid points list on <polygon>")
    var bad_number = validate_svg_structure("<svg><polyline points='0 0 1 nope'/></svg>", SvgLimits.default())
    assert_equal(bad_number.value().display(), "invalid number \"nope\" in points on <polyline>")
    var out_of_bounds = validate_svg_structure("<svg><polygon points='0 0 5000 2'/></svg>", SvgLimits.default())
    assert_equal(out_of_bounds.value().display(), "points coordinate out of bounds on <polygon>")


def test_root_view_box_has_four_finite_bounded_numbers() raises:
    assert_equal(_valid("<svg viewBox='-10 2 20 10'><rect width='20' height='10'/></svg>"), True)
    var arity = validate_svg_structure("<svg viewBox='0 0 10'/><path/>", SvgLimits.default())
    assert_equal(arity.value().display(), "invalid viewBox \"0 0 10\" on <svg>")
    var non_numeric = validate_svg_structure("<svg viewBox='a 0 10 10'><path/></svg>", SvgLimits.default())
    assert_equal(non_numeric.value().display(), "invalid number \"a\" in viewBox on <svg>")
    var zero = validate_svg_structure("<svg viewBox='0 0 0 10'><path/></svg>", SvgLimits.default())
    assert_equal(zero.value().display(), "viewBox \"0 0 0 10\" out of bounds on <svg>")
    var too_large = validate_svg_structure("<svg viewBox='0 0 5000 10'><path/></svg>", SvgLimits.default())
    assert_equal(too_large.value().display(), "viewBox \"0 0 5000 10\" out of bounds on <svg>")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
