"""Fallible exhaustive mappings from `TextureFormat` to `MTLPixelFormat`, and from `VertexFormat` to
`MTLVertexFormat` (`metal/format.rs`). Also the compact wide-colour pixel format helpers and texture
view format resolution.

Deviations: upstream `format_tests.rs` lives in `tests/test_metal_format.mojo`. `CompactWideColorFormat`
is upstream's `compact_wide_color.rs` enum, defined here because that file is not in this port yet.
"""

from rune_gpu.gpu_format import AstcBlock, AstcChannel, TextureAspect, TextureFormat, VertexFormat
from rune_objc.metal.formats import MTLPixelFormat, MTLVertexFormat


enum CompactWideColorFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Compact 4-byte extended-range formats (`BGR10_XR` / `BGR10_XR_sRGB`)."""

    case Bgr10XrSrgb
    case Bgr10Xr


def _astc_pixel_format(block: AstcBlock, channel: AstcChannel) -> MTLPixelFormat:
    comptime M = MTLPixelFormat
    comptime B = AstcBlock
    comptime C = AstcChannel
    match channel:
        case C.Unorm:
            match block:
                case B.B4x4:
                    return M.ASTC_4x4_LDR
                case B.B5x4:
                    return M.ASTC_5x4_LDR
                case B.B5x5:
                    return M.ASTC_5x5_LDR
                case B.B6x5:
                    return M.ASTC_6x5_LDR
                case B.B6x6:
                    return M.ASTC_6x6_LDR
                case B.B8x5:
                    return M.ASTC_8x5_LDR
                case B.B8x6:
                    return M.ASTC_8x6_LDR
                case B.B8x8:
                    return M.ASTC_8x8_LDR
                case B.B10x5:
                    return M.ASTC_10x5_LDR
                case B.B10x6:
                    return M.ASTC_10x6_LDR
                case B.B10x8:
                    return M.ASTC_10x8_LDR
                case B.B10x10:
                    return M.ASTC_10x10_LDR
                case B.B12x10:
                    return M.ASTC_12x10_LDR
                case B.B12x12:
                    return M.ASTC_12x12_LDR
        case C.UnormSrgb:
            match block:
                case B.B4x4:
                    return M.ASTC_4x4_sRGB
                case B.B5x4:
                    return M.ASTC_5x4_sRGB
                case B.B5x5:
                    return M.ASTC_5x5_sRGB
                case B.B6x5:
                    return M.ASTC_6x5_sRGB
                case B.B6x6:
                    return M.ASTC_6x6_sRGB
                case B.B8x5:
                    return M.ASTC_8x5_sRGB
                case B.B8x6:
                    return M.ASTC_8x6_sRGB
                case B.B8x8:
                    return M.ASTC_8x8_sRGB
                case B.B10x5:
                    return M.ASTC_10x5_sRGB
                case B.B10x6:
                    return M.ASTC_10x6_sRGB
                case B.B10x8:
                    return M.ASTC_10x8_sRGB
                case B.B10x10:
                    return M.ASTC_10x10_sRGB
                case B.B12x10:
                    return M.ASTC_12x10_sRGB
                case B.B12x12:
                    return M.ASTC_12x12_sRGB
        case C.Hdr:
            match block:
                case B.B4x4:
                    return M.ASTC_4x4_HDR
                case B.B5x4:
                    return M.ASTC_5x4_HDR
                case B.B5x5:
                    return M.ASTC_5x5_HDR
                case B.B6x5:
                    return M.ASTC_6x5_HDR
                case B.B6x6:
                    return M.ASTC_6x6_HDR
                case B.B8x5:
                    return M.ASTC_8x5_HDR
                case B.B8x6:
                    return M.ASTC_8x6_HDR
                case B.B8x8:
                    return M.ASTC_8x8_HDR
                case B.B10x5:
                    return M.ASTC_10x5_HDR
                case B.B10x6:
                    return M.ASTC_10x6_HDR
                case B.B10x8:
                    return M.ASTC_10x8_HDR
                case B.B10x10:
                    return M.ASTC_10x10_HDR
                case B.B12x10:
                    return M.ASTC_12x10_HDR
                case B.B12x12:
                    return M.ASTC_12x12_HDR


def try_pixel_format(format: TextureFormat) -> Optional[MTLPixelFormat]:
    """Maps `format` to its `MTLPixelFormat`, or `None` when Rune's native Metal backend does not
    implement `format`. Matched exhaustively so new `TextureFormat` variants fail to compile until
    audited."""
    comptime M = MTLPixelFormat
    comptime Tf = TextureFormat
    match format:
        case Tf.R8Unorm():
            return Optional[MTLPixelFormat](M.R8Unorm)
        case Tf.R8Snorm():
            return Optional[MTLPixelFormat](M.R8Snorm)
        case Tf.R8Uint():
            return Optional[MTLPixelFormat](M.R8Uint)
        case Tf.R8Sint():
            return Optional[MTLPixelFormat](M.R8Sint)
        case Tf.R16Unorm():
            return Optional[MTLPixelFormat](M.R16Unorm)
        case Tf.R16Uint():
            return Optional[MTLPixelFormat](M.R16Uint)
        case Tf.R16Sint():
            return Optional[MTLPixelFormat](M.R16Sint)
        case Tf.R16Float():
            return Optional[MTLPixelFormat](M.R16Float)
        case Tf.Rg8Unorm():
            return Optional[MTLPixelFormat](M.RG8Unorm)
        case Tf.Rg8Snorm():
            return Optional[MTLPixelFormat](M.RG8Snorm)
        case Tf.Rg8Uint():
            return Optional[MTLPixelFormat](M.RG8Uint)
        case Tf.Rg8Sint():
            return Optional[MTLPixelFormat](M.RG8Sint)
        case Tf.R32Uint():
            return Optional[MTLPixelFormat](M.R32Uint)
        case Tf.R32Sint():
            return Optional[MTLPixelFormat](M.R32Sint)
        case Tf.R32Float():
            return Optional[MTLPixelFormat](M.R32Float)
        case Tf.Rg16Unorm():
            return Optional[MTLPixelFormat](M.RG16Unorm)
        case Tf.Rg16Uint():
            return Optional[MTLPixelFormat](M.RG16Uint)
        case Tf.Rg16Sint():
            return Optional[MTLPixelFormat](M.RG16Sint)
        case Tf.Rg16Float():
            return Optional[MTLPixelFormat](M.RG16Float)
        case Tf.Rgba8Unorm():
            return Optional[MTLPixelFormat](M.RGBA8Unorm)
        case Tf.Rgba8UnormSrgb():
            return Optional[MTLPixelFormat](M.RGBA8Unorm_sRGB)
        case Tf.Rgba8Snorm():
            return Optional[MTLPixelFormat](M.RGBA8Snorm)
        case Tf.Rgba8Uint():
            return Optional[MTLPixelFormat](M.RGBA8Uint)
        case Tf.Rgba8Sint():
            return Optional[MTLPixelFormat](M.RGBA8Sint)
        case Tf.Bgra8Unorm():
            return Optional[MTLPixelFormat](M.BGRA8Unorm)
        case Tf.Bgra8UnormSrgb():
            return Optional[MTLPixelFormat](M.BGRA8Unorm_sRGB)
        case Tf.Rgb9e5Ufloat():
            return Optional[MTLPixelFormat](M.RGB9E5Float)
        case Tf.Rgb10a2Uint():
            return Optional[MTLPixelFormat](M.RGB10A2Uint)
        case Tf.Rgb10a2Unorm():
            return Optional[MTLPixelFormat](M.RGB10A2Unorm)
        case Tf.Rg11b10Ufloat():
            return Optional[MTLPixelFormat](M.RG11B10Float)
        case Tf.Rg32Uint():
            return Optional[MTLPixelFormat](M.RG32Uint)
        case Tf.Rg32Sint():
            return Optional[MTLPixelFormat](M.RG32Sint)
        case Tf.Rg32Float():
            return Optional[MTLPixelFormat](M.RG32Float)
        case Tf.Rgba16Unorm():
            return Optional[MTLPixelFormat](M.RGBA16Unorm)
        case Tf.Rgba16Uint():
            return Optional[MTLPixelFormat](M.RGBA16Uint)
        case Tf.Rgba16Sint():
            return Optional[MTLPixelFormat](M.RGBA16Sint)
        case Tf.Rgba16Float():
            return Optional[MTLPixelFormat](M.RGBA16Float)
        case Tf.Rgba32Uint():
            return Optional[MTLPixelFormat](M.RGBA32Uint)
        case Tf.Rgba32Sint():
            return Optional[MTLPixelFormat](M.RGBA32Sint)
        case Tf.Rgba32Float():
            return Optional[MTLPixelFormat](M.RGBA32Float)
        case Tf.Stencil8():
            return Optional[MTLPixelFormat](M.Stencil8)
        case Tf.Depth16Unorm():
            return Optional[MTLPixelFormat](M.Depth16Unorm)
        case Tf.Depth24Plus():
            return Optional[MTLPixelFormat](M.Depth32Float)
        case Tf.Depth24PlusStencil8():
            return Optional[MTLPixelFormat](M.Depth32Float_Stencil8)
        case Tf.Depth32Float():
            return Optional[MTLPixelFormat](M.Depth32Float)
        case Tf.Depth32FloatStencil8():
            return Optional[MTLPixelFormat](M.Depth32Float_Stencil8)
        case Tf.Bc1RgbaUnorm():
            return Optional[MTLPixelFormat](M.BC1_RGBA)
        case Tf.Bc1RgbaUnormSrgb():
            return Optional[MTLPixelFormat](M.BC1_RGBA_sRGB)
        case Tf.Bc2RgbaUnorm():
            return Optional[MTLPixelFormat](M.BC2_RGBA)
        case Tf.Bc2RgbaUnormSrgb():
            return Optional[MTLPixelFormat](M.BC2_RGBA_sRGB)
        case Tf.Bc3RgbaUnorm():
            return Optional[MTLPixelFormat](M.BC3_RGBA)
        case Tf.Bc3RgbaUnormSrgb():
            return Optional[MTLPixelFormat](M.BC3_RGBA_sRGB)
        case Tf.Bc4RUnorm():
            return Optional[MTLPixelFormat](M.BC4_RUnorm)
        case Tf.Bc4RSnorm():
            return Optional[MTLPixelFormat](M.BC4_RSnorm)
        case Tf.Bc5RgUnorm():
            return Optional[MTLPixelFormat](M.BC5_RGUnorm)
        case Tf.Bc5RgSnorm():
            return Optional[MTLPixelFormat](M.BC5_RGSnorm)
        case Tf.Bc6hRgbUfloat():
            return Optional[MTLPixelFormat](M.BC6H_RGBUfloat)
        case Tf.Bc6hRgbFloat():
            return Optional[MTLPixelFormat](M.BC6H_RGBFloat)
        case Tf.Bc7RgbaUnorm():
            return Optional[MTLPixelFormat](M.BC7_RGBAUnorm)
        case Tf.Bc7RgbaUnormSrgb():
            return Optional[MTLPixelFormat](M.BC7_RGBAUnorm_sRGB)
        case Tf.Etc2Rgb8Unorm():
            return Optional[MTLPixelFormat](M.ETC2_RGB8)
        case Tf.Etc2Rgb8UnormSrgb():
            return Optional[MTLPixelFormat](M.ETC2_RGB8_sRGB)
        case Tf.Etc2Rgb8A1Unorm():
            return Optional[MTLPixelFormat](M.ETC2_RGB8A1)
        case Tf.Etc2Rgb8A1UnormSrgb():
            return Optional[MTLPixelFormat](M.ETC2_RGB8A1_sRGB)
        case Tf.Etc2Rgba8Unorm():
            return Optional[MTLPixelFormat](M.EAC_RGBA8)
        case Tf.Etc2Rgba8UnormSrgb():
            return Optional[MTLPixelFormat](M.EAC_RGBA8_sRGB)
        case Tf.EacR11Unorm():
            return Optional[MTLPixelFormat](M.EAC_R11Unorm)
        case Tf.EacR11Snorm():
            return Optional[MTLPixelFormat](M.EAC_R11Snorm)
        case Tf.EacRg11Unorm():
            return Optional[MTLPixelFormat](M.EAC_RG11Unorm)
        case Tf.EacRg11Snorm():
            return Optional[MTLPixelFormat](M.EAC_RG11Snorm)
        case Tf.Astc(block, channel):
            return Optional[MTLPixelFormat](_astc_pixel_format(block, channel))
        case Tf.R16Snorm() | Tf.Rg16Snorm() | Tf.Rgba16Snorm() | Tf.R64Uint() | Tf.NV12() | Tf.P010():
            return None


def compact_pixel_format(format: CompactWideColorFormat) -> MTLPixelFormat:
    """Maps a compact 4-byte extended-range wide-color format to its `MTLPixelFormat`."""
    if format == CompactWideColorFormat.Bgr10XrSrgb:
        return MTLPixelFormat.BGR10_XR_sRGB
    return MTLPixelFormat.BGR10_XR


def compact_format_of_mtl(format: MTLPixelFormat) -> Optional[CompactWideColorFormat]:
    """Identifies a compact 4-byte extended-range `MTLPixelFormat`."""
    if format == MTLPixelFormat.BGR10_XR_sRGB:
        return Optional[CompactWideColorFormat](CompactWideColorFormat.Bgr10XrSrgb)
    if format == MTLPixelFormat.BGR10_XR:
        return Optional[CompactWideColorFormat](CompactWideColorFormat.Bgr10Xr)
    return None


def try_vertex_format(format: VertexFormat) -> Optional[MTLVertexFormat]:
    """Maps `format` to its `MTLVertexFormat`, or `None` for `Float64*` (which needs
    `Features.VERTEX_ATTRIBUTE_64BIT`, and Metal has no hardware format for it)."""
    comptime M = MTLVertexFormat
    comptime V = VertexFormat
    match format:
        case V.Unorm8:
            return Optional[MTLVertexFormat](M.UCharNormalized)
        case V.Snorm8:
            return Optional[MTLVertexFormat](M.CharNormalized)
        case V.Uint8:
            return Optional[MTLVertexFormat](M.UChar)
        case V.Sint8:
            return Optional[MTLVertexFormat](M.Char)
        case V.Unorm8x2:
            return Optional[MTLVertexFormat](M.UChar2Normalized)
        case V.Snorm8x2:
            return Optional[MTLVertexFormat](M.Char2Normalized)
        case V.Uint8x2:
            return Optional[MTLVertexFormat](M.UChar2)
        case V.Sint8x2:
            return Optional[MTLVertexFormat](M.Char2)
        case V.Unorm8x4:
            return Optional[MTLVertexFormat](M.UChar4Normalized)
        case V.Snorm8x4:
            return Optional[MTLVertexFormat](M.Char4Normalized)
        case V.Uint8x4:
            return Optional[MTLVertexFormat](M.UChar4)
        case V.Sint8x4:
            return Optional[MTLVertexFormat](M.Char4)
        case V.Unorm16:
            return Optional[MTLVertexFormat](M.UShortNormalized)
        case V.Snorm16:
            return Optional[MTLVertexFormat](M.ShortNormalized)
        case V.Uint16:
            return Optional[MTLVertexFormat](M.UShort)
        case V.Sint16:
            return Optional[MTLVertexFormat](M.Short)
        case V.Float16:
            return Optional[MTLVertexFormat](M.Half)
        case V.Unorm16x2:
            return Optional[MTLVertexFormat](M.UShort2Normalized)
        case V.Snorm16x2:
            return Optional[MTLVertexFormat](M.Short2Normalized)
        case V.Uint16x2:
            return Optional[MTLVertexFormat](M.UShort2)
        case V.Sint16x2:
            return Optional[MTLVertexFormat](M.Short2)
        case V.Float16x2:
            return Optional[MTLVertexFormat](M.Half2)
        case V.Unorm16x4:
            return Optional[MTLVertexFormat](M.UShort4Normalized)
        case V.Snorm16x4:
            return Optional[MTLVertexFormat](M.Short4Normalized)
        case V.Uint16x4:
            return Optional[MTLVertexFormat](M.UShort4)
        case V.Sint16x4:
            return Optional[MTLVertexFormat](M.Short4)
        case V.Float16x4:
            return Optional[MTLVertexFormat](M.Half4)
        case V.Uint32:
            return Optional[MTLVertexFormat](M.UInt)
        case V.Sint32:
            return Optional[MTLVertexFormat](M.Int)
        case V.Float32:
            return Optional[MTLVertexFormat](M.Float)
        case V.Uint32x2:
            return Optional[MTLVertexFormat](M.UInt2)
        case V.Sint32x2:
            return Optional[MTLVertexFormat](M.Int2)
        case V.Float32x2:
            return Optional[MTLVertexFormat](M.Float2)
        case V.Uint32x3:
            return Optional[MTLVertexFormat](M.UInt3)
        case V.Sint32x3:
            return Optional[MTLVertexFormat](M.Int3)
        case V.Float32x3:
            return Optional[MTLVertexFormat](M.Float3)
        case V.Uint32x4:
            return Optional[MTLVertexFormat](M.UInt4)
        case V.Sint32x4:
            return Optional[MTLVertexFormat](M.Int4)
        case V.Float32x4:
            return Optional[MTLVertexFormat](M.Float4)
        case V.Unorm10_10_10_2:
            return Optional[MTLVertexFormat](M.UInt1010102Normalized)
        case V.Unorm8x4Bgra:
            return Optional[MTLVertexFormat](M.UChar4Normalized_BGRA)
        case V.Float64 | V.Float64x2 | V.Float64x3 | V.Float64x4:
            return None



def try_view_pixel_format(
    texture_format: TextureFormat,
    view_format: Optional[TextureFormat],
    aspect: TextureAspect,
) -> Optional[MTLPixelFormat]:
    """Metal pixel format for a texture view over a texture of `texture_format`, or `None` when the
    requested format or aspect is unsupported or incompatible with `texture_format`.

    Combined depth-stencil formats use `X32_Stencil8` for stencil-only views and keep
    `Depth32Float_Stencil8` for depth-only views (Metal forbids aliasing combined depth-stencil
    textures to `Depth32Float`)."""
    var base_opt = texture_format.aspect_specific_format(aspect)
    if not base_opt:
        return None
    var base = base_opt.value().copy()
    var req = view_format.value().copy() if view_format else base.copy()
    if req.remove_srgb_suffix() != base.remove_srgb_suffix():
        return None
    if texture_format.is_combined_depth_stencil_format():
        if aspect == TextureAspect.StencilOnly:
            return Optional[MTLPixelFormat](MTLPixelFormat.X32_Stencil8)
        if aspect == TextureAspect.DepthOnly or aspect == TextureAspect.All:
            return try_pixel_format(texture_format)
        return None
    return try_pixel_format(req)
