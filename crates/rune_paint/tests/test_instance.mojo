# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/{instance_abi_tests,layer_tests,bounds_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the Instance ABI, layer records, bounds and point translation.

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I motion -I core -I paint paint/test_instance.mojo
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.math import inf, nan
from std.sys import size_of
from std.utils.numerics import max_finite
from rune_paint.bounds import pixel_bounds, quad_bounds, layer_bounds, invert_affine_2x3, affine_bounds, turned_bounds
from rune_paint.instance import *
from rune_paint.layer import ClipCurve, LayerSpec, LayerFilter, MAX_LAYER_BLUR_SIGMA, layer_blur_sigma, layer_mip_level_count
from rune_paint.pack import unpack_clip_radii, bitcast_u32, bitcast_f32
from rune_paint.place import points, translate, translate_geometry
from rune_paint.types import V4, U4
from rune_core.color import Color
from rune_core.blend_mode import Blend, BlendMode
import rune_paint.shader_consts as sc

comptime INF = inf[DType.float32]()
comptime NAN = nan[DType.float32]()
comptime CLIP = V4(10, 20, 110, 80)  # 100 x 60 -> half = 30
comptime BOUNDS = V4(10, 20, 100, 60)


def spec(opacity: Float32 = 1.0, blur: Float32 = 0.0, radius: Float32 = 0.0, curve: ClipCurve = ClipCurve.Circular, blend: Blend = Blend.SourceOver) -> LayerSpec:
    return LayerSpec(opacity, blend, blur, radius, curve)


def bits4(v: V4) -> U4:
    return U4(bitcast_u32(v[0]), bitcast_u32(v[1]), bitcast_u32(v[2]), bitcast_u32(v[3]))


def test_layout_sizes_and_defaults() raises:
    assert_equal(size_of[Instance](), 128)
    assert_equal(size_of[Globals](), 32)
    assert_equal(INSTANCE_WORDS * 4, 128)
    var d = LayerSpec.default()
    assert_equal(d.opacity, 1.0)
    assert_true(d.blend == Blend.SourceOver)
    assert_equal(d.blur, 0.0)
    assert_equal(d.clip_radius, 0.0)
    assert_true(d.clip_curve == ClipCurve.Circular)
    var i = Instance.zeroed()
    var w = i.words()
    for k in range(32):
        assert_equal(w[k], 0)


def test_word_offsets_follow_field_order() raises:
    var i = Instance(V4(1, 2, 3, 4), V4(5, 6, 7, 8), V4(9, 10, 11, 12), V4(13, 14, 15, 16), V4(17, 18, 19, 20), V4(21, 22, 23, 24), V4(25, 26, 27, 28), U4(29, 30, 31, 32))
    var w = i.words()
    assert_equal(bitcast_f32(w[WORD_RECT]), 1.0)
    assert_equal(bitcast_f32(w[WORD_RADII]), 5.0)
    assert_equal(bitcast_f32(w[WORD_FILL]), 9.0)
    assert_equal(bitcast_f32(w[WORD_BORDER]), 13.0)
    assert_equal(bitcast_f32(w[WORD_PARAMS_W]), 20.0)
    assert_equal(bitcast_f32(w[WORD_UV]), 21.0)
    assert_equal(bitcast_f32(w[WORD_CLIP]), 25.0)
    assert_equal(w[WORD_FADE], 29)
    assert_equal(w[31], 32)


def test_kind_roundtrip_and_decoding() raises:
    for k in range(14):
        var kind = Kind.from_u8(UInt8(k))
        assert_true(Bool(kind))
        assert_equal(kind.value().as_u8(), UInt8(k))
        assert_equal(Kind.from_f32(Float32(k)).value().as_u8(), UInt8(k))
    assert_false(Bool(Kind.from_u8(14)))
    assert_true(Kind.from_f32(-0.0).value() == Kind.Rect)
    assert_false(Bool(Kind.from_f32(1.5)))
    assert_false(Bool(Kind.from_f32(14.0)))
    assert_false(Bool(Kind.from_f32(-1.0)))
    assert_false(Bool(Kind.from_f32(NAN)))
    assert_false(Bool(Kind.from_f32(INF)))
    assert_equal(Kind.COUNT, 14)
    assert_true(Kind.Radial.as_f32() < sc.UBER_MAX_KIND_THRESHOLD)
    assert_true(Kind.Effect.as_f32() > sc.UBER_MAX_KIND_THRESHOLD)
    assert_true(Kind.BackdropBlur.as_f32() > sc.UBER_MAX_KIND_THRESHOLD)
    assert_equal(KIND_GRADIENT, Kind.Gradient.as_f32())


