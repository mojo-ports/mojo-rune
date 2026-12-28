# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/foundation_coretext.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The CoreVideo and CoreText tests of `foundation_coretext.rs` (six tests), plus the unit test
`core_text/font.rs` unit tests (two).

Deviations: `Option<&T>` / `Option<&mut T>` arguments are raw pointers (`x.as_ptr()`, `addr_of(v)`
or 0); `Result<CfRef<T>, CVReturn>` is `CfStatusResult[T]`; slices are `List`s; owners whose raw
pointer is passed are kept alive with `_ = x^`.
"""

from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.cf.objects import CFAttributedString
from rune_objc.cf.string import CFString
from rune_objc.cf.sys import CFRange
from rune_objc.cf.values import CFDictionary
from rune_objc.core_graphics.mod import (
    CGColorSpace, CGContext, CGFont, CGFontGetTypeID, CGImageAlphaInfo, CGPath, CGPathGetTypeID,
)
from rune_objc.core_text.mod import (
    CTFont, CTFontCollection, CTFontDescriptor, CTFontManagerScope, CTFontOrientation,
    CTFontSymbolicTraits, CTFontTableOptions, CTFontTableTag, CTFontUIFontType, CTLine, CTRun, CTRunStatus, CTTypesetter,
    has_supported_outline_tags, is_supported_outline_table_tag, kCTFontAttributeName, kCTFontTableCFF,
    kCTFontTableCFF2, kCTFontTableGlyf, kCTFontTableHvgl,
)
from rune_objc.core_video.mod import (
    CVAttachmentMode, CVBuffer, CVDisplayLink, CVImageBuffer, CVMetalTexture, CVMetalTextureCache,
    CVPixelBuffer, CVPixelBufferLockFlags, CVSMPTETime, CVTime, CVTimeFlags, CVTimeStamp,
    CVTimeStampFlags, OwnedCVMetalTexture, current_host_time, host_clock_frequency,
    kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferColorPrimariesKey,
    kCVPixelBufferIOSurfacePropertiesKey, kCVPixelFormatType_32BGRA,
    kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVReturnSuccess, metal_texture_type_id,
)
from rune_objc.runtime.mod import CGPoint, RefType, addr_of, expect


def assert_ref_type[T: RefType]():
    pass


def test_core_video_abi_and_pixel_buffer() raises:
    assert_ref_type[CVBuffer]()
    assert_ref_type[CVImageBuffer]()
    assert_ref_type[CVPixelBuffer]()
    assert_equal(size_of[CVSMPTETime](), 24)
    assert_equal(size_of[CVTime](), 16)
    assert_equal(size_of[CVTimeStamp](), 80)
    assert_equal(CVTimeFlags.IsIndefinite.bits(), 1)
    assert_equal(CVTimeStampFlags.HostTimeValid.bits(), 2)
    assert_equal(CVAttachmentMode.ShouldPropagate.value, 1)
    assert_equal(CVPixelBufferLockFlags.ReadOnly.bits(), 1)
    assert_equal(kCVPixelFormatType_32BGRA, 0x42475241)  # b"BGRA"
    assert_equal(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 0x34323076)  # b"420v"
    assert_equal(kCVReturnSuccess, 0)
    assert_true(CVPixelBuffer.cf_type_id() != 0)
    assert_true(current_host_time() > 0)
    assert_true(host_clock_frequency() > 0.0)

    var created = CVPixelBuffer.create(8, 4, kCVPixelFormatType_32BGRA, 0)
    var pb = expect(created.ok.copy(), "CVPixelBuffer::create")
    assert_equal(pb[].width(), 8)
    assert_equal(pb[].height(), 4)
    assert_equal(pb[].pixel_format_type(), kCVPixelFormatType_32BGRA)
    assert_false(pb[].is_planar())
    assert_false(Bool(pb[].width_of_plane(0)))
    assert_false(Bool(pb[].height_of_plane(0)))
    assert_false(Bool(pb[].bytes_per_row_of_plane(0)))
    var _ib: CVImageBuffer = pb[].as_image_buffer()
    var _b: CVBuffer = pb[].as_buffer()

    assert_equal(pb[].lock_base_address(CVPixelBufferLockFlags.ReadOnly), kCVReturnSuccess)
    assert_true(pb[].base_address() != 0)
    assert_true(pb[].base_address_of_plane(0) == 0)
    assert_equal(pb[].unlock_base_address(CVPixelBufferLockFlags.ReadOnly), kCVReturnSuccess)

    pb[].set_attachment(
        kCVImageBufferColorPrimariesKey(), kCVImageBufferColorPrimaries_ITU_R_709_2(),
        CVAttachmentMode.ShouldPropagate,
    )
    var mode = CVAttachmentMode.ShouldNotPropagate
    var attached = pb[].copy_attachment(kCVImageBufferColorPrimariesKey(), addr_of(mode))
    assert_true(Bool(attached))
    assert_true(mode == CVAttachmentMode.ShouldPropagate)

    assert_ref_type[CVDisplayLink]()
    assert_true(CVDisplayLink.cf_type_id() != 0)
    var link = CVDisplayLink.create_with_active_cg_displays()
    if link.is_ok():
        var l = expect(link.ok.copy(), "display link")
        assert_false(l[].is_running())
        _ = l[].nominal_output_video_refresh_period()
    _ = pb^


def test_core_video_iosurface_bridge() raises:
    var empty = CFDictionary.from_pairs(List[Int](), List[Int]())
    var attrs = CFDictionary.from_pairs([kCVPixelBufferIOSurfacePropertiesKey()], [empty.as_type_ref()])
    var created = CVPixelBuffer.create(8, 4, kCVPixelFormatType_32BGRA, attrs.as_ptr())
    if created.is_ok():
        var pb = expect(created.ok.copy(), "pixel buffer")
        var surface = pb[].iosurface()
        if surface:
            var s = surface.take()
            assert_equal(s[].width(), 8)
            assert_equal(s[].height(), 4)
    _ = attrs^
    _ = empty^


def test_core_text_font_line_and_typesetter() raises:
    assert_ref_type[CTFont]()
    assert_ref_type[CTFontDescriptor]()
    assert_ref_type[CTFontCollection]()
    assert_ref_type[CTLine]()
    assert_ref_type[CTRun]()
    assert_ref_type[CTTypesetter]()

    assert_equal(CTFontUIFontType.System.value, 2)
    assert_equal(CTFontOrientation.Default.value, 0)
    assert_equal(CTFontSymbolicTraits.TraitItalic.bits(), 1)
    assert_equal(CTFontSymbolicTraits.TraitBold.bits(), 2)
    assert_equal(CTFontSymbolicTraits.TraitMonoSpace.bits(), 1 << 10)
    assert_equal(CTFontManagerScope.Process.value, 1)
    assert_equal(CTRunStatus.RightToLeft.bits(), 1)

    assert_true(CTFont.cf_type_id() != 0)
    assert_true(CTFontDescriptor.cf_type_id() != 0)
    assert_true(CTFontCollection.cf_type_id() != 0)
    assert_true(CTLine.cf_type_id() != 0)
    assert_true(CTRun.cf_type_id() != 0)
    assert_true(CTTypesetter.cf_type_id() != 0)

    var font = expect(CTFont.new_ui_font_for_language(CTFontUIFontType.System, 16.0, 0), "system UI font")
    assert_equal(font[].size(), 16.0)
    assert_true(font[].ascent() > 0.0)
    assert_true(font[].glyph_count() > 0)

    _ = font[].copy_default_cascade_list_for_languages(0)
    var desc = font[].copy_font_descriptor()
    if desc:
        _ = desc.value()[].matching_font_descriptor(0)

    var chars: List[UInt16] = [UInt16(ord("A"))]
    var glyphs: List[UInt16] = [0]
    assert_true(font[].glyphs_for_characters(chars, glyphs))
    var bounds = font[].bounding_rects_for_glyphs(CTFontOrientation.Default, glyphs)
    assert_true(bounds.size.width > 0.0)

    var attrs = CFDictionary.from_pairs([kCTFontAttributeName()], [font.as_type_ref()])
    var text = CFString.from_str("Hello")
    var attr_str = expect(CFAttributedString.create(text[], attrs.as_ptr()), "CFAttributedString")

    var typesetter = expect(CTTypesetter.with_attributed_string(attr_str[]), "CTTypesetter")
    var brk = typesetter[].suggest_line_break(0, 1000.0)
    assert_equal(brk, 5)
    var line = expect(typesetter[].line(CFRange(0, brk)), "CTLine")
    assert_equal(line[].glyph_count(), 5)
    var ascent: Float64 = 0.0
    var width = line[].typographic_bounds(addr_of(ascent))
    assert_true(width > 0.0 and ascent > 0.0)

    var runs = expect(line[].glyph_runs(), "glyph_runs")
    assert_false(runs[].is_empty())
    var run = CTRun(expect(runs[].get_raw(0), "first run"))
    var count = run.glyph_count()
    var run_glyphs = List[UInt16](length=count, fill=0)
    var indices = List[Int](length=count, fill=0)
    run.glyphs(CFRange(0, 0), run_glyphs)
    run.string_indices(CFRange(0, 0), indices)
    assert_true(Bool(run.attributes()))
    _ = runs^
    _ = attrs^
    _ = text^
    _ = attr_str^
    _ = font^


def test_core_text_core_graphics_bridge() raises:
    assert_ref_type[CGFont]()
    assert_ref_type[CGPath]()
    assert_true(CGFontGetTypeID() != 0)
    assert_true(CGPathGetTypeID() != 0)

    var font = expect(CTFont.new_ui_font_for_language(CTFontUIFontType.System, 16.0, 0), "system UI font")
    var pair = font[].copy_graphics_font()
    assert_true(Bool(pair[0]))

    var chars: List[UInt16] = [UInt16(ord("H"))]
    var glyphs: List[UInt16] = [0]
    assert_true(font[].glyphs_for_characters(chars, glyphs))
    var _path = font[].create_path_for_glyph(glyphs[0], 0)

    var space = expect(CGColorSpace.new_device_gray(), "DeviceGray")
    var pixels = List[UInt8](length=32 * 32, fill=0)
    var ctx = expect(
        CGContext.new_bitmap(Int(pixels.unsafe_ptr()), 32, 32, 8, 32, space.as_ptr(), CGImageAlphaInfo.None_.value),
        "CGBitmapContext",
    )
    font[].draw_glyphs(glyphs, [CGPoint(4.0, 8.0)], ctx[])
    _ = ctx^
    _ = pixels^
    _ = space^
    _ = font^


def test_core_video_core_graphics_bridge() raises:
    var created = CVPixelBuffer.create(4, 4, kCVPixelFormatType_32BGRA, 0)
    var pb = expect(created.ok.copy(), "CVPixelBuffer::create")
    pb[].set_attachment(
        kCVImageBufferColorPrimariesKey(), kCVImageBufferColorPrimaries_ITU_R_709_2(),
        CVAttachmentMode.ShouldPropagate,
    )
    _ = pb[].color_space()
    var atts = pb[].copy_attachments(CVAttachmentMode.ShouldPropagate)
    if atts:
        var a = atts.take()
        _ = CVImageBuffer.create_color_space_from_attachments(a[])
    _ = pb^


def test_core_video_metal_bridge() raises:
    assert_ref_type[CVMetalTexture]()
    assert_ref_type[CVMetalTextureCache]()
    assert_true(CVMetalTexture.cf_type_id() != 0)
    assert_true(CVMetalTextureCache.cf_type_id() != 0)
    assert_equal(CVMetalTexture.cf_type_id(), metal_texture_type_id())
    _ = size_of[OwnedCVMetalTexture]()


def test_supported_outline_table_tags_match_glyf_cff_cff2_and_hvgl() raises:
    comptime CMAP = CTFontTableTag(0x636D6170)  # b"cmap"
    comptime HEAD = CTFontTableTag(0x68656164)  # b"head"
    assert_true(is_supported_outline_table_tag(kCTFontTableGlyf))
    assert_true(is_supported_outline_table_tag(kCTFontTableCFF))
    assert_true(is_supported_outline_table_tag(kCTFontTableCFF2))
    assert_true(is_supported_outline_table_tag(kCTFontTableHvgl))
    assert_false(is_supported_outline_table_tag(CMAP))
    assert_false(is_supported_outline_table_tag(0))

    assert_true(has_supported_outline_tags([CMAP, kCTFontTableGlyf, HEAD]))
    assert_true(has_supported_outline_tags([kCTFontTableCFF]))
    assert_true(has_supported_outline_tags([HEAD, kCTFontTableCFF2]))
    assert_true(has_supported_outline_tags([kCTFontTableHvgl, kCTFontTableGlyf]))
    assert_true(has_supported_outline_tags([kCTFontTableHvgl]))
    assert_true(has_supported_outline_tags([CMAP, HEAD, kCTFontTableHvgl]))
    assert_false(has_supported_outline_tags([CMAP, HEAD]))
    assert_false(has_supported_outline_tags(List[CTFontTableTag]()))


def test_system_ui_font_reports_available_tables_and_supported_outlines() raises:
    var font = expect(CTFont.new_ui_font_for_language(CTFontUIFontType.System, 16.0, 0), "system UI font")
    var tables = expect(font[].copy_available_tables(CTFontTableOptions.NoOptions), "available tables")
    assert_false(tables[].is_empty())
    assert_true(font[].has_supported_outlines())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
