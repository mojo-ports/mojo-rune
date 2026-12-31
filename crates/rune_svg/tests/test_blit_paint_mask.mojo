# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/paint_mask_tests.rs (step 69.13).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (6 of 6 upstream tests, no threads or unwinding):
#   div255_u32_matches_exact_division_over_u16_range
#   clip_axis_range_matches_pixel_center_predicate_edges
#   solid_composite_bit_exact_across_widths_1_to_73
#   pattern_composite_bit_exact_across_widths_1_to_73
#   clip_plan_bit_exact_across_widths_1_to_73
#   rendered_mask_bit_exact_across_widths_1_to_73
#
# Deviations from the Rust test:
# - ClipPlan parent and child links are indices into a List[ClipPlan] (NONE_IDX = -1), so
#   ref_eval_clip walks that list instead of a reference tree.
# - The pattern mask is compact at the clipped width (the composite_pattern_mask contract); the
#   solid mask keeps the unclipped rect width (the _composite_or_spawn contract).
# - The f32 neighbours of 0.5 and 1.5 are written as literals (0.49999997 etc.), not from_bits.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.aaa.raster import Scratch
from rune_svg.blit.gradient import GradientLut
from rune_svg.blit.mask import (
    RULE_EVENODD,
    RULE_NONZERO,
    apply_clip_plan,
    apply_rendered_mask,
    clip_axis_range,
    div255_u32,
    rasterize_path_mask_bounded,
)
from rune_svg.blit.paint import _composite_or_spawn, composite_pattern_mask
from rune_svg.blit.pattern import PatternSampler, prepare_pattern
from rune_svg.blit.pixmap import (
    Pixmap,
    Rgba,
    isfinite_f32,
    mul255,
    premul_rgba,
    scale_premul,
    src_over_pixel,
)
from rune_svg.compile_defs import MASK_ALPHA, MASK_LUMINANCE, UNITS_USER_SPACE
from rune_svg.compile_ir import (
    NONE_IDX,
    PK_CURRENT,
    PK_SOLID,
    Arena,
    ClipPlan,
    ClipShape,
    DrawCmd,
    Paint,
    PatternPlan,
)
from rune_svg.compile_shapes import concat_tf, transform_rect_aabb
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget
from rune_svg.path_data import PathBuf, PathBuilder
from rune_svg.path_geom import transform_is_identity


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next_u32(mut self) -> UInt32:
        var x = self.state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.state = x
        return UInt32(x >> 32)

    def next_u8(mut self) -> UInt8:
        return UInt8(self.next_u32() & 0xFF)


def make_rect(x0: Float32, y0: Float32, x1: Float32, y1: Float32) raises -> PathBuf:
    var pb = PathBuilder()
    pb.move_to(x0, y0)
    pb.line_to(x1, y0)
    pb.line_to(x1, y1)
    pb.line_to(x0, y1)
    pb.close()
    return pb^.finish().value().copy()


def pick_byte(mut rng: Rng) -> UInt8:
    var sel = rng.next_u8() & 3
    if sel == 0:
        return 0
    if sel == 1:
        return 255
    return rng.next_u8()


def make_mask(mut rng: Rng, n: Int) -> List[UInt8]:
    var out = List[UInt8](length=n, fill=UInt8(0))
    var full = n // 8
    for c in range(full):
        var sel = rng.next_u8() & 3
        for k in range(8):
            if sel == 0:
                out[c * 8 + k] = 0
            elif sel == 1:
                out[c * 8 + k] = 255
            else:
                out[c * 8 + k] = pick_byte(rng)
    for i in range(full * 8, n):
        out[i] = pick_byte(rng)
    return out^


def make_pixmap(mut rng: Rng, w: Int, h: Int) raises -> Pixmap:
    var pm = Pixmap.new(UInt32(w), UInt32(h)).value().copy()
    for p in range(w * h):
        var a = Int(pick_byte(rng))
        var r = Int(rng.next_u8())
        var g = Int(rng.next_u8())
        var b = Int(rng.next_u8())
        var px = premul_rgba(r, g, b, a)
        var o = p * 4
        pm.data[o] = px[0]
        pm.data[o + 1] = px[1]
        pm.data[o + 2] = px[2]
        pm.data[o + 3] = px[3]
    return pm^


