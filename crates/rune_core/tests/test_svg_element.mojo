# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_element import (
    SvgTagCategory, SvgTagKind, classify_svg_element, disallowed_svg_element,
)
from rune_core.svg_sanitize_types import SvgDiagnosticKind


def test_restricted_svg_element_allowlist_and_categories() raises:
    var allowed = [
        ("svg", "svg", SvgTagCategory.Root),
        ("g", "g", SvgTagCategory.Group),
        ("path", "path", SvgTagCategory.Shape),
        ("circle", "circle", SvgTagCategory.Shape),
        ("ellipse", "ellipse", SvgTagCategory.Shape),
        ("rect", "rect", SvgTagCategory.Shape),
        ("line", "line", SvgTagCategory.Shape),
        ("polyline", "polyline", SvgTagCategory.Shape),
        ("polygon", "polygon", SvgTagCategory.Shape),
        ("animate", "animate", SvgTagCategory.Animation),
        ("animateTransform", "animateTransform", SvgTagCategory.Animation),
        ("set", "set", SvgTagCategory.Animation),
        ("title", "title", SvgTagCategory.Skip),
        ("desc", "desc", SvgTagCategory.Skip),
    ]
    for name, canonical, category in allowed:
        var kind = classify_svg_element(name)
        assert_equal(kind.value().tag(), canonical)
        assert_equal(kind.value().category() == category, True)


def test_unknown_and_case_variant_names_are_disallowed() raises:
    assert_equal(classify_svg_element("script") == None, True)
    assert_equal(classify_svg_element("SCRIPT") == None, True)
    var diagnostic = disallowed_svg_element("script")
    assert_equal(diagnostic.kind == SvgDiagnosticKind.DisallowedElement, True)
    assert_equal(diagnostic.element, Optional[String]("script"))
    assert_equal(diagnostic.display(), "disallowed element <script>")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
