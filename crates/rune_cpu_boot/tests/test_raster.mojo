# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/{shade_tests,fill_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Raster tests: shader maths, clip alpha, blend rounding, PNG encoding and golden regressions.

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I motion -I core -I paint -I raster raster/test_raster.mojo
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.math import inf
from rune_paint.types import V4, U4
from rune_paint.instance import Instance, Kind, NO_CLIP, KIND_RECT, KIND_SHADOW, KIND_INSET, KIND_GRADIENT, KIND_SEGMENT
from rune_paint.pack import pack_fade
from rune_cpu_boot.shade import boxes, sd_rounded, sd_continuous, clamp01
from rune_cpu_boot.clip import Clip
from rune_cpu_boot.blend import q, steps, over_rgba, clear_pixel
from rune_cpu_boot.painter import paint
from rune_cpu_boot.fp16 import f16, f16x4, sanitize_layer_rgba, unit_opacity
from rune_cpu_boot.layers import plan_layers, HIDDEN, FLAT, RENDER
from rune_paint.layer import LayerSpec
from rune_core.blend_mode import BlendMode
from rune_cpu_boot.shade import dash_cov
from raster.png import crc32, adler32, zlib_stored, encode_png_rgba, bgra_to_rgba
from raster.golden import parse_scene, parse_hex


def outer_shadow(rect: V4, radii: V4, sigma: Float32) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.radii = radii
    i.fill = V4(1, 1, 1, 1)
    i.params = V4(0, KIND_SHADOW, sigma, 1)
    i.clip = NO_CLIP
    return i


def inset_shadow(rect: V4, radii: V4, spread: Float32, sigma: Float32, ox: Float32, oy: Float32) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.radii = radii
    i.fill = V4(1, 1, 1, 1)
    i.params = V4(spread, KIND_INSET, sigma, 1)
    i.uv = V4(ox, oy, 0, 0)
    i.clip = NO_CLIP
    return i


def rect_inst(rect: V4, fill: V4, radii: V4 = V4(0)) -> Instance:
    var i = Instance.zeroed()
    i.rect = rect
    i.radii = radii
    i.fill = fill
    i.params = V4(0, KIND_RECT, 0, 1)
    i.clip = NO_CLIP
    return i


def px(buf: List[UInt8], w: Int, x: Int, y: Int) -> SIMD[DType.uint8, 4]:
    var at = (y * w + x) * 4
    return SIMD[DType.uint8, 4](buf[at], buf[at + 1], buf[at + 2], buf[at + 3])


def test_mixed_corner_shadow_is_mirror_symmetric() raises:
    var rect = V4(20, 20, 80, 32)
    var cx = rect[0] + rect[2] * 0.5
    var cy = rect[1] + rect[3] * 0.5
    var left_tail = outer_shadow(rect, V4(4, 12, 12, 12), 2.5)
    var right_tail = outer_shadow(rect, V4(12, 4, 12, 12), 2.5)
    var dys: List[Float32] = [-18, -15, -12, 0, 12, 15, 18]
    var dxs: List[Float32] = [-43, -39, -35, -20, 0, 20, 35, 39, 43]
    for dy in dys:
        for dx in dxs:
            var a = boxes(left_tail, Kind.Shadow, cx + dx, cy + dy)[3]
            var b = boxes(right_tail, Kind.Shadow, cx - dx, cy + dy)[3]
            assert_true(abs(a - b) <= 1e-5)
    var near_small = boxes(left_tail, Kind.Shadow, cx - 38.0, cy - 14.0)[3]
    var near_large = boxes(left_tail, Kind.Shadow, cx + 38.0, cy - 14.0)[3]
    assert_true(near_small > near_large + 0.2)
    var il = inset_shadow(rect, V4(4, 12, 12, 12), 2.0, 2.5, 0.0, 2.0)
    var ir = inset_shadow(rect, V4(12, 4, 12, 12), 2.0, 2.5, 0.0, 2.0)
    var idys: List[Float32] = [-14, -10, 0, 10, 14]
    var idxs: List[Float32] = [-36, -32, -20, 0, 20, 32, 36]
    for dy in idys:
        for dx in idxs:
            var a = boxes(il, Kind.Inset, cx + dx, cy + dy)[3]
            var b = boxes(ir, Kind.Inset, cx - dx, cy + dy)[3]
            assert_true(abs(a - b) <= 1e-5)