def test_spatial_tag_roundtrip() raises:
    var i = Instance.zeroed()
    i.params[1] = KIND_GLYPH
    var tagged = i.with_spatial_id(7)
    assert_equal(tagged.spatial_id(), 7)
    assert_true(tagged.kind().value() == Kind.Glyph)
    var back = tagged.with_spatial_id(0)
    assert_equal(bitcast_u32(back.params[1]), bitcast_u32(KIND_GLYPH))
    assert_equal(unpack_kind_spatial(tagged.params[1])[1], 7)
    var bad = Instance.zeroed()
    bad.params[1] = 1.5
    assert_equal(bad.with_spatial_id(3).spatial_id(), 0)


def test_zero_clip_radius_stays_rectangular_for_both_curves() raises:
    for radius in [Float32(0.0), Float32(-0.0)]:
        for curve in [ClipCurve.Circular, ClipCurve.Continuous]:
            var inst = Instance.begin_layer(BOUNDS, CLIP, spec(radius=radius, curve=curve))
            assert_equal(inst.fade[3], 0)
            assert_equal(unpack_clip_radii(inst.fade[3]), V4(0))


def test_positive_circular_and_continuous_clip_pack_signed_internally() raises:
    var c = Instance.begin_layer(BOUNDS, CLIP, spec(radius=12.5, curve=ClipCurve.Circular))
    assert_equal(c.fade[3], bitcast_u32(Float32(12.5)))
    assert_equal(unpack_clip_radii(c.fade[3]), V4(12.5))
    var k = Instance.begin_layer(BOUNDS, CLIP, spec(radius=12.5, curve=ClipCurve.Continuous))
    assert_equal(k.fade[3], bitcast_u32(Float32(-12.5)))
    assert_equal(unpack_clip_radii(k.fade[3]), V4(-12.5))
    var big = Instance.begin_layer(BOUNDS, CLIP, spec(radius=999.0, curve=ClipCurve.Circular))
    assert_equal(big.fade[3], bitcast_u32(Float32(30.0)))
    var bigc = Instance.begin_layer(BOUNDS, CLIP, spec(radius=999.0, curve=ClipCurve.Continuous))
    assert_equal(bigc.fade[3], bitcast_u32(Float32(-30.0)))
    var tiny = bitcast_f32(1)
    var tc = Instance.begin_layer(BOUNDS, CLIP, spec(radius=tiny, curve=ClipCurve.Continuous))
    assert_equal(tc.fade[3], bitcast_u32(-tiny))
    var empty = Instance.begin_layer(BOUNDS, V4(10, 20, 10, 80), spec(radius=12.0, curve=ClipCurve.Continuous))
    assert_equal(empty.fade[3], 0)


def test_begin_layer_sanitizes_opacity_to_canonical_unit_interval() raises:
    var inputs: List[Float32] = [NAN, bitcast_f32(0xFFC00000), bitcast_f32(0x7F800001), -INF, INF, -0.0, 0.0, -0.25, 0.375, 1.0, 4.0]
    var wants: List[Float32] = [0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.375, 1.0, 1.0]
    for n in range(len(inputs)):
        var inst = Instance.begin_layer(V4(0, 0, 80, 40), NO_CLIP, spec(opacity=inputs[n]))
        assert_equal(bitcast_u32(inst.fill[3]), bitcast_u32(wants[n]))
        assert_true(inst.kind().value() == Kind.Layer)


def test_layer_flags_compose() raises:
    var l = Instance.begin_layer(BOUNDS, CLIP, spec(blend=Blend.PlusLighter))
    assert_true(l.layer_blend() == Blend.PlusLighter)
    assert_false(l.layer_isolated())
    var iso = l.isolated()
    assert_true(iso.layer_isolated())
    assert_true(iso.layer_blend() == Blend.PlusLighter)
    assert_false(iso.with_isolated(False).layer_isolated())
    var f = iso.with_layer_filter(LayerFilter.Sharp).with_layer_mips(True)
    assert_true(f.layer_filter() == LayerFilter.Sharp)
    assert_true(f.layer_mips())
    assert_true(f.layer_isolated())
    assert_true(f.layer_blend() == Blend.PlusLighter)
    assert_true(f.with_layer_mips(False).layer_filter() == LayerFilter.Sharp)
    # Non-layer records ignore the builders.
    var r = Instance.zeroed()
    assert_false(r.isolated().layer_isolated())


