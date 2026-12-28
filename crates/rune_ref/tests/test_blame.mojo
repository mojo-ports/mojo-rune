# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/blame_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Blame (single-pixel attribution) tests. The upstream assertions that serialize the attribution
# to JSON run against rune_ref.json.

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_ref.lib import Atlas, Frame, NO_CLIP, Primitive, Scene
from rune_ref.blame.mod import PixelAttribution, UnsupportedReason
from rune_ref.blame.scan import blame_pixel, blame_pixel_with_limit
from rune_json.parser import ParseOptions, parse_with
from rune_ref.generate import seeded
from rune_ref.json import to_string
from rune_ref.shader.sdf import F4
from rune_ref.validate import validate


def _rect(node: UInt32, source: String, rect: F4, fill: F4) -> Primitive:
    return Primitive(
        node,
        source,
        rect,
        F4(0.0),
        fill,
        F4(0.0),
        F4(0.0),
        F4(0.0),
        NO_CLIP(),
        F4(0.0),
        None,
        None,
        None,
    )


def _layer_open(node: UInt32, clip: F4, alpha: Float32, blur: Float32) -> Primitive:
    return Primitive(
        node,
        "layer_open",
        F4(0.0),
        F4(0.0),
        F4(alpha),
        F4(0.0),
        F4(0.0, 8.0, blur, 0.0),
        F4(0.0),
        clip,
        F4(0.0),
        None,
        None,
        None,
    )


def _layer_close(node: UInt32) -> Primitive:
    return Primitive(
        node,
        "layer_close",
        F4(0.0),
        F4(0.0),
        F4(0.0),
        F4(0.0),
        F4(0.0, 9.0, 0.0, 0.0),
        F4(0.0),
        NO_CLIP(),
        F4(0.0),
        None,
        None,
        None,
    )


def _tiny_atlas() -> Atlas:
    # 4x4 atlas with a translucent pixel at (0,0) and opaque pixel at (1,0).
    var data = List[UInt8](length=16, fill=0)
    data[0] = 64
    data[1] = 255
    return Atlas(4, 4, data^)


def _scene(w: UInt32, h: UInt32, clear: F4, var prims: List[Primitive]) -> Scene:
    return Scene(w, h, clear, prims^, _tiny_atlas())


def _with_params(var p: Primitive, params: F4) -> Primitive:
    p.params = params
    return p^


def test_blame_pixel_matches_full_frame_owners_and_rgba_on_flat_seeded_scenes() raises:
    for seed in range(4):
        var scene = seeded(UInt64(seed), 10)
        # Keep flat primitives only: drop layers and effect slots.
        var kept = List[Primitive]()
        for k in range(len(scene.primitives)):
            var kind = scene.primitives[k].params[1]
            if kind != 8.0 and kind != 9.0 and kind != 12.0:
                kept.append(scene.primitives[k].copy())
        scene.primitives = kept^
        assert_equal(validate(scene), "")

        var frame = Frame.new(scene.width, scene.height, True)
        frame.render(scene)
        var owners = frame.owners.value().copy()

        var y: UInt32 = 0
        while y < scene.height:
            var x: UInt32 = 0
            while x < scene.width:
                var attr = blame_pixel(scene, x, y)
                assert_true(attr.in_bounds)
                assert_true(attr.complete)
                var idx = Int(y) * Int(scene.width) + Int(x)
                if owners[idx] < 0:
                    assert_false(Bool(attr.last_contributor))
                else:
                    assert_equal(attr.last_contributor.value().index, owners[idx])
                for c in range(4):
                    assert_equal(Int(attr.resolved_rgba[c]), Int(frame.rgba[idx * 4 + c]))
                x += 3
            y += 3


