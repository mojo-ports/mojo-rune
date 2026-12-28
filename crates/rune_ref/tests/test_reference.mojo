# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/tests/reference.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Reference-oracle regression tests: metamorphic invariants, pixel expectations and validate gates.
# `canonical_hashes` reads goldens.json from the upstream tree; run from the repo root.

from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_ref.lib import Atlas, Frame, NO_CLIP, Primitive, Scene
from rune_ref.compare import compare
from rune_ref.generate import dashed, scene as gen_scene, seeded, translate
from rune_ref.shader.sdf import F4
from rune_ref.validate import validate


def _render(s: Scene) raises -> Frame:
    assert_equal(validate(s), "")
    var f = Frame.new(s.width, s.height, True)
    f.render(s)
    return f^


def _next_u64(mut state: UInt64) -> UInt64:
    state = state + UInt64(0x9E37_79B9_7F4A_7C15)
    var z = state
    z = (z ^ (z >> 30)) * UInt64(0xBF58_476D_1CE4_E5B9)
    z = (z ^ (z >> 27)) * UInt64(0x94D0_49BB_1331_11EB)
    return z ^ (z >> 31)


def _empty_records() -> List[List[UInt8]]:
    var none = List[List[UInt8]]()
    return none^


def _zero_record() -> List[List[UInt8]]:
    var recs = List[List[UInt8]]()
    recs.append(List[UInt8](length=32, fill=0))
    return recs^


def _px(f: Frame, x: Int, y: Int) -> SIMD[DType.uint8, 4]:
    var i = (y * Int(f.width) + x) * 4
    return SIMD[DType.uint8, 4](f.rgba[i], f.rgba[i + 1], f.rgba[i + 2], f.rgba[i + 3])


def _slice_eq(a: List[UInt8], a_start: Int, b: List[UInt8], b_start: Int, n: Int) -> Bool:
    for k in range(n):
        if a[a_start + k] != b[b_start + k]:
            return False
    return True


