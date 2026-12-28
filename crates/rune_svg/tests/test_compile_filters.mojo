# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/tests.rs (filter cases).
# Ported here: the compile-level refusal contract only. While filters are not ported (step 69), compile
# raises for any element with a filter, so test_filter_refused_until_step_69 pins that behavior and
# test_filter_free_group_still_compiles is the control.
# Not ported, with reason:
#   - nested_mask_clip_pattern_filter_use_on_512kib_stack: render plus 512 KiB thread stack (step 158).
#   - filter_feimage_cycle_is_broken_by_shared_guard: render half (pixels); needs filter (step 69).
#   - filter_runs_before_clip_path_and_mask: render half; needs filter and blur (step 69).
#   - fragment_enforces_max_bytes_and_live_filter_budget_enforces_max_alloc: render half (max_alloc).
#   - compiled_svg_render_enforces_tighter_caller_budget_and_estimates_heap: estimated_bytes and
#     render_compiled_svg_* (no Mojo counterpart for estimated_bytes; render is step 69).
#   - duplicate_feimage_targets_and_filter_plus_mask_preserve_lifo_guards: needs FilterPrimKind and
#     compiled filter plans (step 69.4 filter/parse and step 69 compile).
#   - filter<->mask cycle compile (is_ok): needs filter compile (step 69); currently refused.
#   - Pixel halves of all filter cases: need the filter and blit code of step 69 (69.4, 69.12).
from std.testing import TestSuite, assert_true

from rune_svg.compile_mod import compile_svg
from rune_svg.limits import SvgOptions


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _blurred_group() -> String:
    return (
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<defs><filter id=\"b\"><feGaussianBlur stdDeviation=\"2\"/></filter></defs>"
        + "<g filter=\"url(#b)\"><rect width=\"32\" height=\"32\" fill=\"#f00\"/></g></svg>"
    )


def test_filter_refused_until_step_69() raises:
    var refused = False
    try:
        _ = compile_svg(_bytes(_blurred_group()), SvgOptions.default())
    except:
        refused = True
    assert_true(refused, "compile must refuse a filtered group until step 69 ports filters")


def test_filter_free_group_still_compiles() raises:
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<g><rect width=\"32\" height=\"32\" fill=\"#f00\"/></g></svg>"
    )
    _ = compile_svg(_bytes(svg), SvgOptions.default())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