def test_blame_pixel_matches_frame_owners_with_inline_scissor_layers() raises:
    var prims: List[Primitive] = [
        _rect(1, "bg", F4(0.0, 0.0, 32.0, 32.0), F4(0.2, 0.2, 0.2, 1.0)),
        _layer_open(2, F4(8.0, 8.0, 20.0, 20.0), 1.0, 0.0),
        _rect(3, "clipped_red", F4(0.0, 0.0, 32.0, 32.0), F4(0.8, 0.1, 0.1, 1.0)),
        _layer_close(2),
    ]
    var scene = _scene(32, 32, F4(0.0, 0.0, 0.0, 1.0), prims^)
    assert_equal(validate(scene), "")
    var frame = Frame.new(32, 32, True)
    frame.render(scene)
    var owners = frame.owners.value().copy()
    for y in range(32):
        for x in range(32):
            var attr = blame_pixel(scene, UInt32(x), UInt32(y))
            assert_true(attr.complete)
            var at = y * 32 + x
            if owners[at] < 0:
                assert_false(Bool(attr.last_contributor))
            else:
                assert_equal(attr.last_contributor.value().index, owners[at])


def test_blame_pixel_reports_multiple_contributors_translucent_top_and_truncation() raises:
    var glyph = _rect(2, "glyph_edge", F4(4.0, 4.0, 2.0, 1.0), F4(1.0, 1.0, 1.0, 1.0))
    glyph.params = F4(0.0, 2.0, 0.0, 1.0)
    glyph.uv = F4(0.0)
    var prims: List[Primitive] = [
        _rect(1, "bg", F4(0.0, 0.0, 16.0, 16.0), F4(0.1, 0.2, 0.3, 1.0)),
        glyph.copy(),
    ]
    var scene = _scene(16, 16, F4(0.0, 0.0, 0.0, 1.0), prims^)
    assert_equal(validate(scene), "")
    var edge = blame_pixel(scene, 4, 4)
    assert_true(edge.complete)
    assert_equal(edge.total_contributors, 2)
    assert_equal(len(edge.contributors), 2)
    assert_equal(edge.contributors[0].node, 1)
    assert_equal(edge.contributors[1].node, 2)
    assert_true(edge.translucent_top)

    # 10 stacked quads with max_contributors = 3 keeps topmost 3 and flags truncation.
    var stack_prims = List[Primitive]()
    for i in range(10):
        stack_prims.append(_rect(UInt32(i + 1), "layer", F4(0.0, 0.0, 8.0, 8.0), F4(0.1, 0.1, 0.1, 0.5)))
    var stack = _scene(8, 8, F4(0.0), stack_prims^)
    var capped = blame_pixel_with_limit(stack, 2, 2, 3)
    assert_equal(capped.total_contributors, 10)
    assert_equal(len(capped.contributors), 3)
    assert_true(capped.contributors_truncated)
    assert_equal(capped.dropped_contributors, 7)
    assert_equal(capped.contributors[0].index, 7)
    assert_equal(capped.contributors[1].index, 8)
    assert_equal(capped.contributors[2].index, 9)
    assert_equal(capped.last_contributor.value().index, 9)

    # Zero-limit still reports exact last_contributor without storing list items.
    var zero_cap = blame_pixel_with_limit(stack, 2, 2, 0)
    assert_equal(len(zero_cap.contributors), 0)
    assert_true(zero_cap.contributors_truncated)
    assert_equal(zero_cap.dropped_contributors, 10)
    assert_equal(zero_cap.last_contributor.value().index, 9)


