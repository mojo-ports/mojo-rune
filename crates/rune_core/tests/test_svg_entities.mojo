# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_entities import validate_svg_entities


def test_predefined_xml_entities_are_allowed() raises:
    assert_equal(validate_svg_entities("plain text"), None)
    assert_equal(validate_svg_entities("&amp;&lt;&gt;&quot;&apos;"), None)
    assert_equal(validate_svg_entities("A&amp;B"), None)


def test_unknown_numeric_and_unterminated_entities_are_rejected() raises:
    assert_equal(validate_svg_entities("&custom;"), Optional[String]("disallowed XML entity &custom;"))
    assert_equal(validate_svg_entities("&#106;"), Optional[String]("disallowed XML entity &#106;"))
    assert_equal(validate_svg_entities("&#x6a;"), Optional[String]("disallowed XML entity &#x6a;"))
    assert_equal(validate_svg_entities("unfinished&"), Optional[String]("malformed XML entity"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
