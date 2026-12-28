# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/graphics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreGraphics, IOSurface, QuartzCore and Metal binding tests (all five upstream tests).

Deviations: `Option<&T>` arguments are raw pointers (`x[].as_ptr()` or 0); owners whose raw
pointer is passed are kept alive to the end with `_ = x^` (Mojo destroys values after last use).
"""

from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.cf.values import CFData, CFDictionary, CFNumber
from rune_objc.core_graphics.mod import (
    BooleanT, CGBitmapInfo, CGColor, CGColorRenderingIntent, CGColorSpace, CGColorSpaceModel, CGContext,
    CGDataProvider, CGError, CGImage, CGImageAlphaInfo, CGImageByteOrderInfo, kCGFloatingWindowLevel,
    kCGNormalWindowLevel,
)
from rune_objc.io_surface import (
    IOSurface, IOSurfaceLockOptions, kIOSurfaceBytesPerElement, kIOSurfaceHeight,
    kIOSurfacePixelFormat, kIOSurfaceWidth,
)
from rune_objc.metal.mod import (
    MTLClearColor, MTLColorWriteMask, MTLCommandBufferStatus, MTLCompareFunction, MTLCounterDontSample,
    MTLCounterResultTimestamp, MTLDepthStencilDescriptor, MTLDevice, MTLGPUFamily, MTLLanguageVersion,
    MTLOrigin, MTLPipelineOption, MTLPixelFormat, MTLRegion, MTLRenderPassDescriptor,
    MTLRenderPipelineDescriptor, MTLResourceOptions, MTLSamplerDescriptor, MTLScissorRect, MTLSize,
    MTLTextureDescriptor, MTLTextureUsage, MTLVertexDescriptor, MTLVertexFormat, MTLViewport,
    copy_all_devices, create_system_default_device,
)
from rune_objc.quartz_core.mod import (
    CAAutoresizingMask, CACornerMask, CAEDRMetadata, CAFrameRateRange, CALayer, CAMetalDrawable,
    CAMetalLayer, CATransaction, current_media_time,
)
from rune_objc.runtime.mod import CGFloat, CGPoint, CGRect, CGSize, RefType, box_value, expect, free, peek


def assert_ref_type[T: RefType]():
    pass


def test_core_graphics_color_space_bitmap_and_image() raises:
    assert_ref_type[CGColorSpace]()
    assert_ref_type[CGColor]()
    assert_ref_type[CGDataProvider]()
    assert_ref_type[CGImage]()
    assert_ref_type[CGContext]()

    assert_equal(size_of[BooleanT](), 4)
    assert_equal(CGError.Success.value, 0)
    assert_equal(CGError.Failure.value, 1000)
    assert_equal(CGImageAlphaInfo.PremultipliedFirst.value, 2)
    assert_equal(CGImageByteOrderInfo.Order32Little.value, 0x2000)
    assert_equal(kCGNormalWindowLevel, 0)
    assert_equal(kCGFloatingWindowLevel, 3)

    var srgb = expect(CGColorSpace.srgb(), "sRGB CGColorSpace")
    assert_true(srgb[].model() == CGColorSpaceModel.RGB)
    assert_equal(srgb[].number_of_components(), 3)
    var name = expect(srgb[].name(), "sRGB name")
    assert_equal(name[].to_string_utf8(), "kCGColorSpaceSRGB")
    assert_false(srgb[].is_wide_gamut_rgb())

    var p3 = expect(CGColorSpace.display_p3(), "Display P3 CGColorSpace")
    assert_true(p3[].is_wide_gamut_rgb())

    var gray = expect(CGColorSpace.new_device_gray(), "DeviceGray")
    assert_true(gray[].model() == CGColorSpaceModel.Monochrome)

    var comps: List[CGFloat] = [0.25, 0.5, 0.75, 1.0]
    var color = expect(CGColor.new(srgb.as_ptr(), Int(comps.unsafe_ptr())), "CGColor")
    assert_equal(color[].number_of_components(), 4)
    assert_true(color[].equal_to_color(color[]))
    _ = comps^

    var pixels = List[UInt8](length=4 * 4 * 4, fill=0)
    var ctx = expect(
        CGContext.new_bitmap(
            Int(pixels.unsafe_ptr()), 4, 4, 8, 16, srgb.as_ptr(),
            CGImageAlphaInfo.PremultipliedLast.value,
        ),
        "CGBitmapContext",
    )
    ctx[].set_should_antialias(True)
    ctx[].set_allows_font_smoothing(True)
    ctx[].set_should_smooth_fonts(True)
    var img_from_ctx = expect(ctx[].create_image(), "CGBitmapContextCreateImage")
    _ = ctx^
    assert_equal(img_from_ctx[].width(), 4)
    assert_equal(img_from_ctx[].height(), 4)

    var cf_data = CFData.from_bytes(pixels)
    _ = pixels^
    var provider = expect(CGDataProvider.with_cf_data(cf_data[]), "CGDataProvider")
    var info = CGBitmapInfo(
        CGImageAlphaInfo.PremultipliedFirst.value | CGImageByteOrderInfo.Order32Little.value
    )
    var img = expect(
        CGImage.new(
            4, 4, 8, 32, 16, srgb.as_ptr(), info, provider.as_ptr(), 0, False,
            CGColorRenderingIntent.RenderingIntentDefault,
        ),
        "CGImageCreate",
    )
    assert_equal(img[].width(), 4)
    assert_equal(img[].bytes_per_row(), 16)
    _ = srgb^
    _ = provider^
    _ = cf_data^


def test_io_surface_create_lock_and_query() raises:
    assert_ref_type[IOSurface]()
    assert_true(IOSurface.cf_type_id() != 0)
    assert_equal(IOSurfaceLockOptions.ReadOnly.bits(), 1)
    assert_equal(IOSurfaceLockOptions.AvoidSync.bits(), 2)

    var w = CFNumber.from_i32(8)
    var h = CFNumber.from_i32(4)
    var bpe = CFNumber.from_i32(4)
    var fmt = CFNumber.from_i32(0x42475241)  # b"BGRA"
    var props = CFDictionary.from_pairs(
        [kIOSurfaceWidth(), kIOSurfaceHeight(), kIOSurfaceBytesPerElement(), kIOSurfacePixelFormat()],
        [w.as_type_ref(), h.as_type_ref(), bpe.as_type_ref(), fmt.as_type_ref()],
    )
    var created = IOSurface.create(props[])
    if created:
        var surface = created.take()
        assert_equal(surface[].width(), 8)
        assert_equal(surface[].height(), 4)
        assert_equal(surface[].bytes_per_element(), 4)
        assert_equal(surface[].pixel_format(), 0x42475241)
        assert_equal(surface[].lock(IOSurfaceLockOptions.ReadOnly, 0), 0)
        assert_true(surface[].base_address() != 0)
        assert_equal(surface[].unlock(IOSurfaceLockOptions.ReadOnly, 0), 0)
    _ = props^
    _ = w^
    _ = h^
    _ = bpe^
    _ = fmt^


def test_quartz_core_layers_and_transaction() raises:
    assert_ref_type[CALayer]()
    assert_ref_type[CAMetalLayer]()
    assert_ref_type[CAMetalDrawable]()
    assert_ref_type[CAEDRMetadata]()
    assert_equal(size_of[CAFrameRateRange](), 12)
    assert_equal(
        (CAAutoresizingMask.LayerWidthSizable | CAAutoresizingMask.LayerHeightSizable).bits(), 18
    )
    assert_equal(CACornerMask.LayerMaxXMaxYCorner.bits(), 8)
    assert_true(current_media_time() > 0.0)

    CATransaction.begin()
    CATransaction.set_disable_actions(True)
    assert_true(CATransaction.disable_actions())

    var root = CALayer.new()
    var metal = CAMetalLayer.new()
    var bounds = CGRect(CGPoint(0.0, 0.0), CGSize(120.0, 80.0))
    root[].set_bounds(bounds)
    metal[].set_frame(bounds)
    metal[].set_contents_scale(2.0)
    metal[].set_opaque(False)
    metal[].set_framebuffer_only(True)
    metal[].set_drawable_size(CGSize(240.0, 160.0))
    root[].add_sublayer(metal[].view[CALayer]())

    assert_true(root[].bounds() == bounds)
    assert_equal(metal[].contents_scale(), 2.0)
    assert_false(metal[].is_opaque())
    assert_true(metal[].framebuffer_only())
    assert_true(metal[].drawable_size() == CGSize(240.0, 160.0))
    assert_true(Bool(metal[].superlayer()))
    metal[].remove_from_superlayer()
    assert_false(Bool(metal[].superlayer()))

    _ = CAEDRMetadata.is_available()
    CATransaction.commit()
    _ = root^


def test_metal_abi_and_descriptors() raises:
    assert_ref_type[MTLDevice]()
    assert_equal(size_of[MTLOrigin](), 3 * size_of[UInt]())
    assert_equal(size_of[MTLSize](), 3 * size_of[UInt]())
    assert_equal(size_of[MTLRegion](), 6 * size_of[UInt]())
    assert_equal(size_of[MTLClearColor](), 32)
    assert_equal(size_of[MTLViewport](), 48)
    assert_equal(size_of[MTLScissorRect](), 4 * size_of[UInt]())
    assert_equal(size_of[MTLCounterResultTimestamp](), 8)
    assert_equal(MTLCounterDontSample, UInt.max)

    assert_equal(MTLPixelFormat.RGBA8Unorm.value, 70)
    assert_equal(MTLPixelFormat.BGRA8Unorm.value, 80)
    assert_equal(MTLPixelFormat.BGR10_XR.value, 554)
    assert_equal(MTLPixelFormat.BGR10_XR_sRGB.value, 555)
    assert_equal(MTLPixelFormat.Depth32Float_Stencil8.value, 260)
    assert_equal(MTLPixelFormat.X32_Stencil8.value, 261)
    assert_equal(MTLVertexFormat.Float4.value, 31)
    assert_equal(MTLVertexFormat.UChar4Normalized_BGRA.value, 42)
    assert_equal(MTLVertexFormat.Half.value, 53)
    assert_equal(MTLGPUFamily.Apple1.value, 1001)
    assert_equal(MTLGPUFamily.Mac2.value, 2002)
    assert_equal(MTLGPUFamily.Metal3.value, 5001)
    assert_equal(MTLLanguageVersion.Version3_0.value, 3 << 16)
    assert_equal(MTLCommandBufferStatus.Completed.value, 4)
    assert_equal(MTLColorWriteMask.Red.bits(), 8)
    assert_equal(MTLColorWriteMask.Alpha.bits(), 1)
    assert_equal(MTLColorWriteMask.All.bits(), 0xF)
    assert_equal(MTLResourceOptions.StorageModeShared.bits(), 0)
    assert_equal(MTLResourceOptions.StorageModePrivate.bits(), 0x20)
    assert_equal(MTLPipelineOption.FailOnBinaryArchiveMiss.bits(), 4)
    assert_equal((MTLTextureUsage.ShaderRead | MTLTextureUsage.RenderTarget).bits(), 5)

    var tex = MTLTextureDescriptor.new()
    tex[].set_pixel_format(MTLPixelFormat.RGBA8Unorm)
    var _rp = MTLRenderPassDescriptor.new()
    var _pipe = MTLRenderPipelineDescriptor.new()
    var ds = MTLDepthStencilDescriptor.new()
    ds[].set_depth_compare_function(MTLCompareFunction.Less)
    ds[].set_depth_write_enabled(True)
    var _samp = MTLSamplerDescriptor.new()
    var _vtx = MTLVertexDescriptor.new()
    _ = tex^
    _ = ds^


def test_metal_device_enumeration() raises:
    var all = copy_all_devices()
    var dev = create_system_default_device()
    if dev:
        var d = dev.take()
        assert_true(d[].name().to_string_utf8().byte_length() > 0)
        assert_true(all[].len() >= 1)
    _ = all^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