def test_blur_sigma_and_mips() raises:
    assert_equal(layer_blur_sigma(NAN), 0.0)
    assert_equal(layer_blur_sigma(-3.0), 0.0)
    assert_equal(layer_blur_sigma(1000.0), MAX_LAYER_BLUR_SIGMA)
    assert_equal(layer_mip_level_count(0, 0), 1)
    assert_equal(layer_mip_level_count(1, 1), 1)
    assert_equal(layer_mip_level_count(256, 100), 9)
    assert_equal(layer_mip_level_count(255, 3), 8)
    var b = Instance.begin_layer(BOUNDS, CLIP, spec(blur=200.0))
    assert_equal(b.params[2], MAX_LAYER_BLUR_SIGMA)


def test_fade_stops_roundtrip() raises:
    var l = Instance.begin_layer(BOUNDS, CLIP, spec(opacity=0.8)).with_fade_stops(SIMD[DType.float32, 2](12.0, 34.0))
    var s = l.layer_fade_stops().value()
    assert_equal(s[0], 12.0)
    assert_equal(s[1], 34.0)
    assert_equal(l.params[3], LAYER_FADE_STOPS_PARAM)
    assert_false(Bool(Instance.zeroed().layer_fade_stops()))


def test_turned_clears_matrix_tags_while_preserving_cache_and_fade_stops() raises:
    var base = Instance.begin_layer(V4(0, 0, 100, 80), NO_CLIP, spec(opacity=0.75))
    base.uv[2] = 200.0
    base.uv[3] = 160.0
    var m = SIMD[DType.float32, 8](2.0, 0.5, -0.5, 3.0, 10.0, 20.0, 0.0, 0.0)
    var aff = base.affine(Affine2x3(m))
    assert_true(aff.is_affine_layer())
    var turned = aff.turned(0.4, SIMD[DType.float32, 2](50.0, 40.0))
    assert_false(turned.is_affine_layer())
    assert_equal(bitcast_u32(turned.params[3]), 0)
    assert_equal(bitcast_u32(turned.uv[0]), 0)
    assert_equal(bitcast_u32(turned.uv[1]), 0)
    assert_equal(turned.uv[2], 200.0)
    assert_equal(turned.uv[3], 160.0)
    assert_equal(turned.fill[3], 0.75)
    assert_equal(turned.border, V4(0.0, 0.4, 50.0, 40.0))
    # El::cache (params[3] == 1.0) is preserved.
    var cached = base
    cached.params[3] = 1.0
    cached.uv[0] = 3.0
    cached.uv[1] = 4.0
    var tc = cached.turned(0.25, SIMD[DType.float32, 2](10.0, 12.0))
    assert_equal(tc.params[3], 1.0)
    assert_equal(tc.uv, V4(3.0, 4.0, 200.0, 160.0))
    assert_equal(tc.border, V4(0.0, 0.25, 10.0, 12.0))
    # LAYER_FADE_STOPS_PARAM is preserved.
    var stops = base.with_fade_stops(SIMD[DType.float32, 2](123.0, 456.0))
    var ts = stops.turned(0.5, SIMD[DType.float32, 2](1.0, 2.0))
    assert_equal(ts.params[3], LAYER_FADE_STOPS_PARAM)
    assert_equal(ts.fill[0], 123.0)
    assert_equal(ts.fill[1], 456.0)


def effect_with_fallback(rect: V4, opacity: Float32, slant: Float32) -> Instance:
    var fb = Instance.pack_effect_fallback(Color.WHITE(), 2.0, Color.BLACK())
    var i = Instance.zeroed()
    i.rect = rect
    i.fill = V4(fb.packed[0], fb.packed[1], fb.packed[2], opacity)
    i.border = V4(7.0, 0.0, slant, fb.border_width)
    i.params = V4(0.0, KIND_EFFECT, 0.0, 1.0)
    i.clip = NO_CLIP
    return i