def ref_axis_range(c0: Float32, c1: Float32, length: UInt32) -> Tuple[Int, Int]:
    var first = -1
    var last = 0
    for i in range(Int(length)):
        var xf = Float32(i) + 0.5
        if xf >= c0 and xf < c1:
            if first < 0:
                first = i
            last = i + 1
    if first < 0:
        return (0, 0)
    return (first, last)


def ref_solid(
    mut pm: Pixmap,
    mask: List[UInt8],
    rect: Tuple[Int, Int, Int, Int],
    col_in: Rgba,
    opacity: Float32,
):
    var w = Int(pm.width)
    var h = Int(pm.height)
    var x0 = min(rect[0], w)
    var y0 = min(rect[1], h)
    var x1 = min(rect[2], w)
    var y1 = min(rect[3], h)
    if x1 <= x0 or y1 <= y0:
        return
    var op_u8 = Int(min(max(opacity, Float32(0.0)), Float32(1.0)) * 255.0 + 0.5)
    if op_u8 == 0:
        return
    var col = col_in
    if op_u8 < 255:
        col[3] = UInt8(mul255(Int(col[3]), op_u8))
    if col[3] == 0:
        return
    var premul = premul_rgba(Int(col[0]), Int(col[1]), Int(col[2]), Int(col[3]))
    var stride = rect[2] - rect[0]
    for y in range(y0, y1):
        for x in range(x0, x1):
            var cov = Int(mask[(y - y0) * stride + (x - x0)])
            if cov == 0:
                continue
            var idx = (y * w + x) * 4
            if premul[3] == 255 and cov == 255:
                pm.data[idx] = premul[0]
                pm.data[idx + 1] = premul[1]
                pm.data[idx + 2] = premul[2]
                pm.data[idx + 3] = premul[3]
            else:
                src_over_pixel(pm.data, idx, scale_premul(premul, cov))


def ref_pattern(mut pm: Pixmap, mask: List[UInt8], rect: Tuple[Int, Int, Int, Int], sampler: PatternSampler):
    var w = Int(pm.width)
    var h = Int(pm.height)
    var x0 = min(rect[0], w)
    var y0 = min(rect[1], h)
    var x1 = min(rect[2], w)
    var y1 = min(rect[3], h)
    if x1 <= x0 or y1 <= y0:
        return
    var stride = x1 - x0
    var needed = (y1 - y0 - 1) * stride + (x1 - x0)
    if len(mask) < needed:
        return
    for y in range(y0, y1):
        for x in range(x0, x1):
            var cov = Int(mask[(y - y0) * stride + (x - x0)])
            if cov != 0:
                var idx = (y * w + x) * 4
                src_over_pixel(pm.data, idx, scale_premul(sampler.sample(UInt32(x), UInt32(y)), cov))


def ref_eval_clip(
    clips: List[ClipPlan],
    idx: Int,
    w: Int,
    h: Int,
    mut scratch: Scratch,
) raises -> List[UInt8]:
    var level = List[UInt8](length=w * h, fill=UInt8(0))
    var clip = clips[idx].copy()
    for si in range(len(clip.shapes)):
        var sh = clip.shapes[si].copy()
        var p = sh.path.copy()
        if not transform_is_identity(sh.ctm):
            if not p.transform_in_place(sh.ctm):
                continue
        var shape_mask = List[UInt8](length=w * h, fill=UInt8(0))
        var r = rasterize_path_mask_bounded(p, sh.rule, w, h, False, scratch, shape_mask)
        if not r:
            continue
        if sh.child_clip != NONE_IDX:
            var sub = ref_eval_clip(clips, sh.child_clip, w, h, scratch)
            for i in range(w * h):
                var clipped = mul255(Int(shape_mask[i]), Int(sub[i]))
                if clipped > Int(level[i]):
                    level[i] = UInt8(clipped)
        else:
            for i in range(w * h):
                if shape_mask[i] > level[i]:
                    level[i] = shape_mask[i]
    if clip.parent_clip != NONE_IDX:
        var parent = ref_eval_clip(clips, clip.parent_clip, w, h, scratch)
        for i in range(w * h):
            level[i] = UInt8(mul255(Int(level[i]), Int(parent[i])))
    return level^


