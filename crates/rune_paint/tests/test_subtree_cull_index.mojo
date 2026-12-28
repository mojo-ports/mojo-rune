# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/cull/index_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parity and block-summary classification tests for the tile culler.

Not ported: the three `cull_scratch_*` tests. They check the per-thread scratch pool and its
rest and trim hooks, which this port does not have (each cull call allocates its own buffers).
"""
from std.math import inf, nan
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.blend_mode import Blend, BlendMode
from rune_core.color_matrix import ColorMatrix
from rune_paint.instance import (
    Instance, Kind, NO_CLIP, KIND_BACKDROP_BLUR, KIND_EFFECT, KIND_GLYPH, KIND_RECT,

)
from rune_paint.layer import ClipCurve, LayerSpec
from rune_paint.effects_pod import (
    DropShadowEntry, LayerDropShadowDraw, LayerMaskDraw, LayerMotionBlurDraw,
    LayerScrollFadeBlurDraw, ScrollFadeBlurEdge, ScrollFadeExemptRange,
    LAYER_DROP_SHADOW_PARAM, LAYER_MASK_PARAM, LAYER_MOTION_BLUR_PARAM,
    LAYER_SCROLL_FADE_BLUR_PARAM,
)
from rune_paint.backdrop_math import BackdropFilterDraw, EffectBackdropDraw
from rune_paint.pack import pack_u64_f32
from rune_paint.types import V4
from rune_paint.subtree_capture.capture import (
    ElementShaderDraw, LAYER_SHADER_PARAM, SubtreeCapture,
)
from rune_paint.subtree_capture.cull.index import (
    CULL_BLOCK_SIZE, BlockSummary, ScopeMode, block_can_skip, build_block_index,
)
from rune_paint.subtree_capture.cull.mod import shifted_tile, tile_culler

comptime NAN = nan[DType.float32]()
comptime INF = inf[DType.float32]()
comptime NEG_INF = -inf[DType.float32]()
comptime FRAC_PI_4: Float32 = 0.78539816339744830961566084581988
comptime SPEC_HASH: UInt64 = 0x5EED5EED


def _stop_list(t: Float32, alpha: Float32) -> List[SIMD[DType.float32, 2]]:
    var out = List[SIMD[DType.float32, 2]]()
    out.append(SIMD[DType.float32, 2](t, alpha))
    return out^


def _eq4(a: V4, b: V4) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def empty_capture(w: UInt32, h: UInt32) -> SubtreeCapture[UInt8]:
    return SubtreeCapture[UInt8](
        List[Instance](), w, h, True, SIMD[DType.float32, 2](0.25, 0.75), UInt8(3), False,
        List[ElementShaderDraw](), List[LayerMaskDraw](), List[LayerMotionBlurDraw](),
        List[LayerScrollFadeBlurDraw](), List[LayerDropShadowDraw](), List[BackdropFilterDraw](),
        List[EffectBackdropDraw](),
    )


def kind_inst(kind: Float32, rect: V4, tag: Float32) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.fill = V4(tag, 0.25, 0.5, 1.0)
    i.params = V4(0.0, kind, 0.0, 1.0)
    i.clip = NO_CLIP
    return i


def rect_inst(rect: V4, tag: Float32) -> Instance:
    return kind_inst(KIND_RECT, rect, tag)


def plain_layer(bounds: V4, clip: V4) -> Instance:
    return Instance.begin_layer(bounds, clip, LayerSpec.default())


def tagged_layer(bounds: V4, clip: V4, param3: Float32, state_hash: UInt64) -> Instance:
    var i = plain_layer(bounds, clip)
    i.params[3] = param3
    i.uv = pack_u64_f32(state_hash)
    return i


def _is_plain(b: BlockSummary) -> Bool:
    match b:
        case BlockSummary.Plain(_):
            return True
        case _:
            return False


def _is_empty(b: BlockSummary) -> Bool:
    match b:
        case BlockSummary.Empty():
            return True
        case _:
            return False


def _is_scope(b: BlockSummary) -> Bool:
    match b:
        case BlockSummary.HasScopeOrKeepAll():
            return True
        case _:
            return False


def _blocks_kinds(blocks: List[BlockSummary]) -> String:
    var s = String("")
    for k in range(len(blocks)):
        if _is_plain(blocks[k]):
            s += "P"
        elif _is_empty(blocks[k]):
            s += "E"
        else:
            s += "S"
    return s


def assert_capture_eq(a: SubtreeCapture[UInt8], b: SubtreeCapture[UInt8], label: String) raises:
    assert_equal(a.size_w, b.size_w, label + ": size_w")
    assert_equal(a.size_h, b.size_h, label + ": size_h")
    assert_equal(a.srgb_blend, b.srgb_blend, label + ": srgb_blend")
    assert_true(_eq4(V4(a.fade_stops[0], a.fade_stops[1], 0.0, 0.0), V4(b.fade_stops[0], b.fade_stops[1], 0.0, 0.0)), label + ": fade_stops")
    assert_equal(Int(a.font_smoothing), Int(b.font_smoothing), label + ": font_smoothing")
    assert_equal(a.has_surfaces, b.has_surfaces, label + ": has_surfaces")
    assert_equal(len(a.instances), len(b.instances), label + ": instances.len")
    for k in range(len(a.instances)):
        assert_true(a.instances[k].words() == b.instances[k].words(), label + ": instance " + String(k))
    assert_equal(len(a.element_shaders), len(b.element_shaders), label + ": element_shaders.len")
    for k in range(len(a.element_shaders)):
        var sa = a.element_shaders[k].copy()
        var sb = b.element_shaders[k].copy()
        assert_equal(sa.layer_instance, sb.layer_instance, label + ": shader layer_instance")
        assert_equal(sa.spec_hash, sb.spec_hash, label + ": shader spec")
        assert_true(_eq4(V4(sa.element_rect), V4(sb.element_rect)), label + ": shader element_rect")
        assert_equal(sa.state_hash, sb.state_hash, label + ": shader state_hash")
    assert_equal(len(a.layer_masks), len(b.layer_masks), label + ": layer_masks.len")
    for k in range(len(a.layer_masks)):
        assert_equal(a.layer_masks[k].layer_instance, b.layer_masks[k].layer_instance, label + ": mask layer")
        assert_equal(a.layer_masks[k].state_hash, b.layer_masks[k].state_hash, label + ": mask hash")
    assert_equal(len(a.layer_motion_blurs), len(b.layer_motion_blurs), label + ": motion.len")
    for k in range(len(a.layer_motion_blurs)):
        assert_equal(a.layer_motion_blurs[k].layer_instance, b.layer_motion_blurs[k].layer_instance, label + ": motion layer")
        assert_equal(a.layer_motion_blurs[k].state_hash, b.layer_motion_blurs[k].state_hash, label + ": motion hash")
    assert_equal(len(a.layer_scroll_fade_blurs), len(b.layer_scroll_fade_blurs), label + ": scroll.len")
    for k in range(len(a.layer_scroll_fade_blurs)):
        assert_equal(a.layer_scroll_fade_blurs[k].layer_instance, b.layer_scroll_fade_blurs[k].layer_instance, label + ": scroll layer")
        assert_equal(a.layer_scroll_fade_blurs[k].state_hash, b.layer_scroll_fade_blurs[k].state_hash, label + ": scroll hash")
        assert_equal(len(a.layer_scroll_fade_blurs[k].exempt_ranges), len(b.layer_scroll_fade_blurs[k].exempt_ranges), label + ": scroll ranges")
    assert_equal(len(a.layer_drop_shadows), len(b.layer_drop_shadows), label + ": drop_shadows.len")
    for k in range(len(a.layer_drop_shadows)):
        assert_equal(a.layer_drop_shadows[k].layer_instance, b.layer_drop_shadows[k].layer_instance, label + ": shadow layer")
        assert_equal(a.layer_drop_shadows[k].state_hash, b.layer_drop_shadows[k].state_hash, label + ": shadow hash")
    assert_equal(len(a.backdrop_filters), len(b.backdrop_filters), label + ": backdrop.len")
    for k in range(len(a.backdrop_filters)):
        assert_equal(a.backdrop_filters[k].instance, b.backdrop_filters[k].instance, label + ": backdrop instance")
    assert_equal(len(a.effect_backdrops), len(b.effect_backdrops), label + ": effect.len")
    for k in range(len(a.effect_backdrops)):
        assert_equal(a.effect_backdrops[k].at, b.effect_backdrops[k].at, label + ": effect at")
        assert_equal(a.effect_backdrops[k].has_rect, b.effect_backdrops[k].has_rect, label + ": effect has_rect")
        assert_true(_eq4(a.effect_backdrops[k].rect_px, b.effect_backdrops[k].rect_px), label + ": effect rect")


def test_block_summary_classification_and_can_skip_predicates() raises:
    var cap = empty_capture(2000, 2000)
    assert_equal(len(tile_culler(cap.copy()).blocks), 0)

    # Plain block with unrotated glyphs (`0.0` and `-0.0`) and open infinite clip edges.
    var neg_zero_glyph = kind_inst(KIND_GLYPH, V4(20.0, 20.0, 8.0, 12.0), 2.0)
    neg_zero_glyph.params[0] = -0.0
    var inf_clip = rect_inst(V4(40.0, 40.0, 10.0, 10.0), 3.0)
    inf_clip.clip = V4(NEG_INF, NEG_INF, INF, INF)
    cap.instances.append(rect_inst(V4(0.0, 0.0, 10.0, 10.0), 1.0))
    cap.instances.append(kind_inst(KIND_GLYPH, V4(10.0, 10.0, 8.0, 12.0), 1.5))
    cap.instances.append(neg_zero_glyph)
    cap.instances.append(inf_clip)
    var blocks1 = build_block_index(cap)
    assert_equal(len(blocks1), 1)
    assert_true(_is_plain(blocks1[0]))

    # 64 plain instances all clipped completely away -> `BlockSummary.Empty`.
    cap.instances = List[Instance]()
    for i in range(CULL_BLOCK_SIZE):
        var inst = rect_inst(V4(0.0, 0.0, 10.0, 10.0), Float32(i))
        inst.clip = V4(500.0, 500.0, 510.0, 510.0)
        cap.instances.append(inst)
    var blocks2 = build_block_index(cap)
    assert_equal(len(blocks2), 1)
    assert_true(_is_empty(blocks2[0]))

    # Every fail-closed trigger forces `HasScopeOrKeepAll` even inside a 64-instance plain block.
    var rot_glyph = kind_inst(KIND_GLYPH, V4(10.0, 10.0, 8.0, 8.0), 1.0)
    rot_glyph.params[0] = FRAC_PI_4
    var nan_glyph = kind_inst(KIND_GLYPH, V4(10.0, 10.0, 8.0, 8.0), 1.0)
    nan_glyph.params[0] = NAN
    var nan_clip = rect_inst(V4(10.0, 10.0, 8.0, 8.0), 1.0)
    nan_clip.clip = V4(NAN, 0.0, 100.0, 100.0)
    var triggers = List[Instance]()
    triggers.append(rect_inst(V4(10.0, 10.0, 8.0, 8.0), 1.0).with_spatial_id(1))
    triggers.append(kind_inst(KIND_EFFECT, V4(10.0, 10.0, 8.0, 8.0), 1.0))
    triggers.append(kind_inst(KIND_BACKDROP_BLUR, V4(10.0, 10.0, 8.0, 8.0), 1.0))
    triggers.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP))
    triggers.append(Instance.end_layer())
    triggers.append(kind_inst(99.0, V4(10.0, 10.0, 8.0, 8.0), 1.0))
    triggers.append(rot_glyph)
    triggers.append(nan_glyph)
    triggers.append(rect_inst(V4(NAN, 0.0, 10.0, 10.0), 1.0))
    triggers.append(rect_inst(V4(INF, 0.0, 10.0, 10.0), 1.0))
    triggers.append(rect_inst(V4(0.0, 0.0, -1.0, 10.0), 1.0))
    triggers.append(rect_inst(V4(0.0, 0.0, 10.0, -1.0), 1.0))
    triggers.append(nan_clip)
    for ti in range(len(triggers)):
        cap.instances = List[Instance]()
        for _ in range(CULL_BLOCK_SIZE):
            cap.instances.append(rect_inst(V4(0.0, 0.0, 10.0, 10.0), 0.0))
        cap.instances[CULL_BLOCK_SIZE - 1] = triggers[ti]
        var bl = build_block_index(cap)
        assert_equal(len(bl), 1)
        assert_true(_is_scope(bl[0]), "trigger " + String(ti) + " must fail closed")

    # `can_skip` boundary, partial-`NaN`, `KeepAll`, and `skip_depth` semantics.
    var plain = BlockSummary.Plain(V4(10.0, 10.0, 50.0, 50.0))
    assert_true(block_can_skip(plain, 0, ScopeMode.Cull(V4(50.0, 0.0, 100.0, 100.0))))
    assert_true(block_can_skip(plain, 0, ScopeMode.Cull(V4(0.0, 50.0, 100.0, 100.0))))
    assert_false(block_can_skip(plain, 0, ScopeMode.Cull(V4(49.5, 49.5, 100.0, 100.0))))
    assert_false(block_can_skip(plain, 0, ScopeMode.Cull(V4(NAN, 0.0, 100.0, 100.0))))
    assert_false(block_can_skip(plain, 0, ScopeMode.Cull(V4(NAN, 60.0, 100.0, 100.0))))
    assert_false(block_can_skip(plain, 0, ScopeMode.Cull(V4(60.0, NAN, 100.0, 100.0))))
    assert_false(block_can_skip(plain, 0, ScopeMode.Cull(V4(INF, 60.0, 100.0, 100.0))))
    assert_false(block_can_skip(plain, 0, ScopeMode.KeepAll()))
    assert_false(block_can_skip(plain, 1, ScopeMode.KeepAll()))
    assert_false(block_can_skip(plain, 1, ScopeMode.Cull(V4(50.0, 0.0, 100.0, 100.0))))
    assert_true(block_can_skip(BlockSummary.Empty(), 0, ScopeMode.Cull(V4(0.0, 0.0, 100.0, 100.0))))
    assert_false(block_can_skip(BlockSummary.Empty(), 0, ScopeMode.KeepAll()))
    assert_true(block_can_skip(BlockSummary.Empty(), 1, ScopeMode.KeepAll()))
    assert_false(block_can_skip(BlockSummary.HasScopeOrKeepAll(), 0, ScopeMode.Cull(V4(500.0, 500.0, 510.0, 510.0))))
    assert_false(block_can_skip(BlockSummary.HasScopeOrKeepAll(), 1, ScopeMode.Cull(V4(500.0, 500.0, 510.0, 510.0))))


def test_tile_culler_matches_shifted_tile_across_lengths_and_boundaries() raises:
    var lens = List[Int]()
    for v in [0, 1, 63, 64, 65, 128, 129, 255, 500]:
        lens.append(v)
    for li in range(len(lens)):
        var n = lens[li]
        var cap = empty_capture(1024, 1024)
        for i in range(n):
            var bx = Float32(i // CULL_BLOCK_SIZE) * 120.0 + Float32(i % 4) * 5.0
            var by = Float32(i // CULL_BLOCK_SIZE) * 120.0 + Float32((i // 4) % 4) * 5.0
            cap.instances.append(rect_inst(V4(bx, by, 20.0, 20.0), Float32(i)))
        var culler = tile_culler(cap.copy())
        assert_equal(len(culler.blocks), (n + CULL_BLOCK_SIZE - 1) // CULL_BLOCK_SIZE)
        var tu = List[SIMD[DType.uint32, 4]]()
        tu.append(SIMD[DType.uint32, 4](0, 0, 1024, 1024))
        tu.append(SIMD[DType.uint32, 4](0, 0, 2048, 2048))
        tu.append(SIMD[DType.uint32, 4](0, 0, 0, 64))
        tu.append(SIMD[DType.uint32, 4](0, 0, 64, 0))
        tu.append(SIMD[DType.uint32, 4](0, 0, 64, 64))
        tu.append(SIMD[DType.uint32, 4](118, 118, 40, 40))
        tu.append(SIMD[DType.uint32, 4](156, 156, 40, 40))
        tu.append(SIMD[DType.uint32, 4](240, 240, 120, 120))
        tu.append(SIMD[DType.uint32, 4](900, 0, 100, 100))
        tu.append(SIMD[DType.uint32, 4](1 << 24, 0, 64, 64))
        tu.append(SIMD[DType.uint32, 4](0xFFFFFFFF, 0, 16, 16))
        for t in range(len(tu)):
            var q = tu[t]
            var expected = shifted_tile(cap, q[0], q[1], q[2], q[3])
            var actual = culler.shifted_tile(q[0], q[1], q[2], q[3])
            assert_capture_eq(actual, expected, "len=" + String(n) + " tile=" + String(t))

    # Fine boundary scan around a single plain block at `[100..120, 100..120]`.
    var cap2 = empty_capture(300, 300)
    for _ in range(CULL_BLOCK_SIZE):
        cap2.instances.append(rect_inst(V4(100.0, 100.0, 20.0, 20.0), 7.0))
    var culler2 = tile_culler(cap2.copy())
    for edge in range(96, 125):
        var e = UInt32(edge)
        assert_capture_eq(culler2.shifted_tile(e, 96, 30, 30), shifted_tile(cap2, e, 96, 30, 30), "left edge=" + String(edge))
        assert_capture_eq(culler2.shifted_tile(0, 96, e, 30), shifted_tile(cap2, 0, 96, e, 30), "right edge=" + String(edge))


def test_tile_culler_matches_shifted_tile_with_scopes_sidecars_and_fail_closed() raises:
    var cap = empty_capture(1200, 1200)
    cap.has_surfaces = True
    var insts = List[Instance]()

    # 0: KeepAll blurred layer spanning an aligned 64-instance plain block plus 64 empty-clipped rects.
    var blur = LayerSpec(1.0, Blend.SourceOver, 6.0, 0.0, ClipCurve.Circular)
    insts.append(Instance.begin_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP, blur))
    for i in range(CULL_BLOCK_SIZE * 2):
        insts.append(rect_inst(V4(900.0, 900.0, 10.0, 10.0), Float32(i)))
    for i in range(CULL_BLOCK_SIZE):
        var clipped = rect_inst(V4(0.0, 0.0, 10.0, 10.0), 300.0 + Float32(i))
        clipped.clip = V4(800.0, 800.0, 810.0, 810.0)
        insts.append(clipped)
    insts.append(Instance.end_layer())

    # Disjoint clipped plain layer (`skip_depth > 0`) spanning an entire 64-instance plain block.
    insts.append(plain_layer(V4(950.0, 950.0, 40.0, 40.0), V4(950.0, 950.0, 990.0, 990.0)))
    for i in range(CULL_BLOCK_SIZE + 8):
        insts.append(rect_inst(V4(10.0, 10.0, 10.0, 10.0), 500.0 + Float32(i)))
    insts.append(Instance.end_layer())

    # Mask, shader, motion blur, scroll-fade blur, drop shadow, backdrop filter, effect.
    var mask_a_idx = len(insts)
    var mask_a = LayerMaskDraw.new(UInt32(mask_a_idx), V4(10.0, 10.0, 80.0, 80.0), 0.0, _stop_list(0.0, 1.0))
    insts.append(tagged_layer(V4(10.0, 10.0, 80.0, 80.0), NO_CLIP, LAYER_MASK_PARAM, mask_a.state_hash))
    insts.append(rect_inst(V4(20.0, 20.0, 12.0, 12.0), 601.0))
    insts.append(plain_layer(V4(10.0, 10.0, 20.0, 20.0), NO_CLIP).with_blend_mode(BlendMode.Multiply))
    insts.append(Instance.end_layer())
    insts.append(Instance.end_layer())

    var mask_b_idx = len(insts)
    var mask_b = LayerMaskDraw.new(UInt32(mask_b_idx), V4(600.0, 600.0, 80.0, 80.0), 0.0, _stop_list(0.0, 1.0))
    insts.append(tagged_layer(V4(600.0, 600.0, 80.0, 80.0), NO_CLIP, LAYER_MASK_PARAM, mask_b.state_hash))
    insts.append(rect_inst(V4(610.0, 610.0, 12.0, 12.0), 602.0))
    insts.append(Instance.end_layer())

    var shader_idx = len(insts)
    var sparams = List[V4]()
    for _ in range(16):
        sparams.append(V4(0.0))
    var shader = ElementShaderDraw.new(
        UInt32(shader_idx), SPEC_HASH, SIMD[DType.float32, 2](30.0, 30.0), V4(5.0, 5.0, 30.0, 30.0),
        1.0, 0.5, sparams^, 0,
    )
    insts.append(tagged_layer(V4(5.0, 5.0, 30.0, 30.0), NO_CLIP, LAYER_SHADER_PARAM, shader.state_hash))
    insts.append(rect_inst(V4(700.0, 700.0, 10.0, 10.0), 603.0))
    insts.append(Instance.end_layer())

    var mb_idx = len(insts)
    var mb = LayerMotionBlurDraw.new(
        UInt32(mb_idx), V4(0.0, 0.0, 50.0, 50.0), SIMD[DType.float32, 2](25.0, 25.0),
        SIMD[DType.float32, 2](20.0, 0.0), V4(0.0), 32.0, False,
    ).value().copy()
    insts.append(tagged_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP, LAYER_MOTION_BLUR_PARAM, mb.state_hash))
    insts.append(rect_inst(V4(105.0, 10.0, 10.0, 10.0), 604.0))
    insts.append(Instance.end_layer())

    var sfb_idx = len(insts)
    var sedges = List[ScrollFadeBlurEdge]()
    sedges.append(ScrollFadeBlurEdge(8.0, 2.0))
    sedges.append(ScrollFadeBlurEdge(0.0, 0.0))
    sedges.append(ScrollFadeBlurEdge(0.0, 0.0))
    sedges.append(ScrollFadeBlurEdge(0.0, 0.0))
    var sfb = LayerScrollFadeBlurDraw.new(UInt32(sfb_idx), V4(0.0, 0.0, 200.0, 200.0), sedges).value().copy()
    var sranges = List[ScrollFadeExemptRange]()
    sranges.append(ScrollFadeExemptRange(UInt32(sfb_idx + 1), UInt32(sfb_idx + 3), 1))
    sfb.exempt_ranges = sranges^
    sfb.refresh_hash()
    insts.append(tagged_layer(V4(0.0, 0.0, 200.0, 200.0), NO_CLIP, LAYER_SCROLL_FADE_BLUR_PARAM, sfb.state_hash))
    insts.append(rect_inst(V4(950.0, 10.0, 10.0, 10.0), 605.0))
    insts.append(rect_inst(V4(25.0, 25.0, 10.0, 10.0), 606.0))
    insts.append(Instance.end_layer())

    var ds_idx = len(insts)
    var dentries = List[DropShadowEntry]()
    dentries.append(DropShadowEntry(SIMD[DType.float32, 2](2.0, 0.0), 0.0, V4(0.0, 0.0, 0.0, 1.0)))
    var ds = LayerDropShadowDraw.new(UInt32(ds_idx), V4(0.0, 0.0, 20.0, 20.0), dentries).value().copy()
    ds.reach_px[0] = NAN
    insts.append(tagged_layer(V4(0.0, 0.0, 20.0, 20.0), NO_CLIP, LAYER_DROP_SHADOW_PARAM, ds.state_hash))
    insts.append(rect_inst(V4(880.0, 880.0, 10.0, 10.0), 607.0))
    insts.append(Instance.end_layer())

    var bf_idx = len(insts)
    insts.append(kind_inst(KIND_BACKDROP_BLUR, V4(12.0, 12.0, 20.0, 20.0), 608.0))
    var eb_idx = len(insts)
    insts.append(kind_inst(KIND_EFFECT, V4(12.0, 12.0, 20.0, 20.0), 609.0))
    # Turned layer, rotated glyph, spatial-tagged rect, and NaN-clip rect.
    insts.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).turned(FRAC_PI_4, SIMD[DType.float32, 2](50.0, 50.0)))
    insts.append(rect_inst(V4(770.0, 770.0, 10.0, 10.0), 610.0))
    insts.append(Instance.end_layer())
    var rot_glyph = kind_inst(KIND_GLYPH, V4(760.0, 760.0, 10.0, 10.0), 611.0)
    rot_glyph.params[0] = FRAC_PI_4
    insts.append(rot_glyph)
    insts.append(rect_inst(V4(750.0, 750.0, 10.0, 10.0), 612.0).with_spatial_id(4))
    var nan_clip = rect_inst(V4(740.0, 740.0, 10.0, 10.0), 613.0)
    nan_clip.clip[2] = NAN
    insts.append(nan_clip)

    cap.instances = insts^
    cap.element_shaders.append(shader.copy())
    cap.layer_motion_blurs.append(mb.copy())
    cap.layer_scroll_fade_blurs.append(sfb.copy())
    cap.layer_drop_shadows.append(ds.copy())
    cap.backdrop_filters.append(BackdropFilterDraw(UInt32(bf_idx), ColorMatrix.grayscale(1.0)))
    cap.effect_backdrops.append(EffectBackdropDraw.new(UInt32(eb_idx), True, V4(12.0, 12.0, 32.0, 32.0), True))

    var tiles = List[SIMD[DType.uint32, 4]]()
    tiles.append(SIMD[DType.uint32, 4](0, 0, 100, 100))
    tiles.append(SIMD[DType.uint32, 4](15, 25, 100, 100))
    tiles.append(SIMD[DType.uint32, 4](580, 580, 120, 120))
    tiles.append(SIMD[DType.uint32, 4](940, 940, 80, 80))
    for pass_idx in range(2):
        var unsorted = pass_idx == 1
        cap.layer_masks = List[LayerMaskDraw]()
        if unsorted:
            cap.layer_masks.append(mask_b.copy())
            cap.layer_masks.append(mask_a.copy())
        else:
            cap.layer_masks.append(mask_a.copy())
            cap.layer_masks.append(mask_b.copy())
        var culler = tile_culler(cap.copy())
        for t in range(len(tiles)):
            var q = tiles[t]
            assert_capture_eq(
                culler.shifted_tile(q[0], q[1], q[2], q[3]),
                shifted_tile(cap, q[0], q[1], q[2], q[3]),
                "unsorted=" + String(unsorted) + " tile=" + String(t),
            )

    # Unclosed disjoint scope spanning a plain block falls back identically.
    var unclosed = empty_capture(600, 600)
    unclosed.instances.append(plain_layer(V4(400.0, 400.0, 20.0, 20.0), V4(400.0, 400.0, 420.0, 420.0)))
    for i in range(CULL_BLOCK_SIZE * 2):
        unclosed.instances.append(rect_inst(V4(10.0, 10.0, 10.0, 10.0), Float32(i)))
    var uc = tile_culler(unclosed.copy())
    assert_capture_eq(uc.shifted_tile(10, 20, 100, 100), shifted_tile(unclosed, 10, 20, 100, 100), "unclosed")

    # Aligned 64-instance `Plain` and `Empty` blocks inside a `KeepAll` layer stay preserved.
    var keep_all = empty_capture(1200, 1200)
    keep_all.instances.append(Instance.begin_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP, blur))
    for i in range(1, CULL_BLOCK_SIZE * 2):
        keep_all.instances.append(rect_inst(V4(900.0, 900.0, 10.0, 10.0), Float32(i)))
    for i in range(CULL_BLOCK_SIZE):
        var clipped = rect_inst(V4(0.0, 0.0, 10.0, 10.0), 300.0 + Float32(i))
        clipped.clip = V4(800.0, 800.0, 810.0, 810.0)
        keep_all.instances.append(clipped)
    keep_all.instances.append(Instance.end_layer())
    var kc = tile_culler(keep_all.copy())
    assert_equal(len(kc.blocks), 4)
    assert_true(_is_scope(kc.blocks[0]))
    assert_true(_is_plain(kc.blocks[1]))
    assert_true(_is_empty(kc.blocks[2]))
    assert_true(_is_scope(kc.blocks[3]))
    var kept = kc.shifted_tile(0, 0, 100, 100)
    assert_equal(len(kept.instances), CULL_BLOCK_SIZE * 3 + 1)
    assert_capture_eq(kept, shifted_tile(keep_all, 0, 0, 100, 100), "aligned keep_all")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
