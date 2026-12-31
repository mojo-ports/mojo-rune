# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/parse.rs and filter/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Behaviour checks for the filter parser and the feMerge executor (step 69.4). Upstream has no unit
# tests for parse.rs; these pin the Rust semantics read from the source (defaults, fallbacks,
# href chains, rguard handling, CSS functions) and drive parsed plans through FilterExecState.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_svg.blit.pixmap import Pixmap, Rgba, premul_rgba
from rune_svg.blit_stub import BM_MULTIPLY, BM_NORMAL
from rune_svg.compile_defs import DefsTable, UNITS_OBJECT_BBOX, UNITS_USER_SPACE
from rune_svg.compile_ir import CMD_POP_LAYER, DrawCmd, empty_cmd
from rune_svg.compile_resources import ResourceGuard
from rune_svg.css_mod import Stylesheet
from rune_svg.filter.mod import FilterExecState
from rune_svg.filter.ops import (
    CM_MATRIX,
    CM_SATURATE,
    CO_ARITHMETIC,
    CO_IN,
)
from rune_svg.filter.parse import (
    PFI_ELEMENT_REF,
    ParsedFilter,
    parse_css_filter_functions,
    parse_filter_attr,
)
from rune_svg.filter.plan import (
    CI_LINEAR_RGB,
    CI_SRGB,
    ColorInterp,
    FI_NAMED,
    FI_PREVIOUS,
    FI_SOURCE_ALPHA,
    FI_SOURCE_GRAPHIC,
    FPK_BLEND,
    FPK_COLOR_MATRIX,
    FPK_COMPOSITE,
    FPK_DROP_SHADOW,
    FPK_FLOOD,
    FPK_GAUSSIAN_BLUR,
    FPK_IMAGE,
    FPK_MERGE,
    FPK_OFFSET,
    FilterInput,
    FilterPlan,
    FilterPrim,
    FilterPrimKind,
    Rect4,
    Rgba8,
)
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgOptions
from rune_svg.xml_mod import XmlDoc


def _parse(svg: String, filter: String, bbox: Optional[Rect4]) raises -> Optional[ParsedFilter]:
    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, budget)
    var sheet = Stylesheet.from_doc(doc, budget)
    var defs = DefsTable.build(doc)
    var rguard = ResourceGuard()
    var out = parse_filter_attr(
        filter, 0, doc, sheet, defs, Transform.identity(), bbox,
        SIMD[DType.float32, 2](200.0, 100.0), 16.0, Rgba8(1, 2, 3, 255), 0,
        SvgOptions.default(), budget, rguard,
    )
    if out and len(out.value().pending_images) == 0:
        assert_equal(len(rguard.active_doc), 0)
    return out^


def _svg(body: String) -> String:
    return '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink">' + body + "</svg>"


def test_none_empty_and_unknown_refs_give_no_filter() raises:
    var svg = _svg('<filter id="f"><feOffset dx="1"/></filter><rect id="r"/>')
    assert_false(_parse(svg, "  ", None))
    assert_false(_parse(svg, "NONE", None))
    assert_false(_parse(svg, "url(#missing)", None))
    assert_false(_parse(svg, "url(#r)", None))
    assert_false(_parse(_svg('<filter id="e"></filter>'), "url(#e)", None))
    assert_false(_parse(_svg('<filter id="e"><circle/></filter>'), "url(#e)", None))