def gaussian_blur_box(px: Float32, py: Float32, hx: Float32, hy: Float32, radii: V4, sigma: Float32) -> Float32:
    """Brute-force 2D Gaussian blur of a rounded box centred at the origin, evaluated at `p`."""
    var reach = Int(ceil_f(4.0 * sigma))
    var sub = 4
    var h = Float32(1.0) / Float32(sub)
    var inv_two_s2 = Float32(1.0) / (2.0 * sigma * sigma)
    var num = Float64(0.0)
    var den = Float64(0.0)
    from std.math import exp
    for dy in range(-reach * sub, reach * sub + 1):
        var oy = Float32(dy) * h
        var wy = exp(-Float64(oy * oy * inv_two_s2))
        for dx in range(-reach * sub, reach * sub + 1):
            var ox = Float32(dx) * h
            var w = wy * exp(-Float64(ox * ox * inv_two_s2))
            den += w
            if sd_rounded(px - ox, py - oy, hx, hy, radii) <= 0.0:
                num += w
    return Float32(num / den)


def ceil_f(x: Float32) -> Float32:
    from std.math import ceil
    return ceil(x)


def test_mixed_corner_shadow_matches_gaussian_blur_reference() raises:
    var rect = V4(20, 20, 80, 32)
    var hx = Float32(40.0)
    var hy = Float32(16.0)
    var cx = rect[0] + hx
    var cy = rect[1] + hy
    var sigma = Float32(2.0)
    var diag = Float32(0.70710677)
    var cases: List[V4] = [V4(12), V4(4, 12, 12, 12), V4(0, 12, 4, 8)]
    var outs: List[Float32] = [1.0, 2.0, 4.0]
    for radii in cases:
        var inst = outer_shadow(rect, radii, sigma)
        for corner in range(4):
            var sx = Float32(-1.0) if (corner == 0 or corner == 3) else Float32(1.0)
            var sy = Float32(-1.0) if corner < 2 else Float32(1.0)
            var r = radii[corner]
            for out in outs:
                var d = r * (1.0 - diag) - out * diag
                var pxx = sx * (hx - d)
                var pyy = sy * (hy - d)
                var got = boxes(inst, Kind.Shadow, cx + pxx, cy + pyy)[3]
                var want = gaussian_blur_box(pxx, pyy, hx, hy, radii, sigma)
                assert_true(abs(got - want) <= 0.02)


def test_clip_alpha_rejects_empty_and_inverted_fractional_clips() raises:
    var clips: List[V4] = [V4(10.4, 20.4, 10.4, 20.4), V4(10.4, 20.6, 10.4, 50.0), V4(10.6, 20.4, 10.4, 50.0)]
    var pts: List[V4] = [V4(10.4, 20.4, 0, 0), V4(10.5, 20.5, 0, 0), V4(10.5, 30.5, 0, 0)]
    for clip in clips:
        for mode in range(3):
            var inst = rect_inst(V4(0, 0, 64, 64), V4(1, 0, 0, 1))
            inst.clip = clip
            if mode == 1:
                inst.fade = pack_fade(V4(4), clip, clip)
            if mode == 2:
                inst.round_clip_corners(V4(6))
            var c = Clip.of(inst)
            for p in pts:
                assert_equal(c.alpha(p[0], p[1]), 0.0)
    var sub = rect_inst(V4(0, 0, 64, 64), V4(1, 0, 0, 1))
    sub.clip = V4(10.4, 20.4, 10.6, 20.6)
    assert_true(Clip.of(sub).alpha(10.5, 20.5) > 0.0)


def test_clip_fade_ramp_and_rounded_clip() raises:
    var inst = rect_inst(V4(0, 0, 100, 100), V4(1, 1, 1, 1))
    inst.clip = V4(0, 0, 100, 100)
    inst.fade = pack_fade(V4(10.0, 0.0, 0.0, 0.0), V4(0, 0, 100, 100), inst.clip)
    var c = Clip.of(inst)
    # Smoothstep ramp over 10 px on the left edge: 0 at the edge, 1 from 10 px in.
    assert_equal(c.alpha(0.0, 50.5), 0.0)
    assert_equal(c.alpha(10.0, 50.5), 1.0)
    var mid = c.alpha(5.0, 50.5)
    assert_true(abs(mid - 0.5) < 1e-6)
    var rounded = rect_inst(V4(0, 0, 100, 100), V4(1, 1, 1, 1))
    rounded.clip = V4(0, 0, 100, 100)
    rounded.round_clip_corners(V4(20))
    var rc = Clip.of(rounded)
    assert_equal(rc.alpha(50.5, 50.5), 1.0)
    assert_true(rc.alpha(1.5, 1.5) < 0.05)


