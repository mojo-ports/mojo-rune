# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/props_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_defs import ancestor_chain
from rune_svg.compile_style import InheritedStyle
from rune_svg.css_color import PAINT_COLOR
from rune_svg.css_mod import ResolvedProps, Stylesheet
from rune_svg.css_parse import SheetBudget, parse_inline_style, validate_inline_style_budget
from rune_svg.css_props import (
    PROP_COUNT,
    PROP_FILL,
    PROP_FONT_FAMILY,
    PROP_MARKER_END,
    PROP_OPACITY,
    PROP_STROKE,
    PROP_STROKE_LINECAP,
    PROP_STROKE_LINEJOIN,
    PROP_STROKE_WIDTH,
    prop_from_name,
    prop_from_name_ascii_case_insensitive,
    prop_names,
)
from rune_svg.limits import CompileBudget, MAX_INLINE_STYLE_BYTES, MAX_INLINE_STYLE_DECLARATIONS, MAX_INLINE_STYLE_TERMS
from rune_svg.xml_mod import XmlDoc
from rune_svg.xml_types import NO_NODE, NodeId


def _find_by_id(doc: XmlDoc, want: String) raises -> NodeId:
    for id in range(len(doc.nodes)):
        var node = NodeId(id)
        var el = doc.element_tag(node)
        if el[0]:
            var a = doc.attr(node, "id")
            if a and a.value() == want:
                return node
    raise Error("element with requested id not found: " + want)


def _repeat(s: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += s
    return out


def _hex2(v: Int) -> String:
    var digits = "0123456789abcdef"
    var hi = v // 16
    var lo = v % 16
    return String(unsafe_from_utf8=digits.as_bytes()[hi : hi + 1]) + String(unsafe_from_utf8=digits.as_bytes()[lo : lo + 1])


def _expect_prop(props: ResolvedProps, id: Int, want: String) raises:
    var got = props.get(id)
    assert_true(Bool(got), "missing prop " + String(id))
    assert_equal(got.value(), want)


def _expect_absent(props: ResolvedProps, id: Int) raises:
    assert_false(Bool(props.get(id)), "unexpected prop " + String(id))


def test_prop_id_round_trip_count_and_ordering() raises:
    assert_equal(PROP_COUNT, 43)
    var names = prop_names()
    var seen_bits = UInt64(0)
    for i in range(PROP_COUNT):
        var name = names[i].copy()
        assert_equal(prop_from_name(name), i)
        assert_equal(prop_from_name_ascii_case_insensitive(name), i)
        assert_equal(prop_from_name_ascii_case_insensitive(name.upper()), i)
        assert_equal(prop_from_name(name.upper()), -1)
        var bit = UInt64(1) << UInt64(i)
        assert_equal(seen_bits & bit, 0)
        seen_bits = seen_bits | bit

    assert_true(PROP_FONT_SIZE_LT_ALL())
    var others: List[String] = [
        "", "id", "class", "style", "d", "transform", "width", "height", "unknown-prop",
        "color-interpolation-filters-extra", "fill-日本語",
    ]
    for other in others:
        assert_equal(prop_from_name(other), -1, "unexpected match for " + other)
        assert_equal(prop_from_name_ascii_case_insensitive(other), -1, "unexpected ci match for " + other)


def PROP_FONT_SIZE_LT_ALL() -> Bool:
    # FontSize sorts before the stroke/letter-spacing props; Color before Fill/Stroke; Marker before markers.
    return (
        prop_from_name("font-size") < prop_from_name("stroke-width")
        and prop_from_name("font-size") < prop_from_name("stroke-dashoffset")
        and prop_from_name("font-size") < prop_from_name("letter-spacing")
        and prop_from_name("color") < prop_from_name("fill")
        and prop_from_name("color") < prop_from_name("stroke")
        and prop_from_name("marker") < prop_from_name("marker-start")
        and prop_from_name("marker") < prop_from_name("marker-mid")
        and prop_from_name("marker") < prop_from_name("marker-end")
    )


def test_resolved_props_clear_and_inline_comment_reuse() raises:
    var svg = (
        "<svg xmlns=\"http://www.w3.org/2000/svg\">"
        + "<rect id=\"a\" fill=\"#111\" style=\"/* lead */ FILL: /* mid */ #222; font-family: '/* keep */ 日本語';\"/>"
        + "<rect id=\"b\" stroke=\"#333\"/></svg>"
    )
    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, budget)
    var sheet = Stylesheet.from_doc(doc, budget)
    var props = ResolvedProps()

    var a_anc = ancestor_chain(doc, _find_by_id(doc, "a"))
    sheet.resolve_props_into(doc, a_anc, budget, props)
    _expect_prop(props, PROP_FILL, "#222")
    _expect_prop(props, PROP_FONT_FAMILY, "'/* keep */ 日本語'")
    _expect_absent(props, PROP_STROKE)

    var b_anc = ancestor_chain(doc, _find_by_id(doc, "b"))
    sheet.resolve_props_into(doc, b_anc, budget, props)
    _expect_absent(props, PROP_FILL)
    _expect_absent(props, PROP_FONT_FAMILY)
    _expect_prop(props, PROP_STROKE, "#333")

    props.clear()
    assert_equal(props.mask, UInt64(0))
    _expect_absent(props, PROP_STROKE)