def test_primitive_defaults_and_inputs() raises:
    var svg = _svg(
        '<filter id="f">'
        + '<feGaussianBlur stdDeviation="3"/>'
        + '<feDropShadow in="SourceAlpha" result=" s "/>'
        + '<feOffset in="s" dx="4" dy="bad"/>'
        + '<feColorMatrix type="saturate"/>'
        + '<feColorMatrix values="1 2 3"/>'
        + '<feBlend in2="SourceGraphic" mode="multiply"/>'
        + '<feComposite operator="arithmetic" k1="0.5" k4="nan"/>'
        + '<feComposite operator="in"/>'
        + '<unknown/></filter>'
    )
    var parsed = _parse(svg, "url(#f)", None)
    assert_true(parsed)
    ref plan = parsed.value().plan
    assert_equal(len(plan.prims), 8)
    ref p0 = plan.prims[0]
    assert_equal(p0.kind.kind, FPK_GAUSSIAN_BLUR)
    assert_equal(p0.kind.input.kind, FI_SOURCE_GRAPHIC)
    assert_equal(p0.kind.std_x, 3.0)
    assert_equal(p0.kind.std_y, 3.0)
    assert_equal(p0.interp.kind, CI_LINEAR_RGB)
    ref p1 = plan.prims[1]
    assert_equal(p1.kind.kind, FPK_DROP_SHADOW)
    assert_equal(p1.kind.input.kind, FI_SOURCE_ALPHA)
    assert_equal(p1.kind.dx, 2.0)
    assert_equal(p1.kind.std_y, 2.0)
    assert_true(p1.kind.color == Rgba8(0, 0, 0, 255))
    assert_equal(p1.result.value(), "s")
    ref p2 = plan.prims[2]
    assert_equal(p2.kind.kind, FPK_OFFSET)
    assert_equal(p2.kind.input.kind, FI_NAMED)
    assert_equal(p2.kind.input.name, "s")
    assert_equal(p2.kind.dx, 4.0)
    assert_equal(p2.kind.dy, 0.0)
    ref p3 = plan.prims[3]
    assert_equal(p3.kind.kind, FPK_COLOR_MATRIX)
    assert_equal(p3.kind.input.kind, FI_PREVIOUS)
    assert_equal(p3.kind.cm.kind, CM_SATURATE)
    assert_equal(p3.kind.cm.value, 1.0)
    ref p4 = plan.prims[4]
    assert_equal(p4.kind.cm.kind, CM_MATRIX)
    for i in range(20):
        var want = Float32(1.0) if (i == 0 or i == 6 or i == 12 or i == 18) else Float32(0.0)
        assert_equal(p4.kind.cm.matrix[i], want)
    ref p5 = plan.prims[5]
    assert_equal(p5.kind.kind, FPK_BLEND)
    assert_equal(p5.kind.mode, BM_MULTIPLY)
    assert_equal(p5.kind.in2.kind, FI_SOURCE_GRAPHIC)
    ref p6 = plan.prims[6]
    assert_equal(p6.kind.kind, FPK_COMPOSITE)
    assert_equal(p6.kind.op.kind, CO_ARITHMETIC)
    assert_equal(p6.kind.op.k1, 0.5)
    assert_equal(p6.kind.op.k4, 0.0)
    assert_equal(p6.kind.in2.kind, FI_PREVIOUS)
    assert_equal(plan.prims[7].kind.op.kind, CO_IN)
    assert_equal(plan.primitive_units, UNITS_USER_SPACE)


def test_flood_color_opacity_interp_and_region() raises:
    var svg = _svg(
        '<filter id="f" color-interpolation-filters="sRGB" x="0" y="0" width="1" height="2">'
        + '<feFlood flood-color="currentColor" flood-opacity="0.5"/>'
        + '<feFlood style="flood-color:#ff0000;color-interpolation-filters:linearRGB"/>'
        + '</filter>'
    )
    var parsed = _parse(svg, "url(#f)", Rect4(10.0, 20.0, 30.0, 60.0))
    assert_true(parsed)
    ref plan = parsed.value().plan
    assert_equal(len(plan.prims), 2)
    assert_equal(plan.prims[0].kind.kind, FPK_FLOOD)
    assert_true(plan.prims[0].kind.color == Rgba8(1, 2, 3, 128))
    assert_equal(plan.prims[0].interp.kind, CI_SRGB)
    assert_true(plan.prims[1].kind.color == Rgba8(255, 0, 0, 255))
    assert_equal(plan.prims[1].interp.kind, CI_LINEAR_RGB)
    assert_true(plan.region_user)
    var r = plan.region_user.value()
    assert_equal(r[0], 10.0)
    assert_equal(r[1], 20.0)
    assert_equal(r[2], 30.0)
    assert_equal(r[3], 100.0)

    # Default region is -10% / 120% of the user viewport for userSpaceOnUse.
    var user = _parse(
        _svg('<filter id="u" filterUnits="userSpaceOnUse" primitiveUnits="objectBoundingBox"><feOffset/></filter>'),
        "url(#u)",
        None,
    )
    ref up = user.value().plan
    assert_equal(up.primitive_units, UNITS_OBJECT_BBOX)
    var ur = up.region_user.value()
    assert_equal(ur[0], Float32(-0.1) * 200.0)
    assert_equal(ur[1], Float32(-0.1) * 100.0)
    # objectBoundingBox without a bbox has no region.
    assert_false(_parse(_svg('<filter id="o"><feOffset/></filter>'), "url(#o)", None).value().plan.region_user)


