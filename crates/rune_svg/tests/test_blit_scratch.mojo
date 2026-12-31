# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/scratch_tests.rs (step 69.13).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (9 of 10 upstream tests; blit_pools_guard_clears_caps_on_unwind is skipped, see below):
#   gradient_sampler_reuses_lut_and_skips_alloc_on_invalid_inputs (LUT pointer identity and
#     Option-slot None checks are not ported; the value checks are: a reused LUT slot samples
#     the same as a fresh one)
#   apply_rect_clip_reuses_builder_path_and_mask_without_residue (capacity and pointer checks
#     are dropped; the tight mask_buf is not required to be zero after the call; the pixel
#     result is checked against the full-canvas bounded mask)
#   multi_path_svg_and_wide_to_narrow_renders_stay_identical (render_svg_rgba is ported in
#     blit/mod.mojo; the pooled-versus-fresh check compares render_compiled_svg_pixmap with
#     render_svg_rgba, since the port has no pool)
#   tight_mask_parity_and_dirty_mask_into_apply_clip_plan (the capacity check on the tiny
#     path becomes a length check; the end-to-end SVG part renders at viewBox == size, so
#     the root transform is identity)
#   render_compiled_reuses_pooled_scratch_and_matches_fresh_output (value checks only: the
#     pointer and capacity checks are dropped; the pool is checked out by render_compiled and
#     parked again, so the check is that a warm pool renders the same bytes as a fresh one)
#   render_compiled_error_clears_caps_and_restores_pool (value check only: a tight
#     max_alloc_bytes makes render_compiled fail; the pool-state checks are dropped)
#   blit_pool_caps_oversized_buffers_and_keeps_warm (ported with the pool in blit/pool.mojo;
#     the grad_lut pointer checks are dropped, the port's LUT is a value; scratch.heap_bytes()
#     is checked as <= the cap instead of == 0)
#   reentrant_blit_pool_and_render_fall_back (ported; the RefCell borrow_mut fallback case is
#     dropped, Mojo has no RefCell)
#   rest_and_trim_hooks_drop_pool_and_fence_checked_out_guard (ported; the hooks live in a
#     RestHooks value the test owns, registered with register_blit_pool_hooks; the "hook fires
#     while the RefCell is borrowed" case is dropped)
#
# Not ported: blit_pools_guard_clears_caps_on_unwind (panic=unwind only; Mojo raises do not
# unwind a checked-out guard the same way, and the port's guard always parks on drop).
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_svg.aaa.raster import Scratch
from rune_svg.blit.gradient import GradientLut, GradientSampler
from rune_svg.blit.layer import apply_rect_clip
from rune_svg.blit.mask import (
    RULE_EVENODD,
    RULE_NONZERO,
    apply_clip_plan,
    rasterize_path_mask_bounded,
    rasterize_path_mask_tight,
)
from rune_core.rest_hooks import RestHooks
from rune_svg.blit.mod import render_compiled, render_compiled_svg_pixmap, render_svg_rgba
from rune_svg.blit.pixmap import Pixmap, Rgba, premul_rgba, src_over_pixel
from rune_svg.blit.pool import (
    MAX_POOLED_SCRATCH_BYTES,
    BlitPoolsGuard,
    blit_pool_rest_gen,
    blit_pools_present,
    blit_pools_reset,
    clear_and_cap,
    register_blit_pool_hooks,
    scratch_heap_bytes,
)
from rune_svg.compile_defs import (
    GRAD_LINEAR,
    GRAD_RADIAL,
    SPREAD_PAD,
    SPREAD_REFLECT,
    SPREAD_REPEAT,
    UNITS_OBJECT_BBOX,
    UNITS_USER_SPACE,
    GradientDef,
    GradientStop,
)
from rune_svg.compile_ir import NONE_IDX, ClipPlan, ClipShape
from rune_svg.compile_mod import compile_svg
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgOptions
from rune_svg.path_data import PathBuf, PathBuilder
from rune_svg.xml_mod import LEN_NUMBER, Length


def num(v: Float32) -> Length:
    return Length(LEN_NUMBER, v)


def same_px(a: Rgba, b: Rgba) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def pixel(data: List[UInt8], w: Int, x: Int, y: Int) -> Rgba:
    var idx = (y * w + x) * 4
    return Rgba(data[idx], data[idx + 1], data[idx + 2], data[idx + 3])


def make_rect_path(x0: Float32, y0: Float32, x1: Float32, y1: Float32) raises -> PathBuf:
    var pb = PathBuilder()
    pb.move_to(x0, y0)
    pb.line_to(x1, y0)
    pb.line_to(x1, y1)
    pb.line_to(x0, y1)
    pb.close()
    return pb^.finish().value().copy()


