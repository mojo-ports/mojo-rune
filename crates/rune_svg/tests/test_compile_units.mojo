# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/tests.rs (compile-level
# tests only). Ported: budget_checked_layer_rect_rejects_extreme_overflow, the max_bytes half of
# fragment_enforces_max_bytes_and_live_filter_budget_enforces_max_alloc, css_comment_stripping_*
# (stylesheet half), same_pattern_on_fill_and_stroke_and_sibling_pattern_cycle_guard,
# clip_path_breaks_use_cycles_and_charges_expanded_node_budget, deep_512_nested_groups (compile half,
# no 512 KiB thread stack), to_canvas_ops_caps_cumulative_expanded_gradient_stops.
# Also ported: pow10_table_exactness_bounds (shapes_fast_tests.rs).
# Not ported here, with owners: the render/pixel halves of the tests above, the filter and feImage
# tests, and text_tspan_* (step 69: SVG filter, text and rasterizer); the JPEG/WebP probe test and
# the embedded-raster canvas path (step 73: image decoders, step 72: image cache); the 512 KiB
# thread-stack variants (step 158: threads and stack). Not ported, no Mojo counterpart (Rust Arc
# pointer identity and the estimated_bytes accessor): gradient_stops_share_arc_across_shapes_and_
# deduplicate_estimated_bytes; no owning step exists in the plan, so this is an open [U] decision.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_svg.compile_canvas import build_canvas_icon_plan
from rune_svg.compile_num import pow10_exact
from rune_svg.compile_ir import CMD_DRAW_PATH, CMD_PUSH_LAYER, PK_PATTERN, CompiledSvg
from rune_svg.compile_mod import compile_icon_plan, compile_svg
from rune_svg.compile_scratch import compile_fragment
from rune_svg.css_parse import SheetBudget, StyleRule, parse_stylesheet
from rune_svg.limits import SvgOptions, checked_layer_rect


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _rep(s: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += s
    return out


def _raised_layer_rect(x: Float32, y: Float32, w: Float32, h: Float32, pad: Int32) -> Bool:
    try:
        _ = checked_layer_rect(x, y, w, h, pad)
        return False
    except:
        return True


def test_checked_layer_rect_rejects_extreme_overflow() raises:
    _ = checked_layer_rect(0.0, 0.0, 16.0, 16.0, 2)
    assert_true(_raised_layer_rect(3e9, 3e9, 4096.0, 4096.0, 0), "3e9 layer origin must be refused")
    assert_true(_raised_layer_rect(Float32(0.0) / Float32(0.0), 0.0, 16.0, 16.0, 0), "NaN origin must be refused")


def test_fragment_enforces_max_bytes() raises:
    var opts = SvgOptions.default()
    opts.budget.max_bytes = 32
    var big = _rep("<rect width=\"1\" height=\"1\" fill=\"#ff0000\"/>", 4)
    var box = SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0)
    var refused = False
    try:
        _ = compile_fragment(big, box, opts)
    except:
        refused = True
    assert_true(refused, "compile_fragment must enforce budget.max_bytes")


def test_css_comment_stripping_keeps_quoted_utf8() raises:
    var rules = List[StyleRule]()
    var budget = SheetBudget.new()
    var css = String(
        "/* leading */ text { font-family: \"Noto Sans 日本語\", 'Кириллица', \"Café \\é\", \"/* 中文 */\"; /* trailing */ fill: #ff0000; }"
    )
    parse_stylesheet(css, rules, budget)
    assert_equal(len(rules), 1)
    var font = String("")
    var fill = String("")
    for d in rules[0].declarations:
        if d.property == "font-family":
            font = d.value
        if d.property == "fill":
            fill = d.value
    assert_equal(font, "\"Noto Sans 日本語\", 'Кириллица', \"Café \\é\", \"/* 中文 */\"")
    assert_equal(fill, "#ff0000")


