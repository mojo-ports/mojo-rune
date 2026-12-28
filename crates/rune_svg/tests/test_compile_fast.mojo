# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/compile_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Only the public-behaviour part of pooled_matches_fresh_across_features_and_errors is ported: the
# fixtures compile, malformed inputs are refused, and compile_fragment succeeds. Not ported (the Mojo
# port has no thread-local scratch pool, rest hooks, or unwinding guard, so these have no counterpart):
#   pooled-vs-fresh bit comparisons and the scratch cleanliness checks inside that test,
#   warm_pointer_key_and_spare_doc_reuse, tls_caps_trim_rest_and_single_hook_registration,
#   epoch_fencing_reentrancy_and_contention, unwind_discards_scratch, thread_isolation.
# Owners: the TLS, pool, epoch, unwind and thread items are step 158 (threads, TLS, unwinding).
# Excluded fixture: the feImage/filter fixture (filters are step 69 and are refused by the port).
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.compile_mod import compile_svg, compile_icon_plan
from rune_svg.compile_scratch import compile_fragment
from rune_svg.limits import SvgOptions
from rune_svg.limits import CompileBudget


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def test_fixtures_compile_and_bad_inputs_are_refused() raises:
    var sub_scene = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><image x=\"1\" y=\"2\" width=\"10\" height=\"10\" href=\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20width%3D%224%22%20height%3D%224%22%3E%3Crect%20width%3D%222%22%20height%3D%222%22%20fill%3D%22blue%22%2F%3E%3C%2Fsvg%3E\"/></svg>"
    )
    var fixtures: List[String] = [
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><path d=\"M2 2L22 12L2 22Z\" fill=\"currentColor\" stroke=\"#123456\" stroke-width=\"2\" stroke-dasharray=\"3 1\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"40\" height=\"40\"><defs><linearGradient id=\"base\"><stop offset=\"0%\" stop-color=\"#f00\"/><stop offset=\"50%\" stop-color=\"currentColor\" stop-opacity=\"0.5\"/><stop offset=\"100%\" stop-color=\"#00f\"/></linearGradient><linearGradient id=\"g1\" href=\"#base\" x2=\"0%\" y2=\"100%\"/><radialGradient id=\"g2\" xlink:href=\"#base\"/></defs><rect width=\"20\" height=\"40\" fill=\"url(#g1)\"/><rect x=\"20\" width=\"20\" height=\"40\" fill=\"url(#g2)\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><defs><clipPath id=\"c0\"><rect width=\"20\" height=\"20\"/></clipPath><clipPath id=\"c1\" clip-path=\"url(#c0)\"><circle cx=\"10\" cy=\"10\" r=\"10\"/></clipPath><mask id=\"m1\"><rect width=\"32\" height=\"32\" fill=\"#fff\"/></mask><pattern id=\"p1\" width=\"4\" height=\"4\" patternUnits=\"userSpaceOnUse\"><rect width=\"2\" height=\"2\" fill=\"#0f0\"/></pattern><rect id=\"box\" width=\"8\" height=\"8\" fill=\"#f0f\"/></defs><g clip-path=\"url(#c1)\" mask=\"url(#m1)\" opacity=\"0.8\"><rect width=\"32\" height=\"32\" fill=\"url(#p1)\"/><use href=\"#box\" x=\"4\" y=\"4\"/></g></svg>",
        "<!DOCTYPE svg [<!ENTITY box '<rect width=\"5\" height=\"5\" fill=\"#112233\"/>'>]><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\" data-note=\"a&amp;b\"><style>.a { fill: #abcdef; }</style>&box;<rect class=\"a\" style=\"/*c*/stroke:#334455;stroke-width:1\" width=\"6\" height=\"6\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"20\"><defs><rect id=\" dup \" width=\"2\" height=\"2\" fill=\"#f00\"/><rect id=\"dup\" width=\"6\" height=\"6\" fill=\"#0f0\"/></defs><use href=\"#dup\"/></svg>",
        sub_scene,
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\" display=\"none\"><rect width=\"10\" height=\"10\" fill=\"#f00\"/></svg>",
    ]
    var opts = SvgOptions.default()
    opts.current_color = SIMD[DType.uint8, 4](10, 20, 30, 255)
    for svg in fixtures:
        var c = compile_svg(_bytes(svg), opts)
        assert_true(c.intrinsic[0] >= 0.0)

    var bad: List[String] = [
        "<svg><rect></svg>",
        "<svg><g>",
        "<not-svg width=\"10\" height=\"10\"/>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"><image width=\"5\" height=\"5\" href=\"data:image/svg+xml,%3Csvg%3E%3Crect%3E%3C%2Fsvg%3E\"/></svg>",
    ]
    for b in bad:
        var raised = False
        try:
            _ = compile_svg(_bytes(b), opts)
        except:
            raised = True
        assert_true(raised, "expected error for " + b)


def test_compile_fragment_and_icon_plan_succeed() raises:
    var frag = "<path d=\"M0 0 L16 0 L16 16 Z\" fill=\"currentColor\"/>"
    var opts = SvgOptions.default()
    var box = SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0)
    var c = compile_fragment(frag, box, opts)
    assert_equal(len(c.cmds), 1)
    var plan = compile_icon_plan(frag, box, 16, SIMD[DType.uint8, 4](10, 20, 30, 255), 1.0)
    assert_equal(plan.px, UInt32(16))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