def _bytes_eq(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    return _slice_eq(a, 0, b, 0, len(a))


def _owners_eq(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for k in range(len(a)):
        if a[k] != b[k]:
            return False
    return True


def _plain(kind: Float32) -> Primitive:
    return Primitive(
        1,
        "test",
        F4(0.0, 0.0, 16.0, 16.0),
        F4(0.0),
        F4(0.0),
        F4(0.0),
        F4(0.0, kind, 0.0, 1.0),
        F4(0.0),
        NO_CLIP(),
        F4(0.0),
        None,
        None,
        None,
    )


def _layer(kind: Float32, blur: Float32) -> Primitive:
    var is_close = kind == 9.0
    var rect = F4(0.0) if is_close else F4(0.0, 0.0, 8.0, 8.0)
    var alpha: Float32 = 0.0 if is_close else 1.0
    return Primitive(
        1,
        "layer",
        rect,
        F4(0.0),
        F4(0.0, 0.0, 0.0, alpha),
        F4(0.0),
        F4(0.0, kind, blur, 0.0),
        F4(0.0),
        NO_CLIP(),
        F4(0.0),
        None,
        None,
        None,
    )


def _with_prims(base: Scene, var prims: List[Primitive]) -> Scene:
    var s = base.copy()
    s.primitives = prims^
    return s^


def _one(var p: Primitive) -> List[Primitive]:
    var out = List[Primitive]()
    out.append(p^)
    return out^


def _black(w: UInt32, h: UInt32) raises -> Scene:
    var s = gen_scene(_empty_records())
    s.width = w
    s.height = h
    s.clear = F4(0.0, 0.0, 0.0, 1.0)
    return s^


def test_metamorphic() raises:
    for seed in range(128):
        var state = UInt64(seed) ^ UInt64(0x7265_665F_6D65_7461)
        var length = Int(_next_u64(state) % 8)
        var records = List[List[UInt8]]()
        for _ in range(length):
            var rec = List[UInt8]()
            for _ in range(32):
                rec.append(UInt8(_next_u64(state) & 0xFF))
            records.append(rec^)
        var scene = gen_scene(records)
        var original = _render(scene)
        var shifted = scene.copy()
        shifted.width += 4
        shifted.height += 6
        translate(shifted, 4.0, 6.0)
        var actual = _render(shifted)
        var row = Int(scene.width) * 4
        for y in range(Int(scene.height)):
            var start = ((y + 6) * Int(shifted.width) + 4) * 4
            assert_true(_slice_eq(original.rgba, y * row, actual.rgba, start, row))

        # Transparent primitives preserve both bytes and provenance.
        var transparent = scene.copy()
        for k in range(len(scene.primitives)):
            var p = scene.primitives[k].copy()
            p.fill = F4(0.0)
            p.border = F4(0.0)
            if p.params[1] == 4.0:
                p.uv = F4(0.0)
            transparent.primitives.append(p^)
        var actual_t = _render(transparent)
        assert_true(_bytes_eq(original.rgba, actual_t.rgba))
        assert_true(_owners_eq(original.owners.value(), actual_t.owners.value()))

        # Full viewport clip equals no clip at all pixel centres, including edges.
        var full = scene.copy()
        for k in range(len(full.primitives)):
            full.primitives[k].clip = NO_CLIP()
            full.primitives[k].fade = F4(0.0)
        var unclipped = _render(full)
        for k in range(len(full.primitives)):
            full.primitives[k].clip = F4(0.0, 0.0, 64.0, 64.0)
        assert_true(_bytes_eq(unclipped.rgba, _render(full).rgba))

        # Two independently generated groups separated by hard clips cannot interact.
        var disjoint = scene.copy()
        for k in range(len(disjoint.primitives)):
            disjoint.primitives[k].clip = F4(0.0, 0.0, 31.0, 64.0)
            disjoint.primitives[k].fade = F4(0.0)
        var left_count = len(disjoint.primitives)
        for k in range(len(scene.primitives)):
            var p = scene.primitives[k].copy()
            p.rect[0] += 32.0
            p.clip = F4(32.0, 0.0, 64.0, 64.0)
            p.fade = F4(0.0)
            disjoint.primitives.append(p^)
        var a = _render(disjoint)
        # Rotate left by `left_count`: the right-hand group comes first.
        var rotated = List[Primitive]()
        for k in range(left_count, len(disjoint.primitives)):
            rotated.append(disjoint.primitives[k].copy())
        for k in range(left_count):
            rotated.append(disjoint.primitives[k].copy())
        disjoint.primitives = rotated^
        assert_true(_bytes_eq(a.rgba, _render(disjoint).rgba))


def test_provenance_and_diff_name_the_source() raises:
    var s = gen_scene(_zero_record())
    s.primitives[0].rect = F4(2.0, 2.0, 10.0, 10.0)
    s.primitives[0].fill = F4(1.0)
    var f = _render(s)
    var hit = f.blame(s, 5, 5)
    assert_true(Bool(hit))
    assert_equal(s.primitives[hit.value()].source, "generated/0")
    assert_false(Bool(f.blame(s, 63, 63)))
    var bad = f.rgba.copy()
    bad[(5 * 64 + 5) * 4] = 0
    var diff = compare(s, f, bad, 2)
    assert_equal(diff.outlier_pixels, 1)
    assert_true(Bool(diff.first))
    assert_equal(diff.first.value().node.value(), UInt32(1))


def test_canonical_hashes() raises:
    # Path is relative to the repo root, where `pixi run` starts.
    var text = Path("upstream/src/crates/rune-ref/goldens.json").read_text()
    var bytes = List[UInt8]()
    for b in text.as_bytes():
        bytes.append(b)
    var doc = node_to_value(parse_with(bytes, ParseOptions()), 0)
    assert_true(doc.is_array())
    assert_true(doc.len() > 0)
    for n in range(doc.len()):
        var entry = doc.index(n).value().copy()
        var seed = entry.index(0).value().copy().as_u64().value()
        var want = entry.index(1).value().copy().as_str().value()
        assert_equal(_render(seeded(seed, 8)).hash(), want)


def test_dashed_rings_translate_and_stay_inside_their_ring() raises:
    for seed in range(32):
        var scene = dashed(UInt64(seed), 8)
        var original = _render(scene)
        var shifted = scene.copy()
        shifted.width += 4
        shifted.height += 6
        translate(shifted, 4.0, 6.0)
        var actual = _render(shifted)
        for y in range(64):
            var a = y * 256
            var b = ((y + 6) * 68 + 4) * 4
            assert_true(_slice_eq(original.rgba, a, actual.rgba, b, 256))
        # Dashes only ever take coverage away from the solid ring.
        for k in range(len(scene.primitives)):
            var one = scene.copy()
            one.primitives = _one(scene.primitives[k].copy())
            var dashed_frame = _render(one)
            one.primitives[0].params[1] = 4.0
            one.primitives[0].uv = one.primitives[0].border
            one.primitives[0].border = one.primitives[0].fill
            one.primitives[0].fill = F4(0.0)
            var solid = _render(one)
            var d_owners = dashed_frame.owners.value().copy()
            var s_owners = solid.owners.value().copy()
            for n in range(len(d_owners)):
                assert_true(d_owners[n] < 0 or s_owners[n] >= 0)


def test_effect_slots_are_accepted_and_draw_nothing() raises:
    for seed in range(16):
        var scene = seeded(UInt64(seed), 8)
        var slotted = scene.copy()
        var n = len(scene.primitives) - 1
        while n >= 0:
            var slot = scene.primitives[n].copy()
            slot.source = "effect/" + String(n)
            slot.fill = F4(0.0, 0.0, 0.0, 1.0)
            slot.border = F4(0.0)
            slot.params = F4(0.0, 12.0, 6.0, 1.0)
            slot.uv = F4(0.0)
            if n % 3 == 0:
                slot.rect[2] = 0.0
            slotted.primitives.insert(n, slot^)
            n -= 1
        var a = _render(scene)
        var b = _render(slotted)
        assert_true(_bytes_eq(a.rgba, b.rgba))
        var owners = b.owners.value().copy()
        for k in range(len(owners)):
            if owners[k] >= 0:
                assert_true(slotted.primitives[owners[k]].params[1] != 12.0)


def _glyph_frame(angle: Float32, clip: F4) raises -> Frame:
    var s = gen_scene(_empty_records())
    for k in range(len(s.atlas.data)):
        s.atlas.data[k] = 0
    for y in range(1, 5):
        for x in range(1, 5):
            s.atlas.data[y * 32 + x] = 255
    var p = gen_scene(_zero_record()).primitives[0].copy()
    p.rect = F4(20.0, 20.0, 16.0, 16.0)
    p.radii = F4(0.0)
    p.fill = F4(1.0)
    p.params = F4(angle, 2.0, 0.0, 1.0)
    p.uv = F4(1.0, 1.0, 0.0, 0.0)
    p.clip = clip
    s.primitives.append(p^)
    return _render(s)


def _lit(f: Frame, x: Int, y: Int) -> Bool:
    return f.rgba[(y * 64 + x) * 4] == 255


def test_glyph_rotation_turns_clockwise_and_clips_on_screen() raises:
    # Only the glyph's top-left 4x4 texels are lit. On screen (y down), a positive quarter turn
    # carries them clockwise to the top-right and a negative one to the bottom-left.
    var cw = _glyph_frame(1.5707964, NO_CLIP())
    var ccw = _glyph_frame(-1.5707964, NO_CLIP())
    assert_false(_bytes_eq(cw.rgba, ccw.rgba))
    assert_true(_lit(cw, 34, 21) and not _lit(cw, 21, 34) and not _lit(cw, 21, 21))
    assert_true(_lit(ccw, 21, 34) and not _lit(ccw, 34, 21) and not _lit(ccw, 21, 21))
    # The clip keeps the screen's right half, where the turned texels land.
    var clipped = _glyph_frame(1.5707964, F4(28.0, NO_CLIP()[1], NO_CLIP()[2], NO_CLIP()[3]))
    assert_true(_lit(clipped, 34, 21) and not _lit(clipped, 21, 34))


def test_validate_rejects_layers_it_cannot_render() raises:
    var base = gen_scene(_empty_records())
    var open8 = _layer(8.0, 0.0)
    var close9 = _layer(9.0, 0.0)
    var ok1 = _with_prims(base, [open8.copy(), close9.copy()])
    assert_equal(validate(ok1), "")
    assert_true(validate(_with_prims(base, _one(close9.copy()))) != "")
    assert_true(validate(_with_prims(base, _one(open8.copy()))) != "")
    var malformed = _layer(8.0, 0.0)
    malformed.params[3] = 2.0
    assert_true(validate(_with_prims(base, [malformed^, close9.copy()])) != "")
    var turned = _layer(8.0, 0.0)
    turned.turn = F4(0.4, 4.0, 4.0, 0.0)
    assert_equal(validate(_with_prims(base, [turned.copy(), close9.copy()])), "")
    # A turned subtree never opens a cache, so a turned cache record is malformed.
    turned.params[3] = 1.0
    assert_true(validate(_with_prims(base, [turned^, close9.copy()])) != "")
    # The CPU compositor has no layer blur, so a blurred layer would render unblurred.
    assert_true(validate(_with_prims(base, [_layer(8.0, 2.0), close9.copy()])) != "")
    # Each nested scope holds a full-frame buffer while it renders, so nesting is bounded.
    var deep = List[Primitive]()
    for _ in range(1000):
        deep.append(_layer(8.0, 0.0))
    for _ in range(1000):
        deep.append(_layer(9.0, 0.0))
    assert_true(validate(_with_prims(base, deep^)) != "")


def test_validate_accepts_continuous_corners_and_rejects_unimplemented_kinds() raises:
    var base = gen_scene(_empty_records())
    var rect = gen_scene(_zero_record()).primitives[0].copy()
    rect.params = F4(0.0, 0.0, 0.0, 1.0)
    rect.rect = F4(4.0, 4.0, 24.0, 24.0)
    rect.radii = F4(-6.0)
    rect.fill = F4(0.8, 0.2, 0.1, 1.0)
    rect.border = F4(0.0)
    rect.clip = F4(2.0, 2.0, 30.0, 30.0)
    rect.clip_radii = F4(-4.0, -4.0, 0.0, -4.0)
    assert_equal(validate(_with_prims(base, _one(rect.copy()))), "")

    # Mixed positive and negative clip radii cannot be packed and are rejected.
    var mixed = rect.copy()
    mixed.clip_radii = F4(-4.0, 4.0, 0.0, 0.0)
    assert_true(validate(_with_prims(base, _one(mixed^))) != "")

    # Kinds 7 (image) and 13 (backdrop blur) are not implemented here.
    var kinds: List[Float32] = [7.0, 13.0]
    for k in range(len(kinds)):
        var unsupported = rect.copy()
        unsupported.params[1] = kinds[k]
        assert_true(validate(_with_prims(base, _one(unsupported^))) != "")


def test_banded_rects_and_shadows_rasterize_only_their_window() raises:
    var scene = _black(64, 64)
    # Full 40x40 border ring at (12, 12) vs four non-overlapping bands around the inner 20x20 hole.
    var whole = _plain(0.0)
    whole.rect = F4(12.0, 12.0, 40.0, 40.0)
    whole.radii = F4(4.0)
    whole.border = F4(0.8, 0.4, 0.2, 1.0)
    whole.params = F4(3.0, 0.0, 0.0, 1.0)

    var banded_ring = scene.copy()
    var qx0: Float32 = -1.0
    var qy0: Float32 = -1.0
    var qx1: Float32 = 41.0
    var qy1: Float32 = 41.0
    var hx0: Float32 = 10.0
    var hy0: Float32 = 10.0
    var hx1: Float32 = 30.0
    var hy1: Float32 = 30.0
    var bands = List[F4]()
    bands.append(F4(qx0, qy0, qx1, hy0))
    bands.append(F4(qx0, hy0, hx0, hy1))
    bands.append(F4(hx1, hy0, qx1, hy1))
    bands.append(F4(qx0, hy1, qx1, qy1))
    for idx in range(len(bands)):
        var band = whole.copy()
        band.node = UInt32(idx + 1)
        var b = bands[idx]
        band.uv = F4(b[0], b[1], -b[2], b[3])
        banded_ring.primitives.append(band^)
    scene.primitives = _one(whole.copy())
    var expected = _render(scene)
    var actual = _render(banded_ring)
    assert_true(_bytes_eq(expected.rgba, actual.rgba))

    # A single banded shadow must leave pixels outside its band window untouched (even inside the rect).
    var sh = _plain(1.0)
    sh.rect = F4(12.0, 12.0, 40.0, 40.0)
    sh.radii = F4(4.0)
    sh.fill = F4(0.0, 0.0, 0.8, 0.8)
    sh.params = F4(0.0, 1.0, 3.0, 1.0)
    sh.uv = F4(-10.0, -10.0, -50.0, 8.0)
    var top_only = _render(_with_prims(scene, _one(sh^)))
    var top_px = _px(top_only, 32, 15)
    var bottom_px = _px(top_only, 32, 48)
    assert_true(top_px[2] > 50)
    assert_true(bottom_px == SIMD[DType.uint8, 4](0, 0, 0, 255))


def test_segments_and_triangles_render_and_translate() raises:
    var scene = _black(48, 48)

    var seg_round = _plain(5.0)
    seg_round.rect = F4(4.0, 4.0, 20.0, 12.0)
    seg_round.radii = F4(8.0, 8.0, 20.0, 12.0)
    seg_round.fill = F4(1.0, 0.0, 0.0, 1.0)
    seg_round.params = F4(1.5, 5.0, 1.0, 1.0)

    var seg_butt = _plain(5.0)
    seg_butt.node = 2
    seg_butt.rect = F4(24.0, 4.0, 18.0, 12.0)
    seg_butt.radii = F4(28.0, 10.0, 38.0, 10.0)
    seg_butt.fill = F4(0.0, 1.0, 0.0, 1.0)
    seg_butt.params = F4(0.25, 5.0, 0.0, 1.0)

    # Two right triangles forming a 16x16 square [8..24, 20..36] with a shared diagonal (hard edge).
    var tri_a = _plain(6.0)
    tri_a.node = 3
    tri_a.rect = F4(8.0, 20.0, 16.0, 16.0)
    tri_a.radii = F4(8.0, 20.0, 24.0, 20.0)
    tri_a.uv = F4(24.0, 36.0, 0.0, 0.0)
    tri_a.fill = F4(0.0, 0.0, 0.5, 0.5)
    tri_a.params = F4(3.0, 6.0, 0.0, 1.0)

    var tri_b = _plain(6.0)
    tri_b.node = 4
    tri_b.rect = F4(8.0, 20.0, 16.0, 16.0)
    tri_b.radii = F4(8.0, 20.0, 24.0, 36.0)
    tri_b.uv = F4(8.0, 36.0, 0.0, 0.0)
    tri_b.fill = F4(0.0, 0.0, 0.5, 0.5)
    tri_b.params = F4(6.0, 6.0, 0.0, 1.0)

    var prims: List[Primitive] = [seg_round.copy(), seg_butt.copy(), tri_a.copy(), tri_b.copy()]
    scene.primitives = prims^
    var frame = _render(scene)

    # Every interior pixel of the square, including the shared diagonal, is painted exactly once at
    # 0.5 linear blue (sRGB ~188), with no crack and no double-blend seam.
    for y in range(22, 34):
        for x in range(10, 22):
            var px = _px(frame, x, y)
            var d = Int(px[2]) - 188
            assert_true(d <= 1 and d >= -1)

    # Translation invariance shifts segment endpoints and triangle vertices with the scene.
    var shifted = scene.copy()
    shifted.width += 5
    shifted.height += 3
    translate(shifted, 5.0, 3.0)
    var actual = _render(shifted)
    var row = 48 * 4
    for y in range(48):
        var start = ((y + 3) * 53 + 5) * 4
        assert_true(_slice_eq(frame.rgba, y * row, actual.rgba, start, row))


def test_inset_shadow_supports_negative_spread_and_keeps_square_corners_square() raises:
    var scene = _black(48, 48)
    var inset = _plain(3.0)
    inset.rect = F4(8.0, 8.0, 32.0, 32.0)
    inset.radii = F4(0.0)
    inset.fill = F4(1.0)
    # Sharp inset shadow shifted down by 6 px with negative spread -4 px: corners stay square.
    inset.params = F4(-4.0, 3.0, 0.0, 1.0)
    inset.uv = F4(0.0, 6.0, 0.0, 0.0)
    scene.primitives = _one(inset^)
    var frame = _render(scene)
    assert_true(_px(frame, 24, 8) == SIMD[DType.uint8, 4](255, 255, 255, 255))
    assert_true(_px(frame, 8, 39) == SIMD[DType.uint8, 4](0, 0, 0, 255))
    assert_true(_px(frame, 39, 39) == SIMD[DType.uint8, 4](0, 0, 0, 255))


def test_effect_slots_with_nonzero_mark_validate_and_draw_nothing() raises:
    var scene = _black(64, 64)
    var slot = _plain(12.0)
    slot.rect = F4(4.0, 4.0, 24.0, 24.0)
    slot.fill = F4(0.0, 0.0, 0.0, 1.0)
    # Real `EffectSite::mark` payload: low/high 16-bit halves in `border[0..2]`.
    slot.border = F4(Float32(0x5678), Float32(0x1234), 0.0, 0.0)
    slot.params = F4(1.0, 12.0, 8.0, 2.0)
    slot.uv = F4(-12.5, 42.0, 0.75, 100.0)
    scene.primitives = _one(slot^)
    var frame = _render(scene)
    var owners = frame.owners.value().copy()
    for k in range(len(owners)):
        assert_true(owners[k] < 0)


def test_uncached_and_turned_layers_expand_to_children_and_offscreen_upright_content() raises:
    var scene = _black(48, 48)

    # Uncached opacity-0.5 layer with empty initial rect [20, 20, 0, 0] containing a rect: it must
    # expand to include the child rect (matching `layers.rs`).
    var open = _layer(8.0, 0.0)
    open.rect = F4(20.0, 20.0, 0.0, 0.0)
    open.fill = F4(0.0, 0.0, 0.0, 0.5)
    var child = _plain(0.0)
    child.node = 2
    child.rect = F4(8.0, 8.0, 20.0, 20.0)
    child.fill = F4(1.0, 0.0, 0.0, 1.0)
    var prims: List[Primitive] = [open.copy(), child.copy(), _layer(9.0, 0.0)]
    scene.primitives = prims^
    var frame = _render(scene)
    var inside = _px(frame, 12, 12)
    var d = Int(inside[0]) - 188
    assert_true(d <= 1 and d >= -1)

    # Cached layer (`params[3] == 1.0`) must NOT expand past its declared `rect`.
    var cached_open = _layer(8.0, 0.0)
    cached_open.rect = F4(20.0, 20.0, 16.0, 16.0)
    cached_open.params[3] = 1.0
    var cprims: List[Primitive] = [cached_open^, child.copy(), _layer(9.0, 0.0)]
    var cached = _render(_with_prims(scene, cprims^))
    assert_true(_px(cached, 12, 12) == SIMD[DType.uint8, 4](0, 0, 0, 255))
    assert_true(_px(cached, 22, 22) == SIMD[DType.uint8, 4](255, 0, 0, 255))

    # Turned layer whose upright child sits at x = -12..0 and rotates +90 degrees clockwise about
    # (12, 24) into the visible viewport around (12, 0..12).
    var turned = _layer(8.0, 0.0)
    turned.rect = F4(-12.0, 20.0, 12.0, 8.0)
    turned.turn = F4(1.5707964, 12.0, 24.0, 0.0)
    var offscreen_child = _plain(0.0)
    offscreen_child.node = 7
    offscreen_child.source = "offscreen-child"
    offscreen_child.rect = F4(-12.0, 20.0, 12.0, 8.0)
    offscreen_child.fill = F4(0.0, 1.0, 0.0, 1.0)
    var tprims: List[Primitive] = [turned^, offscreen_child.copy(), _layer(9.0, 0.0)]
    var turned_scene = _with_prims(scene, tprims^)
    var turned_frame = _render(turned_scene)
    # Upright (-6, 24) rotated +90 degrees clockwise about (12, 24) lands at (12, 6).
    assert_true(_px(turned_frame, 12, 6) == SIMD[DType.uint8, 4](0, 255, 0, 255))
    var owner = turned_frame.blame(turned_scene, 12, 6)
    assert_true(Bool(owner))
    assert_equal(turned_scene.primitives[owner.value()].node, UInt32(7))


def test_mixed_clip_radii_quantize_to_packed_abi_steps() raises:
    var scene = _black(64, 64)
    var a = _plain(0.0)
    a.rect = F4(0.0, 0.0, 64.0, 64.0)
    a.fill = F4(1.0)
    a.clip = F4(0.0, 0.0, 64.0, 64.0)
    a.clip_radii = F4(10.2, 4.8, 0.0, 0.0)
    var b = a.copy()
    # 10.2 rounds to 10.0, 4.8 rounds to 5.0 at 0.5 px mixed resolution.
    b.clip_radii = F4(10.0, 5.0, 0.0, 0.0)
    var fa = _render(_with_prims(scene, _one(a^)))
    var fb = _render(_with_prims(scene, _one(b^)))
    assert_true(_bytes_eq(fa.rgba, fb.rgba))


def test_generated_glyphs_have_clean_radii_and_page_zero() raises:
    for seed in range(32):
        var scene = seeded(UInt64(seed), 16)
        for k in range(len(scene.primitives)):
            if scene.primitives[k].params[1] == 2.0:
                assert_true((scene.primitives[k].radii == F4(0.0)))
                assert_equal(scene.primitives[k].params[2], 0.0)


def test_translate_moves_fade_origin_turn_pivot_and_layer_hole() raises:
    var scene = _black(48, 48)
    var faded = _plain(0.0)
    faded.rect = F4(4.0, 4.0, 24.0, 24.0)
    faded.fill = F4(0.9, 0.3, 0.2, 1.0)
    faded.clip = F4(8.0, 8.0, 28.0, 28.0)
    faded.fade = F4(-12.0, 0.0, 0.0, 0.0)
    faded.fade_origin = F4(2.0, 8.0, 28.0, 28.0)

    var hole_layer = _layer(8.0, 0.0)
    hole_layer.rect = F4(20.0, 20.0, 20.0, 20.0)
    hole_layer.radii = F4(30.0, 30.0, 4.0, 6.0)
    var hole_child = _plain(0.0)
    hole_child.node = 2
    hole_child.rect = F4(20.0, 20.0, 20.0, 20.0)
    hole_child.fill = F4(0.2, 0.8, 0.4, 1.0)

    var turned = _layer(8.0, 0.0)
    turned.rect = F4(24.0, 4.0, 12.0, 12.0)
    turned.turn = F4(0.5, 30.0, 10.0, 0.0)
    var turned_child = _plain(0.0)
    turned_child.node = 3
    turned_child.rect = F4(24.0, 4.0, 12.0, 12.0)
    turned_child.fill = F4(0.2, 0.4, 0.9, 1.0)

    var prims: List[Primitive] = [
        faded.copy(),
        hole_layer.copy(),
        hole_child.copy(),
        _layer(9.0, 0.0),
        turned.copy(),
        turned_child.copy(),
        _layer(9.0, 0.0),
    ]
    scene.primitives = prims^
    var original = _render(scene)
    var shifted = scene.copy()
    shifted.width += 6
    shifted.height += 4
    translate(shifted, 6.0, 4.0)
    var actual = _render(shifted)
    var row = 48 * 4
    for y in range(48):
        var start = ((y + 4) * 54 + 6) * 4
        assert_true(_slice_eq(original.rgba, y * row, actual.rgba, start, row))


def test_plus_lighter_blends_additively_inside_saturates_and_composites_source_over() raises:
    var scene = gen_scene(_empty_records())
    scene.width = 16
    scene.height = 16
    scene.clear = F4(0.0, 0.0, 0.5, 1.0)
    var open = _layer(8.0, 0.0)
    open.rect = F4(0.0, 0.0, 16.0, 16.0)
    open.params[0] = 1.0
    open.fill = F4(0.0, 0.0, 0.0, 0.5)
    var child = gen_scene(_zero_record()).primitives[0].copy()
    child.rect = F4(0.0, 0.0, 16.0, 16.0)
    child.radii = F4(0.0)
    child.params = F4(0.0, 0.0, 0.0, 1.0)
    child.border = F4(0.0)
    child.clip = NO_CLIP()
    child.fade = F4(0.0)
    child.fill = F4(0.6, 0.0, 0.0, 0.6)
    var prims: List[Primitive] = [open.copy(), child.copy(), child.copy(), _layer(9.0, 0.0)]
    scene.primitives = prims^
    var frame = _render(scene)
    var px = _px(frame, 8, 8)
    var d0 = Int(px[0]) - 188
    var d2 = Int(px[2]) - 137
    assert_true(d0 <= 1 and d0 >= -1)
    assert_equal(Int(px[1]), 0)
    assert_true(d2 <= 1 and d2 >= -1)
    assert_equal(Int(px[3]), 255)


def test_rounded_clip_clips_ordinary_primitive_corners() raises:
    var scene = _black(32, 32)
    var rect = gen_scene(_zero_record()).primitives[0].copy()
    rect.rect = F4(0.0, 0.0, 32.0, 32.0)
    rect.radii = F4(0.0)
    rect.fill = F4(1.0)
    rect.border = F4(0.0)
    rect.params = F4(0.0, 0.0, 0.0, 1.0)
    rect.clip = F4(0.0, 0.0, 32.0, 32.0)
    rect.fade = F4(0.0)
    rect.clip_radii = F4(12.0)
    scene.primitives = _one(rect^)
    var frame = _render(scene)
    assert_true(_px(frame, 0, 0) == SIMD[DType.uint8, 4](0, 0, 0, 255))
    assert_true(_px(frame, 16, 16) == SIMD[DType.uint8, 4](255, 255, 255, 255))


def test_nested_layer_holes_cut_every_circle_and_keep_outside_opaque() raises:
    var scene = gen_scene(_empty_records())
    scene.width = 64
    scene.height = 32
    scene.clear = F4(0.0)
    var outer = _layer(8.0, 0.0)
    outer.rect = F4(0.0, 0.0, 64.0, 32.0)
    outer.radii = F4(16.0, 16.0, 4.0, 5.0)
    var inner = _layer(8.0, 0.0)
    inner.rect = F4(0.0, 0.0, 64.0, 32.0)
    inner.radii = F4(48.0, 16.0, 4.0, 5.0)
    var fill = _plain(0.0)
    fill.node = 2
    fill.rect = F4(0.0, 0.0, 64.0, 32.0)
    fill.fill = F4(1.0)
    var prims: List[Primitive] = [outer^, inner^, fill^, _layer(9.0, 0.0), _layer(9.0, 0.0)]
    scene.primitives = prims^
    var frame = _render(scene)
    assert_true(_px(frame, 16, 16) == SIMD[DType.uint8, 4](0, 0, 0, 0))
    assert_true(_px(frame, 48, 16) == SIMD[DType.uint8, 4](0, 0, 0, 0))
    assert_true(_px(frame, 32, 16) == SIMD[DType.uint8, 4](255, 255, 255, 255))
    assert_true(_px(frame, 4, 4) == SIMD[DType.uint8, 4](255, 255, 255, 255))


def test_slanted_rect_border_and_linear_gradient_clip_opposite_corners() raises:
    var scene = gen_scene(_empty_records())
    scene.width = 100
    scene.height = 40
    scene.clear = F4(0.0)

    # Positive slant: top-left and bottom-right clear, centre and the slanted borders filled.
    var fill = _plain(0.0)
    fill.rect = F4(0.0, 0.0, 100.0, 40.0)
    fill.fill = F4(1.0, 0.0, 0.0, 1.0)
    fill.border = F4(0.0, 1.0, 0.0, 1.0)
    fill.params = F4(4.0, 0.0, 0.0, 1.0)
    fill.uv = F4(0.5, 0.0, 0.0, -1.0)
    scene.primitives = _one(fill^)
    var frame = _render(scene)
    assert_equal(Int(_px(frame, 4, 2)[3]), 0)
    assert_equal(Int(_px(frame, 95, 37)[3]), 0)
    assert_true(_px(frame, 50, 20) == SIMD[DType.uint8, 4](255, 0, 0, 255))
    assert_true(_px(frame, 12, 20) == SIMD[DType.uint8, 4](0, 255, 0, 255))
    assert_true(_px(frame, 87, 20) == SIMD[DType.uint8, 4](0, 255, 0, 255))

    # Slanted angled linear gradient (kind 11, uv[2] == 0.0, uv[3] = tan).
    var grad = _plain(11.0)
    grad.rect = F4(0.0, 0.0, 100.0, 40.0)
    grad.fill = F4(1.0, 0.0, 0.0, 1.0)
    grad.border = F4(0.0, 0.0, 1.0, 1.0)
    grad.params = F4(0.0, 11.0, 0.0, 1.0)
    grad.uv = F4(0.01, 0.0, 0.0, -0.5)
    scene.primitives = _one(grad.copy())
    var gframe = _render(scene)
    assert_equal(Int(_px(gframe, 95, 2)[3]), 0)
    assert_equal(Int(_px(gframe, 4, 37)[3]), 0)
    assert_equal(Int(_px(gframe, 50, 20)[3]), 255)
    assert_equal(Int(_px(gframe, 4, 2)[3]), 255)
    assert_equal(Int(_px(gframe, 95, 37)[3]), 255)

    # Positive linear slant validates too; conic (`uv[2] < 0`) and non-positive radial `ry` stay rejected.
    var uvs: List[F4] = [F4(0.01, 0.0, 0.0, 0.5), F4(0.0, 0.0, -1.0, 0.0), F4(0.0, 0.0, 4.0, 0.0), F4(0.0, 0.0, 4.0, -1.0)]
    var expect_ok: List[Bool] = [True, False, False, False]
    for k in range(len(uvs)):
        var p = grad.copy()
        p.uv = uvs[k]
        var msg = validate(_with_prims(scene, _one(p^)))
        assert_equal(msg == "", expect_ok[k])


def test_rendering_without_provenance_matches_hash_and_leaves_owners_none() raises:
    for seed in range(8):
        var scene = seeded(UInt64(seed), 8)
        var with_owners = _render(scene)
        var without = Frame.new(scene.width, scene.height, False)
        without.render(scene)
        assert_false(Bool(without.owners))
        assert_true(_bytes_eq(without.rgba, with_owners.rgba))
        assert_equal(without.hash(), with_owners.hash())

    var scene = _black(48, 48)
    var turned = _layer(8.0, 0.0)
    turned.rect = F4(8.0, 8.0, 16.0, 16.0)
    turned.turn = F4(0.4, 24.0, 24.0, 0.0)
    var child = _plain(0.0)
    child.node = 9
    child.source = "turned-child"
    child.rect = F4(8.0, 8.0, 16.0, 16.0)
    child.fill = F4(0.2, 0.7, 0.4, 1.0)
    var prims: List[Primitive] = [turned^, child^, _layer(9.0, 0.0)]
    scene.primitives = prims^
    var with_frame = _render(scene)
    var without_frame = Frame.new(scene.width, scene.height, False)
    without_frame.render(scene)
    assert_false(Bool(without_frame.owners))
    assert_false(Bool(without_frame.blame(scene, 18, 12)))
    assert_true(_bytes_eq(without_frame.rgba, with_frame.rgba))
    assert_equal(without_frame.hash(), with_frame.hash())
    var owner = with_frame.blame(scene, 18, 12)
    assert_true(Bool(owner))
    assert_equal(scene.primitives[owner.value()].node, UInt32(9))
    assert_equal(scene.primitives[owner.value()].source, "turned-child")


def test_transformed_layer_and_glyph_bilinear_sampling_do_not_overflow_i32() raises:
    var scales: List[Float32] = [1e-10, -1e-10]
    for s in range(len(scales)):
        var scene = gen_scene(_empty_records())
        scene.width = 16
        scene.height = 16
        scene.clear = F4(0.0, 0.0, 0.0, 1.0)
        var open = _layer(8.0, 0.0)
        open.rect = F4(0.0)
        open.params[3] = 3.0
        open.border = F4(scales[s], 0.0, 0.0, 1.0)
        var child = _plain(0.0)
        child.rect = F4(0.0, 0.0, 4.0, 4.0)
        child.fill = F4(1.0, 0.0, 0.0, 1.0)
        var prims: List[Primitive] = [open^, child^, _layer(9.0, 0.0)]
        scene.primitives = prims^
        var frame = Frame.new(scene.width, scene.height, True)
        frame.render(scene)
        for k in range(len(frame.rgba) // 4):
            assert_true(frame.rgba[k * 4] == 0 and frame.rgba[k * 4 + 3] == 255)
        var owners = frame.owners.value().copy()
        for k in range(len(owners)):
            assert_true(owners[k] < 0)

    var uvs: List[F4] = [F4(3e9, 3e9, 4.0, 4.0), F4(3e9, 3e9, 0.0, 0.0)]
    for u in range(len(uvs)):
        var scene = gen_scene(_empty_records())
        scene.width = 8
        scene.height = 8
        scene.clear = F4(0.0, 0.0, 0.0, 1.0)
        var glyph = _plain(2.0)
        glyph.rect = F4(0.0, 0.0, 4.0, 4.0)
        glyph.fill = F4(1.0)
        glyph.params = F4(0.0, 2.0, 0.0, 1.0)
        glyph.uv = uvs[u]
        scene.primitives = _one(glyph^)
        # Rendered directly: the oversized UVs are deliberately outside what `validate` accepts.
        var frame = Frame.new(8, 8, True)
        frame.render(scene)
        for k in range(len(frame.rgba) // 4):
            assert_true(frame.rgba[k * 4] == 0 and frame.rgba[k * 4 + 3] == 255)
        var owners = frame.owners.value().copy()
        for k in range(len(owners)):
            assert_true(owners[k] < 0)


def _affine_scene(w: Float32, h: Float32, alpha: Float32, clip: F4) raises -> Scene:
    var scene = _black(64, 64)
    var open = _layer(8.0, 0.0)
    open.rect = F4(0.0, 0.0, w, h)
    open.fill = F4(0.0, 0.0, 0.0, alpha)
    open.params[3] = 3.0
    open.border = F4(1e-4, 0.0, 0.0, 1e-4)
    open.clip = clip
    var prims: List[Primitive] = [open^, _layer(9.0, 0.0)]
    scene.primitives = prims^
    return scene^


def test_free_layer_target_dimensions_are_bounded_in_validate_and_render() raises:
    assert_equal(validate(_affine_scene(8192.0, 8192.0, 1.0, NO_CLIP())), "")
    assert_true(validate(_affine_scene(8193.0, 16.0, 1.0, NO_CLIP())) != "")
    assert_true(validate(_affine_scene(16.0, 8193.0, 1.0, NO_CLIP())) != "")

    # Invisible layers (zero alpha or empty clip) and inline scissor layers stay accepted.
    assert_equal(validate(_affine_scene(10000.0, 10000.0, 0.0, NO_CLIP())), "")
    assert_equal(validate(_affine_scene(10000.0, 10000.0, 1.0, F4(0.0))), "")

    var inline = gen_scene(_empty_records())
    var inline_open = _layer(8.0, 0.0)
    inline_open.rect = F4(0.0, 0.0, 10000.0, 10000.0)
    var iprims: List[Primitive] = [inline_open^, _layer(9.0, 0.0)]
    inline.primitives = iprims^
    assert_equal(validate(inline), "")

    # 65536 * 65536 wraps u32 to 0; validate rejects it and direct render skips it safely.
    var wrapping = _affine_scene(65536.0, 65536.0, 1.0, NO_CLIP())
    assert_true(validate(wrapping) != "")
    var frame = Frame.new(64, 64, True)
    frame.render(wrapping)
    for k in range(len(frame.rgba) // 4):
        assert_true(frame.rgba[k * 4] == 0 and frame.rgba[k * 4 + 3] == 255)
    var owners = frame.owners.value().copy()
    for k in range(len(owners)):
        assert_true(owners[k] < 0)


def _oversized_affine() -> List[Primitive]:
    var open = _layer(8.0, 0.0)
    open.rect = F4(0.0, 0.0, 10000.0, 10000.0)
    open.params[3] = 3.0
    open.border = F4(1e-4, 0.0, 0.0, 1e-4)
    var out = List[Primitive]()
    out.append(open^)
    out.append(_layer(9.0, 0.0))
    return out^


def _wrap_inline(clip: F4, var inner: List[Primitive]) -> List[Primitive]:
    var open = _layer(8.0, 0.0)
    open.clip = clip
    var out = List[Primitive]()
    out.append(open^)
    for k in range(len(inner)):
        out.append(inner[k].copy())
    out.append(_layer(9.0, 0.0))
    return out^


def _make_scene64(var prims: List[Primitive]) raises -> Scene:
    var scene = _black(64, 64)
    scene.primitives = prims^
    return scene^


def test_empty_scissor_inline_layer_skips_oversized_affine_child_in_validate() raises:
    # Off-viewport inline clip, explicit empty clip, and disjoint nested inline clips all yield an
    # empty effective scissor and are skipped by Frame::render, so validate accepts them.
    var off_viewport = _make_scene64(_wrap_inline(F4(100.0, 100.0, 120.0, 120.0), _oversized_affine()))
    assert_equal(validate(off_viewport), "")
    var frame = _render(off_viewport)
    for k in range(len(frame.rgba) // 4):
        assert_true(frame.rgba[k * 4] == 0 and frame.rgba[k * 4 + 3] == 255)

    assert_equal(validate(_make_scene64(_wrap_inline(F4(10.0, 10.0, 10.0, 10.0), _oversized_affine()))), "")
    var nested = _wrap_inline(F4(20.0, 20.0, 30.0, 30.0), _oversized_affine())
    assert_equal(validate(_make_scene64(_wrap_inline(F4(0.0, 0.0, 10.0, 10.0), nested^))), "")

    # Non-empty effective scissor still validates and rejects the oversized affine child.
    assert_true(validate(_make_scene64(_wrap_inline(F4(0.0, 0.0, 32.0, 32.0), _oversized_affine()))) != "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