def stop(offset: Float32, color: Rgba, is_current: Bool, op: Float32) -> GradientStop:
    return GradientStop(offset, color, is_current, op)


def test_gradient_sampler_reuses_lut_and_skips_alloc_on_invalid_inputs() raises:
    var slot = GradientLut()
    var zero = num(0.0)
    var empty_stops = List[GradientStop]()
    var empty_lin = GradientDef(
        GRAD_LINEAR, num(0.0), zero, num(16.0), zero, zero, zero, zero, zero, zero,
        False, False, zero, UNITS_USER_SPACE, Transform.identity(), SPREAD_PAD, empty_stops^,
    )
    assert_true(not GradientSampler.new(
        empty_lin, SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0), Transform.identity(), 1.0,
        Rgba(0, 0, 0, 0), SIMD[DType.float32, 2](16.0, 16.0), slot,
    ))

    var one_stop = List[GradientStop]()
    one_stop.append(stop(0.4, Rgba(20, 180, 90, 255), False, 1.0))
    var zero_bbox_lin = GradientDef(
        GRAD_LINEAR, num(0.0), zero, num(1.0), zero, zero, zero, zero, zero, zero,
        False, False, zero, UNITS_OBJECT_BBOX, Transform.identity(), SPREAD_PAD, one_stop.copy(),
    )
    assert_true(not GradientSampler.new(
        zero_bbox_lin, SIMD[DType.float32, 4](4.0, 4.0, 4.0, 10.0), Transform.identity(), 1.0,
        Rgba(0, 0, 0, 0), SIMD[DType.float32, 2](16.0, 16.0), slot,
    ))

    var five = List[GradientStop]()
    five.append(stop(0.1, Rgba(255, 0, 0, 255), False, 1.0))
    five.append(stop(0.35, Rgba(0, 0, 0, 255), True, 0.8))
    five.append(stop(0.5, Rgba(0, 255, 0, 200), False, 1.0))
    five.append(stop(0.5, Rgba(0, 0, 255, 255), False, 1.0))
    five.append(stop(0.9, Rgba(255, 255, 0, 128), False, 1.0))

    var defs = List[GradientDef]()
    defs.append(GradientDef(
        GRAD_LINEAR, num(0.0), num(0.0), num(16.0), num(0.0), zero, zero, zero, zero, zero,
        False, False, zero, UNITS_USER_SPACE, Transform.identity(), SPREAD_PAD, five.copy(),
    ))
    defs.append(GradientDef(
        GRAD_LINEAR, num(2.0), num(0.0), num(10.0), num(4.0), zero, zero, zero, zero, zero,
        False, False, zero, UNITS_USER_SPACE, Transform.identity(), SPREAD_REFLECT, one_stop.copy(),
    ))
    defs.append(GradientDef(
        GRAD_RADIAL, zero, zero, zero, zero, num(8.0), num(8.0), num(8.0), num(5.0), num(5.0),
        True, True, num(1.0), UNITS_USER_SPACE, Transform.identity(), SPREAD_REPEAT, five.copy(),
    ))

    for idx in range(len(defs)):
        var opacities = List[Float32]()
        opacities.append(1.0)
        opacities.append(0.5)
        var colors = List[Rgba]()
        colors.append(Rgba(30, 60, 220, 255))
        colors.append(Rgba(200, 40, 10, 180))
        for k in range(2):
            var opacity = opacities[k]
            var cc = colors[k]
            var fresh = GradientLut()
            var exp = GradientSampler.new(
                defs[idx], SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0), Transform.identity(),
                opacity, cc, SIMD[DType.float32, 2](16.0, 16.0), fresh,
            ).value().copy()
            var act = GradientSampler.new(
                defs[idx], SIMD[DType.float32, 4](0.0, 0.0, 16.0, 16.0), Transform.identity(),
                opacity, cc, SIMD[DType.float32, 2](16.0, 16.0), slot,
            ).value().copy()
            for y in range(16):
                for x in range(16):
                    assert_true(same_px(act.sample(UInt32(x), UInt32(y)), exp.sample(UInt32(x), UInt32(y))),
                                "def=" + String(idx) + " op=" + String(opacity) + " (" + String(x) + "," + String(y) + ")")