def test_blame_pixel_explicitly_flags_blur_image_and_custom_shader_without_full_buffer() raises:
    var img = _with_params(_rect(10, "avatar", F4(10.0, 10.0, 20.0, 20.0), F4(1.0)), F4(0.0, 7.0, 0.0, 0.0))
    var backdrop = _with_params(_rect(11, "frosted", F4(10.0, 10.0, 20.0, 20.0), F4(1.0)), F4(0.0, 13.0, 0.0, 0.0))
    var shader_slot = _with_params(_rect(12, "custom_fx", F4(10.0, 10.0, 20.0, 20.0), F4(0.0)), F4(0.0, 12.0, 0.0, 0.0))
    var conic = _with_params(_rect(13, "wheel", F4(10.0, 10.0, 20.0, 20.0), F4(1.0)), F4(0.0, 11.0, 0.0, 0.0))
    conic.uv[2] = -1.0

    # 4K viewport: succeeds instantly with no 126.56 MiB owner buffer allocated.
    var prims: List[Primitive] = [
        _rect(1, "bg", F4(0.0, 0.0, 3840.0, 2160.0), F4(0.05, 0.05, 0.05, 1.0)),
        img.copy(),
        backdrop.copy(),
        shader_slot.copy(),
        conic.copy(),
        _layer_open(14, NO_CLIP(), 1.0, 4.0),
        _rect(15, "inside_blur", F4(10.0, 10.0, 20.0, 20.0), F4(0.9, 0.0, 0.0, 1.0)),
        _layer_close(14),
    ]
    var scene = _scene(3840, 2160, F4(0.0, 0.0, 0.0, 1.0), prims^)

    var hit = blame_pixel(scene, 15, 15)
    assert_true(hit.in_bounds)
    assert_false(hit.complete)
    var reasons = List[UnsupportedReason]()
    for u in range(len(hit.unsupported)):
        reasons.append(hit.unsupported[u].reason)
    assert_true(_has_reason(reasons, UnsupportedReason.Image))
    assert_true(_has_reason(reasons, UnsupportedReason.BackdropBlur))
    assert_true(_has_reason(reasons, UnsupportedReason.CustomShader))
    assert_true(_has_reason(reasons, UnsupportedReason.ConicGradient))
    assert_true(_has_reason(reasons, UnsupportedReason.LayerBlur))
    # Child inside blurred layer was skipped rather than misattributed as a flat draw.
    assert_equal(hit.last_contributor.value().node, 1)

    # Out-of-bounds pixel returns cleanly with in_bounds = false.
    var oob = blame_pixel(scene, 3840, 0)
    assert_false(oob.in_bounds)
    assert_false(oob.complete)
    assert_false(Bool(oob.last_contributor))


def _has_reason(reasons: List[UnsupportedReason], want: UnsupportedReason) -> Bool:
    for r in range(len(reasons)):
        if reasons[r] == want:
            return True
    return False


def test_blame_pixel_skips_off_pixel_blurred_and_transformed_layers() raises:
    var rotated = _layer_open(20, NO_CLIP(), 1.0, 0.0)
    rotated.turn = F4(0.3, 900.0, 900.0, 0.0)
    var prims: List[Primitive] = [
        _rect(1, "bg", F4(0.0, 0.0, 1024.0, 1024.0), F4(0.1, 0.1, 0.1, 1.0)),
        _layer_open(10, NO_CLIP(), 1.0, 4.0),
        _rect(11, "far_blur", F4(500.0, 500.0, 40.0, 40.0), F4(0.8, 0.2, 0.2, 1.0)),
        _layer_close(10),
        rotated.copy(),
        _rect(21, "far_rot", F4(880.0, 880.0, 40.0, 40.0), F4(0.2, 0.8, 0.2, 1.0)),
        _layer_close(20),
    ]
    var scene = _scene(1024, 1024, F4(0.0, 0.0, 0.0, 1.0), prims^)

    # Unrelated pixel (10, 10) stays complete with zero false unsupported flags.
    var clean = blame_pixel(scene, 10, 10)
    assert_true(clean.complete)
    assert_equal(clean.last_contributor.value().node, 1)

    # On-pixel hits still flag LayerBlur and TransformedLayer accurately.
    var on_blur = blame_pixel(scene, 520, 520)
    assert_false(on_blur.complete)
    assert_true(on_blur.unsupported[0].reason == UnsupportedReason.LayerBlur)

    var on_rot = blame_pixel(scene, 900, 900)
    assert_false(on_rot.complete)
    assert_true(on_rot.unsupported[0].reason == UnsupportedReason.TransformedLayer)


