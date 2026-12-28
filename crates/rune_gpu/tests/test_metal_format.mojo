# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/metal/format_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_gpu.gpu_features import is_mapped_texture_format, is_supported_vertex_format
from rune_gpu.gpu_format import AstcBlock, AstcChannel, TextureFormat, VertexFormat
from rune_gpu.metal.format import try_pixel_format, try_vertex_format
from rune_objc.metal.formats import MTLPixelFormat, MTLVertexFormat


def _is_px(got: Optional[MTLPixelFormat], want: MTLPixelFormat) -> Bool:
    if got:
        return got.value() == want
    return False


def _is_vx(got: Optional[MTLVertexFormat], want: MTLVertexFormat) -> Bool:
    if got:
        return got.value() == want
    return False


def _insert_unique(mut seen: List[UInt], value: UInt) -> Bool:
    for v in seen:
        if v == value:
            return False
    seen.append(value)
    return True


def test_all_core_texture_formats_and_unmapped_formats_match_table() raises:
    var core: List[Tuple[TextureFormat, MTLPixelFormat]] = [
        (TextureFormat.R8Unorm(), MTLPixelFormat.R8Unorm),
        (TextureFormat.R8Snorm(), MTLPixelFormat.R8Snorm),
        (TextureFormat.R8Uint(), MTLPixelFormat.R8Uint),
        (TextureFormat.R8Sint(), MTLPixelFormat.R8Sint),
        (TextureFormat.R16Uint(), MTLPixelFormat.R16Uint),
        (TextureFormat.R16Sint(), MTLPixelFormat.R16Sint),
        (TextureFormat.R16Float(), MTLPixelFormat.R16Float),
        (TextureFormat.Rg8Unorm(), MTLPixelFormat.RG8Unorm),
        (TextureFormat.Rg8Snorm(), MTLPixelFormat.RG8Snorm),
        (TextureFormat.Rg8Uint(), MTLPixelFormat.RG8Uint),
        (TextureFormat.Rg8Sint(), MTLPixelFormat.RG8Sint),
        (TextureFormat.R32Uint(), MTLPixelFormat.R32Uint),
        (TextureFormat.R32Sint(), MTLPixelFormat.R32Sint),
        (TextureFormat.R32Float(), MTLPixelFormat.R32Float),
        (TextureFormat.Rg16Uint(), MTLPixelFormat.RG16Uint),
        (TextureFormat.Rg16Sint(), MTLPixelFormat.RG16Sint),
        (TextureFormat.Rg16Float(), MTLPixelFormat.RG16Float),
        (TextureFormat.Rgba8Unorm(), MTLPixelFormat.RGBA8Unorm),
        (TextureFormat.Rgba8UnormSrgb(), MTLPixelFormat.RGBA8Unorm_sRGB),
        (TextureFormat.Rgba8Snorm(), MTLPixelFormat.RGBA8Snorm),
        (TextureFormat.Rgba8Uint(), MTLPixelFormat.RGBA8Uint),
        (TextureFormat.Rgba8Sint(), MTLPixelFormat.RGBA8Sint),
        (TextureFormat.Bgra8Unorm(), MTLPixelFormat.BGRA8Unorm),
        (TextureFormat.Bgra8UnormSrgb(), MTLPixelFormat.BGRA8Unorm_sRGB),
        (TextureFormat.Rgb9e5Ufloat(), MTLPixelFormat.RGB9E5Float),
        (TextureFormat.Rgb10a2Uint(), MTLPixelFormat.RGB10A2Uint),
        (TextureFormat.Rgb10a2Unorm(), MTLPixelFormat.RGB10A2Unorm),
        (TextureFormat.Rg11b10Ufloat(), MTLPixelFormat.RG11B10Float),
        (TextureFormat.Rg32Uint(), MTLPixelFormat.RG32Uint),
        (TextureFormat.Rg32Sint(), MTLPixelFormat.RG32Sint),
        (TextureFormat.Rg32Float(), MTLPixelFormat.RG32Float),
        (TextureFormat.Rgba16Uint(), MTLPixelFormat.RGBA16Uint),
        (TextureFormat.Rgba16Sint(), MTLPixelFormat.RGBA16Sint),
        (TextureFormat.Rgba16Float(), MTLPixelFormat.RGBA16Float),
        (TextureFormat.Rgba32Uint(), MTLPixelFormat.RGBA32Uint),
        (TextureFormat.Rgba32Sint(), MTLPixelFormat.RGBA32Sint),
        (TextureFormat.Rgba32Float(), MTLPixelFormat.RGBA32Float),
        (TextureFormat.Stencil8(), MTLPixelFormat.Stencil8),
        (TextureFormat.Depth16Unorm(), MTLPixelFormat.Depth16Unorm),
        (TextureFormat.Depth24Plus(), MTLPixelFormat.Depth32Float),
        (TextureFormat.Depth24PlusStencil8(), MTLPixelFormat.Depth32Float_Stencil8),
        (TextureFormat.Depth32Float(), MTLPixelFormat.Depth32Float),
    ]
    assert_equal(len(core), 42)
    for entry in core:
        var fmt = entry[0].copy()
        var expected = entry[1]
        assert_true(fmt.required_features().is_empty())
        assert_true(_is_px(try_pixel_format(fmt), expected))
        assert_true(is_mapped_texture_format(fmt))
    # Extra mapped optional formats (CoreVideo planes + Depth32FloatStencil8).
    var extra: List[Tuple[TextureFormat, MTLPixelFormat]] = [
        (TextureFormat.Depth32FloatStencil8(), MTLPixelFormat.Depth32Float_Stencil8),
        (TextureFormat.R16Unorm(), MTLPixelFormat.R16Unorm),
        (TextureFormat.Rg16Unorm(), MTLPixelFormat.RG16Unorm),
        (TextureFormat.Rgba16Unorm(), MTLPixelFormat.RGBA16Unorm),
    ]
    for entry in extra:
        var fmt = entry[0].copy()
        assert_true(_is_px(try_pixel_format(fmt), entry[1]))
        assert_true(is_mapped_texture_format(fmt))
    # Unmapped optional formats always return None and agree with is_mapped_texture_format.
    var unmapped: List[TextureFormat] = [
        TextureFormat.R16Snorm(),
        TextureFormat.Rg16Snorm(),
        TextureFormat.Rgba16Snorm(),
        TextureFormat.R64Uint(),
        TextureFormat.NV12(),
        TextureFormat.P010(),
    ]
    for fmt in unmapped:
        assert_false(fmt.required_features().is_empty())
        assert_false(try_pixel_format(fmt))
        assert_false(is_mapped_texture_format(fmt))


