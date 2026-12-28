# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/spatial.rs (mod tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the spatial node table ABI and the spatial-tagged kind codecs."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.math import inf, nan
from std.memory import bitcast
from rune_paint.spatial import (
    MAX_SPATIAL_NODES, SPATIAL_TABLE_BYTES, SPATIAL_FLAG_HAS_FADE, SPATIAL_FLAG_HAS_ROUND_CLIP,
    SPATIAL_FLAG_HAS_OPACITY, SPATIAL_FLAG_FRAC_OFFSET, SPATIAL_FLAG_FRAC_CLIP,
    SPATIAL_FLAG_EXEMPT_FADE, SpatialNode,
)
from rune_paint.instance import (
    Instance, Kind, NO_CLIP, KIND_GLYPH, pack_kind_spatial, unpack_spatial_id, unpack_kind_spatial,
    SPATIAL_PARAMS_TAG,
)
from rune_paint.bounds import quad_bounds, layer_bounds, pixel_bounds
from rune_paint.types import V4, U4

comptime NAN = nan[DType.float32]()
comptime INF = inf[DType.float32]()


def _u32(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _f32_from_bits(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


def test_identity_layout() raises:
    var id = SpatialNode.identity()
    assert_equal(id.offset[0], 0.0)
    assert_equal(id.offset[1], 0.0)
    assert_equal(id.opacity, 1.0)
    assert_equal(id.meta, 0)
    for k in range(4):
        assert_equal(id.clip[k], NO_CLIP[k])
        assert_equal(id.fade[k], 0)
    assert_true(id.is_identity())
    assert_equal(SPATIAL_TABLE_BYTES, 12288)
    assert_true(SPATIAL_TABLE_BYTES <= 16384)
    assert_equal(SPATIAL_TABLE_BYTES % 256, 0)
    assert_equal(MAX_SPATIAL_NODES, 256)


def test_zeroed_is_not_identity() raises:
    var z = SpatialNode(SIMD[DType.float32, 2](0.0, 0.0), 0.0, 0, V4(0), U4(0))
    assert_false(z.is_identity())


def test_flag_bits_are_distinct() raises:
    var flags = List[UInt32]()
    flags.append(SPATIAL_FLAG_HAS_FADE)
    flags.append(SPATIAL_FLAG_HAS_ROUND_CLIP)
    flags.append(SPATIAL_FLAG_HAS_OPACITY)
    flags.append(SPATIAL_FLAG_FRAC_OFFSET)
    flags.append(SPATIAL_FLAG_FRAC_CLIP)
    flags.append(SPATIAL_FLAG_EXEMPT_FADE)
    var seen: UInt32 = 0
    for k in range(len(flags)):
        var f = flags[k]
        assert_true(f != 0 and (f & (f - 1)) == 0)
        assert_equal(seen & f, 0)
        assert_true(f < (1 << 8))
        seen |= f


def test_pack_unpack_kind_spatial_round_trips() raises:
    assert_equal(_u32(pack_kind_spatial(Kind.Rect, 1)), 0x4B200010)
    assert_equal(_u32(pack_kind_spatial(Kind.Glyph, 255)), 0x4B200FF2)
    assert_equal(_u32(pack_kind_spatial(Kind.BackdropBlur, 65535)), 0x4B2FFFFD)
    for k in range(14):
        var kind = Kind.from_u8(UInt8(k)).value()
        var plain = pack_kind_spatial(kind, 0)
        assert_equal(_u32(plain), _u32(kind.as_f32()))
        assert_true(Kind.from_f32(plain).value() == kind)
        assert_equal(unpack_spatial_id(plain), 0)
        var sids = List[UInt16]()
        sids.append(1)
        sids.append(2)
        sids.append(17)
        sids.append(255)
        sids.append(256)
        sids.append(1024)
        sids.append(65535)
        for s in range(len(sids)):
            var tagged = pack_kind_spatial(kind, sids[s])
            assert_true(isfinite_f32(tagged))
            assert_true(Kind.from_f32(tagged).value() == kind)
            assert_equal(unpack_spatial_id(tagged), sids[s])
    var bads = List[Float32]()
    bads.append(99.0)
    bads.append(-1.0)
    bads.append(14.0)
    bads.append(NAN)
    bads.append(INF)
    bads.append(-INF)
    bads.append(_f32_from_bits(SPATIAL_PARAMS_TAG))
    bads.append(_f32_from_bits(SPATIAL_PARAMS_TAG | (1 << 4) | 14))
    bads.append(_f32_from_bits(SPATIAL_PARAMS_TAG | (1 << 4) | 15))
    for b in range(len(bads)):
        assert_false(Kind.from_f32(bads[b]).__bool__())
        assert_equal(unpack_spatial_id(bads[b]), 0)


def isfinite_f32(v: Float32) -> Bool:
    return v == v and v != INF and v != -INF


def test_instance_spatial_id_matches_untagged_bounds() raises:
    var rect = Instance(
        V4(10.0, 20.0, 100.0, 40.0),  # rect
        V4(0),  # radii
        V4(0),  # fill
        V4(0),  # border
        V4(0.0, Kind.Rect.as_f32(), 0.0, 1.0),  # params
        V4(4.0, 6.0, -40.0, 30.0),  # uv
        NO_CLIP,  # clip
        U4(0),  # fade
    )
    var tagged = rect.with_spatial_id(7)
    assert_true(tagged.kind().value() == Kind.Rect)
    assert_equal(tagged.spatial_id(), 7)
    var qa = quad_bounds(tagged)
    var qb = quad_bounds(rect)
    assert_equal(qa.some, qb.some)
    for k in range(4):
        assert_equal(qa.b[k], qb.b[k])
    var la = layer_bounds(tagged)
    var lb = layer_bounds(rect)
    for k in range(4):
        assert_equal(la[k], lb[k])
    var pa = pixel_bounds(tagged, 200, 200)
    var pb = pixel_bounds(rect, 200, 200)
    for k in range(4):
        assert_equal(pa[k], pb[k])
    assert_equal(_u32(tagged.with_spatial_id(0).params[1]), _u32(rect.params[1]))

    var rot_glyph = Instance(
        V4(16.0, 24.0, 12.0, 20.0),
        V4(0),
        V4(0),
        V4(0),
        V4(0.5, Kind.Glyph.as_f32(), 0.0, 1.0),
        V4(0),
        NO_CLIP,
        U4(0),
    )
    var tg = rot_glyph.with_spatial_id(42)
    var ga = quad_bounds(tg)
    var gb = quad_bounds(rot_glyph)
    assert_equal(ga.some, gb.some)
    for k in range(4):
        assert_equal(ga.b[k], gb.b[k])

    var bad = rect
    bad.params[1] = 99.0
    var still = bad.with_spatial_id(3)
    assert_equal(_u32(still.params[1]), _u32(Float32(99.0)))
    assert_false(still.kind().__bool__())
    assert_equal(still.spatial_id(), 0)
    assert_false(quad_bounds(still).some)


def test_effective_meta_derives_flags_and_preserves_parent() raises:
    assert_equal(SpatialNode.identity().effective_meta(), 0)
    var node = SpatialNode(
        SIMD[DType.float32, 2](10.25, -4.0),
        0.5,
        SPATIAL_FLAG_EXEMPT_FADE | (3 << 8),
        V4(1.5, 0.0, 100.0, 80.0),
        U4(0x4000, 0, 0, 0x41000000),
    )
    var want = (
        SPATIAL_FLAG_HAS_FADE
        | SPATIAL_FLAG_HAS_ROUND_CLIP
        | SPATIAL_FLAG_HAS_OPACITY
        | SPATIAL_FLAG_FRAC_OFFSET
        | SPATIAL_FLAG_FRAC_CLIP
        | SPATIAL_FLAG_EXEMPT_FADE
        | (3 << 8)
    )
    assert_equal(node.effective_meta(), want)
    var nan_clip = SpatialNode(
        SIMD[DType.float32, 2](0.0, 0.0), 1.0, 0, V4(NAN, 0.0, 10.0, 10.0), U4(0)
    )
    assert_true((nan_clip.effective_meta() & SPATIAL_FLAG_FRAC_CLIP) != 0)


def test_is_identity_matches_exact_identity_bits() raises:
    var id = SpatialNode.identity()
    assert_true(id.is_identity())
    var neg0 = id
    neg0.offset[0] = -0.0
    assert_false(neg0.is_identity())
    var off = id
    off.offset[0] = 1.0
    assert_false(off.is_identity())
    var op = id
    op.opacity = 0.5
    assert_false(op.is_identity())
    var nan_op = id
    nan_op.opacity = NAN
    assert_false(nan_op.is_identity())
    var meta = id
    meta.meta = 1
    assert_false(meta.is_identity())
    var clip = id
    clip.clip = V4(0.0, 0.0, 10.0, 10.0)
    assert_false(clip.is_identity())
    var fade = id
    fade.fade = U4(0, 0, 0, 1)
    assert_false(fade.is_identity())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