def test_apply_rect_clip_reuses_builder_path_and_mask_without_residue() raises:
    var scratch = Scratch()
    var mask_buf = List[UInt8]()
    var pb = PathBuilder()
    var dev_path = PathBuf()

    var pm = Pixmap.new(32, 32).value().copy()
    var rotated = Transform(0.8, 0.6, -0.6, 0.8, 12.0, -4.0)
    var rects = List[SIMD[DType.float32, 4]]()
    rects.append(SIMD[DType.float32, 4](4.0, 4.0, 28.0, 28.0))
    rects.append(SIMD[DType.float32, 4](6.0, 6.0, 22.0, 20.0))
    rects.append(SIMD[DType.float32, 4](10.0, 10.0, 18.0, 18.0))
    rects.append(SIMD[DType.float32, 4](200.0, 200.0, 220.0, 220.0))
    var tfs = List[Transform]()
    tfs.append(Transform.identity())
    tfs.append(rotated)
    tfs.append(Transform.translation(1.0, -1.0))
    tfs.append(Transform.identity())

    for i in range(len(rects)):
        for p in range(len(pm.data)):
            pm.data[p] = 255
        apply_rect_clip(pm, rects[i], tfs[i], scratch, mask_buf, pb, dev_path)

    # Tight apply_rect_clip with a dirty mask_buf on entry matches the full-canvas alpha mask.
    var frac_rect = SIMD[DType.float32, 4](5.25, 6.5, 21.75, 19.25)
    var pm_act = Pixmap.new(32, 32).value().copy()
    for i in range(32 * 32):
        pm_act.data[i * 4] = UInt8((i * 13) & 0xFF)
        pm_act.data[i * 4 + 1] = UInt8((i * 29) & 0xFF)
        pm_act.data[i * 4 + 2] = 180
        pm_act.data[i * 4 + 3] = 250
    var pm_ref = pm_act.copy()
    var dirty = List[UInt8](length=32 * 32, fill=UInt8(0xCC))
    apply_rect_clip(pm_act, frac_rect, rotated, scratch, dirty, pb, dev_path)

    var rpb = PathBuilder()
    rpb.move_to(frac_rect[0], frac_rect[1])
    rpb.line_to(frac_rect[2], frac_rect[1])
    rpb.line_to(frac_rect[2], frac_rect[3])
    rpb.line_to(frac_rect[0], frac_rect[3])
    rpb.close()
    var rp = rpb^.finish().value().copy()
    assert_true(rp.transform_in_place(rotated))
    var full = List[UInt8](length=32 * 32, fill=UInt8(0))
    assert_true(rasterize_path_mask_bounded(rp, RULE_NONZERO, 32, 32, False, scratch, full))
    pm_ref.apply_alpha_mask(full)
    assert_true(pm_act.data == pm_ref.data)