def test_same_pattern_on_fill_and_stroke_and_sibling_cycle_guard() raises:
    var svg_same = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><defs>"
        "<pattern id=\"p\" width=\"4\" height=\"4\" patternUnits=\"userSpaceOnUse\">"
        "<rect width=\"4\" height=\"4\" fill=\"#ff0000\"/></pattern></defs>"
        "<rect x=\"2\" y=\"2\" width=\"12\" height=\"12\" fill=\"url(#p)\" stroke=\"url(#p)\" stroke-width=\"2\"/></svg>"
    )
    var opts = SvgOptions.default()
    opts.budget.max_resource_depth = 1
    var compiled = compile_svg(_bytes(svg_same), opts)
    assert_equal(len(compiled.cmds), 1)
    var cmd = compiled.cmds[0].copy()
    assert_equal(cmd.kind, CMD_DRAW_PATH)
    assert_true(cmd.has_fill and cmd.has_stroke, "expected fill and stroke")
    assert_equal(cmd.fill.paint.kind, PK_PATTERN)
    assert_equal(cmd.stroke.paint.kind, PK_PATTERN)
    assert_equal(len(compiled.arena.patterns[cmd.fill.paint.idx].cmds), 1)
    assert_equal(len(compiled.arena.patterns[cmd.stroke.paint.idx].cmds), 1)

    var svg_sibling = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><defs>"
        "<pattern id=\"a\" width=\"4\" height=\"4\" patternUnits=\"userSpaceOnUse\"><rect width=\"4\" height=\"4\" fill=\"url(#b)\"/></pattern>"
        "<pattern id=\"b\" width=\"4\" height=\"4\" patternUnits=\"userSpaceOnUse\"><rect width=\"4\" height=\"4\" fill=\"url(#b)\"/>"
        "<rect width=\"4\" height=\"4\" fill=\"#00ff00\"/></pattern></defs>"
        "<rect x=\"2\" y=\"2\" width=\"12\" height=\"12\" fill=\"url(#a)\" stroke=\"url(#b)\" stroke-width=\"2\"/></svg>"
    )
    opts.budget.max_resource_depth = 2
    var sib = compile_svg(_bytes(svg_sibling), opts)
    assert_equal(len(sib.cmds), 1)
    var scmd = sib.cmds[0].copy()
    assert_true(scmd.has_fill and scmd.has_stroke, "expected sibling fill and stroke")
    var pat_a = sib.arena.patterns[scmd.fill.paint.idx].copy()
    var pat_b_idx = scmd.stroke.paint.idx
    assert_equal(len(sib.arena.patterns[pat_b_idx].cmds), 1, "stroke #b must still block its own self-cycle")
    assert_equal(len(pat_a.cmds), 1)
    var inner = pat_a.cmds[0].copy()
    assert_equal(inner.kind, CMD_DRAW_PATH)
    assert_true(inner.has_fill, "expected #a to resolve sibling #b instead of treating it as a cycle")
    assert_equal(inner.fill.paint.kind, PK_PATTERN)
    assert_equal(len(sib.arena.patterns[inner.fill.paint.idx].cmds), 1, "nested #b must still block its own self-cycle")


def test_clip_path_breaks_use_cycles_and_charges_nodes() raises:
    var cyclic = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><defs>"
        "<rect id=\"unit\" width=\"4\" height=\"4\"/><use id=\"self_u\" href=\"#self_u\"/>"
        "<use id=\"u1\" href=\"#u2\"/><use id=\"u2\" href=\"#u1\"/>"
        "<rect id=\"hidden_unit\" width=\"4\" height=\"4\" display=\"none\"/>"
        "<clipPath id=\"cp\"><use href=\"#self_u\"/><use href=\"#u1\"/><rect width=\"4\" height=\"4\" display=\"none\"/>"
        "<use href=\"#hidden_unit\"/><use href=\"#unit\"/><use href=\"#unit\" x=\"4\"/></clipPath></defs>"
        "<g clip-path=\"url(#cp)\"><rect width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    var opts = SvgOptions.default()
    opts.budget.max_xml_depth = 8
    var compiled = compile_svg(_bytes(cyclic), opts)
    assert_true(len(compiled.cmds) > 0, "expected clipped outer layer")
    var first = compiled.cmds[0].copy()
    assert_equal(first.kind, CMD_PUSH_LAYER)
    assert_true(first.clip != -1, "expected a clip on the outer layer")
    assert_equal(len(compiled.arena.clips[first.clip].shapes), 2, "cycles and display=none must be skipped")

    var defs = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><defs><rect id=\"r\" width=\"2\" height=\"2\"/><clipPath id=\"c\">"
    )
    defs += _rep("<use href=\"#r\"/>", 40)
    var unref_svg = defs + "</clipPath></defs><g><rect width=\"16\" height=\"16\" fill=\"#000\"/></g></svg>"
    var ref_svg = defs + "</clipPath></defs><g clip-path=\"url(#c)\"><rect width=\"16\" height=\"16\" fill=\"#000\"/></g></svg>"
    var unref = compile_svg(_bytes(unref_svg), SvgOptions.default())
    var referenced = compile_svg(_bytes(ref_svg), SvgOptions.default())
    assert_true(
        referenced.budget_snapshot.nodes_used >= unref.budget_snapshot.nodes_used + 80,
        "expected >= 80 expanded clip nodes charged",
    )
    var tight = SvgOptions.default()
    tight.budget.max_nodes = referenced.budget_snapshot.nodes_used - 1
    var refused = False
    try:
        _ = compile_svg(_bytes(ref_svg), tight)
    except:
        refused = True
    assert_true(refused, "tight max_nodes must reject expanded clipPath")