def test_blame_pixel_keeps_inline_depth_synced_on_non_finite_layer_delimiters() raises:
    # 1. Non-finite layer open inside a valid inline layer skips its matching close instead of
    #    letting the inner close pop the outer inline depth.
    var bad_open = _layer_open(2, NO_CLIP(), 1.0, 0.0)
    bad_open.fill[0] = Float32(0.0) / Float32(0.0)
    var open_prims: List[Primitive] = [
        _layer_open(1, F4(0.0, 0.0, 32.0, 32.0), 1.0, 0.0),
        bad_open.copy(),
        _rect(3, "skipped_child", F4(0.0, 0.0, 32.0, 32.0), F4(1.0, 0.0, 0.0, 1.0)),
        _layer_close(2),
        _rect(4, "after_inner", F4(0.0, 0.0, 32.0, 32.0), F4(0.0, 1.0, 0.0, 1.0)),
        _layer_close(1),
    ]
    var scene_open = _scene(32, 32, F4(0.0), open_prims^)
    var attr = blame_pixel(scene_open, 8, 8)
    assert_false(attr.complete)
    assert_equal(len(attr.unsupported), 1)
    assert_true(attr.unsupported[0].reason == UnsupportedReason.NonFinitePrimitive)
    assert_equal(Int(attr.unsupported[0].kind), 8)
    assert_equal(attr.total_contributors, 1)
    assert_equal(attr.last_contributor.value().node, 4)

    # 2. Non-finite layer close still decrements the open inline depth without UnbalancedLayer.
    var bad_close = _layer_close(1)
    bad_close.rect[0] = Float32(0.0) / Float32(0.0)
    var close_prims: List[Primitive] = [
        _layer_open(1, F4(0.0, 0.0, 16.0, 16.0), 1.0, 0.0),
        _rect(2, "inside", F4(0.0, 0.0, 16.0, 16.0), F4(0.2, 0.2, 0.2, 1.0)),
        bad_close.copy(),
        _rect(3, "outside", F4(0.0, 0.0, 32.0, 32.0), F4(0.0, 0.0, 1.0, 1.0)),
    ]
    var scene_close = _scene(32, 32, F4(0.0), close_prims^)
    var attr_close = blame_pixel(scene_close, 8, 8)
    assert_false(attr_close.complete)
    assert_equal(len(attr_close.unsupported), 1)
    assert_true(attr_close.unsupported[0].reason == UnsupportedReason.NonFinitePrimitive)
    assert_equal(Int(attr_close.unsupported[0].kind), 9)
    assert_equal(attr_close.total_contributors, 2)

    # 3. Unclosed non-finite layer open records both NonFinitePrimitive and UnbalancedLayer and stops.
    var unclosed_open = _layer_open(5, NO_CLIP(), 1.0, 0.0)
    unclosed_open.clip[0] = Float32(1.0) / Float32(0.0)
    var unclosed_prims: List[Primitive] = [
        unclosed_open.copy(),
        _rect(6, "trailing", F4(0.0, 0.0, 16.0, 16.0), F4(1.0)),
    ]
    var scene_unclosed = _scene(16, 16, F4(0.0), unclosed_prims^)
    var attr_unclosed = blame_pixel(scene_unclosed, 4, 4)
    assert_equal(attr_unclosed.total_contributors, 0)
    assert_equal(len(attr_unclosed.unsupported), 2)
    assert_true(attr_unclosed.unsupported[0].reason == UnsupportedReason.NonFinitePrimitive)
    assert_equal(Int(attr_unclosed.unsupported[0].kind), 8)
    assert_true(attr_unclosed.unsupported[1].reason == UnsupportedReason.UnbalancedLayer)
    assert_equal(Int(attr_unclosed.unsupported[1].kind), 8)

    # 4. Stray non-finite layer close at depth 0 records both NonFinitePrimitive and UnbalancedLayer.
    var stray_prims: List[Primitive] = [bad_close.copy()]
    var scene_stray = _scene(16, 16, F4(0.0), stray_prims^)
    var attr_stray = blame_pixel(scene_stray, 4, 4)
    assert_equal(len(attr_stray.unsupported), 2)
    assert_true(attr_stray.unsupported[0].reason == UnsupportedReason.NonFinitePrimitive)
    assert_equal(Int(attr_stray.unsupported[0].kind), 9)
    assert_true(attr_stray.unsupported[1].reason == UnsupportedReason.UnbalancedLayer)
    assert_equal(Int(attr_stray.unsupported[1].kind), 9)