def test_effect_fallback_rect_guards_non_finite_rect_opacity_and_slant() raises:
    var valid = effect_with_fallback(V4(0, 0, 100, 50), 1.0, 0.25).effect_fallback_rect().value()
    assert_equal(valid.params[1], KIND_RECT)
    assert_equal(valid.params[3], 1.0)
    assert_equal(valid.uv, V4(0.25, 0, 0, -1))
    assert_equal(effect_with_fallback(V4(0, 0, 100, 50), 1.0, 5.0).effect_fallback_rect().value().uv, V4(2.0, 0, 0, -1))
    assert_equal(effect_with_fallback(V4(0, 0, 100, 50), 1.0, -5.0).effect_fallback_rect().value().uv, V4(-2.0, 0, 0, -1))
    var bad_vals: List[Float32] = [NAN, bitcast_f32(0xFFC00000), bitcast_f32(0x7F800001), INF, -INF]
    for lane in range(4):
        for bad in bad_vals:
            var rect = V4(0, 0, 100, 50)
            rect[lane] = bad
            assert_false(Bool(effect_with_fallback(rect, 1.0, 0.5).effect_fallback_rect()))
    var empties: List[V4] = [V4(0, 0, 0, 50), V4(0, 0, -0.0, 50), V4(0, 0, -1, 50), V4(0, 0, 100, 0), V4(0, 0, 100, -0.0), V4(0, 0, 100, -1)]
    for r in empties:
        assert_false(Bool(effect_with_fallback(r, 1.0, 0.5).effect_fallback_rect()))
    var bad_opacity: List[Float32] = [NAN, bitcast_f32(0xFFC00000), INF, -INF, 0.0, -0.0, -0.5]
    for o in bad_opacity:
        assert_false(Bool(effect_with_fallback(V4(0, 0, 100, 50), o, 0.25).effect_fallback_rect()))
    var over = effect_with_fallback(V4(0, 0, 100, 50), 2.5, 0.0).effect_fallback_rect().value()
    assert_equal(bitcast_u32(over.params[3]), bitcast_u32(Float32(1.0)))
    assert_equal(bitcast_u32(over.fill[3]), bitcast_u32(Float32(1.0)))
    var slants: List[Float32] = [NAN, INF, -INF, 0.0, -0.0]
    for s in slants:
        assert_equal(effect_with_fallback(V4(0, 0, 100, 50), 1.0, s).effect_fallback_rect().value().uv, V4(0))
    var tiny = bitcast_f32(0x00800000)
    assert_equal(effect_with_fallback(V4(0, 0, max_finite[DType.float32](), tiny), 1.0, 0.5).effect_fallback_rect().value().uv, V4(0))
    # Fallback pixels: white fill, black border, both opaque.
    assert_equal(valid.fill, V4(1, 1, 1, 1))
    assert_equal(valid.border, V4(0, 0, 0, 1))
    assert_equal(valid.params[0], 2.0)


def test_scale_opacity_sanitizes_invalid_factors_and_preserves_payloads() raises:
    var grad = Instance(V4(1, 2, 30, 40), V4(3, 4, 5, 6), V4(0.4, -0.5, INF, NAN), V4(-0.0, 0.2, 0.6, 0.8), V4(2.0, KIND_GRADIENT, 5.0, 0.75), V4(0.1, -0.2, 0.3, 1.0), NO_CLIP, U4(0))
    var bad: List[Float32] = [NAN, bitcast_f32(0xFFC00000), INF, -INF, -0.0, -1.0, 0.0]
    for factor in bad:
        var inst = grad
        inst.scale_opacity(factor)
        assert_equal(bits4(inst.fill), U4(0))
        assert_equal(bits4(inst.border), U4(0))
        assert_equal(bits4(inst.uv), U4(0))
        assert_equal(bitcast_u32(inst.params[3]), 0)
        assert_equal(inst.rect, grad.rect)
        assert_equal(inst.radii, grad.radii)
        assert_equal(inst.params[0], grad.params[0])
        assert_equal(inst.params[2], grad.params[2])
    var factors: List[Float32] = [1.0, 1.5, 2.0, max_finite[DType.float32]()]
    for factor in factors:
        var noop = grad
        noop.scale_opacity(factor)
        assert_equal(bitcast_u32(noop.border[0]), bitcast_u32(Float32(-0.0)))
        assert_equal(noop.params[3], 0.75)
    var affine_base = Instance.begin_layer(V4(0, 0, 100, 100), NO_CLIP, spec(opacity=0.75)).affine(Affine2x3(SIMD[DType.float32, 8](1.25, 0, 0, 1.25, 4, 6, 0, 0)))
    affine_base.fill[0] = 1.0
    var half = affine_base
    half.scale_opacity(0.5)
    assert_equal(half.fill[0], 1.0)
    assert_equal(bitcast_u32(half.fill[1]), 0)
    assert_equal(half.fill[3], 0.375)
    assert_equal(half.params[3], LAYER_AFFINE_PARAM)
    assert_equal(half.border, affine_base.border)
    var stops_base = Instance.begin_layer(V4(0, 0, 100, 100), NO_CLIP, spec(opacity=0.8)).with_fade_stops(SIMD[DType.float32, 2](12.0, 34.0))
    for factor in bad:
        var inst = stops_base
        inst.scale_opacity(factor)
        assert_equal(inst.fill[0], 12.0)
        assert_equal(inst.fill[1], 34.0)
        assert_equal(bitcast_u32(inst.fill[3]), 0)
        assert_equal(inst.params[3], LAYER_FADE_STOPS_PARAM)
    var eff = effect_with_fallback(V4(0, 0, 40, 20), 0.5, 0.1)
    var scaled = eff
    scaled.scale_opacity(NAN)
    assert_equal(bits4(scaled.fill), bits4(eff.fill))
    assert_equal(bits4(scaled.border), bits4(eff.border))