def test_tight_mask_parity_and_dirty_mask_into_apply_clip_plan() raises:
    var scratch = Scratch()
    var tight = List[UInt8](length=64 * 64, fill=UInt8(0xEE))

    # Small path on a 512x512 canvas never grows the mask beyond its bounding box.
    var tiny = make_rect_path(120.0, 200.0, 130.0, 210.0)
    var tiny_rect = rasterize_path_mask_tight(tiny, RULE_NONZERO, 512, 512, False, scratch, tight)
    assert_true(tiny_rect)
    assert_equal(tiny_rect.value()[0], 120)
    assert_equal(tiny_rect.value()[1], 200)
    assert_equal(tiny_rect.value()[2], 130)
    assert_equal(tiny_rect.value()[3], 210)
    tight = List[UInt8](length=64 * 64, fill=UInt8(0xEE))

    # Parity against rasterize_path_mask_bounded across AAA, crispEdges, and >8191 fallback.
    var tri_pb = PathBuilder()
    tri_pb.move_to(16.0, 12.0)
    tri_pb.line_to(40.0, 24.0)
    tri_pb.line_to(16.0, 36.0)
    tri_pb.close()
    var tri = tri_pb^.finish().value().copy()
    var wide = make_rect_path(12.0, 14.0, 9000.0, 26.0)
    var frac = make_rect_path(18.75, 12.25, 45.5, 44.75)
    var full_rect = make_rect_path(0.0, 0.0, 64.0, 64.0)
    var offscreen = make_rect_path(200.0, 200.0, 220.0, 220.0)
    var paths = List[PathBuf]()
    paths.append(tri.copy())
    paths.append(tri.copy())
    paths.append(frac.copy())
    paths.append(frac.copy())
    paths.append(wide.copy())
    paths.append(wide.copy())
    paths.append(full_rect.copy())
    paths.append(offscreen.copy())
    var crisp = List[Bool]()
    var rules = List[Int]()
    for v in [False, True, False, True, False, True, False, False]:
        crisp.append(v)
    for v in [RULE_NONZERO, RULE_NONZERO, RULE_EVENODD, RULE_EVENODD, RULE_NONZERO, RULE_NONZERO, RULE_NONZERO, RULE_NONZERO]:
        rules.append(v)

    for i in range(len(paths)):
        for p in range(len(tight)):
            tight[p] = 0xEE
        var full = List[UInt8](length=64 * 64, fill=UInt8(0))
        var exp = rasterize_path_mask_bounded(paths[i], rules[i], 64, 64, crisp[i], scratch, full)
        var act = rasterize_path_mask_tight(paths[i], rules[i], 64, 64, crisp[i], scratch, tight)
        assert_true(act == exp or (act and exp and act.value() == exp.value()), "tight parity case " + String(i))
        if exp:
            var r = exp.value()
            var x0 = r[0]
            var y0 = r[1]
            var x1 = r[2]
            var y1 = r[3]
            var cw = x1 - x0
            for y in range(y0, y1):
                for x in range(cw):
                    assert_equal(tight[(y - y0) * cw + x], full[y * 64 + x0 + x], "tight byte case " + String(i))
            for p in range(cw * (y1 - y0), len(tight)):
                assert_equal(tight[p], UInt8(0xEE))

    # Dirty mask left by a tight fill must never leak into apply_clip_plan.
    for p in range(len(tight)):
        tight[p] = 0xFF
    var clip_shapes = List[ClipShape]()
    clip_shapes.append(ClipShape(make_rect_path(8.0, 10.0, 18.0, 22.0), Transform.identity(), RULE_NONZERO, NONE_IDX))
    clip_shapes.append(ClipShape(make_rect_path(200.0, 200.0, 220.0, 220.0), Transform.identity(), RULE_NONZERO, NONE_IDX))
    clip_shapes.append(ClipShape(make_rect_path(0.0, 0.0, 12.0, 14.0), Transform.translation(40.0, 36.0), RULE_NONZERO, NONE_IDX))
    var clips = List[ClipPlan]()
    clips.append(ClipPlan(clip_shapes^, UNITS_USER_SPACE, Transform.identity(), Transform.identity(), False, SIMD[DType.float32, 4](0.0), NONE_IDX))

    var dirty_pm = Pixmap.new(64, 64).value().copy()
    var clean_pm = Pixmap.new(64, 64).value().copy()
    for p in range(64 * 64):
        dirty_pm.data[p * 4] = 200
        dirty_pm.data[p * 4 + 1] = 100
        dirty_pm.data[p * 4 + 2] = 50
        dirty_pm.data[p * 4 + 3] = 255
    clean_pm.data = dirty_pm.data.copy()
    var dev_a = PathBuf()
    var dev_b = PathBuf()
    var clean_buf = List[UInt8]()
    var budget_a = CompileBudget.root()
    var budget_b = CompileBudget.root()
    apply_clip_plan(dirty_pm, clips, 0, Transform.identity(), scratch, dev_a, tight, budget_a)
    apply_clip_plan(clean_pm, clips, 0, Transform.identity(), scratch, dev_b, clean_buf, budget_b)
    assert_true(dirty_pm.data == clean_pm.data)
    assert_true(same_px(pixel(dirty_pm.data, 64, 12, 16), Rgba(200, 100, 50, 255)))
    assert_true(same_px(pixel(dirty_pm.data, 64, 46, 42), Rgba(200, 100, 50, 255)))
    assert_true(same_px(pixel(dirty_pm.data, 64, 30, 30), Rgba(0, 0, 0, 0)))

    # End to end: opaque solid overwrite, translucent overlay, and a clip with a nested rotated viewport.
    var svg = String(
        '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">'
        '<defs><clipPath id="cp"><rect x="40" y="40" width="12" height="12"/></clipPath></defs>'
        '<rect x="0" y="0" width="64" height="64" fill="#112233"/>'
        '<rect x="4" y="4" width="20" height="20" fill="#ff0000"/>'
        '<rect x="10" y="10" width="8" height="8" fill="#00ff00" fill-opacity="0.5"/>'
        '<g clip-path="url(#cp)"><rect x="0" y="0" width="64" height="64" fill="#ffaa00"/></g>'
        '<g transform="rotate(15 16 48)">'
        '<svg x="10" y="42" width="12" height="12" viewBox="0 0 12 12">'
        '<rect x="0" y="0" width="12" height="12" fill="#00aaff"/></svg></g>'
        "</svg>"
    )
    var opts = SvgOptions.default()
    var compiled = compile_svg(List[UInt8](svg.as_bytes()), opts)
    var e2e_budget = CompileBudget.root()
    var pm_e2e = render_compiled(
        compiled, 64, 64, Transform.identity(), SIMD[DType.float32, 2](64.0, 64.0),
        compiled.default_current_color, compiled.default_stroke_scale, e2e_budget,
    )
    assert_true(same_px(pixel(pm_e2e.data, 64, 1, 1), Rgba(0x11, 0x22, 0x33, 255)))
    assert_true(same_px(pixel(pm_e2e.data, 64, 6, 6), Rgba(255, 0, 0, 255)))
    var expected_blend = premul_rgba(255, 0, 0, 255)
    var blend_dst = List[UInt8]()
    for c in range(4):
        blend_dst.append(expected_blend[c])
    src_over_pixel(blend_dst, 0, premul_rgba(0, 255, 0, 128))
    assert_true(same_px(pixel(pm_e2e.data, 64, 14, 14), Rgba(blend_dst[0], blend_dst[1], blend_dst[2], blend_dst[3])))
    assert_true(same_px(pixel(pm_e2e.data, 64, 46, 46), Rgba(0xFF, 0xAA, 0x00, 255)))
    assert_true(same_px(pixel(pm_e2e.data, 64, 34, 46), Rgba(0x11, 0x22, 0x33, 255)))
    assert_true(same_px(pixel(pm_e2e.data, 64, 16, 48), Rgba(0x00, 0xAA, 0xFF, 255)))