def test_blame_pixel_rejects_non_finite_shader_output_and_guards_degenerate_uv() raises:
    # Dashed border with zero or negative dash/gap returns 0 coverage instead of NaN.
    var dash_uvs: List[F4] = [F4(0.0, 0.0, 0.0, 0.0), F4(-2.0, 4.0, 0.0, 0.0), F4(4.0, -2.0, 0.0, 0.0)]
    for u in range(len(dash_uvs)):
        var dashed = _rect(1, "dash", F4(0.0, 0.0, 16.0, 16.0), F4(1.0))
        dashed.border = F4(1.0)
        dashed.params = F4(4.0, 10.0, 0.0, 1.0)
        dashed.uv = dash_uvs[u]
        var dash_prims: List[Primitive] = [dashed^]
        var attr = blame_pixel(_scene(16, 16, F4(0.0), dash_prims^), 1, 1)
        assert_true(attr.complete)
        assert_equal(attr.total_contributors, 0)

    # Radial gradient with uv[2] > 0 and uv[3] <= 0 returns transparent instead of dividing by <= 0.
    var radial_uvs: List[F4] = [F4(8.5, 8.5, 4.0, 0.0), F4(8.5, 8.5, 4.0, -2.0)]
    for u in range(len(radial_uvs)):
        var radial = _rect(2, "radial", F4(0.0, 0.0, 16.0, 16.0), F4(1.0))
        radial.border = F4(1.0)
        radial.params = F4(0.0, 11.0, 0.0, 1.0)
        radial.uv = radial_uvs[u]
        var radial_prims: List[Primitive] = [radial^]
        var attr = blame_pixel(_scene(16, 16, F4(0.0), radial_prims^), 8, 8)
        assert_true(attr.complete)
        assert_equal(attr.total_contributors, 0)

    # Shadow cutout hole requires both uv[2] > 0 and uv[3] > 0.
    var base_shadow = _rect(3, "shadow", F4(0.0, 0.0, 16.0, 16.0), F4(0.5, 0.5, 0.5, 1.0))
    base_shadow.params = F4(0.0, 1.0, 2.0, 0.0)
    var base_prims: List[Primitive] = [base_shadow.copy()]
    var expected = blame_pixel(_scene(16, 16, F4(0.0), base_prims^), 8, 8)
    assert_equal(expected.total_contributors, 1)
    var shadow_uvs: List[F4] = [F4(2.0, 2.0, 8.0, 0.0), F4(2.0, 2.0, 8.0, -4.0)]
    for u in range(len(shadow_uvs)):
        var shadow = base_shadow.copy()
        shadow.uv = shadow_uvs[u]
        var shadow_prims: List[Primitive] = [shadow^]
        var attr = blame_pixel(_scene(16, 16, F4(0.0), shadow_prims^), 8, 8)
        assert_true(attr.complete)
        assert_true(attr.resolved_rgba == expected.resolved_rgba)
        assert_true(attr.contributors[0].premul_rgba == expected.contributors[0].premul_rgba)

    # Finite inputs that overflow shader output to +Inf are recorded as NonFinitePrimitive
    # instead of poisoning contributor JSON with non-finite floats.
    var overflow = _rect(4, "overflow", F4(0.0, 0.0, 16.0, 16.0), F4(Float32.max_finite, 0.0, 0.0, 1.0))
    overflow.border = F4(Float32.max_finite, 0.0, 0.0, 0.0)
    overflow.params = F4(16.0, 0.0, 0.0, 1.0)
    var overflow_prims: List[Primitive] = [overflow^]
    var attr_o = blame_pixel(_scene(16, 16, F4(0.0), overflow_prims^), 8, 8)
    assert_false(attr_o.complete)
    assert_equal(attr_o.total_contributors, 0)
    assert_equal(len(attr_o.contributors), 0)
    assert_equal(len(attr_o.unsupported), 1)
    assert_true(attr_o.unsupported[0].reason == UnsupportedReason.NonFinitePrimitive)
    assert_equal(Int(attr_o.unsupported[0].kind), 0)
    var encoded = to_string(attr_o)
    assert_false("NaN" in encoded)
    assert_false("Infinity" in encoded)
    _ = parse_with(List[UInt8](encoded.as_bytes()), ParseOptions())

    # Atlas::load uses checked arithmetic and out-of-range glyph UVs stay silent.
    var huge_data = List[UInt8]()
    huge_data.append(255)
    var huge_atlas = Atlas(UInt32.max, UInt32.max, huge_data^)
    assert_equal(huge_atlas.load(0, 0), 1.0)
    assert_equal(huge_atlas.load(-1, 0), 0.0)
    assert_equal(huge_atlas.load(Int32.max, Int32.max), 0.0)
    var glyph = _rect(5, "glyph", F4(0.0, 0.0, 8.0, 8.0), F4(1.0))
    glyph.params = F4(0.0, 2.0, 0.0, 1.0)
    glyph.uv = F4(3e9, 3e9, 4.0, 4.0)
    var glyph_prims: List[Primitive] = [glyph^]
    var glyph_attr = blame_pixel(_scene(16, 16, F4(0.0), glyph_prims^), 2, 2)
    assert_true(glyph_attr.complete)
    assert_equal(glyph_attr.total_contributors, 0)