def test_cascade_precedence_and_apply_props_order_dependencies() raises:
    var svg = (
        "<svg xmlns=\"http://www.w3.org/2000/svg\">"
        + "<style>rect { fill: #111; stroke: #222 !important; color: #333; } #t { fill: #444; opacity: 0.5 !important; }</style>"
        + "<rect id=\"t\" fill=\"#000\" stroke=\"#000\" opacity=\"0.2\" "
        + "style=\"fill: #555; stroke: #666; opacity: 0.9 !important; opacity: 0.1; stroke-width: 2em; font-size: 10px; marker-end: url(#end); marker: url(#all); color: #ff0000; *visibility: hidden;\"/>"
        + "<rect id=\"cur\" style=\"fill: currentColor; color: #00aa55;\"/></svg>"
    )
    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, budget)
    var sheet = Stylesheet.from_doc(doc, budget)

    var t_anc = ancestor_chain(doc, _find_by_id(doc, "t"))
    var t_props = sheet.resolve_props(doc, t_anc, budget)
    _expect_prop(t_props, PROP_FILL, "#555")
    _expect_prop(t_props, PROP_STROKE, "#222")
    _expect_prop(t_props, PROP_OPACITY, "0.9")

    var style = InheritedStyle.root(SIMD[DType.uint8, 4](0, 0, 0, 255))
    var local = style.apply_props(t_props, None, SIMD[DType.float32, 2](100.0, 100.0))
    assert_equal(local.opacity, Float32(0.9))
    assert_equal(style.font_size, Float32(10.0))
    assert_equal(style.stroke_width, Float32(20.0))
    assert_equal(style.marker_start.value(), "all")
    assert_equal(style.marker_mid.value(), "all")
    assert_equal(style.marker_end.value(), "end")
    assert_false(style.visible)

    var cur_anc = ancestor_chain(doc, _find_by_id(doc, "cur"))
    var cur_props = sheet.resolve_props(doc, cur_anc, budget)
    var cur_style = InheritedStyle.root(SIMD[DType.uint8, 4](1, 2, 3, 255))
    _ = cur_style.apply_props(cur_props, None, SIMD[DType.float32, 2](100.0, 100.0))
    assert_equal(cur_style.fill.kind, PAINT_COLOR)
    assert_equal(Int(cur_style.fill.color[0]), 0x00)
    assert_equal(Int(cur_style.fill.color[1]), 0xAA)
    assert_equal(Int(cur_style.fill.color[2]), 0x55)
    assert_equal(Int(cur_style.fill.color[3]), 0xFF)
    assert_false(cur_style.color_is_root_default)

    var empty = ResolvedProps()
    var empty_style = InheritedStyle.root(SIMD[DType.uint8, 4](0, 0, 0, 255))
    var empty_local = empty_style.apply_props(empty, None, SIMD[DType.float32, 2](100.0, 100.0))
    assert_equal(empty_local.opacity, Float32(1.0))
    assert_equal(empty_local.blend_mode, BM_NORMAL)
    assert_false(empty_local.display_none)