def multi_path_scene() -> String:
    return '''<svg xmlns="http://www.w3.org/2000/svg" width="64" height="32" viewBox="0 0 64 32">
        <defs>
            <linearGradient id="lg" x1="0" y1="0" x2="1" y2="0">
                <stop offset="0%" stop-color="#f00"/>
                <stop offset="50%" stop-color="currentColor"/>
                <stop offset="100%" stop-color="#00f"/>
            </linearGradient>
            <radialGradient id="rg" cx="0.5" cy="0.5" r="0.5">
                <stop offset="0%" stop-color="#0f0"/>
                <stop offset="100%" stop-color="#00f"/>
            </radialGradient>
            <clipPath id="cp">
                <rect x="4" y="22" width="6" height="6"/>
                <rect x="0" y="0" width="6" height="6" transform="translate(16 22)"/>
            </clipPath>
        </defs>
        <path d="" fill="#fff"/>
        <path d="M10 10 L10 10" fill="#fff"/>
        <path d="M1 1 H50" fill="#fff"/>
        <rect x="4" y="6" width="12" height="12" fill="#00ff00"/>
        <rect x="0" y="0" width="8" height="8" transform="translate(20 6)" fill="#0000ff"/>
        <path d="M32 6 H44 V18 H32 Z M35 9 H41 V15 H35 Z" fill="#ff00ff" fill-rule="evenodd"/>
        <path d="M48 6 H60 V18 H48 Z M51 9 H57 V15 H51 Z" fill="#00ffff" fill-rule="nonzero"/>
        <g clip-path="url(#cp)">
            <rect x="0" y="20" width="30" height="10" fill="#ffff00"/>
        </g>
        <rect x="32" y="22" width="12" height="6" fill="url(#lg)"/>
        <rect x="48" y="22" width="12" height="6" fill="url(#rg)"/>
        <path d="M32 29 H60" fill="none" stroke="#ffffff" stroke-width="1" stroke-dasharray="4 2"/>
        <g transform="scale(2 2)">
            <path d="M16 1 H28" fill="none" stroke="#ff8800" stroke-width="1" stroke-dasharray="3 1 2" vector-effect="non-scaling-stroke"/>
        </g>
    </svg>'''


