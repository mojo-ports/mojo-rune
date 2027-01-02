# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/tests.rs (step 68.4, render half).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (render half of compiled_svg_render_enforces_tighter_caller_budget_and_estimates_heap):
#   tighter caller max_alloc_bytes and max_nodes on render_compiled_svg_pixmap refuse a cached compiled doc.
# Not ported here:
#   the estimated_bytes assertion (Rust Arc/heap accounting; open [U] decision, see test_compile_units.mojo),
#   render_compiled_svg_cover_pixmap and preflight_compiled_svg_dimensions (no Mojo entry points yet).
from std.testing import TestSuite, assert_true

from rune_svg.blit.mod import render_compiled_svg_pixmap
from rune_svg.compile_mod import compile_svg
from rune_svg.limits import SvgOptions


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _budget_svg() -> String:
    return String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\">"
        + "<defs>"
        + "<linearGradient id=\"g\"><stop offset=\"0%\" stop-color=\"#f00\"/>"
        + "<stop offset=\"100%\" stop-color=\"#00f\"/></linearGradient>"
        + "<clipPath id=\"c\"><rect x=\"4\" y=\"4\" width=\"56\" height=\"56\"/></clipPath>"
        + "<filter id=\"f\"><feGaussianBlur in=\"SourceGraphic\" stdDeviation=\"1\" result=\"b\"/></filter>"
        + "</defs>"
        + "<g clip-path=\"url(#c)\" filter=\"url(#f)\">"
        + "<rect width=\"64\" height=\"64\" fill=\"url(#g)\" stroke=\"#000\" stroke-dasharray=\"2 2\"/>"
        + "</g></svg>"
    )


def test_tighter_caller_alloc_refuses_cached_render() raises:
    var compiled = compile_svg(_bytes(_budget_svg()), SvgOptions.default())
    var tight_alloc = SvgOptions.default()
    tight_alloc.budget.max_alloc_bytes = 64
    var refused = False
    try:
        _ = render_compiled_svg_pixmap(compiled, 64, tight_alloc)
    except:
        refused = True
    assert_true(refused, "render_compiled_svg_pixmap must enforce tighter caller max_alloc_bytes")


def test_tighter_caller_nodes_refuses_cached_render() raises:
    var compiled = compile_svg(_bytes(_budget_svg()), SvgOptions.default())
    var tight_nodes = SvgOptions.default()
    tight_nodes.budget.max_nodes = 1
    var refused = False
    try:
        _ = render_compiled_svg_pixmap(compiled, 32, tight_nodes)
    except:
        refused = True
    assert_true(refused, "render_compiled_svg_pixmap must enforce tighter caller max_nodes")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