def test_blend_rounding_matches_gpu_steps() raises:
    assert_equal(q(0.5), 0)  # ties to even
    assert_equal(q(1.5), 2)
    assert_equal(q(2.5), 2)
    assert_equal(q(254.6), 255)
    assert_equal(q(-3.0), 0)
    assert_equal(q(300.0), 255)
    assert_equal(steps(0.5), 128.0)  # 127.5 ties to even -> 128
    var buf = List[UInt8](length=4, fill=0)
    buf[0] = 100
    buf[1] = 100
    buf[2] = 100
    buf[3] = 255
    over_rgba(buf, 0, V4(0.5, 0, 0, 0.5))
    # src (steps): b=0, g=0, r=128, a=128; keep = 1 - 128/255.
    assert_equal(buf[2], q(128.0 + 100.0 * (1.0 - 128.0 / 255.0)))
    assert_equal(buf[3], 255)
    var cl = clear_pixel(V4(0.2, 0.4, 0.6, 1.0))
    assert_equal(cl, SIMD[DType.uint8, 4](153, 102, 51, 255))


def test_paint_antialiases_edges_and_blends_source_over() raises:
    var l = List[Instance]()
    l.append(rect_inst(V4(2, 2, 10, 6), V4(1, 0, 0, 1)))
    l.append(rect_inst(V4(7, 3, 8, 3), V4(0, 0, 0.5, 0.5)))
    var b = paint(l, 16, 12, V4(0, 0, 0, 1))
    assert_equal(px(b, 16, 5, 4), SIMD[DType.uint8, 4](0, 0, 255, 255))  # inside the red rect
    assert_equal(px(b, 16, 0, 0), SIMD[DType.uint8, 4](0, 0, 0, 255))  # clear
    assert_equal(px(b, 16, 15, 4), SIMD[DType.uint8, 4](0, 0, 0, 255))  # past both rects
    # Blue half-alpha over red: blue 128, red kept by 1 - 128/255.
    var over = px(b, 16, 9, 4)
    assert_equal(over[0], 128)
    assert_equal(over[3], 255)
    # Half-covered edge pixel: x = 1.5 + 1 rect starting at fractional position.
    var l2 = List[Instance]()
    l2.append(rect_inst(V4(2.5, 2, 4, 4), V4(1, 1, 1, 1)))
    var b2 = paint(l2, 10, 8, V4(0, 0, 0, 1))
    assert_equal(px(b2, 10, 2, 3)[0], 128)  # 50% coverage at the left edge pixel (127.5 -> 128)
    assert_equal(px(b2, 10, 3, 3)[0], 255)
    assert_equal(px(b2, 10, 6, 3)[0], 128)
    assert_equal(px(b2, 10, 7, 3)[0], 0)


def test_rounded_corner_coverage_and_continuous_corner() raises:
    var l = List[Instance]()
    l.append(rect_inst(V4(0, 0, 20, 20), V4(1, 1, 1, 1), V4(8)))
    var b = paint(l, 20, 20, V4(0, 0, 0, 1))
    assert_equal(px(b, 20, 0, 0)[0], 0)  # corner cut away
    assert_equal(px(b, 20, 10, 10)[0], 255)
    assert_true(px(b, 20, 1, 1)[0] < 128)
    # Continuous corner (negative radius) distance is continuous with the circular one at the edge.
    assert_true(abs(sd_continuous(10.0, 0.0, 10.0, 10.0, 4.0)) < 1e-3 or sd_continuous(10.0, 0.0, 10.0, 10.0, 4.0) <= 0.0)
    assert_true(sd_continuous(0.0, 0.0, 10.0, 10.0, 4.0) < -9.9)