def test_deep_nesting_compiles_to_limit() raises:
    var ok = String("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">")
    ok += _rep("<g>", 512) + "<rect width=\"16\" height=\"16\" fill=\"#00cc44\"/>" + _rep("</g>", 512) + "</svg>"
    var c = compile_svg(_bytes(ok), SvgOptions.default())
    assert_true(len(c.cmds) > 0, "512-deep nested SVG must compile")
    var bad = String("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">")
    bad += _rep("<g>", 513) + "<rect width=\"16\" height=\"16\" fill=\"#00cc44\"/>" + _rep("</g>", 513) + "</svg>"
    var refused = False
    try:
        _ = compile_svg(_bytes(bad), SvgOptions.default())
    except:
        refused = True
    assert_true(refused, "513 nested <g> must be refused")


def test_canvas_caps_cumulative_expanded_gradient_stops() raises:
    comptime STOPS = 256
    comptime PAIRS = 65536 // (STOPS * 2)
    var stops = _rep("<stop offset=\"0\" stop-color=\"#112233\"/>", STOPS)
    var header = "<defs><linearGradient id=\"l\">" + stops + "</linearGradient><radialGradient id=\"r\" href=\"#l\"/></defs>"
    var pair = "<rect width=\"4\" height=\"4\" fill=\"url(#l)\" stroke=\"url(#r)\" stroke-width=\"1\"/>"
    var at_cap = header + _rep(pair, PAIRS)
    var box = SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0)
    var black = SIMD[DType.uint8, 4](0, 0, 0, 255)
    var plan = compile_icon_plan(at_cap, box, 16, black, 1.0)
    var exact = build_canvas_icon_plan(plan)
    assert_true(Bool(exact), "exact cap exports")
    assert_equal(len(exact.value().ops), PAIRS)
    var over_fill = at_cap + "<rect width=\"4\" height=\"4\" fill=\"url(#l)\"/>"
    var over_stroke = at_cap + "<rect width=\"4\" height=\"4\" fill=\"none\" stroke=\"url(#r)\" stroke-width=\"1\"/>"
    assert_false(Bool(build_canvas_icon_plan(compile_icon_plan(over_fill, box, 16, black, 1.0))), "fill overflow must return None")
    assert_false(Bool(build_canvas_icon_plan(compile_icon_plan(over_stroke, box, 16, black, 1.0))), "stroke overflow must return None")


def test_pow10_table_exactness_bounds() raises:
    # Rust POW10_EXACT: 23 entries, 1e0 = 1.0, each entry is the f64 product of the previous times 10,
    # the first 11 are exact in f32, and 1e11 is not.
    assert_equal(pow10_exact(0), Float64(1.0))
    for k in range(1, 23):
        assert_equal(pow10_exact(k), pow10_exact(k - 1) * 10.0)
    for k in range(11):
        assert_equal(Float64(Float32(pow10_exact(k))), pow10_exact(k))
    assert_true(Float64(Float32(pow10_exact(11))) != pow10_exact(11), "1e11 is not f32-exact")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
