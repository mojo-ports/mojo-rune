# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_gpu.gpu_format import AstcBlock, AstcChannel, Extent3d, TextureAspect, TextureDimension, TextureFormat
from rune_gpu.gpu_surface import DisplayCoarseRange, DisplayHdrInfo, DisplayHeadroom, DisplayLuminance
from rune_gpu.gpu_texture import BufferTextureCopyInfoError, TexelCopyBufferLayout, get_buffer_texture_copy_info
from rune_gpu.gpu_types import InternalCounter


def e3(w: UInt32, h: UInt32, d: UInt32) -> Extent3d:
    return Extent3d(w, h, d)


def test_physical_size_and_mip_level_size_guard_u32_boundary_and_high_mip_shifts() raises:
    var astc = TextureFormat.Astc(AstcBlock.B12x12, AstcChannel.Unorm)
    var near_max = e3(UInt32.max, UInt32.max - 2, 5)
    assert_true(near_max.physical_size(astc) == e3(UInt32.max, UInt32.max, 5))
    var max_aligned = e3(UInt32.max - 3, 13, 2)
    assert_true(max_aligned.physical_size(astc) == e3(UInt32.max - 3, 24, 2))
    var zero = e3(0, 0, 3)
    assert_true(zero.physical_size(astc) == e3(0, 0, 3))

    var base = e3(64, 32, 6)
    var levels = List[UInt32]()
    levels.append(32)
    levels.append(33)
    levels.append(64)
    levels.append(UInt32.max)
    for level in levels:
        assert_true(base.mip_level_size(level, TextureDimension.D1) == e3(1, 1, 1))
        assert_true(base.mip_level_size(level, TextureDimension.D2) == e3(1, 1, 6))
        assert_true(base.mip_level_size(level, TextureDimension.D3) == e3(1, 1, 1))
    assert_true(base.mip_level_size(1, TextureDimension.D2) == e3(32, 16, 6))
    assert_true(base.mip_level_size(1, TextureDimension.D3) == e3(32, 16, 3))


def test_theoretical_memory_footprint_saturates_on_u64_overflow() raises:
    var huge = e3(UInt32.max, UInt32.max, UInt32.max)
    assert_equal(TextureFormat.Rgba32Float().theoretical_memory_footprint(huge), UInt64.max)
    var astc = TextureFormat.Astc(AstcBlock.B12x12, AstcChannel.Unorm)
    assert_equal(astc.theoretical_memory_footprint(huge), UInt64.max)
    assert_equal(
        TextureFormat.Rgba32Float().theoretical_memory_footprint(e3(1 << 30, 1 << 30, 1)), UInt64.max
    )
    assert_equal(
        TextureFormat.R8Unorm().theoretical_memory_footprint(e3(UInt32.max, UInt32.max, 2)), UInt64.max
    )
    assert_equal(
        TextureFormat.R8Unorm().theoretical_memory_footprint(e3(UInt32.max, UInt32.max, 1)),
        UInt64(UInt32.max) * UInt64(UInt32.max),
    )
    assert_equal(TextureFormat.Rgba8Unorm().theoretical_memory_footprint(e3(4, 2, 3)), 96)