def test_vertical_gradient_midpoint() raises:
    var i = Instance.zeroed()
    i.rect = V4(0, 0, 8, 10)
    i.fill = V4(1, 0, 0, 1)
    i.uv = V4(0, 0, 1, 1)
    i.params = V4(0, KIND_GRADIENT, 0, 1)
    i.clip = NO_CLIP
    var l = List[Instance]()
    l.append(i)
    var b = paint(l, 8, 10, V4(0, 0, 0, 1))
    # Row 0 centre t = 0.05, row 9 t = 0.95.
    assert_equal(px(b, 8, 4, 0)[2], q(255.0 * (1.0 - 0.05)))
    assert_equal(px(b, 8, 4, 9)[0], q(255.0 * 0.95))
    assert_true(px(b, 8, 4, 0)[2] > px(b, 8, 4, 9)[2])


def test_crc32_adler32_known_vectors() raises:
    var nine: List[UInt8] = [49, 50, 51, 52, 53, 54, 55, 56, 57]
    assert_equal(crc32(nine), 0xCBF43926)
    assert_equal(adler32(nine), 0x091E01DE)
    assert_equal(crc32(List[UInt8]()), 0)
    assert_equal(adler32(List[UInt8]()), 1)


def test_png_structure() raises:
    var rgba: List[UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 1, 2, 3, 4]
    var png = encode_png_rgba(rgba, 2, 2)
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    for k in range(8):
        assert_equal(png[k], sig[k])
    # IHDR: length 13, width 2, height 2, 8-bit RGBA.
    assert_equal(png[11], 13)
    assert_equal(png[19], 2)
    assert_equal(png[23], 2)
    assert_equal(png[24], 8)
    assert_equal(png[25], 6)
    # Ends with an IEND chunk.
    var n = len(png)
    assert_equal(png[n - 8], 0x49)
    assert_equal(png[n - 7], 0x45)
    assert_equal(png[n - 6], 0x4E)
    assert_equal(png[n - 5], 0x44)
    assert_equal(crc32(List[UInt8](png[n - 8 : n - 4])), UInt32(0xAE426082))
    # Stored blocks split at 65535 bytes.
    var big = List[UInt8](length=70000, fill=7)
    var z = zlib_stored(big)
    assert_equal(len(z), 2 + 5 + 65535 + 5 + (70000 - 65535) + 4)
    assert_equal(z[2], 0)  # not the final block
    assert_equal(bgra_to_rgba(List[UInt8](length=4, fill=1))[3], 1)


def test_golden_scenes_match_rust_reference_crc() raises:
    # Reference CRCs were produced by the real Rust `rune_cpu_boot::paint`; see golden/expected_crc32.txt.
    var expected: String
    with open("port/raster/golden_run/expected_crc32.txt", "r") as f:
        expected = f.read()
    var checked = 0
    for ln in expected.split("\n"):
        var line = String(ln)
        if line.byte_length() == 0 or line.as_bytes()[0] == 35:
            continue
        var parts = line.split(" ")
        var name = String(parts[0])
        # The file lists every scene (run all with golden/compare.py); the test checks a sample.
        var quick = name == "rects" or name == "borders" or name == "gradients" or name == "shadows" or name == "strokes" or name == "random1"
        quick = quick or name == "dashed" or name == "layers" or name == "blend_nested" or name == "dither_layers" or name == "rlayers1" or name == "rdither1"
        quick = quick or name.startswith("glyph_")
        if not quick:
            continue
        var want_len = Int(String(parts[1]))
        var want_crc = UInt32(Int(String(parts[2])))
        var text: String
        with open("port/raster/golden_run/scenes/" + name + ".scene", "r") as f:
            text = f.read()
        var scene = parse_scene(text)
        var buf = paint(scene[3], scene[0], scene[1], scene[2], scene[4], glyph_pages=scene[5])
        assert_equal(len(buf), want_len)
        assert_equal(crc32(buf), want_crc)
        checked += 1
    assert_equal(checked, 22)


def _rect(x: Float32, y: Float32, w: Float32, h: Float32, fill: V4) -> Instance:
    var i = Instance.zeroed()
    i.rect = V4(x, y, w, h)
    i.fill = fill
    i.params = V4(0.0, KIND_RECT, 0.0, 1.0)
    i.clip = NO_CLIP
    return i


