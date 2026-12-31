# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/tests.rs (filter cases).
# Ported here: the compile half of the filter cases (the compiled filter plans and the draw lists
# that hang off them). The pixel halves need the blit filter stage (step 69.17).
# Not ported, with reason:
#   - nested_mask_clip_pattern_filter_use_on_512kib_stack: render plus 512 KiB thread stack (Mojo 1.3
#     has no stack-size control; step 158).
#   - Pixel halves of filter_feimage_cycle_is_broken_by_shared_guard and filter_runs_before_clip_path_and_mask:
#     render (step 69.17).
#   - fragment_enforces_max_bytes_and_live_filter_budget_enforces_max_alloc: the max_alloc half is a
#     render-time blur allocation (step 69.17); the max_bytes half is here.
#   - compiled_svg_render_enforces_tighter_caller_budget_and_estimates_heap: estimated_bytes (Rust Arc
#     identity, not portable as written) and render.
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.compile_ir import CMD_PUSH_LAYER, FPK_IMAGE, NONE_IDX, CompiledSvg
from rune_svg.compile_mod import compile_svg
from rune_svg.compile_scratch import compile_fragment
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


def _first_push(c: CompiledSvg) raises -> Int:
    """Index of the first top-level PushLayer in `c.cmds`."""
    for i in range(len(c.cmds)):
        if c.cmds[i].kind == CMD_PUSH_LAYER:
            return i
    raise Error("no top-level PushLayer")


def _mask_inner_filter(c: CompiledSvg, mask_idx: Int) -> Int:
    """Filter index of the first PushLayer that carries a filter inside a mask plan, or NONE_IDX."""
    for cmd in c.arena.masks[mask_idx].cmds:
        if cmd.kind == CMD_PUSH_LAYER and cmd.filter != NONE_IDX:
            return cmd.filter
    return NONE_IDX


def test_filter_free_group_still_compiles() raises:
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<g><rect width=\"32\" height=\"32\" fill=\"#f00\"/></g></svg>"
    )
    _ = compile_svg(_bytes(svg), SvgOptions.default())


def test_blurred_group_compiles_to_filter_plan() raises:
    var c = compile_svg(_bytes(_blurred_group()), SvgOptions.default())
    var push = c.cmds[_first_push(c)].copy()
    assert_true(push.filter != NONE_IDX, "a blurred group must carry a filter plan")
    assert_equal(len(c.arena.filters), 1)
    assert_equal(len(c.arena.filters[push.filter].prims), 1)


def test_filter_feimage_cycle_compiles() raises:
    # filter <-> feImage <-> group cycle: the shared guard breaks it, compile succeeds.
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<defs><filter id=\"f\"><feImage href=\"#g\"/></filter></defs>"
        + "<g id=\"g\" filter=\"url(#f)\"><rect width=\"32\" height=\"32\" fill=\"#22c55e\"/></g></svg>"
    )
    var c = compile_svg(_bytes(svg), SvgOptions.default())
    var push = c.cmds[_first_push(c)].copy()
    assert_true(push.filter != NONE_IDX, "the cyclic group keeps its filter plan")
    assert_equal(len(c.arena.filters), 1)


def test_filter_runs_before_clip_path_and_mask() raises:
    # Compile half: the blurred group's layer carries both the filter plan and the clip plan; the
    # blit stage runs the filter first (pixel check in step 69.17).
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\">"
        + "<defs><filter id=\"b\"><feGaussianBlur stdDeviation=\"3\"/></filter>"
        + "<clipPath id=\"c\"><rect x=\"10\" y=\"10\" width=\"12\" height=\"12\"/></clipPath></defs>"
        + "<g filter=\"url(#b)\" clip-path=\"url(#c)\"><rect x=\"8\" y=\"8\" width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    var c = compile_svg(_bytes(svg), SvgOptions.default())
    var push = c.cmds[_first_push(c)].copy()
    assert_true(push.filter != NONE_IDX, "filter plan on the layer")
    assert_true(push.clip != NONE_IDX, "clip plan on the same layer")


def test_fragment_enforces_max_bytes() raises:
    var opts = SvgOptions.default()
    opts.budget.max_bytes = 32
    var big = String("<rect width=\"1\" height=\"1\" fill=\"#ff0000\"/>") * 4
    var refused = False
    try:
        _ = compile_fragment(big, SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0), opts)
    except:
        refused = True
    assert_true(refused, "compile_fragment must enforce budget.max_bytes")


def test_duplicate_feimage_targets_and_filter_plus_mask() raises:
    # Two feImage primitives in one filter, and the same filter on a child of the mask of the same
    # group: each sibling feImage compiles #tile once, and the filter<->mask cycle compiles.
    var svg = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<defs><rect id=\"tile\" width=\"8\" height=\"8\" fill=\"#112233\"/>"
        + "<filter id=\"f\"><feImage href=\"#tile\" result=\"first\"/><feImage href=\"#tile\" result=\"second\"/></filter>"
        + "<mask id=\"m\"><rect width=\"16\" height=\"16\" fill=\"#ffffff\" filter=\"url(#f)\"/></mask></defs>"
        + "<g filter=\"url(#f)\" mask=\"url(#m)\"><rect width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    var opts = SvgOptions.default()
    opts.budget.max_resource_depth = 3
    var c = compile_svg(_bytes(svg), opts)
    var push = c.cmds[_first_push(c)].copy()
    assert_true(push.filter != NONE_IDX and push.mask != NONE_IDX, "outer layer has filter and mask")
    for k in range(2):
        var fp = c.arena.filters[push.filter].copy() if k == 0 else c.arena.filters[_mask_inner_filter(c, push.mask)].copy()
        assert_equal(len(fp.prims), 2)
        for i in range(len(fp.prims)):
            assert_equal(fp.prims[i].kind.kind, FPK_IMAGE)
            assert_equal(len(fp.prims[i].kind.cmds), 1, "each sibling feImage must compile #tile")

    var cyclic = String(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<defs><g id=\"loop_g\" mask=\"url(#cm)\"><rect width=\"8\" height=\"8\" fill=\"#00ff00\"/></g>"
        + "<filter id=\"cf\"><feImage href=\"#loop_g\"/></filter>"
        + "<mask id=\"cm\"><rect width=\"16\" height=\"16\" fill=\"#ffffff\" filter=\"url(#cf)\"/></mask></defs>"
        + "<g filter=\"url(#cf)\" mask=\"url(#cm)\"><rect width=\"16\" height=\"16\" fill=\"#ff0000\"/></g></svg>"
    )
    _ = compile_svg(_bytes(cyclic), SvgOptions.default())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