def test_blame_pixel_tracks_off_viewport_blurred_layer_growth_and_huge_target_edges() raises:
    # Off-viewport shadow grows by 1 + 3 * 5 = 16 px (right edge -20 -> -4), then the layer
    # blur pad (1 + 3 * 2 = 7 px) reaches x = 3.0, covering pixel (1, 20) (center 1.5).
    var shadow = _with_params(_rect(11, "offscreen_shadow", F4(-30.0, 10.0, 10.0, 20.0), F4(1.0)), F4(0.0, 1.0, 5.0, 0.0))
    var blur_prims: List[Primitive] = [_layer_open(10, NO_CLIP(), 1.0, 2.0), shadow^, _layer_close(10)]
    var blur_scene = _scene(64, 64, F4(0.0), blur_prims^)
    var hit = blame_pixel(blur_scene, 1, 20)
    assert_false(hit.complete)
    assert_equal(len(hit.unsupported), 1)
    assert_true(hit.unsupported[0].reason == UnsupportedReason.LayerBlur)
    assert_true(blame_pixel(blur_scene, 20, 20).complete)

    # Nested layer delimiters (kinds 8 and 9) and empty-clipped children do not trigger a hit.
    var clipped_empty = _rect(22, "empty", F4(0.0, 0.0, 10.0, 10.0), F4(1.0))
    clipped_empty.clip = F4(0.0)
    var empty_prims: List[Primitive] = [
        _layer_open(20, NO_CLIP(), 1.0, 2.0),
        _layer_open(21, NO_CLIP(), 1.0, 0.0),
        _layer_close(21),
        clipped_empty^,
        _layer_close(20),
    ]
    var empty_blur = _scene(64, 64, F4(0.0), empty_prims^)
    assert_true(blame_pixel(empty_blur, 1, 1).complete)

    # Visible affine layer beyond i32::MAX still projects via exact f32 target_edges.
    var affine_open = _with_params(_layer_open(30, NO_CLIP(), 1.0, 0.0), F4(0.0, 8.0, 0.0, 3.0))
    affine_open.border = F4(1e-8, 0.0, 0.0, 1.0)
    var far_child = _rect(31, "far_child", F4(3_000_000_000.0, 10.0, 200_000_000.0, 20.0), F4(1.0))
    far_child.clip = F4(-4e9, -4e9, 4e9, 4e9)
    var affine_prims: List[Primitive] = [affine_open^, far_child^, _layer_close(30)]
    var affine_scene = _scene(64, 64, F4(0.0), affine_prims^)
    var affine_hit = blame_pixel(affine_scene, 31, 20)
    assert_false(affine_hit.complete)
    assert_equal(len(affine_hit.unsupported), 1)
    assert_true(affine_hit.unsupported[0].reason == UnsupportedReason.TransformedLayer)
    assert_true(blame_pixel(affine_scene, 21, 20).complete)