def test_effect_mark_roundtrip() raises:
    var i = Instance.zeroed()
    i.params[1] = KIND_EFFECT
    i.border = V4(Float32(0xBEEF), Float32(0x1234), 0.0, 0.0)
    assert_equal(i.effect_mark().value(), 0x1234BEEF)
    assert_false(Bool(Instance.zeroed().effect_mark()))


def test_pixel_bounds_guards_and_rounding() raises:
    var rect = Instance.zeroed()
    rect.rect = V4(10.2, 5, 30, 20)
    rect.clip = NO_CLIP
    assert_equal(pixel_bounds(rect, 100, 100), SIMD[DType.int32, 4](9, 4, 41, 26))
    assert_equal(pixel_bounds(rect, 0, 100), SIMD[DType.int32, 4](0))
    assert_equal(pixel_bounds(rect, 100, -1), SIMD[DType.int32, 4](0))
    var nan_rect = rect
    nan_rect.rect[0] = NAN
    assert_equal(pixel_bounds(nan_rect, 100, 100), SIMD[DType.int32, 4](0))
    var empty = rect
    empty.rect[2] = 0.0
    empty.clip = V4(0, 0, 10, 10)
    empty.rect = V4(50, 50, 0, 0)
    assert_equal(pixel_bounds(empty, 100, 100), SIMD[DType.int32, 4](0))
    # Clip restricts the reach; a target smaller than the quad clamps.
    var clipped = rect
    clipped.clip = V4(15, 8, 25, 12)
    assert_equal(pixel_bounds(clipped, 100, 100), SIMD[DType.int32, 4](14, 7, 26, 13))
    assert_equal(pixel_bounds(rect, 20, 10), SIMD[DType.int32, 4](9, 4, 20, 10))
    # Layer end and effects rasterize nothing in the uber shader.
    assert_equal(pixel_bounds(Instance.end_layer(), 100, 100), SIMD[DType.int32, 4](0))
    var eff = effect_with_fallback(V4(0, 0, 30, 30), 1.0, 0.0)
    assert_false(quad_bounds(eff).some)
    # Shadow grows by 1 + 3 sigma.
    var sh = Instance.zeroed()
    sh.rect = V4(50, 50, 20, 20)
    sh.params = V4(0, KIND_SHADOW, 4.0, 1)
    sh.clip = NO_CLIP
    var qb = quad_bounds(sh)
    assert_true(qb.some)
    assert_equal(qb.b, V4(37.0, 37.0, 83.0, 83.0))


def test_layer_bounds_intersects_clip() raises:
    var rect = Instance.zeroed()
    rect.rect = V4(10, 10, 30, 20)
    rect.clip = V4(0, 0, 25, 100)
    assert_equal(layer_bounds(rect), V4(9, 9, 25, 31))
    assert_equal(layer_bounds(Instance.end_layer()), V4(0))