def ref_rendered_mask(
    mut layer: Pixmap,
    mask_pm: Pixmap,
    mask_type: Int,
    has_rect_user: Bool,
    rect_user: SIMD[DType.float32, 4],
    owner_ctm: Transform,
    layer_tf: Transform,
):
    var w = Int(layer.width)
    var h = Int(layer.height)
    var has_clip = False
    var clip_px = SIMD[DType.float32, 4](0.0)
    if has_rect_user:
        var rx = rect_user[0]
        var ry = rect_user[1]
        var rw = rect_user[2]
        var rh = rect_user[3]
        var ok = (
            isfinite_f32(rx)
            and isfinite_f32(ry)
            and isfinite_f32(rw)
            and isfinite_f32(rh)
            and isfinite_f32(rx + rw)
            and isfinite_f32(ry + rh)
            and rw > 0.0
            and rh > 0.0
        )
        if not ok:
            layer.clear()
            return
        var aabb = transform_rect_aabb(
            concat_tf(layer_tf, owner_ctm),
            SIMD[DType.float32, 4](rx, ry, rx + rw, ry + rh),
        )
        if not (
            isfinite_f32(aabb[0])
            and isfinite_f32(aabb[1])
            and isfinite_f32(aabb[2])
            and isfinite_f32(aabb[3])
            and aabb[2] > aabb[0]
            and aabb[3] > aabb[1]
        ):
            layer.clear()
            return
        has_clip = True
        clip_px = aabb
    for y in range(h):
        var yf = Float32(y) + 0.5
        for x in range(w):
            var xf = Float32(x) + 0.5
            var idx = (y * w + x) * 4
            var inside = True
            if has_clip:
                inside = xf >= clip_px[0] and xf < clip_px[2] and yf >= clip_px[1] and yf < clip_px[3]
            if not inside:
                for c in range(4):
                    layer.data[idx + c] = 0
                continue
            var factor: Int
            if mask_type == MASK_ALPHA:
                factor = Int(mask_pm.data[idx + 3])
            else:
                var lum = (
                    54 * Int(mask_pm.data[idx])
                    + 183 * Int(mask_pm.data[idx + 1])
                    + 18 * Int(mask_pm.data[idx + 2])
                    + 127
                ) // 255
                factor = min(lum, 255)
            if factor == 0:
                for c in range(4):
                    layer.data[idx + c] = 0
            elif factor < 255:
                for c in range(4):
                    layer.data[idx + c] = UInt8(mul255(Int(layer.data[idx + c]), factor))