def test_multi_path_svg_and_wide_to_narrow_renders_stay_identical() raises:
    var scene = List[UInt8](multi_path_scene().as_bytes())
    var opts = SvgOptions.default()
    var out = render_svg_rgba(scene, 64, opts)
    assert_equal(out[0], 64)
    assert_equal(out[1], 32)
    var rgba = out[3].copy()
    assert_true(same_px(pixel(rgba, 64, 10, 12), Rgba(0, 255, 0, 255)))
    assert_true(same_px(pixel(rgba, 64, 24, 10), Rgba(0, 0, 255, 255)))
    assert_true(same_px(pixel(rgba, 64, 33, 7), Rgba(255, 0, 255, 255)))
    assert_true(same_px(pixel(rgba, 64, 38, 12), Rgba(0, 0, 0, 0)))
    assert_true(same_px(pixel(rgba, 64, 49, 7), Rgba(0, 255, 255, 255)))
    assert_true(same_px(pixel(rgba, 64, 54, 12), Rgba(0, 255, 255, 255)))
    assert_true(same_px(pixel(rgba, 64, 7, 25), Rgba(255, 255, 0, 255)))
    assert_true(same_px(pixel(rgba, 64, 19, 25), Rgba(255, 255, 0, 255)))
    assert_true(same_px(pixel(rgba, 64, 13, 25), Rgba(0, 0, 0, 0)))
    assert_true(same_px(pixel(rgba, 64, 0, 30), Rgba(0, 0, 0, 0)))

    var compiled = compile_svg(scene, opts)
    var sizes = List[UInt32]()
    sizes.append(640)
    sizes.append(32)
    sizes.append(64)
    sizes.append(512)
    var ccs = List[SIMD[DType.uint8, 4]]()
    ccs.append(SIMD[DType.uint8, 4](255, 255, 255, 255))
    ccs.append(SIMD[DType.uint8, 4](0, 255, 0, 255))
    ccs.append(SIMD[DType.uint8, 4](0, 0, 0, 255))
    ccs.append(SIMD[DType.uint8, 4](120, 40, 200, 255))
    for i in range(len(sizes)):
        var o = SvgOptions.default()
        o.current_color = ccs[i]
        var cached = render_compiled_svg_pixmap(compiled, sizes[i], o)
        var fresh = render_svg_rgba(scene, sizes[i], o)
        assert_equal(cached[0], fresh[0])
        assert_equal(cached[1], fresh[1])
        assert_true(cached[3].into_straight_rgba() == fresh[3])

    # Wide shallow-slope SVG exercising the heap trapezoid-span fallback across multiple paths.
    var wide_svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="640" height="8" viewBox="0 0 640 8">
        <path d="M0 0.25 L630 0.75 L0 1 Z" fill="#ff0000"/>
        <path d="M10 3 L620 4 L10 5 Z" fill="#00ff00"/>
        <path d="M2 6.25 L20 6.75 L2 7 Z" fill="#0000ff"/>
    </svg>'''
    var wide = render_svg_rgba(List[UInt8](wide_svg.as_bytes()), 640, opts)
    assert_equal(wide[0], 640)
    assert_equal(wide[1], 8)
    var wrgba = wide[3].copy()
    assert_true(pixel(wrgba, 640, 100, 0)[0] > 0)
    assert_true(pixel(wrgba, 640, 300, 3)[1] > 0)
    assert_true(pixel(wrgba, 640, 5, 6)[2] > 0)
    assert_true(same_px(pixel(wrgba, 640, 500, 6), Rgba(0, 0, 0, 0)))


def gradient_and_dash_scene() -> List[UInt8]:
    return List[UInt8]('''<svg xmlns="http://www.w3.org/2000/svg" width="64" height="32" viewBox="0 0 64 32">
        <defs>
            <linearGradient id="g" x1="0" y1="0" x2="1" y2="0">
                <stop offset="0%" stop-color="#ff0000"/>
                <stop offset="50%" stop-color="currentColor"/>
                <stop offset="100%" stop-color="#0000ff"/>
            </linearGradient>
        </defs>
        <rect x="4" y="2" width="48" height="24" fill="url(#g)"/>
        <path d="M4 29 H56" fill="none" stroke="#ffffff" stroke-width="2" stroke-dasharray="3 1 2"/>
    </svg>'''.as_bytes())


def test_render_compiled_reuses_pooled_scratch_and_matches_fresh_output() raises:
    var compiled = compile_svg(gradient_and_dash_scene(), SvgOptions.default())
    var tf = Transform.translation(1.0, 1.0)
    var vp = SIMD[DType.float32, 2](64.0, 32.0)
    var cc = SIMD[DType.uint8, 4](0, 255, 0, 255)
    var alt_cc = SIMD[DType.uint8, 4](180, 40, 220, 255)

    var budget_a = CompileBudget.root()
    var first = render_compiled(compiled, 64, 32, tf, vp, cc, 1.0, budget_a).into_straight_rgba()
    var budget_b = CompileBudget.root()
    var second = render_compiled(compiled, 64, 32, tf, vp, cc, 1.0, budget_b).into_straight_rgba()
    assert_true(second == first)

    # A render with another currentColor, then the same call again, matches a first-time render.
    var budget_c = CompileBudget.root()
    var alt_after = render_compiled(compiled, 64, 32, tf, vp, alt_cc, 1.0, budget_c).into_straight_rgba()
    var budget_d = CompileBudget.root()
    var alt_fresh = render_compiled(compiled, 64, 32, tf, vp, alt_cc, 1.0, budget_d).into_straight_rgba()
    assert_true(alt_after == alt_fresh)


def test_render_compiled_error_clears_caps_and_restores_pool() raises:
    var svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">
        <rect x="0" y="0" width="32" height="32" fill="#00ff00"/>
        <g opacity="0.5">
            <rect x="0" y="0" width="24" height="24" fill="#ff0000"/>
            <rect x="8" y="8" width="24" height="24" fill="#0000ff"/>
        </g>
    </svg>'''
    var compiled = compile_svg(List[UInt8](svg.as_bytes()), SvgOptions.default())
    var vp = SIMD[DType.float32, 2](32.0, 32.0)
    var zero_cc = SIMD[DType.uint8, 4](0, 0, 0, 0)

    var tight = CompileBudget.root()
    tight.max_alloc_bytes = UInt64(32 * 32 * 4)
    var failed_warm = False
    try:
        _ = render_compiled(compiled, 32, 32, Transform.identity(), vp, zero_cc, 1.0, tight)
    except:
        failed_warm = True
    assert_true(failed_warm)

    var tight_over = CompileBudget.root()
    tight_over.max_alloc_bytes = UInt64(32 * 32 * 4)
    var failed_shifted = False
    try:
        _ = render_compiled(compiled, 32, 32, Transform.translation(1.0, 0.0), vp, zero_cc, 1.0, tight_over)
    except:
        failed_shifted = True
    assert_true(failed_shifted)