def test_all_vertex_formats_map_to_distinct_metal_formats_except_float64() raises:
    var supported: List[Tuple[VertexFormat, MTLVertexFormat]] = [
        (VertexFormat.Unorm8, MTLVertexFormat.UCharNormalized),
        (VertexFormat.Snorm8, MTLVertexFormat.CharNormalized),
        (VertexFormat.Uint8, MTLVertexFormat.UChar),
        (VertexFormat.Sint8, MTLVertexFormat.Char),
        (VertexFormat.Unorm8x2, MTLVertexFormat.UChar2Normalized),
        (VertexFormat.Snorm8x2, MTLVertexFormat.Char2Normalized),
        (VertexFormat.Uint8x2, MTLVertexFormat.UChar2),
        (VertexFormat.Sint8x2, MTLVertexFormat.Char2),
        (VertexFormat.Unorm8x4, MTLVertexFormat.UChar4Normalized),
        (VertexFormat.Snorm8x4, MTLVertexFormat.Char4Normalized),
        (VertexFormat.Uint8x4, MTLVertexFormat.UChar4),
        (VertexFormat.Sint8x4, MTLVertexFormat.Char4),
        (VertexFormat.Unorm16, MTLVertexFormat.UShortNormalized),
        (VertexFormat.Snorm16, MTLVertexFormat.ShortNormalized),
        (VertexFormat.Uint16, MTLVertexFormat.UShort),
        (VertexFormat.Sint16, MTLVertexFormat.Short),
        (VertexFormat.Float16, MTLVertexFormat.Half),
        (VertexFormat.Unorm16x2, MTLVertexFormat.UShort2Normalized),
        (VertexFormat.Snorm16x2, MTLVertexFormat.Short2Normalized),
        (VertexFormat.Uint16x2, MTLVertexFormat.UShort2),
        (VertexFormat.Sint16x2, MTLVertexFormat.Short2),
        (VertexFormat.Float16x2, MTLVertexFormat.Half2),
        (VertexFormat.Unorm16x4, MTLVertexFormat.UShort4Normalized),
        (VertexFormat.Snorm16x4, MTLVertexFormat.Short4Normalized),
        (VertexFormat.Uint16x4, MTLVertexFormat.UShort4),
        (VertexFormat.Sint16x4, MTLVertexFormat.Short4),
        (VertexFormat.Float16x4, MTLVertexFormat.Half4),
        (VertexFormat.Uint32, MTLVertexFormat.UInt),
        (VertexFormat.Sint32, MTLVertexFormat.Int),
        (VertexFormat.Float32, MTLVertexFormat.Float),
        (VertexFormat.Uint32x2, MTLVertexFormat.UInt2),
        (VertexFormat.Sint32x2, MTLVertexFormat.Int2),
        (VertexFormat.Float32x2, MTLVertexFormat.Float2),
        (VertexFormat.Uint32x3, MTLVertexFormat.UInt3),
        (VertexFormat.Sint32x3, MTLVertexFormat.Int3),
        (VertexFormat.Float32x3, MTLVertexFormat.Float3),
        (VertexFormat.Uint32x4, MTLVertexFormat.UInt4),
        (VertexFormat.Sint32x4, MTLVertexFormat.Int4),
        (VertexFormat.Float32x4, MTLVertexFormat.Float4),
        (VertexFormat.Unorm10_10_10_2, MTLVertexFormat.UInt1010102Normalized),
        (VertexFormat.Unorm8x4Bgra, MTLVertexFormat.UChar4Normalized_BGRA),
    ]
    assert_equal(len(supported), 41)
    var seen = List[UInt]()
    for entry in supported:
        var fmt = entry[0].copy()
        var expected = entry[1]
        assert_true(_is_vx(try_vertex_format(fmt), expected))
        assert_true(is_supported_vertex_format(fmt))
        assert_true(_insert_unique(seen, expected.value), "duplicate MTLVertexFormat")
    var float64 = [VertexFormat.Float64, VertexFormat.Float64x2, VertexFormat.Float64x3, VertexFormat.Float64x4]
    for fmt in float64:
        assert_false(try_vertex_format(fmt))
        assert_false(is_supported_vertex_format(fmt))


