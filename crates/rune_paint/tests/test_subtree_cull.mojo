# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/cull_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for tile-frustum instance and layer-scope culling (`shifted_tile`).

Deviation: the sidecar test builds `ElementShaderDraw` from a fixed `spec_hash` (ShaderSpec is not
ported), so it checks the packed `uv` against the stored hash rather than a shader's BLAKE3 hash.
"""
from std.math import inf, nan
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.blend_mode import Blend, BlendMode
from rune_core.color_matrix import ColorMatrix
from rune_paint.instance import (
    Instance, Kind, NO_CLIP, KIND_RECT, KIND_SHADOW, KIND_GLYPH, KIND_INSET, KIND_GRADIENT,
    KIND_SEGMENT, KIND_TRIANGLE, KIND_IMAGE, KIND_DASHED, KIND_RADIAL, KIND_EFFECT,
    KIND_BACKDROP_BLUR, Affine2x3,
)
from rune_paint.layer import LayerFilter, LayerSpec, ClipCurve
from rune_paint.effects_pod import (
    DropShadowEntry, LayerDropShadowDraw, LayerMaskDraw, LayerMotionBlurDraw,
    LayerScrollFadeBlurDraw, ScrollFadeBlurEdge, ScrollFadeExemptRange,
    LAYER_DROP_SHADOW_PARAM, LAYER_MASK_PARAM, LAYER_MOTION_BLUR_PARAM, LAYER_SCROLL_FADE_BLUR_PARAM,
)
from rune_paint.backdrop_math import BackdropFilterDraw, EffectBackdropDraw
from rune_paint.homography import m9f
from rune_paint.pack import pack_u64_f32
from rune_paint.place import translate
from rune_paint.types import V4
from rune_paint.subtree_capture.capture import (
    ElementShaderDraw, LAYER_SHADER_PARAM, SubtreeCapture,
)
from rune_paint.subtree_capture.cull.mod import shifted_tile

comptime NAN = nan[DType.float32]()
comptime INF = inf[DType.float32]()
comptime FRAC_PI_4: Float32 = 0.78539816339744830961566084581988
comptime SPEC_HASH: UInt64 = 0x5EED5EED


def _take_ds(var o: Optional[LayerDropShadowDraw]) raises -> LayerDropShadowDraw:
    return o.value().copy()


def _take_mb(var o: Optional[LayerMotionBlurDraw]) raises -> LayerMotionBlurDraw:
    return o.value().copy()


def _take_sfb(var o: Optional[LayerScrollFadeBlurDraw]) raises -> LayerScrollFadeBlurDraw:
    return o.value().copy()


def _eq4(a: V4, b: V4) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def _stop_list(t: Float32, alpha: Float32) -> List[SIMD[DType.float32, 2]]:
    var out = List[SIMD[DType.float32, 2]]()
    out.append(SIMD[DType.float32, 2](t, alpha))
    return out^


def empty_capture(w: UInt32, h: UInt32) -> SubtreeCapture[UInt8]:
    return SubtreeCapture[UInt8](
        List[Instance](), w, h, True, SIMD[DType.float32, 2](0.25, 0.75), UInt8(7), False,
        List[ElementShaderDraw](), List[LayerMaskDraw](), List[LayerMotionBlurDraw](),
        List[LayerScrollFadeBlurDraw](), List[LayerDropShadowDraw](), List[BackdropFilterDraw](),
        List[EffectBackdropDraw](),
    )


def rect_inst(rect: V4, tag: Float32) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.fill = V4(tag, 0.5, 0.25, 1.0)
    i.params = V4(0.0, KIND_RECT, 0.0, 1.0)
    i.clip = NO_CLIP
    return i


def kind_inst(kind: Float32, rect: V4, tag: Float32) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.fill = V4(tag, 0.0, 0.0, 1.0)
    i.params = V4(0.0, kind, 0.0, 1.0)
    i.clip = NO_CLIP
    return i


def shadow_inst(rect: V4, sigma: Float32, tag: Float32) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.fill = V4(tag, 0.0, 0.0, 1.0)
    i.params = V4(0.0, KIND_SHADOW, sigma, 1.0)
    i.clip = NO_CLIP
    return i


def plain_layer(bounds: V4, clip: V4) -> Instance:
    return Instance.begin_layer(bounds, clip, LayerSpec.default())


def tagged_layer(bounds: V4, clip: V4, param3: Float32, state_hash: UInt64) -> Instance:
    var i = plain_layer(bounds, clip)
    i.params[3] = param3
    i.uv = pack_u64_f32(state_hash)
    return i


def is_scope(inst: Instance) -> Bool:
    var k = inst.kind()
    return Bool(k) and (k.value() == Kind.Layer or k.value() == Kind.LayerEnd)


def tags_of(instances: List[Instance]) -> List[Float32]:
    var out = List[Float32]()
    for k in range(len(instances)):
        if not is_scope(instances[k]):
            out.append(instances[k].fill[0])
    return out^


def assert_tags(got: List[Float32], want: List[Float32]) raises:
    assert_equal(len(got), len(want))
    for k in range(len(want)):
        assert_true(got[k] == want[k], "tag mismatch at " + String(k))


def assert_layers_balanced(instances: List[Instance]) raises:
    var depth = 0
    for k in range(len(instances)):
        var kk = instances[k].kind()
        if kk and kk.value() == Kind.Layer:
            depth += 1
        elif kk and kk.value() == Kind.LayerEnd:
            assert_true(depth > 0, "unmatched Kind::LayerEnd")
            depth -= 1
    assert_equal(depth, 0)


def shifted_ref(capture: SubtreeCapture[UInt8], x: UInt32, y: UInt32) -> List[Instance]:
    var out = capture.instances.copy()
    if x != 0 or y != 0:
        for k in range(len(out)):
            translate(out[k], -Float32(x), -Float32(y))
    return out^


def same_bits(a: Instance, b: Instance) -> Bool:
    return a.words() == b.words()


def test_basic_tile_culling_origin_tile_disjoint_and_zero_size() raises:
    var cap = empty_capture(400, 400)
    cap.has_surfaces = True
    cap.instances.append(rect_inst(V4(0.0, 0.0, 40.0, 40.0), 1.0))
    cap.instances.append(rect_inst(V4(80.0, 120.0, 30.0, 20.0), 2.0))
    cap.instances.append(rect_inst(V4(120.0, 120.0, 30.0, 20.0), 3.0))
    cap.instances.append(rect_inst(V4(190.0, 120.0, 30.0, 20.0), 4.0))
    cap.instances.append(rect_inst(V4(250.0, 250.0, 20.0, 20.0), 5.0))
    cap.instances.append(kind_inst(KIND_GLYPH, V4(130.0, 150.0, 8.0, 12.0), 6.0))
    cap.instances.append(kind_inst(KIND_GLYPH, V4(350.0, 350.0, 8.0, 12.0), 7.0))

    var mid = shifted_tile(cap, 100, 100, 100, 100)
    assert_equal(mid.size_w, 100)
    assert_equal(mid.size_h, 100)
    assert_true(mid.srgb_blend)
    assert_true(mid.fade_stops[0] == 0.25 and mid.fade_stops[1] == 0.75)
    assert_equal(Int(mid.font_smoothing), 7)
    assert_true(mid.has_surfaces)
    var want = List[Float32]()
    want.append(2.0)
    want.append(3.0)
    want.append(4.0)
    want.append(6.0)
    assert_tags(tags_of(mid.instances), want)
    var expected = shifted_ref(cap, 100, 100)
    assert_true(same_bits(mid.instances[0], expected[1]))
    assert_true(same_bits(mid.instances[1], expected[2]))
    assert_true(same_bits(mid.instances[2], expected[3]))
    assert_true(same_bits(mid.instances[3], expected[5]))

    # Origin tile `(0, 0)` of a multi-tile capture still culls off-tile instances without shifting.
    var origin = shifted_tile(cap, 0, 0, 100, 100)
    var w1 = List[Float32]()
    w1.append(1.0)
    assert_tags(tags_of(origin.instances), w1)
    assert_true(same_bits(origin.instances[0], cap.instances[0]))

    # Completely disjoint tile keeps zero instances.
    var disjoint = shifted_tile(cap, 300, 0, 80, 80)
    assert_equal(len(disjoint.instances), 0)

    # Zero-width / zero-height tile returns empty while preserving metadata.
    var zero_w = shifted_tile(cap, 100, 100, 0, 100)
    assert_equal(len(zero_w.instances), 0)
    assert_equal(zero_w.size_w, 0)
    assert_equal(zero_w.size_h, 100)
    assert_equal(Int(zero_w.font_smoothing), 7)
    var zero_h = shifted_tile(cap, 100, 100, 100, 0)
    assert_equal(len(zero_h.instances), 0)
    assert_equal(zero_h.size_w, 100)
    assert_equal(zero_h.size_h, 0)


def test_full_cover_fast_path_preserves_stream_verbatim() raises:
    var cap = empty_capture(200, 200)
    cap.instances.append(rect_inst(V4(10.0, 10.0, 20.0, 20.0), 1.0))
    cap.instances.append(rect_inst(V4(500.0, 500.0, 20.0, 20.0), 2.0))
    var exact = shifted_tile(cap, 0, 0, 200, 200)
    var w = List[Float32]()
    w.append(1.0)
    w.append(2.0)
    assert_tags(tags_of(exact.instances), w)
    var larger = shifted_tile(cap, 0, 0, 300, 250)
    assert_equal(larger.size_w, 300)
    assert_equal(larger.size_h, 250)
    assert_tags(tags_of(larger.instances), w)


def test_outsets_bands_clips_and_open_edge_semantics() raises:
    var cap = empty_capture(1000, 1000)
    var soft_hit = rect_inst(V4(108.0, 10.0, 20.0, 20.0), 1.0)
    soft_hit.params[2] = 5.0
    var soft_miss = rect_inst(V4(120.0, 10.0, 20.0, 20.0), 2.0)
    soft_miss.params[2] = 5.0

    var shadow_hit = shadow_inst(V4(150.0, 10.0, 20.0, 20.0), 20.0, 3.0)
    var shadow_miss = shadow_inst(V4(170.0, 10.0, 20.0, 20.0), 20.0, 4.0)

    var band_miss = shadow_inst(V4(150.0, 10.0, 20.0, 20.0), 20.0, 5.0)
    band_miss.uv = V4(-5.0, -5.0, -25.0, 25.0)
    var band_hit = shadow_inst(V4(150.0, 10.0, 20.0, 20.0), 20.0, 6.0)
    band_hit.uv = V4(-60.0, -5.0, -25.0, 25.0)

    var clipped_out = rect_inst(V4(10.0, 10.0, 40.0, 40.0), 7.0)
    clipped_out.clip = V4(200.0, 200.0, 300.0, 300.0)

    cap.instances.append(soft_hit)
    cap.instances.append(soft_miss)
    cap.instances.append(shadow_hit)
    cap.instances.append(shadow_miss)
    cap.instances.append(band_miss)
    cap.instances.append(band_hit)
    cap.instances.append(clipped_out)
    var kinds = List[Float32]()
    kinds.append(KIND_INSET)
    kinds.append(KIND_GRADIENT)
    kinds.append(KIND_SEGMENT)
    kinds.append(KIND_TRIANGLE)
    kinds.append(KIND_IMAGE)
    kinds.append(KIND_DASHED)
    kinds.append(KIND_RADIAL)
    for idx in range(len(kinds)):
        var base = 10.0 + Float32(idx) * 2.0
        cap.instances.append(kind_inst(kinds[idx], V4(101.0, 10.0, 10.0, 10.0), base))
        cap.instances.append(kind_inst(kinds[idx], V4(105.0, 10.0, 10.0, 10.0), base + 1.0))

    var out = shifted_tile(cap, 0, 0, 100, 100)
    var want = List[Float32]()
    for v in [1.0, 3.0, 6.0, 10.0, 12.0, 14.0, 16.0, 18.0, 20.0, 22.0]:
        want.append(Float32(v))
    assert_tags(tags_of(out.instances), want)

    # `NO_CLIP` edges (`±1e6`) stay open past `1e6` so large exact-`f32` tiles keep overlapping rects.
    var big = empty_capture(2000000, 200)
    big.instances.append(rect_inst(V4(1200010.0, 10.0, 20.0, 20.0), 1.0))
    big.instances.append(rect_inst(V4(10.0, 10.0, 20.0, 20.0), 2.0))
    var slice = shifted_tile(big, 1200000, 0, 100, 100)
    var w1 = List[Float32]()
    w1.append(1.0)
    assert_tags(tags_of(slice.instances), w1)
    assert_true(slice.instances[0].rect[0] == 10.0)


def test_layer_scope_culling_nesting_empty_elision_and_blend_modes() raises:
    var cap = empty_capture(600, 600)
    cap.instances.append(plain_layer(V4(0.0, 0.0, 50.0, 50.0), V4(400.0, 400.0, 500.0, 500.0)))
    cap.instances.append(plain_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP))
    cap.instances.append(rect_inst(V4(10.0, 10.0, 20.0, 20.0), 1.0))
    cap.instances.append(kind_inst(KIND_BACKDROP_BLUR, V4(10.0, 10.0, 20.0, 20.0), 2.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP))
    cap.instances.append(plain_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP))
    cap.instances.append(rect_inst(V4(300.0, 300.0, 20.0, 20.0), 3.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(400.0, 400.0, 10.0, 10.0), NO_CLIP))
    cap.instances.append(rect_inst(V4(500.0, 500.0, 10.0, 10.0), 4.0))
    cap.instances.append(rect_inst(V4(20.0, 20.0, 10.0, 10.0), 5.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).with_blend_mode(BlendMode.Darken))
    cap.instances.append(rect_inst(V4(350.0, 10.0, 10.0, 10.0), 6.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).with_blend_mode(BlendMode.SrcIn))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).with_blend_mode(BlendMode.DstIn))
    cap.instances.append(Instance.end_layer())

    var out = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    w.append(5.0)
    w.append(6.0)
    assert_tags(tags_of(out.instances), w)
    assert_equal(len(out.instances), 10)

    # Stray end and unclosed layer are preserved conservatively.
    var malformed = empty_capture(200, 200)
    malformed.instances.append(Instance.end_layer())
    malformed.instances.append(plain_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP))
    malformed.instances.append(rect_inst(V4(10.0, 10.0, 10.0, 10.0), 9.0))
    var kept = shifted_tile(malformed, 0, 0, 100, 100)
    assert_equal(len(kept.instances), 3)
    assert_true(kept.instances[0].kind().value() == Kind.LayerEnd)
    assert_true(kept.instances[1].kind().value() == Kind.Layer)


def test_cached_and_mipped_layers_preserve_full_contents_when_visible() raises:
    var cap = empty_capture(800, 800)
    var cache_miss = plain_layer(V4(400.0, 400.0, 100.0, 100.0), NO_CLIP)
    cache_miss.params[3] = 1.0
    var cache_hit = plain_layer(V4(80.0, 0.0, 200.0, 100.0), NO_CLIP)
    cache_hit.params[3] = 1.0
    var mipped = plain_layer(V4(0.0, 0.0, 200.0, 100.0), NO_CLIP).with_layer_mips(True)
    var sharp = plain_layer(V4(0.0, 0.0, 200.0, 100.0), NO_CLIP).with_layer_filter(LayerFilter.Sharp)

    cap.instances.append(cache_miss)
    cap.instances.append(rect_inst(V4(10.0, 10.0, 10.0, 10.0), 1.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(cache_hit)
    cap.instances.append(rect_inst(V4(250.0, 10.0, 10.0, 10.0), 2.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(mipped)
    cap.instances.append(rect_inst(V4(600.0, 10.0, 10.0, 10.0), 3.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(sharp)
    cap.instances.append(rect_inst(V4(600.0, 10.0, 10.0, 10.0), 4.0))
    cap.instances.append(Instance.end_layer())

    var out = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    w.append(2.0)
    w.append(3.0)
    assert_tags(tags_of(out.instances), w)


def test_layer_filter_outsets_expand_cull_rect() raises:
    var cap = empty_capture(1000, 1000)
    var blur_spec = LayerSpec(1.0, Blend.SourceOver, 10.0, 0.0, ClipCurve.Circular)
    var half_blur = LayerSpec(1.0, Blend.SourceOver, 5.0, 0.0, ClipCurve.Circular)

    var entries = List[DropShadowEntry]()
    entries.append(DropShadowEntry(SIMD[DType.float32, 2](30.0, 0.0), 0.0, V4(0.0, 0.0, 0.0, 1.0)))
    var ds = _take_ds(LayerDropShadowDraw.new(10, V4(0.0, 0.0, 50.0, 50.0), entries))
    var dummy_entries = List[DropShadowEntry]()
    dummy_entries.append(DropShadowEntry(SIMD[DType.float32, 2](1.0, 0.0), 0.0, V4(0.0, 0.0, 0.0, 1.0)))
    var ds_dummy = _take_ds(LayerDropShadowDraw.new(999, V4(0.0, 0.0, 10.0, 10.0), dummy_entries))
    var mb = _take_mb(LayerMotionBlurDraw.new(
        15, V4(0.0, 0.0, 50.0, 50.0), SIMD[DType.float32, 2](25.0, 25.0),
        SIMD[DType.float32, 2](40.0, 0.0), V4(0.0), 64.0, False,
    ))
    var edges = List[ScrollFadeBlurEdge]()
    edges.append(ScrollFadeBlurEdge(0.0, 0.0))
    edges.append(ScrollFadeBlurEdge(40.0, 10.0))
    edges.append(ScrollFadeBlurEdge(0.0, 0.0))
    edges.append(ScrollFadeBlurEdge(0.0, 0.0))
    var sfb = _take_sfb(LayerScrollFadeBlurDraw.new(19, V4(0.0, 0.0, 500.0, 500.0), edges))

    cap.layer_drop_shadows.append(ds_dummy.copy())
    cap.layer_drop_shadows.append(ds.copy())
    cap.layer_motion_blurs.append(mb.copy())
    cap.layer_scroll_fade_blurs.append(sfb.copy())

    # 0..3: clipped disjoint blur layer (clip applies after blur, so it is skipped).
    cap.instances.append(Instance.begin_layer(V4(0.0, 0.0, 50.0, 50.0), V4(500.0, 500.0, 600.0, 600.0), blur_spec))
    cap.instances.append(rect_inst(V4(505.0, 505.0, 10.0, 10.0), 1.0))
    cap.instances.append(Instance.end_layer())
    # 3..9: visible nested Gaussian blur layers retain all children.
    cap.instances.append(Instance.begin_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP, half_blur))
    cap.instances.append(Instance.begin_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP, half_blur))
    cap.instances.append(rect_inst(V4(75.0, 120.0, 10.0, 10.0), 2.0))
    cap.instances.append(rect_inst(V4(10.0, 120.0, 10.0, 10.0), 3.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(Instance.end_layer())
    # 9: padding rect (off-tile).
    cap.instances.append(rect_inst(V4(900.0, 900.0, 10.0, 10.0), 99.0))
    # 10..15: drop shadow `offset = [+30, 0]` expands LEFT by 30 px, RIGHT by 0 px.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP, LAYER_DROP_SHADOW_PARAM, ds.state_hash))
    cap.instances.append(rect_inst(V4(75.0, 120.0, 10.0, 10.0), 4.0))
    cap.instances.append(rect_inst(V4(20.0, 120.0, 10.0, 10.0), 5.0))
    cap.instances.append(rect_inst(V4(215.0, 120.0, 10.0, 10.0), 6.0))
    cap.instances.append(Instance.end_layer())
    # 15..19: motion blur `reach_px = [20, 0]` (+1 pad = 21).
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 50.0, 50.0), NO_CLIP, LAYER_MOTION_BLUR_PARAM, mb.state_hash))
    cap.instances.append(rect_inst(V4(82.0, 120.0, 10.0, 10.0), 7.0))
    cap.instances.append(rect_inst(V4(20.0, 120.0, 10.0, 10.0), 8.0))
    cap.instances.append(Instance.end_layer())
    # 19..23: scroll fade blur `sigma = 10` (`ceil(30) + 2 = 32 px` outset).
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 500.0, 500.0), NO_CLIP, LAYER_SCROLL_FADE_BLUR_PARAM, sfb.state_hash))
    cap.instances.append(rect_inst(V4(120.0, 68.0, 10.0, 10.0), 9.0))
    cap.instances.append(rect_inst(V4(120.0, 10.0, 10.0, 10.0), 10.0))
    cap.instances.append(Instance.end_layer())
    # 23..26: missing motion-blur sidecar fails closed and keeps child.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP, LAYER_MOTION_BLUR_PARAM, 0))
    cap.instances.append(rect_inst(V4(800.0, 800.0, 10.0, 10.0), 11.0))
    cap.instances.append(Instance.end_layer())

    var out = shifted_tile(cap, 100, 100, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    for v in [2.0, 3.0, 4.0, 7.0, 9.0, 11.0]:
        w.append(Float32(v))
    assert_tags(tags_of(out.instances), w)
    assert_equal(len(out.layer_drop_shadows), 1)
    assert_true(out.layer_drop_shadows[0].box_rect[0] == -100.0)
    assert_equal(len(out.layer_motion_blurs), 1)
    assert_equal(len(out.layer_scroll_fade_blurs), 1)


def test_sidecars_and_scroll_fade_exempt_ranges_remap_and_refresh_hashes() raises:
    var cap = empty_capture(1000, 1000)
    var dropped_mask = LayerMaskDraw.new(0, V4(500.0, 500.0, 50.0, 50.0), 0.0, _stop_list(0.0, 1.0))
    var dropped_bf = BackdropFilterDraw(1, ColorMatrix.brightness(1.2))
    var dropped_eb = EffectBackdropDraw.new(2, True, V4(500.0, 500.0, 550.0, 550.0), False)

    var kept_mask = LayerMaskDraw.new(4, V4(20.0, 20.0, 60.0, 60.0), 0.0, _stop_list(0.0, 1.0))
    var params = List[V4]()
    for _ in range(16):
        params.append(V4(0.0))
    var kept_shader = ElementShaderDraw.new(
        7, SPEC_HASH, SIMD[DType.float32, 2](40.0, 40.0), V4(10.0, 10.0, 40.0, 40.0), 1.0, 0.0, params^, 0,
    )
    var sfb_edges = List[ScrollFadeBlurEdge]()
    sfb_edges.append(ScrollFadeBlurEdge(10.0, 2.0))
    sfb_edges.append(ScrollFadeBlurEdge(0.0, 0.0))
    sfb_edges.append(ScrollFadeBlurEdge(0.0, 0.0))
    sfb_edges.append(ScrollFadeBlurEdge(0.0, 0.0))
    var sfb = _take_sfb(LayerScrollFadeBlurDraw.new(10, V4(0.0, 0.0, 200.0, 200.0), sfb_edges))
    var ranges = List[ScrollFadeExemptRange]()
    ranges.append(ScrollFadeExemptRange(11, 13, 0x1))
    ranges.append(ScrollFadeExemptRange(13, 14, 0x2))
    sfb.exempt_ranges = ranges^
    sfb.refresh_hash()

    var kept_bf = BackdropFilterDraw(15, ColorMatrix.grayscale(1.0))
    var kept_eb = EffectBackdropDraw.new(16, True, V4(12.0, 14.0, 40.0, 44.0), True)

    cap.layer_masks.append(dropped_mask.copy())
    cap.layer_masks.append(kept_mask.copy())
    cap.element_shaders.append(kept_shader.copy())
    cap.layer_scroll_fade_blurs.append(sfb.copy())
    cap.backdrop_filters.append(dropped_bf^)
    cap.backdrop_filters.append(kept_bf^)
    cap.effect_backdrops.append(dropped_eb)
    cap.effect_backdrops.append(kept_eb)

    # 0..4: disjoint clipped layer with mask, backdrop blur, and effect.
    cap.instances.append(tagged_layer(V4(500.0, 500.0, 50.0, 50.0), V4(500.0, 500.0, 550.0, 550.0), LAYER_MASK_PARAM, dropped_mask.state_hash))
    cap.instances.append(kind_inst(KIND_BACKDROP_BLUR, V4(510.0, 510.0, 10.0, 10.0), 1.0))
    cap.instances.append(kind_inst(KIND_EFFECT, V4(510.0, 510.0, 10.0, 10.0), 2.0))
    cap.instances.append(Instance.end_layer())
    # 4..7: kept mask layer.
    cap.instances.append(tagged_layer(V4(20.0, 20.0, 60.0, 60.0), NO_CLIP, LAYER_MASK_PARAM, kept_mask.state_hash))
    cap.instances.append(rect_inst(V4(25.0, 25.0, 10.0, 10.0), 3.0))
    cap.instances.append(Instance.end_layer())
    # 7..10: kept element-shader layer (keeps even off-tile child).
    cap.instances.append(tagged_layer(V4(10.0, 10.0, 40.0, 40.0), NO_CLIP, LAYER_SHADER_PARAM, kept_shader.state_hash))
    cap.instances.append(rect_inst(V4(800.0, 800.0, 10.0, 10.0), 4.0))
    cap.instances.append(Instance.end_layer())
    # 10..15: kept scroll-fade-blur layer.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 200.0, 200.0), NO_CLIP, LAYER_SCROLL_FADE_BLUR_PARAM, sfb.state_hash))
    cap.instances.append(rect_inst(V4(800.0, 800.0, 10.0, 10.0), 5.0))
    cap.instances.append(rect_inst(V4(30.0, 30.0, 10.0, 10.0), 6.0))
    cap.instances.append(rect_inst(V4(850.0, 850.0, 10.0, 10.0), 7.0))
    cap.instances.append(Instance.end_layer())
    # 15, 16: top-level backdrop blur and effect.
    cap.instances.append(kind_inst(KIND_BACKDROP_BLUR, V4(12.0, 14.0, 20.0, 20.0), 8.0))
    cap.instances.append(kind_inst(KIND_EFFECT, V4(12.0, 14.0, 20.0, 20.0), 9.0))

    var unshifted = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(unshifted.instances)
    # Kept old indices: [4, 5, 6, 7, 8, 9, 10, 12, 14, 15, 16].
    assert_equal(len(unshifted.instances), 11)
    assert_equal(len(unshifted.layer_masks), 1)
    assert_equal(Int(unshifted.layer_masks[0].layer_instance), 0)
    assert_equal(len(unshifted.element_shaders), 1)
    assert_equal(Int(unshifted.element_shaders[0].layer_instance), 3)
    assert_equal(len(unshifted.layer_scroll_fade_blurs), 1)
    var u_sfb = unshifted.layer_scroll_fade_blurs[0].copy()
    assert_equal(Int(u_sfb.layer_instance), 6)
    assert_equal(len(u_sfb.exempt_ranges), 1)
    assert_equal(Int(u_sfb.exempt_ranges[0].start), 7)
    assert_equal(Int(u_sfb.exempt_ranges[0].end), 8)
    assert_equal(Int(u_sfb.exempt_ranges[0].edge_mask), 1)
    assert_true(unshifted.instances[6].uv == pack_u64_f32(u_sfb.state_hash))
    assert_equal(len(unshifted.backdrop_filters), 1)
    assert_equal(Int(unshifted.backdrop_filters[0].instance), 9)
    assert_equal(len(unshifted.effect_backdrops), 1)
    assert_equal(Int(unshifted.effect_backdrops[0].at), 10)
    assert_true(unshifted.effect_backdrops[0].has_rect)
    assert_true(_eq4(unshifted.effect_backdrops[0].rect_px, V4(12.0, 14.0, 40.0, 44.0)))

    # Shifted tile `(10, 20, 100, 100)`: translates sidecars and refreshes packed `uv` hashes.
    var shifted = shifted_tile(cap, 10, 20, 100, 100)
    assert_true(_eq4(shifted.layer_masks[0].box_rect, V4(10.0, 0.0, 60.0, 60.0)))
    assert_true(shifted.instances[0].uv == pack_u64_f32(shifted.layer_masks[0].state_hash))
    assert_true(_eq4(shifted.element_shaders[0].element_rect, V4(0.0, -10.0, 40.0, 40.0)))
    assert_true(shifted.instances[3].uv == pack_u64_f32(shifted.element_shaders[0].state_hash))
    assert_true(_eq4(shifted.layer_scroll_fade_blurs[0].clip_rect, V4(-10.0, -20.0, 190.0, 180.0)))
    assert_true(shifted.instances[6].uv == pack_u64_f32(shifted.layer_scroll_fade_blurs[0].state_hash))
    assert_true(shifted.effect_backdrops[0].has_rect)
    assert_true(_eq4(shifted.effect_backdrops[0].rect_px, V4(2.0, -6.0, 30.0, 24.0)))


def test_fail_closed_instances_layers_and_large_coordinates() raises:
    var cap = empty_capture(1000, 1000)
    var rot_glyph = kind_inst(KIND_GLYPH, V4(800.0, 800.0, 16.0, 16.0), 2.0)
    rot_glyph.params[0] = FRAC_PI_4
    var nan_clip = rect_inst(V4(800.0, 800.0, 10.0, 10.0), 6.0)
    nan_clip.clip = V4(NAN, 0.0, 10.0, 10.0)
    var unknown_kind = kind_inst(99.0, V4(800.0, 800.0, 10.0, 10.0), 7.0)
    var bad_blur_layer = plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP)
    bad_blur_layer.params[2] = NAN
    var unknown_p3_layer = plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP)
    unknown_p3_layer.params[3] = 42.0

    var ds_entries = List[DropShadowEntry]()
    ds_entries.append(DropShadowEntry(SIMD[DType.float32, 2](2.0, 0.0), 0.0, V4(0.0, 0.0, 0.0, 1.0)))
    var nan_ds = _take_ds(LayerDropShadowDraw.new(18, V4(0.0, 0.0, 10.0, 10.0), ds_entries))
    nan_ds.reach_px[0] = NAN
    cap.layer_drop_shadows.append(nan_ds.copy())

    cap.instances.append(rect_inst(V4(800.0, 800.0, 10.0, 10.0), 1.0).with_spatial_id(3))
    cap.instances.append(rot_glyph)
    cap.instances.append(rect_inst(V4(NAN, 800.0, 10.0, 10.0), 3.0))
    cap.instances.append(rect_inst(V4(INF, 800.0, 10.0, 10.0), 4.0))
    cap.instances.append(rect_inst(V4(800.0, 800.0, -5.0, 10.0), 5.0))
    cap.instances.append(nan_clip)
    cap.instances.append(unknown_kind)
    cap.instances.append(kind_inst(KIND_EFFECT, V4(800.0, 800.0, 10.0, 10.0), 8.0))
    cap.instances.append(kind_inst(KIND_BACKDROP_BLUR, V4(800.0, 800.0, 10.0, 10.0), 9.0))
    # Spatial-tagged layer with disjoint clip still fails closed.
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), V4(800.0, 800.0, 900.0, 900.0)).with_spatial_id(2))
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 10.0))
    cap.instances.append(Instance.end_layer())
    # Non-finite blur & unknown `params[3]` layers fail closed.
    cap.instances.append(bad_blur_layer)
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 11.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(unknown_p3_layer)
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 12.0))
    cap.instances.append(Instance.end_layer())
    # 18: NaN `reach_px` drop-shadow layer fails closed.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP, LAYER_DROP_SHADOW_PARAM, nan_ds.state_hash))
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 13.0))
    cap.instances.append(Instance.end_layer())
    # Transformed layers overlapping tile keep all children; disjoint clipped turned drops.
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).turned(FRAC_PI_4, SIMD[DType.float32, 2](50.0, 50.0)))
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 14.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).affine(
        Affine2x3(SIMD[DType.float32, 8](1.0, 0.2, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0))
    ))
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 15.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP).perspective(
        m9f(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)
    ))
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 16.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(0.0, 0.0, 10.0, 10.0), V4(800.0, 800.0, 900.0, 900.0)).turned(
        FRAC_PI_4, SIMD[DType.float32, 2](850.0, 850.0)
    ))
    cap.instances.append(rect_inst(V4(810.0, 810.0, 10.0, 10.0), 99.0))
    cap.instances.append(Instance.end_layer())
    # Empty element-shader layer is never elided when its clip overlaps the tile.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 10.0, 10.0), NO_CLIP, LAYER_SHADER_PARAM, 0))
    cap.instances.append(Instance.end_layer())

    var out = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    for v in range(1, 17):
        w.append(Float32(v))
    assert_tags(tags_of(out.instances), w)
    # All 35 instances except the 3-instance disjoint clipped turned layer survive.
    assert_equal(len(out.instances), 32)

    # Coordinates past `2^24` or overflowing `u32` fail closed to an unculled shift.
    var far = empty_capture(100, 100)
    far.instances.append(rect_inst(V4(0.0, 0.0, 10.0, 10.0), 1.0))
    assert_equal(len(shifted_tile(far, (1 << 24) + 1, 0, 10, 10).instances), 1)
    assert_equal(len(shifted_tile(far, 0xFFFFFFFF, 0, 10, 10).instances), 1)
    assert_equal(len(shifted_tile(far, 0, 0xFFFFFFFF, 10, 10).instances), 1)


def test_tiled_capture_matches_unculled() raises:
    var tiles: UInt32 = 32
    var tile_h: UInt32 = 4096
    var per_tile: UInt32 = 64
    var cap = empty_capture(4096, tiles * tile_h)
    for t in range(Int(tiles)):
        for k in range(Int(per_tile)):
            var y = Float32(UInt32(t) * tile_h + UInt32(k) * 60 + 10)
            cap.instances.append(rect_inst(V4(16.0, y, 200.0, 32.0), Float32(t * Int(per_tile) + k)))
    var target_tile = 17
    var out = shifted_tile(cap, 0, UInt32(target_tile) * tile_h, 4096, tile_h)
    assert_equal(len(out.instances), Int(per_tile))
    var reference = shifted_ref(cap, 0, UInt32(target_tile) * tile_h)
    var start = target_tile * Int(per_tile)
    for k in range(Int(per_tile)):
        assert_true(same_bits(out.instances[k], reference[start + k]))


def test_visible_gaussian_blur_and_blurred_drop_shadow_retain_distant_children() raises:
    var cap = empty_capture(400, 200)
    var blur = LayerSpec(1.0, Blend.SourceOver, 15.0, 0.0, ClipCurve.Circular)
    var ds_entries = List[DropShadowEntry]()
    ds_entries.append(DropShadowEntry(SIMD[DType.float32, 2](2.0, 2.0), 15.0, V4(0.0, 0.0, 0.0, 1.0)))
    var ds_vis = _take_ds(LayerDropShadowDraw.new(7, V4(0.0, 0.0, 40.0, 40.0), ds_entries))
    var ds_entries2 = List[DropShadowEntry]()
    ds_entries2.append(DropShadowEntry(SIMD[DType.float32, 2](2.0, 2.0), 15.0, V4(0.0, 0.0, 0.0, 1.0)))
    var ds_off = _take_ds(LayerDropShadowDraw.new(11, V4(250.0, 0.0, 40.0, 40.0), ds_entries2))
    cap.layer_drop_shadows.append(ds_vis.copy())
    cap.layer_drop_shadows.append(ds_off.copy())
    # 0..4: 100-px tile, Gaussian blur sigma=15, visible rect + distant overflow at x=200.
    cap.instances.append(Instance.begin_layer(V4(0.0, 0.0, 40.0, 40.0), NO_CLIP, blur))
    cap.instances.append(rect_inst(V4(10.0, 10.0, 20.0, 20.0), 1.0))
    cap.instances.append(rect_inst(V4(200.0, 10.0, 20.0, 20.0), 2.0))
    cap.instances.append(Instance.end_layer())
    # 4..7: disjoint clipped Gaussian blur scope is still skipped.
    cap.instances.append(Instance.begin_layer(V4(250.0, 0.0, 40.0, 40.0), V4(250.0, 0.0, 300.0, 40.0), blur))
    cap.instances.append(rect_inst(V4(260.0, 10.0, 10.0, 10.0), 99.0))
    cap.instances.append(Instance.end_layer())
    # 7..11: visible blurred drop shadow retains distant overflow child.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 40.0, 40.0), NO_CLIP, LAYER_DROP_SHADOW_PARAM, ds_vis.state_hash))
    cap.instances.append(rect_inst(V4(10.0, 10.0, 20.0, 20.0), 3.0))
    cap.instances.append(rect_inst(V4(200.0, 10.0, 20.0, 20.0), 4.0))
    cap.instances.append(Instance.end_layer())
    # 11..14: disjoint clipped blurred drop shadow is still skipped.
    cap.instances.append(tagged_layer(V4(250.0, 0.0, 40.0, 40.0), V4(250.0, 0.0, 300.0, 40.0), LAYER_DROP_SHADOW_PARAM, ds_off.state_hash))
    cap.instances.append(rect_inst(V4(260.0, 10.0, 10.0, 10.0), 98.0))
    cap.instances.append(Instance.end_layer())
    var out = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    for v in [1.0, 2.0, 3.0, 4.0]:
        w.append(Float32(v))
    assert_tags(tags_of(out.instances), w)
    assert_equal(len(out.layer_drop_shadows), 1)
    assert_equal(Int(out.layer_drop_shadows[0].layer_instance), 4)


def test_non_normal_blend_child_preserved_for_parent_isolation() raises:
    var cap = empty_capture(400, 200)
    var blur = LayerSpec(1.0, Blend.SourceOver, 10.0, 0.0, ClipCurve.Circular)
    # Nested non-normal blend children stay intact (empty, off-tile, disjoint, blurred).
    cap.instances.append(plain_layer(V4(0.0, 0.0, 100.0, 100.0), NO_CLIP))
    cap.instances.append(plain_layer(V4(10.0, 10.0, 20.0, 20.0), NO_CLIP).with_blend_mode(BlendMode.Multiply))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(10.0, 10.0, 20.0, 20.0), NO_CLIP).with_blend_mode(BlendMode.Multiply))
    cap.instances.append(rect_inst(V4(300.0, 10.0, 10.0, 10.0), 1.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(plain_layer(V4(300.0, 0.0, 40.0, 40.0), V4(300.0, 0.0, 340.0, 40.0)).with_blend_mode(BlendMode.Multiply))
    cap.instances.append(rect_inst(V4(310.0, 10.0, 10.0, 10.0), 2.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(Instance.begin_layer(V4(105.0, 0.0, 40.0, 40.0), V4(105.0, 0.0, 150.0, 40.0), blur).with_blend_mode(BlendMode.Multiply))
    cap.instances.append(rect_inst(V4(110.0, 10.0, 10.0, 10.0), 3.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(kind_inst(KIND_BACKDROP_BLUR, V4(0.0, 0.0, 50.0, 50.0), 4.0))
    cap.instances.append(Instance.end_layer())
    # Rotated Multiply child clipped to x=60..90 inside parent clipped to x=0..50 stays intact.
    cap.instances.append(plain_layer(V4(0.0, 0.0, 50.0, 100.0), V4(0.0, 0.0, 50.0, 100.0)))
    cap.instances.append(
        plain_layer(V4(60.0, 10.0, 30.0, 30.0), V4(60.0, 10.0, 90.0, 40.0))
        .turned(FRAC_PI_4, SIMD[DType.float32, 2](75.0, 25.0))
        .with_blend_mode(BlendMode.Multiply)
    )
    cap.instances.append(rect_inst(V4(65.0, 15.0, 10.0, 10.0), 5.0))
    cap.instances.append(Instance.end_layer())
    cap.instances.append(kind_inst(KIND_BACKDROP_BLUR, V4(5.0, 5.0, 20.0, 20.0), 6.0))
    cap.instances.append(Instance.end_layer())
    # Top-level disjoint Multiply has no parent to isolate and is still skipped.
    cap.instances.append(plain_layer(V4(300.0, 0.0, 40.0, 40.0), V4(300.0, 0.0, 340.0, 40.0)).with_blend_mode(BlendMode.Multiply))
    cap.instances.append(rect_inst(V4(310.0, 10.0, 10.0, 10.0), 99.0))
    cap.instances.append(Instance.end_layer())
    var out = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    for v in [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]:
        w.append(Float32(v))
    assert_tags(tags_of(out.instances), w)
    # 23 input instances minus the 3-instance top-level disjoint Multiply = 20.
    assert_equal(len(out.instances), 20)
    assert_true(out.instances[1].layer_blend_mode() == BlendMode.Multiply)
    assert_true(out.instances[2].kind().value() == Kind.LayerEnd)
    assert_true(out.instances[15].layer_blend_mode() == BlendMode.Multiply)
    assert_true(out.instances[15].border[1] != 0.0)


def test_missing_mask_sidecar_and_unclosed_disjoint_scope_fail_closed() raises:
    var cap = empty_capture(400, 200)
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 20.0, 20.0), NO_CLIP, LAYER_MASK_PARAM, 0))
    cap.instances.append(rect_inst(V4(300.0, 10.0, 10.0, 10.0), 1.0))
    cap.instances.append(Instance.end_layer())
    # Empty missing-mask layer is also never elided.
    cap.instances.append(tagged_layer(V4(0.0, 0.0, 20.0, 20.0), NO_CLIP, LAYER_MASK_PARAM, 0))
    cap.instances.append(Instance.end_layer())
    var out = shifted_tile(cap, 0, 0, 100, 100)
    assert_layers_balanced(out.instances)
    var w = List[Float32]()
    w.append(1.0)
    assert_tags(tags_of(out.instances), w)
    assert_equal(len(out.instances), 5)

    # Unclosed disjoint scope falls back to the unculled shifted clone.
    var unclosed = empty_capture(400, 200)
    unclosed.instances.append(rect_inst(V4(300.0, 10.0, 10.0, 10.0), 1.0))
    unclosed.instances.append(plain_layer(V4(250.0, 0.0, 20.0, 20.0), V4(250.0, 0.0, 280.0, 20.0)))
    unclosed.instances.append(rect_inst(V4(10.0, 10.0, 10.0, 10.0), 2.0))
    var fb = shifted_tile(unclosed, 10, 20, 100, 100)
    assert_equal(len(fb.instances), 3)
    assert_true(fb.instances[0].rect[0] == 290.0)
    assert_true(fb.instances[2].rect[0] == 0.0)
    assert_true(fb.instances[2].rect[1] == -10.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
