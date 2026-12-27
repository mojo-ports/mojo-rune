# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/mipmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`TextureFormatClass` and the exhaustive `classify_texture_format` table, split out of the mipmap
module so `gpu_features` and `gpu_mipmap` can both use it without an import cycle. The `match` has
no wildcard, so a new `TextureFormat` variant fails to compile until audited, like upstream."""

from rune_gpu.gpu_format import TextureFormat


enum TextureFormatClass(Copyable, ImplicitlyCopyable, Equatable):
    case ColorLinearFull
    case Rgb10a2Unorm
    case ColorSrgb
    case Rg11b10Ufloat
    case Float32Single
    case Float32Multi
    case Int32Single
    case IntColor
    case Rgb10a2Uint
    case DepthStencil
    case SampleCopyFilter
    case Norm16Unorm
    case Norm16Snorm
    case UnmappedOther

    def debug(self) -> String:
        match self:
            case TextureFormatClass.ColorLinearFull:
                return "ColorLinearFull"
            case TextureFormatClass.Rgb10a2Unorm:
                return "Rgb10a2Unorm"
            case TextureFormatClass.ColorSrgb:
                return "ColorSrgb"
            case TextureFormatClass.Rg11b10Ufloat:
                return "Rg11b10Ufloat"
            case TextureFormatClass.Float32Single:
                return "Float32Single"
            case TextureFormatClass.Float32Multi:
                return "Float32Multi"
            case TextureFormatClass.Int32Single:
                return "Int32Single"
            case TextureFormatClass.IntColor:
                return "IntColor"
            case TextureFormatClass.Rgb10a2Uint:
                return "Rgb10a2Uint"
            case TextureFormatClass.DepthStencil:
                return "DepthStencil"
            case TextureFormatClass.SampleCopyFilter:
                return "SampleCopyFilter"
            case TextureFormatClass.Norm16Unorm:
                return "Norm16Unorm"
            case TextureFormatClass.Norm16Snorm:
                return "Norm16Snorm"
            case TextureFormatClass.UnmappedOther:
                return "UnmappedOther"


def classify_texture_format(format: TextureFormat) -> TextureFormatClass:
    comptime C = TextureFormatClass
    comptime Tf = TextureFormat
    match format:
        case (
            Tf.R8Unorm()
            | Tf.R8Snorm()
            | Tf.Rg8Unorm()
            | Tf.Rg8Snorm()
            | Tf.Rgba8Unorm()
            | Tf.Rgba8Snorm()
            | Tf.Bgra8Unorm()
            | Tf.R16Float()
            | Tf.Rg16Float()
            | Tf.Rgba16Float()
        ):
            return C.ColorLinearFull
        case Tf.Rgb10a2Unorm():
            return C.Rgb10a2Unorm
        case Tf.Rgba8UnormSrgb() | Tf.Bgra8UnormSrgb():
            return C.ColorSrgb
        case Tf.Rg11b10Ufloat():
            return C.Rg11b10Ufloat
        case Tf.R32Float():
            return C.Float32Single
        case Tf.Rg32Float() | Tf.Rgba32Float():
            return C.Float32Multi
        case Tf.R32Uint() | Tf.R32Sint():
            return C.Int32Single
        case (
            Tf.R8Uint()
            | Tf.R8Sint()
            | Tf.Rg8Uint()
            | Tf.Rg8Sint()
            | Tf.Rgba8Uint()
            | Tf.Rgba8Sint()
            | Tf.R16Uint()
            | Tf.R16Sint()
            | Tf.Rg16Uint()
            | Tf.Rg16Sint()
            | Tf.Rgba16Uint()
            | Tf.Rgba16Sint()
            | Tf.Rg32Uint()
            | Tf.Rg32Sint()
            | Tf.Rgba32Uint()
            | Tf.Rgba32Sint()
        ):
            return C.IntColor
        case Tf.Rgb10a2Uint():
            return C.Rgb10a2Uint
        case (
            Tf.Stencil8()
            | Tf.Depth16Unorm()
            | Tf.Depth24Plus()
            | Tf.Depth24PlusStencil8()
            | Tf.Depth32Float()
            | Tf.Depth32FloatStencil8()
        ):
            return C.DepthStencil
        case (
            Tf.Rgb9e5Ufloat()
            | Tf.Bc1RgbaUnorm()
            | Tf.Bc1RgbaUnormSrgb()
            | Tf.Bc2RgbaUnorm()
            | Tf.Bc2RgbaUnormSrgb()
            | Tf.Bc3RgbaUnorm()
            | Tf.Bc3RgbaUnormSrgb()
            | Tf.Bc4RUnorm()
            | Tf.Bc4RSnorm()
            | Tf.Bc5RgUnorm()
            | Tf.Bc5RgSnorm()
            | Tf.Bc6hRgbUfloat()
            | Tf.Bc6hRgbFloat()
            | Tf.Bc7RgbaUnorm()
            | Tf.Bc7RgbaUnormSrgb()
            | Tf.Etc2Rgb8Unorm()
            | Tf.Etc2Rgb8UnormSrgb()
            | Tf.Etc2Rgb8A1Unorm()
            | Tf.Etc2Rgb8A1UnormSrgb()
            | Tf.Etc2Rgba8Unorm()
            | Tf.Etc2Rgba8UnormSrgb()
            | Tf.EacR11Unorm()
            | Tf.EacR11Snorm()
            | Tf.EacRg11Unorm()
            | Tf.EacRg11Snorm()
            | Tf.Astc(_, _)
        ):
            return C.SampleCopyFilter
        case Tf.R16Unorm() | Tf.Rg16Unorm() | Tf.Rgba16Unorm():
            return C.Norm16Unorm
        case Tf.R16Snorm() | Tf.Rg16Snorm() | Tf.Rgba16Snorm():
            return C.Norm16Snorm
        case Tf.R64Uint() | Tf.NV12() | Tf.P010():
            return C.UnmappedOther