def test_div255_u32_matches_exact_division_over_u16_range() raises:
    for s in range(65536):
        var sum = UInt32(s)
        assert_equal(div255_u32(sum), sum // 255)
    var max_luma = UInt32(54 * 255 + 183 * 255 + 18 * 255 + 127)
    assert_equal(max_luma, UInt32(65152))
    assert_equal(div255_u32(max_luma), UInt32(255))


def test_clip_axis_range_matches_pixel_center_predicate_edges() raises:
    var half_down = Float32(0.49999997)
    var half_up = Float32(0.50000006)
    var one_half_down = Float32(1.4999999)
    var one_half_up = Float32(1.5000001)
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var big = Float32(3.4028234663852886e38)
    var edges = List[Float32]()
    for v in [
        nan32,
        -inf32,
        inf32,
        -big,
        Float32(-1e10),
        Float32(-2.0),
        Float32(-0.5),
        Float32(-0.0),
        Float32(0.0),
        Float32(1.1754944e-38),
        half_down,
        Float32(0.5),
        half_up,
        Float32(1.0),
        one_half_down,
        Float32(1.5),
        one_half_up,
        Float32(2.0),
        Float32(7.5),
        Float32(8.0),
        Float32(15.5),
        Float32(16.0),
        Float32(72.5),
        Float32(73.0),
        Float32(1e10),
        big,
    ]:
        edges.append(v)
    for len_v in [0, 1, 2, 7, 8, 9, 16, 73]:
        var length = UInt32(len_v)
        for i in range(len(edges)):
            for j in range(len(edges)):
                var c0 = edges[i]
                var c1 = edges[j]
                var got = clip_axis_range(c0, c1, length)
                var want = ref_axis_range(c0, c1, length)
                assert_equal(got[0], want[0])
                assert_equal(got[1], want[1])

    # len > 2^23: the f32 index + 0.5 rounds, so the range is partitioned on the f32 predicate.
    var r0 = clip_axis_range(Float32(16777215.0), Float32(16777216.0), UInt32((1 << 24) + 8))
    assert_equal(r0[0], 0)
    assert_equal(r0[1], 0)
    var r1 = clip_axis_range(Float32(0.0), Float32(16777216.0), UInt32((1 << 24) + 8))
    assert_equal(r1[0], 0)
    assert_equal(r1[1], 16777215)

    var lens = List[UInt32]()
    lens.append(UInt32(1 << 23))
    lens.append(UInt32((1 << 23) + 8))
    lens.append(UInt32((1 << 24) + 8))
    lens.append(UInt32(4294967295))
    var pairs = List[Tuple[Float32, Float32]]()
    pairs.append((nan32, Float32(1.0)))
    pairs.append((Float32(0.0), nan32))
    pairs.append((-inf32, inf32))
    pairs.append((Float32(8388608.0), Float32(8388612.0)))
    pairs.append((Float32(16777216.0), Float32(16777220.0)))
    pairs.append((-big, big))
    pairs.append((big, big))
    for length in lens:
        for pr in pairs:
            var c0 = pr[0]
            var c1 = pr[1]
            var got = clip_axis_range(c0, c1, length)
            var lo = got[0]
            var hi = got[1]
            assert_true(lo <= hi and hi <= Int(length))
            if lo < hi:
                var lo32 = UInt32(lo)
                var hi32 = UInt32(hi)
                assert_true(Float32(lo32) + 0.5 >= c0 and Float32(hi32 - 1) + 0.5 < c1)
                if lo32 > 0:
                    assert_true(Float32(lo32 - 1) + 0.5 < c0)
                if hi32 < length:
                    assert_true(Float32(hi32) + 0.5 >= c1)


def test_solid_composite_bit_exact_across_widths_1_to_73() raises:
    var rng = Rng(0x9E37_79B9_7F4A_7C15)
    var grad_lut = GradientLut()
    var budget = CompileBudget.root()
    var arena = Arena()
    var current = Rgba(40, 200, 120, 255)
    var h = 3
    for w in range(1, 74):
        var cases = List[Tuple[Paint, Float32]]()
        var c0 = Rgba(rng.next_u8(), rng.next_u8(), rng.next_u8(), 255)
        cases.append((Paint(PK_SOLID, c0, NONE_IDX), Float32(1.0)))
        var c1 = Rgba(rng.next_u8(), rng.next_u8(), rng.next_u8(), 173)
        cases.append((Paint(PK_SOLID, c1, NONE_IDX), Float32(1.0)))
        var c2 = Rgba(rng.next_u8(), rng.next_u8(), rng.next_u8(), 255)
        cases.append((Paint(PK_SOLID, c2, NONE_IDX), Float32(0.6)))
        var c3 = Rgba(rng.next_u8(), rng.next_u8(), rng.next_u8(), 0)
        cases.append((Paint(PK_SOLID, c3, NONE_IDX), Float32(1.0)))
        cases.append((Paint(PK_CURRENT, Rgba(0, 0, 0, 0), NONE_IDX), Float32(0.5)))
        cases.append((Paint(PK_CURRENT, Rgba(0, 0, 0, 0), NONE_IDX), Float32(0.0)))
        var x0 = 1 if w >= 3 else 0
        var rects = List[Tuple[Int, Int, Int, Int]]()
        rects.append((0, 0, w, h))
        rects.append((x0, 0, w + 5, h + 1))
        rects.append((x0, 1, w, h))
        for rect in rects:
            var mask = make_mask(rng, (rect[2] - rect[0]) * (rect[3] - rect[1]))
            for cs in cases:
                var paint = cs[0]
                var opacity = cs[1]
                var actual = make_pixmap(rng, w, h)
                var expected = actual.copy()
                var res = _composite_or_spawn(
                    actual,
                    mask,
                    rect,
                    paint,
                    opacity,
                    SIMD[DType.float32, 4](0.0, 0.0, Float32(w), Float32(h)),
                    Transform.identity(),
                    SIMD[DType.float32, 2](Float32(w), Float32(h)),
                    current,
                    grad_lut,
                    arena,
                    budget,
                )
                assert_true(not res)
                var resolved = current if paint.kind == PK_CURRENT else paint.color
                ref_solid(expected, mask, rect, resolved, opacity)
                assert_true(actual.data == expected.data, "solid w=" + String(w))


def test_pattern_composite_bit_exact_across_widths_1_to_73() raises:
    var rng = Rng(0xD1B5_4A32_D192_ED03)
    var plan = PatternPlan(
        SIMD[DType.float32, 4](0.0, 0.0, 4.0, 4.0),
        Transform.identity(),
        List[DrawCmd](),
    )
    var h = 3
    for opacity in [Float32(1.0), Float32(0.75)]:
        var budget = CompileBudget.root()
        var prep = prepare_pattern(plan, Transform.identity(), opacity, budget).value().copy()
        var tile = make_pixmap(rng, Int(prep.pw), Int(prep.ph))
        var sampler = PatternSampler(prep.copy(), tile^)
        for w in range(1, 74):
            var x0 = 3 if w >= 4 else 0
            var rects = List[Tuple[Int, Int, Int, Int]]()
            rects.append((0, 0, w, h))
            rects.append((x0, 0, w + 3, h))
            for rect in rects:
                var cw = min(rect[2], w) - min(rect[0], w)
                var ch = min(rect[3], h) - min(rect[1], h)
                var mask = make_mask(rng, cw * ch)
                var actual = make_pixmap(rng, w, h)
                var expected = actual.copy()
                composite_pattern_mask(actual, mask, rect[0], rect[1], rect[2], rect[3], sampler)
                ref_pattern(expected, mask, rect, sampler)
                assert_true(actual.data == expected.data, "pattern w=" + String(w))
        # Short mask guard leaves destination untouched.
        var guard_pm = make_pixmap(rng, 17, 2)
        var before = guard_pm.data.copy()
        var short_mask = List[UInt8](length=10, fill=UInt8(255))
        composite_pattern_mask(guard_pm, short_mask, 0, 0, 17, 2, sampler)
        assert_true(guard_pm.data == before)


def test_clip_plan_bit_exact_across_widths_1_to_73() raises:
    var rng = Rng(0x94D0_49BB_1331_11EB)
    var scratch = Scratch()
    var dev_path = PathBuf()
    var tmp_mask = List[UInt8]()
    var budget = CompileBudget.root()
    var h = 4
    for w in range(1, 74):
        var wf = Float32(w)
        var clips = List[ClipPlan]()
        # 0: child clip of the third shape of the root clip.
        var child_shapes = List[ClipShape]()
        child_shapes.append(
            ClipShape(make_rect(1.25, 0.25, max(wf * 0.6, 2.0), 3.75), Transform.identity(), RULE_NONZERO, NONE_IDX)
        )
        clips.append(
            ClipPlan(
                child_shapes^,
                UNITS_USER_SPACE,
                Transform.identity(),
                Transform.identity(),
                False,
                SIMD[DType.float32, 4](0.0),
                NONE_IDX,
            )
        )
        # 1: parent clip of the root clip.
        var parent_shapes = List[ClipShape]()
        parent_shapes.append(
            ClipShape(make_rect(0.5, 0.0, max(wf - 0.5, 1.0), 3.5), Transform.identity(), RULE_EVENODD, NONE_IDX)
        )
        clips.append(
            ClipPlan(
                parent_shapes^,
                UNITS_USER_SPACE,
                Transform.identity(),
                Transform.identity(),
                False,
                SIMD[DType.float32, 4](0.0),
                NONE_IDX,
            )
        )
        # 2: the root clip.
        var root_shapes = List[ClipShape]()
        root_shapes.append(
            ClipShape(make_rect(0.0, 0.0, wf * 0.4 + 0.5, 4.0), Transform.identity(), RULE_NONZERO, NONE_IDX)
        )
        root_shapes.append(
            ClipShape(make_rect(wf * 0.5, 0.5, wf, 3.5), Transform.translation(0.25, -0.25), RULE_NONZERO, NONE_IDX)
        )
        root_shapes.append(
            ClipShape(make_rect(0.0, 0.5, wf, 3.5), Transform.identity(), RULE_NONZERO, 0)
        )
        clips.append(
            ClipPlan(
                root_shapes^,
                UNITS_USER_SPACE,
                Transform.identity(),
                Transform.identity(),
                False,
                SIMD[DType.float32, 4](0.0),
                1,
            )
        )
        var actual = make_pixmap(rng, w, h)
        var expected = actual.copy()
        apply_clip_plan(actual, clips, 2, Transform.identity(), scratch, dev_path, tmp_mask, budget)
        var ref_mask = ref_eval_clip(clips, 2, w, h, scratch)
        expected.apply_alpha_mask(ref_mask)
        assert_true(actual.data == expected.data, "clip w=" + String(w))


def test_rendered_mask_bit_exact_across_widths_1_to_73() raises:
    var rng = Rng(0xBF58_476D_1CE4_E5B9)
    var half_up = Float32(0.50000006)
    var h = 5
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var owner_ctms = List[Transform]()
    var layer_tfs = List[Transform]()
    owner_ctms.append(Transform.identity())
    layer_tfs.append(Transform.identity())
    owner_ctms.append(Transform.translation(0.25, -0.25))
    layer_tfs.append(Transform.scale(1.5, 0.75))
    for w in range(1, 74):
        var wf = Float32(w)
        # Each entry is (has_rect, rect).
        var rects = List[Tuple[Bool, SIMD[DType.float32, 4]]]()
        rects.append((False, SIMD[DType.float32, 4](0.0)))
        rects.append((True, SIMD[DType.float32, 4](0.5, 0.5, wf - 1.0, Float32(h) - 1.0)))
        rects.append((True, SIMD[DType.float32, 4](1.25, 0.75, max(wf * 0.6, 0.5), 2.5)))
        rects.append((True, SIMD[DType.float32, 4](half_up, 0.5, 0.5, 0.5)))
        rects.append((True, SIMD[DType.float32, 4](-10.0, -10.0, 200.0, 200.0)))
        rects.append((True, SIMD[DType.float32, 4](100.0, 100.0, 5.0, 5.0)))
        rects.append((True, SIMD[DType.float32, 4](nan32, 0.0, 4.0, 4.0)))
        rects.append((True, SIMD[DType.float32, 4](inf32, 0.0, 4.0, 4.0)))
        rects.append((True, SIMD[DType.float32, 4](0.0, 0.0, 0.0, 4.0)))
        var mask_pm = make_pixmap(rng, w, h)
        # Exercise max luminance [255; 4] and non-zero RGB with zero alpha.
        for c in range(4):
            mask_pm.data[c] = 255
        mask_pm.data[4] = 200
        mask_pm.data[5] = 150
        mask_pm.data[6] = 100
        mask_pm.data[7] = 0
        for rect in rects:
            for t in range(len(owner_ctms)):
                for mask_type in [MASK_ALPHA, MASK_LUMINANCE]:
                    var actual = make_pixmap(rng, w, h)
                    actual.data[0] = 12
                    actual.data[1] = 34
                    actual.data[2] = 56
                    actual.data[3] = 0
                    var expected = actual.copy()
                    apply_rendered_mask(
                        actual,
                        mask_pm,
                        mask_type,
                        rect[0],
                        rect[1],
                        owner_ctms[t],
                        layer_tfs[t],
                    )
                    ref_rendered_mask(
                        expected,
                        mask_pm,
                        mask_type,
                        rect[0],
                        rect[1],
                        owner_ctms[t],
                        layer_tfs[t],
                    )
                    assert_true(actual.data == expected.data, "mask w=" + String(w))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