def test_all_compressed_formats_map_to_distinct_metal_pixel_formats() raises:
    var formats: List[Tuple[TextureFormat, MTLPixelFormat]] = [
        (TextureFormat.Bc1RgbaUnorm(), MTLPixelFormat.BC1_RGBA),
        (TextureFormat.Bc1RgbaUnormSrgb(), MTLPixelFormat.BC1_RGBA_sRGB),
        (TextureFormat.Bc2RgbaUnorm(), MTLPixelFormat.BC2_RGBA),
        (TextureFormat.Bc2RgbaUnormSrgb(), MTLPixelFormat.BC2_RGBA_sRGB),
        (TextureFormat.Bc3RgbaUnorm(), MTLPixelFormat.BC3_RGBA),
        (TextureFormat.Bc3RgbaUnormSrgb(), MTLPixelFormat.BC3_RGBA_sRGB),
        (TextureFormat.Bc4RUnorm(), MTLPixelFormat.BC4_RUnorm),
        (TextureFormat.Bc4RSnorm(), MTLPixelFormat.BC4_RSnorm),
        (TextureFormat.Bc5RgUnorm(), MTLPixelFormat.BC5_RGUnorm),
        (TextureFormat.Bc5RgSnorm(), MTLPixelFormat.BC5_RGSnorm),
        (TextureFormat.Bc6hRgbUfloat(), MTLPixelFormat.BC6H_RGBUfloat),
        (TextureFormat.Bc6hRgbFloat(), MTLPixelFormat.BC6H_RGBFloat),
        (TextureFormat.Bc7RgbaUnorm(), MTLPixelFormat.BC7_RGBAUnorm),
        (TextureFormat.Bc7RgbaUnormSrgb(), MTLPixelFormat.BC7_RGBAUnorm_sRGB),
        (TextureFormat.Etc2Rgb8Unorm(), MTLPixelFormat.ETC2_RGB8),
        (TextureFormat.Etc2Rgb8UnormSrgb(), MTLPixelFormat.ETC2_RGB8_sRGB),
        (TextureFormat.Etc2Rgb8A1Unorm(), MTLPixelFormat.ETC2_RGB8A1),
        (TextureFormat.Etc2Rgb8A1UnormSrgb(), MTLPixelFormat.ETC2_RGB8A1_sRGB),
        (TextureFormat.Etc2Rgba8Unorm(), MTLPixelFormat.EAC_RGBA8),
        (TextureFormat.Etc2Rgba8UnormSrgb(), MTLPixelFormat.EAC_RGBA8_sRGB),
        (TextureFormat.EacR11Unorm(), MTLPixelFormat.EAC_R11Unorm),
        (TextureFormat.EacR11Snorm(), MTLPixelFormat.EAC_R11Snorm),
        (TextureFormat.EacRg11Unorm(), MTLPixelFormat.EAC_RG11Unorm),
        (TextureFormat.EacRg11Snorm(), MTLPixelFormat.EAC_RG11Snorm),
    ]
    var astc_blocks: List[Tuple[AstcBlock, MTLPixelFormat, MTLPixelFormat, MTLPixelFormat]] = [
        (AstcBlock.B4x4, MTLPixelFormat.ASTC_4x4_LDR, MTLPixelFormat.ASTC_4x4_sRGB, MTLPixelFormat.ASTC_4x4_HDR),
        (AstcBlock.B5x4, MTLPixelFormat.ASTC_5x4_LDR, MTLPixelFormat.ASTC_5x4_sRGB, MTLPixelFormat.ASTC_5x4_HDR),
        (AstcBlock.B5x5, MTLPixelFormat.ASTC_5x5_LDR, MTLPixelFormat.ASTC_5x5_sRGB, MTLPixelFormat.ASTC_5x5_HDR),
        (AstcBlock.B6x5, MTLPixelFormat.ASTC_6x5_LDR, MTLPixelFormat.ASTC_6x5_sRGB, MTLPixelFormat.ASTC_6x5_HDR),
        (AstcBlock.B6x6, MTLPixelFormat.ASTC_6x6_LDR, MTLPixelFormat.ASTC_6x6_sRGB, MTLPixelFormat.ASTC_6x6_HDR),
        (AstcBlock.B8x5, MTLPixelFormat.ASTC_8x5_LDR, MTLPixelFormat.ASTC_8x5_sRGB, MTLPixelFormat.ASTC_8x5_HDR),
        (AstcBlock.B8x6, MTLPixelFormat.ASTC_8x6_LDR, MTLPixelFormat.ASTC_8x6_sRGB, MTLPixelFormat.ASTC_8x6_HDR),
        (AstcBlock.B8x8, MTLPixelFormat.ASTC_8x8_LDR, MTLPixelFormat.ASTC_8x8_sRGB, MTLPixelFormat.ASTC_8x8_HDR),
        (AstcBlock.B10x5, MTLPixelFormat.ASTC_10x5_LDR, MTLPixelFormat.ASTC_10x5_sRGB, MTLPixelFormat.ASTC_10x5_HDR),
        (AstcBlock.B10x6, MTLPixelFormat.ASTC_10x6_LDR, MTLPixelFormat.ASTC_10x6_sRGB, MTLPixelFormat.ASTC_10x6_HDR),
        (AstcBlock.B10x8, MTLPixelFormat.ASTC_10x8_LDR, MTLPixelFormat.ASTC_10x8_sRGB, MTLPixelFormat.ASTC_10x8_HDR),
        (AstcBlock.B10x10, MTLPixelFormat.ASTC_10x10_LDR, MTLPixelFormat.ASTC_10x10_sRGB, MTLPixelFormat.ASTC_10x10_HDR),
        (AstcBlock.B12x10, MTLPixelFormat.ASTC_12x10_LDR, MTLPixelFormat.ASTC_12x10_sRGB, MTLPixelFormat.ASTC_12x10_HDR),
        (AstcBlock.B12x12, MTLPixelFormat.ASTC_12x12_LDR, MTLPixelFormat.ASTC_12x12_sRGB, MTLPixelFormat.ASTC_12x12_HDR),
    ]
    for entry in astc_blocks:
        var block = entry[0]
        formats.append((TextureFormat.Astc(block, AstcChannel.Unorm), entry[1]))
        formats.append((TextureFormat.Astc(block, AstcChannel.UnormSrgb), entry[2]))
        formats.append((TextureFormat.Astc(block, AstcChannel.Hdr), entry[3]))
    assert_equal(len(formats), 66)
    var seen = List[UInt]()
    for entry in formats:
        var fmt = entry[0].copy()
        var expected = entry[1]
        assert_true(_is_px(try_pixel_format(fmt), expected))
        assert_true(is_mapped_texture_format(fmt))
        assert_true(_insert_unique(seen, expected.value), "duplicate MTLPixelFormat")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