def test_href_chain_supplies_attributes_and_primitives() raises:
    var svg = _svg(
        '<filter id="base" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB">'
        + '<feFlood flood-color="blue"/></filter>'
        + '<filter id="child" xlink:href="#base" x="5"/>'
    )
    var parsed = _parse(svg, "url(#child)", None)
    assert_true(parsed)
    ref plan = parsed.value().plan
    assert_equal(len(plan.prims), 1)
    assert_equal(plan.prims[0].interp.kind, CI_SRGB)
    assert_true(plan.prims[0].kind.color == Rgba8(0, 0, 255, 255))
    assert_equal(plan.region_user.value()[0], 5.0)


def test_merge_nodes_and_feimage_pending_keeps_guard() raises:
    var svg = _svg(
        '<rect id="r" width="1" height="1"/>'
        + '<filter id="f"><feMerge><feMergeNode/><feMergeNode in="SourceAlpha"/><x/></feMerge>'
        + '<feImage href="#r"/><feImage href="#nope"/></filter>'
    )
    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(svg, budget)
    var sheet = Stylesheet.from_doc(doc, budget)
    var defs = DefsTable.build(doc)
    var rguard = ResourceGuard()
    var parsed = parse_filter_attr(
        "url(#f)", 0, doc, sheet, defs, Transform.identity(), None,
        SIMD[DType.float32, 2](10.0, 10.0), 16.0, Rgba8(0, 0, 0, 255), 0,
        SvgOptions.default(), budget, rguard,
    )
    assert_true(parsed)
    ref pf = parsed.value()
    assert_equal(len(pf.plan.prims), 3)
    ref merge = pf.plan.prims[0].kind
    assert_equal(merge.kind, FPK_MERGE)
    assert_equal(len(merge.inputs), 2)
    assert_equal(merge.inputs[0].kind, FI_SOURCE_GRAPHIC)
    assert_equal(merge.inputs[1].kind, FI_SOURCE_ALPHA)
    assert_equal(pf.plan.prims[1].kind.kind, FPK_IMAGE)
    assert_equal(len(pf.pending_images), 1)
    assert_equal(pf.pending_images[0].kind, PFI_ELEMENT_REF)
    assert_equal(pf.pending_images[0].prim_idx, 1)
    assert_equal(pf.pending_images[0].target, defs.get("r").value())
    assert_equal(pf.guarded_filter_node, defs.get("f").value())
    assert_equal(len(rguard.active_doc), 1)

    # The rguard refuses re-entry of the active filter (feImage cycle).
    var again = parse_filter_attr(
        "url(#f)", 0, doc, sheet, defs, Transform.identity(), None,
        SIMD[DType.float32, 2](10.0, 10.0), 16.0, Rgba8(0, 0, 0, 255), 0,
        SvgOptions.default(), budget, rguard,
    )
    assert_false(again)


def test_css_filter_functions() raises:
    var b = CompileBudget.root()
    var plan = parse_css_filter_functions(
        "blur(2px) Opacity(50%) grayscale(0.25) drop-shadow(1px 2px 3px red) bogus(1) blur(-4)",
        Transform.identity(), None, Rgba8(9, 9, 9, 255), b,
    )
    assert_true(plan)
    ref p = plan.value()
    assert_equal(len(p.prims), 5)
    assert_equal(p.prims[0].kind.kind, FPK_GAUSSIAN_BLUR)
    assert_equal(p.prims[0].kind.input.kind, FI_SOURCE_GRAPHIC)
    assert_equal(p.prims[0].kind.std_x, 2.0)
    assert_equal(p.prims[0].interp.kind, CI_SRGB)
    assert_equal(p.prims[1].kind.cm.kind, CM_MATRIX)
    assert_equal(p.prims[1].kind.cm.matrix[18], 0.5)
    assert_equal(p.prims[1].kind.input.kind, FI_PREVIOUS)
    assert_equal(p.prims[2].kind.cm.kind, CM_SATURATE)
    assert_equal(p.prims[2].kind.cm.value, 0.75)
    ref ds = p.prims[3].kind
    assert_equal(ds.kind, FPK_DROP_SHADOW)
    assert_equal(ds.dx, 1.0)
    assert_equal(ds.dy, 2.0)
    assert_equal(ds.std_x, 3.0)
    assert_true(ds.color == Rgba8(255, 0, 0, 255))
    assert_equal(p.prims[4].kind.std_x, 0.0)
    assert_equal(b.resource_refs_used, 6)
    assert_false(parse_css_filter_functions("blur(2px", Transform.identity(), None, Rgba8(0), b))
    assert_false(parse_css_filter_functions("sepia(1)", Transform.identity(), None, Rgba8(0), b))
    var css = _parse(_svg(""), "blur(1)", None)
    assert_true(css)
    assert_equal(css.value().guarded_filter_node, -1)


