# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/view_box.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_view_box import ViewBox, parse_root_svg, parse_view_box_attr, resolve, skip_doctype


def test_view_box_authority_and_float_syntax() raises:
    var icon = Icon.svg("mark", "<svg viewBox='-3.5,+.25 12,2E+1'/>")
    assert_equal(icon.view_box().value(), ViewBox(-3.5, 0.25, 12.0, 20.0))
    assert_equal(resolve("<path/>", 24.0).value(), ViewBox(0.0, 0.0, 24.0, 24.0))
    assert_false(Bool(resolve("<svg viewBox='0 0 0 3'/>", 24.0)))
    assert_false(Bool(parse_view_box_attr("0 0 1 2,")))
    assert_false(Bool(parse_view_box_attr("0 0 1\x0B2")))
    assert_false(Bool(parse_view_box_attr("0 0 4097 1")))
    assert_false(Bool(parse_view_box_attr("0x0 0 1 1")))


def test_root_attributes_and_nested_wrappers() raises:
    var src = String("\uFEFF<?xml version='1.0'?><!DOCTYPE svg [<!ENTITY x '<svg>'> ]><!--help--><svg class='é' viewBox='0 0 4 3'><svg/><title>1<·2</title><![CDATA[</svg>]]></\u00A0svg >")
    var parsed = parse_root_svg(StringSpan(src))
    var root = parsed.take()
    assert_equal(len(root.attrs), 2)
    assert_equal(String(root.attrs[0].name), "class")
    assert_equal(String(root.attrs[0].value), "é")
    assert_equal(String(root.attrs[1].value), "0 0 4 3")
    assert_equal(resolve(src, 20.0).value(), ViewBox(0.0, 0.0, 4.0, 3.0))


def test_siblings_and_malformed_wrappers_use_fragment_fallback() raises:
    assert_false(Bool(parse_root_svg("<svg/><svg/>")))
    assert_false(Bool(parse_root_svg("<svg x=1/>")))
    assert_false(Bool(parse_root_svg("<svg><svg></svg>")))
    assert_false(Bool(parse_root_svg("<svg/><!--unterminated")))
    assert_equal(resolve("<svg viewBox='0 0 1 2'/><path/>", 10.0).value(), ViewBox(0.0, 0.0, 10.0, 10.0))
    assert_true(Bool(skip_doctype("<!DOCTYPE svg [<?note p?><!ENTITY q 'x>y'> ]><svg/>", 0)))
    assert_false(Bool(skip_doctype("<!DOCTYPE svg [<unexpected> ]><svg/>", 0)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