def test_affine_and_turned_bounds() raises:
    var r = V4(0, 0, 10, 4)
    var id = SIMD[DType.float32, 8](1, 0, 0, 1, 5, 6, 0, 0)
    assert_equal(affine_bounds(r, id), V4(5, 6, 15, 10))
    assert_equal(affine_bounds(V4(5, 5, 1, 1), id), V4(0))
    var nanr = affine_bounds(V4(NAN, 0, 1, 1), id)
    assert_true(nanr[0] != nanr[0])
    var tb = turned_bounds(V4(-1, -1, 1, 1), 0.0, 0.0, 0.0)
    assert_equal(tb, V4(-1, -1, 1, 1))
    var inv = invert_affine_2x3(SIMD[DType.float32, 8](2, 0, 0, 4, 10, 20, 0, 0))
    assert_true(inv.ok)
    assert_equal(inv.m[0], 0.5)
    assert_equal(inv.m[3], 0.25)
    assert_equal(inv.m[4], -5.0)
    assert_equal(inv.m[5], -5.0)
    assert_false(invert_affine_2x3(SIMD[DType.float32, 8](1, 2, 2, 4, 0, 0, 0, 0)).ok)
    # A turned layer's bounds follow its rotation.
    var l = Instance.begin_layer(V4(0, 0, 10, 10), NO_CLIP, spec()).turned(1.5707964, SIMD[DType.float32, 2](5.0, 5.0))
    var lb = quad_bounds(l).b
    assert_true(abs(lb[0] - (-1.0)) < 1e-4 and abs(lb[2] - 11.0) < 1e-4)


def test_translate_moves_points_by_kind_and_keeps_open_clip() raises:
    var seg = Instance.zeroed()
    seg.rect = V4(1, 2, 10, 10)
    seg.radii = V4(3, 4, 5, 6)
    seg.params[1] = KIND_SEGMENT
    seg.clip = V4(0, 0, 50, 1e6)
    translate(seg, 10.0, 20.0)
    assert_equal(seg.rect[0], 11.0)
    assert_equal(seg.rect[1], 22.0)
    assert_equal(seg.radii, V4(13, 24, 15, 26))
    assert_equal(seg.clip, V4(10, 20, 60, 1e6))
    var tri = Instance.zeroed()
    tri.params[1] = KIND_TRIANGLE
    tri.uv = V4(7, 8, 9, 10)
    translate_geometry(tri, 1.0, 1.0)
    assert_equal(tri.uv, V4(8, 9, 9, 10))
    var p = points(tri)
    assert_true(p.uv_xy and p.radii_xy and p.radii_zw)
    assert_equal(p.xy_words_mask(), (UInt32(1) << 4) | (UInt32(1) << 5) | (UInt32(1) << 6) | (UInt32(1) << 7) | (UInt32(1) << 20) | (UInt32(1) << 21))
    var rect = Instance.zeroed()
    rect.radii = V4(3)
    translate_geometry(rect, 5.0, 5.0)
    assert_equal(rect.radii, V4(3))
    assert_equal(points(rect).xy_words_mask(), 0)
    # An axis that does not move keeps its bits (-0.0 stays -0.0).
    var z = Instance.zeroed()
    z.rect = V4(-0.0, 1, 0, 0)
    translate_geometry(z, 0.0, 2.0)
    assert_equal(bitcast_u32(z.rect[0]), bitcast_u32(Float32(-0.0)))
    assert_equal(z.rect[1], 3.0)


def test_layer_blend_mode_roundtrips_with_isolation() raises:
    var plain = Instance.begin_layer(BOUNDS, CLIP, LayerSpec.default())
    assert_false(plain.layer_isolated())
    assert_equal(plain.params[0], 0.0)
    var end = Instance.end_layer().isolated()
    assert_false(end.layer_isolated())
    assert_equal(end.params[0], 0.0)
    var blends: List[Blend] = [Blend.SourceOver, Blend.PlusLighter]
    for b in range(2):
        var blend = blends[b]
        var spec = LayerSpec.default()
        spec.blend = blend
        for mode in BlendMode.all():
            var base = Instance.begin_layer(BOUNDS, CLIP, spec).with_blend_mode(mode)
            assert_false(base.layer_isolated())
            var iso = base.isolated()
            assert_true(iso.layer_isolated())
            assert_true(iso.layer_blend() == blend)
            assert_true(iso.layer_blend_mode() == mode)
            var changed = iso.with_blend_mode(BlendMode.SrcIn)
            assert_true(changed.layer_isolated())
            assert_true(changed.layer_blend() == blend)
            assert_true(changed.layer_blend_mode() == BlendMode.SrcIn)
            iso.scale_opacity(0.5)
            assert_true(iso.layer_isolated())
            assert_true(iso.layer_blend_mode() == mode)
            var cleared = iso.with_isolated(False)
            assert_false(cleared.layer_isolated())
            assert_true(cleared.layer_blend_mode() == mode)
            assert_equal(cleared.params[0], base.params[0])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