def _px(r: Int, g: Int, b: Int, a: Int, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    var p = premul_rgba(r, g, b, a)
    for _ in range(n):
        for c in range(4):
            out.append(p[c])
    return out^


def test_merge_exec_matches_sequential_source_over() raises:
    var src = Pixmap(2, 2, _px(200, 100, 50, 128, 4))
    var prims = List[FilterPrim]()
    prims.append(FilterPrim(FilterPrimKind.flood(Rgba8(0, 0, 255, 255)), Optional[String]("bg"), ColorInterp(CI_SRGB)))
    var inputs = List[FilterInput]()
    inputs.append(FilterInput(FI_NAMED, "bg"))
    inputs.append(FilterInput(FI_SOURCE_GRAPHIC))
    inputs.append(FilterInput(FI_SOURCE_ALPHA))
    prims.append(FilterPrim(FilterPrimKind.merge(inputs^), None, ColorInterp(CI_SRGB)))
    var plan = FilterPlan(None, Transform.identity(), UNITS_USER_SPACE, None, prims^)
    var b = CompileBudget.root()
    var st = FilterExecState(src.copy(), plan, Transform.identity(), SIMD[DType.float32, 2](2.0, 2.0))
    var outcome = st.step(b)
    assert_true(outcome.done)
    var got = outcome.pixmap.take()

    var want = Pixmap(2, 2, _px(0, 0, 255, 255, 4))
    want.composite_pixmap(src, 0, 0, 1.0, BM_NORMAL)
    var sa = List[UInt8]()
    for i in range(4):
        sa.append(0)
        sa.append(0)
        sa.append(0)
        sa.append(src.data[i * 4 + 3])
    want.composite_pixmap(Pixmap(2, 2, sa^), 0, 0, 1.0, BM_NORMAL)
    assert_equal(len(got.data), len(want.data))
    for i in range(len(want.data)):
        assert_equal(got.data[i], want.data[i])
    assert_equal(b.live_alloc_bytes, 0)

    # Linear-RGB merge of an empty input list is a transparent plane.
    var empty = List[FilterPrim]()
    empty.append(FilterPrim(FilterPrimKind.merge(List[FilterInput]()), None, ColorInterp(CI_LINEAR_RGB)))
    var b2 = CompileBudget.root()
    var st2 = FilterExecState(
        src.copy(), FilterPlan(None, Transform.identity(), UNITS_USER_SPACE, None, empty^),
        Transform.identity(), SIMD[DType.float32, 2](2.0, 2.0),
    )
    var out2 = st2.step(b2)
    var px2 = out2.pixmap.take()
    for i in range(len(px2.data)):
        assert_equal(px2.data[i], 0)
    assert_equal(b2.live_alloc_bytes, 0)


def test_feimage_sub_render_round_trip() raises:
    var src = Pixmap(2, 1, _px(10, 20, 30, 255, 2))
    var prims = List[FilterPrim]()
    var cmds = List[DrawCmd]()
    cmds.append(empty_cmd(CMD_POP_LAYER))
    prims.append(FilterPrim(FilterPrimKind.image(None, cmds^), None, ColorInterp(CI_SRGB)))
    var plan = FilterPlan(None, Transform.identity(), UNITS_USER_SPACE, None, prims^)
    var b = CompileBudget.root()
    var st = FilterExecState(src.copy(), plan, Transform.identity(), SIMD[DType.float32, 2](2.0, 1.0))
    var first = st.step(b)
    assert_false(first.done)
    assert_equal(first.sub.prim_idx, 0)
    assert_equal(first.sub.width, 2)
    var plane = UInt64(8)
    b.charge_bytes(plane)
    st.supply_sub_render(Pixmap(2, 1, _px(1, 2, 3, 255, 2)), plane, b)
    var second = st.step(b)
    assert_true(second.done)
    var got = second.pixmap.take()
    for i in range(8):
        assert_equal(got.data[i], _px(1, 2, 3, 255, 2)[i])
    assert_equal(b.live_alloc_bytes, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