def test_blame_pixel_off_viewport_blur_respects_nested_layer_clips() raises:
    # A visible rect inside a completely clipped nested layer must not trigger a false LayerBlur.
    var empty_nested_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(0.0), 1.0, 0.0),
        _rect(3, "hidden", F4(0.0, 0.0, 32.0, 32.0), F4(1.0)),
        _layer_close(2),
        _layer_close(1),
    ]
    assert_true(blame_pixel(_scene(64, 64, F4(0.0), empty_nested_prims^), 10, 10).complete)

    # Disjoint nested clips yield an empty intersection and skip the inner rect.
    var disjoint_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(-100.0, -100.0, -50.0, -50.0), 1.0, 0.0),
        _layer_open(3, F4(-10.0, -10.0, 10.0, 10.0), 1.0, 0.0),
        _rect(4, "disjoint", F4(-5.0, 10.0, 10.0, 10.0), F4(1.0)),
        _layer_close(3),
        _layer_close(2),
        _layer_close(1),
    ]
    assert_true(blame_pixel(_scene(64, 64, F4(0.0), disjoint_prims^), 1, 15).complete)

    # Partial nested clip trims the child away from the viewport; popping restores the outer
    # clip so a subsequent off-viewport sibling within blur reach (pad = 7) still flags LayerBlur.
    var partial_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(-100.0, -100.0, -50.0, -50.0), 1.0, 0.0),
        _rect(3, "trimmed", F4(-60.0, -60.0, 58.0, 80.0), F4(1.0)),
        _layer_close(2),
        _layer_close(1),
    ]
    assert_true(blame_pixel(_scene(64, 64, F4(0.0), partial_prims^), 1, 10).complete)

    var sibling_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(-100.0, -100.0, -50.0, -50.0), 1.0, 0.0),
        _rect(3, "trimmed", F4(-60.0, -60.0, 58.0, 80.0), F4(1.0)),
        _layer_close(2),
        _rect(4, "sibling", F4(-4.0, 10.0, 2.0, 20.0), F4(1.0)),
        _layer_close(1),
    ]
    var sib_hit = blame_pixel(_scene(64, 64, F4(0.0), sibling_prims^), 1, 20)
    assert_false(sib_hit.complete)
    assert_true(sib_hit.unsupported[0].reason == UnsupportedReason.LayerBlur)

    # Nested transformed layer with a finite parent-space clip is bounded conservatively by that
    # clip rather than intersecting its local-space child with the parent-space clip.
    var rotated = _layer_open(2, F4(-10.0, 0.0, 0.0, 40.0), 1.0, 0.0)
    rotated.turn = F4(1.5707964, -10.0, 20.0, 0.0)
    var nested_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        rotated^,
        _rect(3, "local_child", F4(-20.0, 10.0, 10.0, 10.0), F4(1.0)),
        _layer_close(2),
        _layer_close(1),
    ]
    var nested_rot = _scene(64, 64, F4(0.0), nested_prims^)
    var rot_hit = blame_pixel(nested_rot, 1, 15)
    assert_false(rot_hit.complete)
    assert_true(rot_hit.unsupported[0].reason == UnsupportedReason.LayerBlur)
    assert_true(blame_pixel(nested_rot, 40, 15).complete)