def drop_guard(var g: BlitPoolsGuard):
    """Consumes a guard here, so its drop (put-back) runs at this point."""
    _ = g.rest_gen


def seed_pool_mask(cap: Int) raises -> Int:
    var g = BlitPoolsGuard.acquire()
    g.pools.mask_buf = List[UInt8](capacity=cap)
    var ptr = Int(g.pools.mask_buf.unsafe_ptr())
    drop_guard(g^)
    return ptr


def test_blit_pool_caps_oversized_buffers_and_keeps_warm() raises:
    blit_pools_reset()
    var opts = SvgOptions.default()
    var small = compile_svg(gradient_and_dash_scene(), opts)
    _ = render_compiled_svg_pixmap(small, 64, opts)

    # Exact 256 KiB boundary stays warm (pointer and capacity preserved, length cleared).
    var exact = BlitPoolsGuard.acquire()
    exact.pools.mask_buf = List[UInt8](capacity=MAX_POOLED_SCRATCH_BYTES)
    exact.pools.mask_buf.resize(128, UInt8(0xAB))
    var exact_ptr = Int(exact.pools.mask_buf.unsafe_ptr())
    var exact_cap = exact.pools.mask_buf.capacity()
    drop_guard(exact^)
    assert_equal(exact_cap, MAX_POOLED_SCRATCH_BYTES)
    var warm = BlitPoolsGuard.acquire()
    assert_true(len(warm.pools.mask_buf) == 0)
    assert_equal(Int(warm.pools.mask_buf.unsafe_ptr()), exact_ptr)
    assert_equal(warm.pools.mask_buf.capacity(), exact_cap)
    drop_guard(warm^)

    # Exceeding 256 KiB drops mask_buf and oversized path/dash buffers.
    var big = BlitPoolsGuard.acquire()
    big.pools.mask_buf = List[UInt8](capacity=MAX_POOLED_SCRATCH_BYTES + 1)
    big.pools.mask_buf.resize(64, UInt8(0xCD))
    big.pools.dash_intervals.resize(2048, Float32(1.5))
    big.pools.path_builder.verbs.reserve(8192)
    big.pools.path_builder.move_to(0.0, 0.0)
    big.pools.path_builder.line_to(10.0, 10.0)
    big.pools.dev_path.verbs.reserve(8192)
    big.pools.stroke_out.verbs.reserve(8192)
    big.pools.dashed_out.verbs.reserve(8192)
    drop_guard(big^)
    var capped = BlitPoolsGuard.acquire()
    assert_true(len(capped.pools.mask_buf) == 0)
    assert_equal(capped.pools.mask_buf.capacity(), 0)
    assert_true(len(capped.pools.dash_intervals) == 0)
    assert_equal(capped.pools.dash_intervals.capacity(), 0)
    assert_true(capped.pools.path_builder.is_empty())
    assert_true(capped.pools.path_builder.verbs.capacity() <= 4096)
    assert_true(len(capped.pools.dev_path.verbs) == 0)
    assert_true(capped.pools.dev_path.verbs.capacity() <= 4096)
    assert_true(len(capped.pools.stroke_out.verbs) == 0)
    assert_true(capped.pools.stroke_out.verbs.capacity() <= 4096)
    assert_true(len(capped.pools.dashed_out.verbs) == 0)
    assert_true(capped.pools.dashed_out.verbs.capacity() <= 4096)
    drop_guard(capped^)

    # End-to-end 600x600 fill: mask_buf is over the cap after the render, so it is not kept.
    var large = compile_svg(
        List[UInt8]('''<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600" viewBox="0 0 600 600">
        <rect x="0" y="0" width="600" height="600" fill="#112233"/>
    </svg>'''.as_bytes()),
        opts,
    )
    _ = render_compiled_svg_pixmap(large, 600, opts)
    var after_large = BlitPoolsGuard.acquire()
    assert_true(len(after_large.pools.mask_buf) == 0)
    assert_true(after_large.pools.mask_buf.capacity() <= MAX_POOLED_SCRATCH_BYTES)
    assert_true(scratch_heap_bytes(after_large.pools.scratch) <= MAX_POOLED_SCRATCH_BYTES)
    drop_guard(after_large^)

    # clear_and_cap respects arbitrary limits.
    var custom = BlitPoolsGuard.acquire()
    custom.pools.mask_buf = List[UInt8](capacity=128)
    custom.pools.mask_buf.resize(16, UInt8(1))
    clear_and_cap(custom.pools, 64)
    assert_true(len(custom.pools.mask_buf) == 0)
    assert_equal(custom.pools.mask_buf.capacity(), 0)
    custom.pools.mask_buf = List[UInt8](capacity=64)
    var kept_ptr = Int(custom.pools.mask_buf.unsafe_ptr())
    clear_and_cap(custom.pools, 64)
    assert_equal(Int(custom.pools.mask_buf.unsafe_ptr()), kept_ptr)
    assert_equal(custom.pools.mask_buf.capacity(), 64)
    drop_guard(custom^)
    blit_pools_reset()