def test_buffer_texture_copy_info_rejects_non_copyable_format_aspects_without_panicking() raises:
    var layout = TexelCopyBufferLayout()
    var size = e3(4, 2, 1)
    var fmts = List[TextureFormat]()
    var asps = List[TextureAspect]()
    fmts.append(TextureFormat.Depth24Plus())
    asps.append(TextureAspect.All)
    fmts.append(TextureFormat.Depth24Plus())
    asps.append(TextureAspect.DepthOnly)
    fmts.append(TextureFormat.Depth24PlusStencil8())
    asps.append(TextureAspect.All)
    fmts.append(TextureFormat.Depth24PlusStencil8())
    asps.append(TextureAspect.DepthOnly)
    fmts.append(TextureFormat.Depth32FloatStencil8())
    asps.append(TextureAspect.All)
    fmts.append(TextureFormat.NV12())
    asps.append(TextureAspect.All)
    fmts.append(TextureFormat.NV12())
    asps.append(TextureAspect.Plane2)
    fmts.append(TextureFormat.P010())
    asps.append(TextureAspect.All)
    for i in range(len(fmts)):
        var r = get_buffer_texture_copy_info(layout, fmts[i], asps[i], size)
        assert_false(r.ok)
        assert_true(r.err == BufferTextureCopyInfoError.UnknownFormatCopySize)
    var nv12 = get_buffer_texture_copy_info(layout, TextureFormat.NV12(), TextureAspect.Plane0, size)
    assert_true(nv12.ok)
    assert_equal(nv12.info.block_size_bytes, 1)
    assert_equal(nv12.info.bytes_in_copy, 8)
    var d32 = get_buffer_texture_copy_info(layout, TextureFormat.Depth32FloatStencil8(), TextureAspect.DepthOnly, size)
    assert_true(d32.ok)
    assert_equal(d32.info.block_size_bytes, 4)
    assert_equal(d32.info.bytes_in_copy, 32)


def hdr_cur(v: Float32) -> DisplayHdrInfo:
    var info = DisplayHdrInfo()
    var h = DisplayHeadroom()
    h.current = Optional[Float32](v)
    info.headroom = Optional[DisplayHeadroom](h)
    return info


def hdr_lum(mx: Float32, sdr: Float32) -> DisplayHdrInfo:
    var info = DisplayHdrInfo()
    var l = DisplayLuminance()
    l.max_nits = Optional[Float32](mx)
    l.sdr_white_nits = Optional[Float32](sdr)
    info.luminance = Optional[DisplayLuminance](l)
    return info


def test_tone_map_headroom_rejects_non_positive_and_overflowing_ratios() raises:
    var bads = List[Float32]()
    bads.append(0.0)
    bads.append(-0.0)
    bads.append(-1.5)
    bads.append(nan[DType.float32]())
    bads.append(inf[DType.float32]())
    bads.append(-inf[DType.float32]())
    for b in bads:
        assert_false(Bool(hdr_cur(b).tone_map_headroom()))

    var fb = hdr_lum(800.0, 200.0)
    var h = DisplayHeadroom()
    h.current = Optional[Float32](-2.0)
    fb.headroom = Optional[DisplayHeadroom](h)
    assert_equal(fb.tone_map_headroom().value(), 4.0)

    var fs = DisplayHdrInfo()
    var h0 = DisplayHeadroom()
    h0.current = Optional[Float32](0.0)
    fs.headroom = Optional[DisplayHeadroom](h0)
    var c = DisplayCoarseRange()
    c.high_dynamic_range = Optional[Bool](False)
    fs.coarse = Optional[DisplayCoarseRange](c)
    assert_equal(fs.tone_map_headroom().value(), 1.0)

    assert_equal(hdr_cur(2.5).tone_map_headroom().value(), 2.5)

    var mxs = List[Float32]()
    var sds = List[Float32]()
    mxs.append(0.0)
    sds.append(200.0)
    mxs.append(-100.0)
    sds.append(200.0)
    mxs.append(1000.0)
    sds.append(0.0)
    mxs.append(1000.0)
    sds.append(-200.0)
    mxs.append(nan[DType.float32]())
    sds.append(200.0)
    mxs.append(1000.0)
    sds.append(inf[DType.float32]())
    mxs.append(Float32.max_finite)
    sds.append(Float32(1.17549435e-38))
    mxs.append(Float32(1.17549435e-38))
    sds.append(Float32.max_finite)
    for i in range(len(mxs)):
        assert_false(Bool(hdr_lum(mxs[i], sds[i]).tone_map_headroom()))


def test_internal_counter_sub_handles_isize_min_without_negation_overflow() raises:
    var counter = InternalCounter()
    counter.set(Int.min)
    counter.sub(Int.min)
    assert_equal(counter.read(), 0)
    counter.set(-1)
    counter.sub(Int.min)
    assert_equal(counter.read(), 0)
    counter.set(0)
    counter.sub(Int.min)
    assert_equal(counter.read(), 0)
    counter.set(10)
    counter.sub(3)
    assert_equal(counter.read(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