def test_blame_pixel_off_viewport_blur_skips_non_finite_nested_layers() raises:
    # Non-finite nested layer open is skipped together with its subtree (no false LayerBlur).
    for mutate in range(2):
        var bad_open = _layer_open(2, NO_CLIP(), 1.0, 0.0)
        if mutate == 0:
            bad_open.fill[0] = Float32(0.0) / Float32(0.0)
        else:
            bad_open.clip[0] = Float32(0.0) / Float32(0.0)
        var prims: List[Primitive] = [
            _layer_open(1, NO_CLIP(), 1.0, 2.0),
            bad_open^,
            _rect(3, "inside_bad", F4(0.0, 0.0, 32.0, 32.0), F4(1.0)),
            _layer_close(2),
            _layer_close(1),
        ]
        assert_true(blame_pixel(_scene(64, 64, F4(0.0), prims^), 10, 10).complete)

    # Non-finite leaf inside an empty-clipped nested layer is skipped with its enclosing layer.
    var bad_leaf = _rect(3, "nan_leaf", F4(Float32(0.0) / Float32(0.0), 0.0, 10.0, 10.0), F4(1.0))
    var clipped_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(0.0), 1.0, 0.0),
        bad_leaf.copy(),
        _layer_close(2),
        _layer_close(1),
    ]
    assert_true(blame_pixel(_scene(64, 64, F4(0.0), clipped_prims^), 10, 10).complete)

    # Non-finite leaf inside a far finite nested clip stays bounded by that clip.
    var far_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(-100.0, -100.0, -50.0, -50.0), 1.0, 0.0),
        bad_leaf.copy(),
        _layer_close(2),
        _layer_close(1),
    ]
    assert_true(blame_pixel(_scene(64, 64, F4(0.0), far_prims^), 10, 10).complete)

    # Reachable unclipped non-finite leaf conservatively reports LayerBlur.
    var unclipped_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        bad_leaf^,
        _layer_close(1),
    ]
    var hit = blame_pixel(_scene(64, 64, F4(0.0), unclipped_prims^), 10, 10)
    assert_false(hit.complete)
    assert_true(hit.unsupported[0].reason == UnsupportedReason.LayerBlur)

    # Non-finite nested close still pops the enclosing clip without falsely flagging empty scopes,
    # and leaves a subsequent reachable sibling able to flag LayerBlur.
    var bad_close = _layer_close(2)
    bad_close.rect[0] = Float32(0.0) / Float32(0.0)
    var close_only_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(-100.0, -100.0, -50.0, -50.0), 1.0, 0.0),
        bad_close.copy(),
        _layer_close(1),
    ]
    assert_true(blame_pixel(_scene(64, 64, F4(0.0), close_only_prims^), 1, 20).complete)

    var sibling_prims: List[Primitive] = [
        _layer_open(1, NO_CLIP(), 1.0, 2.0),
        _layer_open(2, F4(-100.0, -100.0, -50.0, -50.0), 1.0, 0.0),
        bad_close^,
        _rect(4, "sibling", F4(-4.0, 10.0, 2.0, 20.0), F4(1.0)),
        _layer_close(1),
    ]
    var sib_hit = blame_pixel(_scene(64, 64, F4(0.0), sibling_prims^), 1, 20)
    assert_false(sib_hit.complete)
    assert_true(sib_hit.unsupported[0].reason == UnsupportedReason.LayerBlur)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