def test_f16_rounds_toward_zero_and_saturates() raises:
    assert_equal(f16(1.0), 1.0)
    assert_equal(f16(1.0004884), 1.0)  # 1 + 2^-11 truncates, nearest-even would too; next is 1 + 2^-10
    assert_equal(f16(-1.0009765), -1.0)
    assert_equal(f16(70000.0), 65504.0)
    assert_equal(f16(-70000.0), -65504.0)
    assert_equal(f16(0.0), 0.0)
    assert_equal(f16(6.0e-8), 5.9604645e-8)  # subnormal: whole multiples of 2^-24
    assert_equal(sanitize_layer_rgba(V4(Float32(0.0) / Float32(0.0), 1e9, -1e9, 0.5)), V4(0.0, 65504.0, -65504.0, 0.5))
    assert_equal(unit_opacity(-0.0), 0.0)
    assert_equal(unit_opacity(2.0), 1.0)


def test_layer_plan_hidden_flat_render() raises:
    var spec = LayerSpec.default()
    var insts = List[Instance]()
    var flat = Instance.begin_layer(V4(0, 0, 10, 10), V4(0, 0, 10, 10), spec)
    insts.append(flat)
    insts.append(_rect(1, 1, 4, 4, V4(1, 0, 0, 1)))
    insts.append(Instance.end_layer())
    spec.opacity = 0.5
    insts.append(Instance.begin_layer(V4(0, 0, 10, 10), NO_CLIP, spec))
    insts.append(_rect(1, 1, 4, 4, V4(1, 0, 0, 1)))
    insts.append(Instance.end_layer())
    spec.opacity = 0.0
    insts.append(Instance.begin_layer(V4(0, 0, 10, 10), NO_CLIP, spec))
    insts.append(Instance.end_layer())
    var plan = plan_layers(insts, 32, 32)
    assert_equal(len(plan.layers), 3)
    assert_equal(plan.layers[0].show, FLAT)
    assert_equal(plan.layers[1].show, RENDER)
    assert_equal(plan.layers[2].show, HIDDEN)
    assert_equal(plan.layers[1].bounds, SIMD[DType.int32, 4](0, 0, 10, 10))


def test_layer_opacity_composites_whole_group() raises:
    # Two overlapping opaque rects in a 50% layer: where they overlap the top one covers the bottom.
    var spec = LayerSpec.default()
    spec.opacity = 0.5
    var insts = List[Instance]()
    insts.append(Instance.begin_layer(V4(0, 0, 8, 8), NO_CLIP, spec))
    insts.append(_rect(0, 0, 6, 6, V4(1, 0, 0, 1)))
    insts.append(_rect(2, 2, 6, 6, V4(0, 0, 1, 1)))
    insts.append(Instance.end_layer())
    var buf = paint(insts, 8, 8, V4(0, 0, 0, 1))
    var at = (4 * 8 + 4) * 4
    # BGRA over black: blue at 50% => B ~ 128, R 0.
    assert_equal(buf[at], 128)
    assert_equal(buf[at + 2], 0)
    var red_only = (1 * 8 + 1) * 4
    assert_equal(buf[red_only + 2], 128)
    assert_equal(buf[red_only], 0)


def test_layer_blend_mode_multiply_darkens() raises:
    var spec = LayerSpec.default()
    var insts = List[Instance]()
    insts.append(_rect(0, 0, 8, 8, V4(0.5, 0.5, 0.5, 1)))
    insts.append(Instance.begin_layer(V4(0, 0, 8, 8), NO_CLIP, spec).with_blend_mode(BlendMode.Multiply))
    insts.append(_rect(0, 0, 8, 8, V4(0.5, 0.5, 0.5, 1)))
    insts.append(Instance.end_layer())
    var buf = paint(insts, 8, 8, V4(0, 0, 0, 1))
    var at = (3 * 8 + 3) * 4
    # sRGB-space multiply of 0.5 * 0.5 = 0.25 in 8-bit steps (127.5 * 0.5 rounds to 64).
    assert_true(buf[at] >= 63 and buf[at] <= 65)


def test_dash_cov_is_periodic() raises:
    var d = V4(6.0, 4.0, 0.0, 0.0)
    # Total 100 -> 10 periods of nominal 10; the dash centre at s = 3 is fully covered, the gap at 8 is not.
    assert_equal(dash_cov(3.0, 100.0, d), 1.0)
    assert_equal(dash_cov(8.0, 100.0, d), 0.0)
    assert_equal(dash_cov(13.0, 100.0, d), 1.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