def test_validate_inline_style_budget_matches_parse_inline_style() raises:
    var over_bytes = _repeat("a", MAX_INLINE_STYLE_BYTES + 1)
    var over_decls = _repeat("x:1;", MAX_INLINE_STYLE_DECLARATIONS + 1)
    var over_empty_imp = _repeat("x:!important;", MAX_INLINE_STYLE_DECLARATIONS + 1)
    var exact_decls = _repeat("x:1;", MAX_INLINE_STYLE_DECLARATIONS)
    var over_terms = String("x:")
    for _ in range(MAX_INLINE_STYLE_TERMS + 1):
        over_terms += "1 "

    var cases: List[String] = [
        "", "   ; ;  ", "fill: red; unknown: 1 2 3; *stroke: blue !important;",
        "empty: !important; fill: green;",
        "/* c;d:e */ fill: /* f */ #0f0; font-family: \"/* q */\";",
        exact_decls, over_bytes, over_decls, over_empty_imp, over_terms,
    ]
    var sb = SheetBudget.new()
    for raw in cases:
        var got_ok = True
        var got = 0
        try:
            got = validate_inline_style_budget(raw, sb)
        except:
            got_ok = False
        var want_ok = True
        var want = 0
        try:
            want = len(parse_inline_style(raw))
        except:
            want_ok = False
        assert_equal(got_ok, want_ok, "error parity for len " + String(raw.byte_length()))
        if got_ok:
            assert_equal(got, want, "count parity for len " + String(raw.byte_length()))

    var svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"><rect style=\"" + exact_decls + "\"/><rect style=\"" + exact_decls + "\"/></svg>"
    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, budget)
    var sheet = Stylesheet.from_doc(doc, budget)
    assert_equal(sheet.total_inline_decls, MAX_INLINE_STYLE_DECLARATIONS * 2)


def test_selector_match_stack_and_rule_buffer_overflow() raises:
    var svg = String("<svg xmlns=\"http://www.w3.org/2000/svg\"><style>")
    for i in range(20):
        if i == 0:
            svg += ".r { fill: #000000; stroke-width: 3; } "
        elif i == 15:
            svg += ".r { fill: #0f0000; stroke-linejoin: bevel; } "
        elif i == 16:
            svg += ".r { fill: #100000; stroke-linecap: round; } "
        else:
            svg += ".r { fill: #" + _hex2(i) + "0000; } "
    svg += "#first + .x ~ #target { stroke: #00ff00; }"
    svg += "#target { opacity: 0.75; }"
    svg += "</style>"
    for i in range(20):
        if i == 18:
            svg += "<rect id=\"first\" class=\"x\"/>"
        else:
            svg += "<rect class=\"x\"/>"
    svg += "<rect id=\"target\" class=\"r\"/></svg>"

    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, budget)
    var sheet = Stylesheet.from_doc(doc, budget)
    var anc = ancestor_chain(doc, _find_by_id(doc, "target"))
    var props = sheet.resolve_props(doc, anc, budget)
    _expect_prop(props, PROP_STROKE_WIDTH, "3")
    _expect_prop(props, PROP_STROKE_LINEJOIN, "bevel")
    _expect_prop(props, PROP_STROKE_LINECAP, "round")
    _expect_prop(props, PROP_FILL, "#130000")
    _expect_prop(props, PROP_STROKE, "#00ff00")
    _expect_prop(props, PROP_OPACITY, "0.75")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