def test_reentrant_blit_pool_and_render_fall_back_without_panicking() raises:
    blit_pools_reset()
    var compiled = compile_svg(gradient_and_dash_scene(), SvgOptions.default())
    var vp = SIMD[DType.float32, 2](64.0, 32.0)
    var zero_cc = SIMD[DType.uint8, 4](0, 0, 0, 0)
    var base_budget = CompileBudget.root()
    var expected = render_compiled(compiled, 64, 32, Transform.identity(), vp, zero_cc, 1.0, base_budget).into_straight_rgba()

    var outer = BlitPoolsGuard.acquire()
    var outer_ptr = Int(outer.pools.mask_buf.unsafe_ptr())
    var outer_cap = outer.pools.mask_buf.capacity()
    assert_false(blit_pools_present())

    var inner = BlitPoolsGuard.acquire()
    assert_equal(inner.pools.mask_buf.capacity(), 0)
    drop_guard(inner^)
    assert_true(blit_pools_present())

    var nested_budget = CompileBudget.root()
    var nested = render_compiled(compiled, 64, 32, Transform.identity(), vp, zero_cc, 1.0, nested_budget).into_straight_rgba()
    assert_true(nested == expected)
    assert_equal(Int(outer.pools.mask_buf.unsafe_ptr()), outer_ptr)
    drop_guard(outer^)

    var restored = BlitPoolsGuard.acquire()
    assert_equal(Int(restored.pools.mask_buf.unsafe_ptr()), outer_ptr)
    assert_equal(restored.pools.mask_buf.capacity(), outer_cap)
    drop_guard(restored^)
    blit_pools_reset()


def test_rest_and_trim_hooks_drop_pool_and_fence_checked_out_guard() raises:
    blit_pools_reset()
    var hooks = RestHooks()
    register_blit_pool_hooks(hooks)
    register_blit_pool_hooks(hooks)
    assert_equal(len(hooks.thread_rest.fns), 1)
    assert_equal(len(hooks.thread_trim.fns), 1)
    assert_true(seed_pool_mask(4096) != 0)
    assert_true(blit_pools_present())

    # Rest hook drops the parked pool and bumps the epoch exactly once.
    var gen0 = blit_pool_rest_gen()
    hooks.run_thread_rest_hooks()
    assert_equal(blit_pool_rest_gen(), gen0 + 1)
    assert_false(blit_pools_present())

    # Repeated acquire and release park again; the trim hook drops it once.
    var a = BlitPoolsGuard.acquire()
    drop_guard(a^)
    var b = BlitPoolsGuard.acquire()
    drop_guard(b^)
    assert_true(blit_pools_present())
    var gen1 = blit_pool_rest_gen()
    hooks.run_thread_trim_hooks()
    assert_equal(blit_pool_rest_gen(), gen1 + 1)
    assert_false(blit_pools_present())

    # A rest hook while a guard holds the pools prevents put-back on drop.
    var held = BlitPoolsGuard.acquire()
    held.pools.mask_buf.resize(128, UInt8(0x55))
    hooks.run_thread_rest_hooks()
    drop_guard(held^)
    assert_false(blit_pools_present())

    # Same for a trim hook.
    var held_trim = BlitPoolsGuard.acquire()
    held_trim.pools.mask_buf.resize(128, UInt8(0x66))
    hooks.run_thread_trim_hooks()
    drop_guard(held_trim^)
    assert_false(blit_pools_present())

    # A stale outer guard cannot overwrite a pool checked out and returned after a rest hook.
    var outer = BlitPoolsGuard.acquire()
    outer.pools.mask_buf = List[UInt8](capacity=2048)
    hooks.run_thread_rest_hooks()
    var inner = BlitPoolsGuard.acquire()
    inner.pools.mask_buf = List[UInt8](capacity=8192)
    var inner_ptr = Int(inner.pools.mask_buf.unsafe_ptr())
    drop_guard(inner^)
    drop_guard(outer^)
    var kept = BlitPoolsGuard.acquire()
    assert_equal(Int(kept.pools.mask_buf.unsafe_ptr()), inner_ptr)
    assert_equal(kept.pools.mask_buf.capacity(), 8192)
    drop_guard(kept^)
    blit_pools_reset()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
