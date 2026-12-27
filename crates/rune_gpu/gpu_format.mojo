# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/format.rs, types/caps.rs and the enums of types/texture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`TextureFormat` (all variants), `AstcBlock`, `AstcChannel`, texture aspect/dimension enums,
format capability queries and `VertexFormat`, matching wgpu-types 30.0.1.

Mostly generated from the Rust source by a script (match arms are translated one to one), so the
arm order and grouping stay diffable. `TextureFormat` is a `union` because `Astc` carries a payload.
Tuples such as `(u32, u32)` become `Tuple[UInt32, UInt32]`.
"""

from std.os import abort

from rune_gpu.gpu_flags import Features, TextureChannel, TextureFormatFeatureFlags, TextureUsages


enum AstcBlock(Copyable, ImplicitlyCopyable, Equatable):
    case B4x4
    case B5x4
    case B5x5
    case B6x5
    case B6x6
    case B8x5
    case B8x6
    case B8x8
    case B10x5
    case B10x6
    case B10x8
    case B10x10
    case B12x10
    case B12x12

    def debug(self) -> String:
        match self:
            case AstcBlock.B4x4:
                return "B4x4"
            case AstcBlock.B5x4:
                return "B5x4"
            case AstcBlock.B5x5:
                return "B5x5"
            case AstcBlock.B6x5:
                return "B6x5"
            case AstcBlock.B6x6:
                return "B6x6"
            case AstcBlock.B8x5:
                return "B8x5"
            case AstcBlock.B8x6:
                return "B8x6"
            case AstcBlock.B8x8:
                return "B8x8"
            case AstcBlock.B10x5:
                return "B10x5"
            case AstcBlock.B10x6:
                return "B10x6"
            case AstcBlock.B10x8:
                return "B10x8"
            case AstcBlock.B10x10:
                return "B10x10"
            case AstcBlock.B12x10:
                return "B12x10"
            case AstcBlock.B12x12:
                return "B12x12"


enum AstcChannel(Copyable, ImplicitlyCopyable, Equatable):
    case Unorm
    case UnormSrgb
    case Hdr

    def debug(self) -> String:
        match self:
            case AstcChannel.Unorm:
                return "Unorm"
            case AstcChannel.UnormSrgb:
                return "UnormSrgb"
            case AstcChannel.Hdr:
                return "Hdr"


enum TextureAspect(Copyable, ImplicitlyCopyable, Equatable):
    case All
    case StencilOnly
    case DepthOnly
    case Plane0
    case Plane1
    case Plane2

    @staticmethod
    def from_plane(plane: UInt32) -> Optional[TextureAspect]:
        if plane == 0:
            return Optional[TextureAspect](TextureAspect.Plane0)
        if plane == 1:
            return Optional[TextureAspect](TextureAspect.Plane1)
        if plane == 2:
            return Optional[TextureAspect](TextureAspect.Plane2)
        return None

    def to_plane(self) -> Optional[UInt32]:
        match self:
            case TextureAspect.Plane0:
                return Optional[UInt32](0)
            case TextureAspect.Plane1:
                return Optional[UInt32](1)
            case TextureAspect.Plane2:
                return Optional[UInt32](2)
            case _:
                return None

    def debug(self) -> String:
        match self:
            case TextureAspect.All:
                return "All"
            case TextureAspect.StencilOnly:
                return "StencilOnly"
            case TextureAspect.DepthOnly:
                return "DepthOnly"
            case TextureAspect.Plane0:
                return "Plane0"
            case TextureAspect.Plane1:
                return "Plane1"
            case TextureAspect.Plane2:
                return "Plane2"


enum TextureDimension(Copyable, ImplicitlyCopyable, Equatable):
    case D1
    case D2
    case D3

    def debug(self) -> String:
        match self:
            case TextureDimension.D1:
                return "D1"
            case TextureDimension.D2:
                return "D2"
            case TextureDimension.D3:
                return "D3"


enum TextureViewDimension(Copyable, ImplicitlyCopyable, Equatable):
    case D1
    case D2
    case D2Array
    case Cube
    case CubeArray
    case D3

    def compatible_texture_dimension(self) -> TextureDimension:
        match self:
            case TextureViewDimension.D1:
                return TextureDimension.D1
            case TextureViewDimension.D2 | TextureViewDimension.D2Array | TextureViewDimension.Cube | TextureViewDimension.CubeArray:
                return TextureDimension.D2
            case TextureViewDimension.D3:
                return TextureDimension.D3

    def debug(self) -> String:
        match self:
            case TextureViewDimension.D1:
                return "D1"
            case TextureViewDimension.D2:
                return "D2"
            case TextureViewDimension.D2Array:
                return "D2Array"
            case TextureViewDimension.Cube:
                return "Cube"
            case TextureViewDimension.CubeArray:
                return "CubeArray"
            case TextureViewDimension.D3:
                return "D3"


union TextureSampleType(Copyable, Equatable):
    case Float(Bool)  # filterable
    case Depth()
    case Sint()
    case Uint()

    @staticmethod
    def default() -> TextureSampleType:
        return TextureSampleType.Float(True)

    def debug(self) -> String:
        match self:
            case TextureSampleType.Float(f):
                if f:
                    return "Float { filterable: true }"
                return "Float { filterable: false }"
            case TextureSampleType.Depth():
                return "Depth"
            case TextureSampleType.Sint():
                return "Sint"
            case TextureSampleType.Uint():
                return "Uint"


union TextureFormat(Copyable, Equatable):
    case R8Unorm()
    case R8Snorm()
    case R8Uint()
    case R8Sint()
    case R16Uint()
    case R16Sint()
    case R16Unorm()
    case R16Snorm()
    case R16Float()
    case Rg8Unorm()
    case Rg8Snorm()
    case Rg8Uint()
    case Rg8Sint()
    case R32Uint()
    case R32Sint()
    case R32Float()
    case Rg16Uint()
    case Rg16Sint()
    case Rg16Unorm()
    case Rg16Snorm()
    case Rg16Float()
    case Rgba8Unorm()
    case Rgba8UnormSrgb()
    case Rgba8Snorm()
    case Rgba8Uint()
    case Rgba8Sint()
    case Bgra8Unorm()
    case Bgra8UnormSrgb()
    case Rgb9e5Ufloat()
    case Rgb10a2Uint()
    case Rgb10a2Unorm()
    case Rg11b10Ufloat()
    case R64Uint()
    case Rg32Uint()
    case Rg32Sint()
    case Rg32Float()
    case Rgba16Uint()
    case Rgba16Sint()
    case Rgba16Unorm()
    case Rgba16Snorm()
    case Rgba16Float()
    case Rgba32Uint()
    case Rgba32Sint()
    case Rgba32Float()
    case Stencil8()
    case Depth16Unorm()
    case Depth24Plus()
    case Depth24PlusStencil8()
    case Depth32Float()
    case Depth32FloatStencil8()
    case NV12()
    case P010()
    case Bc1RgbaUnorm()
    case Bc1RgbaUnormSrgb()
    case Bc2RgbaUnorm()
    case Bc2RgbaUnormSrgb()
    case Bc3RgbaUnorm()
    case Bc3RgbaUnormSrgb()
    case Bc4RUnorm()
    case Bc4RSnorm()
    case Bc5RgUnorm()
    case Bc5RgSnorm()
    case Bc6hRgbUfloat()
    case Bc6hRgbFloat()
    case Bc7RgbaUnorm()
    case Bc7RgbaUnormSrgb()
    case Etc2Rgb8Unorm()
    case Etc2Rgb8UnormSrgb()
    case Etc2Rgb8A1Unorm()
    case Etc2Rgb8A1UnormSrgb()
    case Etc2Rgba8Unorm()
    case Etc2Rgba8UnormSrgb()
    case EacR11Unorm()
    case EacR11Snorm()
    case EacRg11Unorm()
    case EacRg11Snorm()
    case Astc(AstcBlock, AstcChannel)

    comptime MAX_TARGET_PIXEL_BYTE_COST: UInt32 = 16

    @staticmethod
    def all_plain() -> List[TextureFormat]:
        """The 76 payload-free variants in declaration order."""
        var l = List[TextureFormat]()
        l.append(TextureFormat.R8Unorm())
        l.append(TextureFormat.R8Snorm())
        l.append(TextureFormat.R8Uint())
        l.append(TextureFormat.R8Sint())
        l.append(TextureFormat.R16Uint())
        l.append(TextureFormat.R16Sint())
        l.append(TextureFormat.R16Unorm())
        l.append(TextureFormat.R16Snorm())
        l.append(TextureFormat.R16Float())
        l.append(TextureFormat.Rg8Unorm())
        l.append(TextureFormat.Rg8Snorm())
        l.append(TextureFormat.Rg8Uint())
        l.append(TextureFormat.Rg8Sint())
        l.append(TextureFormat.R32Uint())
        l.append(TextureFormat.R32Sint())
        l.append(TextureFormat.R32Float())
        l.append(TextureFormat.Rg16Uint())
        l.append(TextureFormat.Rg16Sint())
        l.append(TextureFormat.Rg16Unorm())
        l.append(TextureFormat.Rg16Snorm())
        l.append(TextureFormat.Rg16Float())
        l.append(TextureFormat.Rgba8Unorm())
        l.append(TextureFormat.Rgba8UnormSrgb())
        l.append(TextureFormat.Rgba8Snorm())
        l.append(TextureFormat.Rgba8Uint())
        l.append(TextureFormat.Rgba8Sint())
        l.append(TextureFormat.Bgra8Unorm())
        l.append(TextureFormat.Bgra8UnormSrgb())
        l.append(TextureFormat.Rgb9e5Ufloat())
        l.append(TextureFormat.Rgb10a2Uint())
        l.append(TextureFormat.Rgb10a2Unorm())
        l.append(TextureFormat.Rg11b10Ufloat())
        l.append(TextureFormat.R64Uint())
        l.append(TextureFormat.Rg32Uint())
        l.append(TextureFormat.Rg32Sint())
        l.append(TextureFormat.Rg32Float())
        l.append(TextureFormat.Rgba16Uint())
        l.append(TextureFormat.Rgba16Sint())
        l.append(TextureFormat.Rgba16Unorm())
        l.append(TextureFormat.Rgba16Snorm())
        l.append(TextureFormat.Rgba16Float())
        l.append(TextureFormat.Rgba32Uint())
        l.append(TextureFormat.Rgba32Sint())
        l.append(TextureFormat.Rgba32Float())
        l.append(TextureFormat.Stencil8())
        l.append(TextureFormat.Depth16Unorm())
        l.append(TextureFormat.Depth24Plus())
        l.append(TextureFormat.Depth24PlusStencil8())
        l.append(TextureFormat.Depth32Float())
        l.append(TextureFormat.Depth32FloatStencil8())
        l.append(TextureFormat.NV12())
        l.append(TextureFormat.P010())
        l.append(TextureFormat.Bc1RgbaUnorm())
        l.append(TextureFormat.Bc1RgbaUnormSrgb())
        l.append(TextureFormat.Bc2RgbaUnorm())
        l.append(TextureFormat.Bc2RgbaUnormSrgb())
        l.append(TextureFormat.Bc3RgbaUnorm())
        l.append(TextureFormat.Bc3RgbaUnormSrgb())
        l.append(TextureFormat.Bc4RUnorm())
        l.append(TextureFormat.Bc4RSnorm())
        l.append(TextureFormat.Bc5RgUnorm())
        l.append(TextureFormat.Bc5RgSnorm())
        l.append(TextureFormat.Bc6hRgbUfloat())
        l.append(TextureFormat.Bc6hRgbFloat())
        l.append(TextureFormat.Bc7RgbaUnorm())
        l.append(TextureFormat.Bc7RgbaUnormSrgb())
        l.append(TextureFormat.Etc2Rgb8Unorm())
        l.append(TextureFormat.Etc2Rgb8UnormSrgb())
        l.append(TextureFormat.Etc2Rgb8A1Unorm())
        l.append(TextureFormat.Etc2Rgb8A1UnormSrgb())
        l.append(TextureFormat.Etc2Rgba8Unorm())
        l.append(TextureFormat.Etc2Rgba8UnormSrgb())
        l.append(TextureFormat.EacR11Unorm())
        l.append(TextureFormat.EacR11Snorm())
        l.append(TextureFormat.EacRg11Unorm())
        l.append(TextureFormat.EacRg11Snorm())
        return l^

    def debug(self) -> String:
        """Rust `{:?}` text."""
        match self:
            case TextureFormat.R8Unorm():
                return "R8Unorm"
            case TextureFormat.R8Snorm():
                return "R8Snorm"
            case TextureFormat.R8Uint():
                return "R8Uint"
            case TextureFormat.R8Sint():
                return "R8Sint"
            case TextureFormat.R16Uint():
                return "R16Uint"
            case TextureFormat.R16Sint():
                return "R16Sint"
            case TextureFormat.R16Unorm():
                return "R16Unorm"
            case TextureFormat.R16Snorm():
                return "R16Snorm"
            case TextureFormat.R16Float():
                return "R16Float"
            case TextureFormat.Rg8Unorm():
                return "Rg8Unorm"
            case TextureFormat.Rg8Snorm():
                return "Rg8Snorm"
            case TextureFormat.Rg8Uint():
                return "Rg8Uint"
            case TextureFormat.Rg8Sint():
                return "Rg8Sint"
            case TextureFormat.R32Uint():
                return "R32Uint"
            case TextureFormat.R32Sint():
                return "R32Sint"
            case TextureFormat.R32Float():
                return "R32Float"
            case TextureFormat.Rg16Uint():
                return "Rg16Uint"
            case TextureFormat.Rg16Sint():
                return "Rg16Sint"
            case TextureFormat.Rg16Unorm():
                return "Rg16Unorm"
            case TextureFormat.Rg16Snorm():
                return "Rg16Snorm"
            case TextureFormat.Rg16Float():
                return "Rg16Float"
            case TextureFormat.Rgba8Unorm():
                return "Rgba8Unorm"
            case TextureFormat.Rgba8UnormSrgb():
                return "Rgba8UnormSrgb"
            case TextureFormat.Rgba8Snorm():
                return "Rgba8Snorm"
            case TextureFormat.Rgba8Uint():
                return "Rgba8Uint"
            case TextureFormat.Rgba8Sint():
                return "Rgba8Sint"
            case TextureFormat.Bgra8Unorm():
                return "Bgra8Unorm"
            case TextureFormat.Bgra8UnormSrgb():
                return "Bgra8UnormSrgb"
            case TextureFormat.Rgb9e5Ufloat():
                return "Rgb9e5Ufloat"
            case TextureFormat.Rgb10a2Uint():
                return "Rgb10a2Uint"
            case TextureFormat.Rgb10a2Unorm():
                return "Rgb10a2Unorm"
            case TextureFormat.Rg11b10Ufloat():
                return "Rg11b10Ufloat"
            case TextureFormat.R64Uint():
                return "R64Uint"
            case TextureFormat.Rg32Uint():
                return "Rg32Uint"
            case TextureFormat.Rg32Sint():
                return "Rg32Sint"
            case TextureFormat.Rg32Float():
                return "Rg32Float"
            case TextureFormat.Rgba16Uint():
                return "Rgba16Uint"
            case TextureFormat.Rgba16Sint():
                return "Rgba16Sint"
            case TextureFormat.Rgba16Unorm():
                return "Rgba16Unorm"
            case TextureFormat.Rgba16Snorm():
                return "Rgba16Snorm"
            case TextureFormat.Rgba16Float():
                return "Rgba16Float"
            case TextureFormat.Rgba32Uint():
                return "Rgba32Uint"
            case TextureFormat.Rgba32Sint():
                return "Rgba32Sint"
            case TextureFormat.Rgba32Float():
                return "Rgba32Float"
            case TextureFormat.Stencil8():
                return "Stencil8"
            case TextureFormat.Depth16Unorm():
                return "Depth16Unorm"
            case TextureFormat.Depth24Plus():
                return "Depth24Plus"
            case TextureFormat.Depth24PlusStencil8():
                return "Depth24PlusStencil8"
            case TextureFormat.Depth32Float():
                return "Depth32Float"
            case TextureFormat.Depth32FloatStencil8():
                return "Depth32FloatStencil8"
            case TextureFormat.NV12():
                return "NV12"
            case TextureFormat.P010():
                return "P010"
            case TextureFormat.Bc1RgbaUnorm():
                return "Bc1RgbaUnorm"
            case TextureFormat.Bc1RgbaUnormSrgb():
                return "Bc1RgbaUnormSrgb"
            case TextureFormat.Bc2RgbaUnorm():
                return "Bc2RgbaUnorm"
            case TextureFormat.Bc2RgbaUnormSrgb():
                return "Bc2RgbaUnormSrgb"
            case TextureFormat.Bc3RgbaUnorm():
                return "Bc3RgbaUnorm"
            case TextureFormat.Bc3RgbaUnormSrgb():
                return "Bc3RgbaUnormSrgb"
            case TextureFormat.Bc4RUnorm():
                return "Bc4RUnorm"
            case TextureFormat.Bc4RSnorm():
                return "Bc4RSnorm"
            case TextureFormat.Bc5RgUnorm():
                return "Bc5RgUnorm"
            case TextureFormat.Bc5RgSnorm():
                return "Bc5RgSnorm"
            case TextureFormat.Bc6hRgbUfloat():
                return "Bc6hRgbUfloat"
            case TextureFormat.Bc6hRgbFloat():
                return "Bc6hRgbFloat"
            case TextureFormat.Bc7RgbaUnorm():
                return "Bc7RgbaUnorm"
            case TextureFormat.Bc7RgbaUnormSrgb():
                return "Bc7RgbaUnormSrgb"
            case TextureFormat.Etc2Rgb8Unorm():
                return "Etc2Rgb8Unorm"
            case TextureFormat.Etc2Rgb8UnormSrgb():
                return "Etc2Rgb8UnormSrgb"
            case TextureFormat.Etc2Rgb8A1Unorm():
                return "Etc2Rgb8A1Unorm"
            case TextureFormat.Etc2Rgb8A1UnormSrgb():
                return "Etc2Rgb8A1UnormSrgb"
            case TextureFormat.Etc2Rgba8Unorm():
                return "Etc2Rgba8Unorm"
            case TextureFormat.Etc2Rgba8UnormSrgb():
                return "Etc2Rgba8UnormSrgb"
            case TextureFormat.EacR11Unorm():
                return "EacR11Unorm"
            case TextureFormat.EacR11Snorm():
                return "EacR11Snorm"
            case TextureFormat.EacRg11Unorm():
                return "EacRg11Unorm"
            case TextureFormat.EacRg11Snorm():
                return "EacRg11Snorm"
            case TextureFormat.Astc(b, c):
                return String("Astc { block: ") + b.debug() + ", channel: " + c.debug() + " }"

    def aspect_specific_format(self, aspect: TextureAspect) -> Optional[TextureFormat]:
        match self:
            case TextureFormat.Stencil8():
                if aspect == TextureAspect.StencilOnly:
                    return Optional[TextureFormat](self.copy())
            case TextureFormat.Depth16Unorm() | TextureFormat.Depth24Plus() | TextureFormat.Depth32Float():
                if aspect == TextureAspect.DepthOnly:
                    return Optional[TextureFormat](self.copy())
            case TextureFormat.Depth24PlusStencil8():
                if aspect == TextureAspect.StencilOnly:
                    return Optional[TextureFormat](TextureFormat.Stencil8())
                if aspect == TextureAspect.DepthOnly:
                    return Optional[TextureFormat](TextureFormat.Depth24Plus())
            case TextureFormat.Depth32FloatStencil8():
                if aspect == TextureAspect.StencilOnly:
                    return Optional[TextureFormat](TextureFormat.Stencil8())
                if aspect == TextureAspect.DepthOnly:
                    return Optional[TextureFormat](TextureFormat.Depth32Float())
            case TextureFormat.NV12():
                if aspect == TextureAspect.Plane0:
                    return Optional[TextureFormat](TextureFormat.R8Unorm())
                if aspect == TextureAspect.Plane1:
                    return Optional[TextureFormat](TextureFormat.Rg8Unorm())
            case TextureFormat.P010():
                if aspect == TextureAspect.Plane0:
                    return Optional[TextureFormat](TextureFormat.R16Unorm())
                if aspect == TextureAspect.Plane1:
                    return Optional[TextureFormat](TextureFormat.Rg16Unorm())
            case _:
                pass
        if aspect == TextureAspect.All and not self.is_multi_planar_format():
            return Optional[TextureFormat](self.copy())
        return None

    def is_depth_stencil_component(self, combined_format: TextureFormat) -> Bool:
        match combined_format:
            case TextureFormat.Depth24PlusStencil8():
                match self:
                    case TextureFormat.Depth24Plus() | TextureFormat.Stencil8():
                        return True
                    case _:
                        return False
            case TextureFormat.Depth32FloatStencil8():
                match self:
                    case TextureFormat.Depth32Float() | TextureFormat.Stencil8():
                        return True
                    case _:
                        return False
            case _:
                return False

    def is_depth_stencil_format(self) -> Bool:
        return self.channels().intersects(TextureChannel.DEPTH_STENCIL)

    def is_combined_depth_stencil_format(self) -> Bool:
        return self.channels().contains(TextureChannel.DEPTH_STENCIL)

    def is_multi_planar_format(self) -> Bool:
        return Bool(self.planes())

    def planes(self) -> Optional[UInt32]:
        match self:
            case TextureFormat.NV12() | TextureFormat.P010():
                return Optional[UInt32](2)
            case _:
                return None

    def subsampling_factors(self, plane: Optional[UInt32]) -> Tuple[UInt32, UInt32]:
        match self:
            case TextureFormat.NV12() | TextureFormat.P010():
                if not plane:
                    abort("the plane must be specified for multi-planar formats")
                if plane.value() == 0:
                    return (UInt32(1), UInt32(1))
                if plane.value() == 1:
                    return (UInt32(2), UInt32(2))
                abort(String("plane ") + String(plane.value()) + " is not valid for " + self.debug())
            case _:
                return (UInt32(1), UInt32(1))

    def channels(self) -> TextureChannel:
        match self:
            case TextureFormat.R8Unorm() | TextureFormat.R8Snorm() | TextureFormat.R8Uint() | TextureFormat.R8Sint() | TextureFormat.R16Uint() | TextureFormat.R16Sint() | TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.R16Float() | TextureFormat.R32Uint() | TextureFormat.R32Sint() | TextureFormat.R32Float() | TextureFormat.R64Uint() | TextureFormat.Bc4RUnorm() | TextureFormat.Bc4RSnorm() | TextureFormat.EacR11Unorm() | TextureFormat.EacR11Snorm():
                return TextureChannel.RED
            case TextureFormat.Rg8Unorm() | TextureFormat.Rg8Snorm() | TextureFormat.Rg8Uint() | TextureFormat.Rg8Sint() | TextureFormat.Rg16Uint() | TextureFormat.Rg16Sint() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rg16Float() | TextureFormat.Rg32Uint() | TextureFormat.Rg32Sint() | TextureFormat.Rg32Float() | TextureFormat.Bc5RgUnorm() | TextureFormat.Bc5RgSnorm() | TextureFormat.EacRg11Unorm() | TextureFormat.EacRg11Snorm():
                return TextureChannel.RG
            case TextureFormat.Rgb9e5Ufloat() | TextureFormat.Rg11b10Ufloat() | TextureFormat.Bc6hRgbUfloat() | TextureFormat.Bc6hRgbFloat() | TextureFormat.Etc2Rgb8Unorm() | TextureFormat.Etc2Rgb8UnormSrgb():
                return TextureChannel.RGB
            case TextureFormat.Rgba8Unorm() | TextureFormat.Rgba8UnormSrgb() | TextureFormat.Rgba8Snorm() | TextureFormat.Rgba8Uint() | TextureFormat.Rgba8Sint() | TextureFormat.Bgra8Unorm() | TextureFormat.Bgra8UnormSrgb() | TextureFormat.Rgb10a2Uint() | TextureFormat.Rgb10a2Unorm() | TextureFormat.Rgba16Uint() | TextureFormat.Rgba16Sint() | TextureFormat.Rgba16Unorm() | TextureFormat.Rgba16Snorm() | TextureFormat.Rgba16Float() | TextureFormat.Rgba32Uint() | TextureFormat.Rgba32Sint() | TextureFormat.Rgba32Float() | TextureFormat.Bc1RgbaUnorm() | TextureFormat.Bc1RgbaUnormSrgb() | TextureFormat.Bc2RgbaUnorm() | TextureFormat.Bc2RgbaUnormSrgb() | TextureFormat.Bc3RgbaUnorm() | TextureFormat.Bc3RgbaUnormSrgb() | TextureFormat.Bc7RgbaUnorm() | TextureFormat.Bc7RgbaUnormSrgb() | TextureFormat.Etc2Rgb8A1Unorm() | TextureFormat.Etc2Rgb8A1UnormSrgb() | TextureFormat.Etc2Rgba8Unorm() | TextureFormat.Etc2Rgba8UnormSrgb() | TextureFormat.Astc(_, _):
                return TextureChannel.RGBA
            case TextureFormat.Stencil8():
                return TextureChannel.STENCIL
            case TextureFormat.Depth16Unorm() | TextureFormat.Depth24Plus() | TextureFormat.Depth32Float():
                return TextureChannel.DEPTH
            case TextureFormat.Depth24PlusStencil8() | TextureFormat.Depth32FloatStencil8():
                return TextureChannel.DEPTH_STENCIL
            case TextureFormat.NV12() | TextureFormat.P010():
                return TextureChannel.LUMINANCE_CHROMINANCE

    def has_color_aspect(self) -> Bool:
        return self.channels().intersects(TextureChannel.RGBA)

    def has_depth_aspect(self) -> Bool:
        return self.channels().intersects(TextureChannel.DEPTH)

    def has_stencil_aspect(self) -> Bool:
        return self.channels().intersects(TextureChannel.STENCIL)

    def size_multiple_requirement(self) -> Tuple[UInt32, UInt32]:
        match self:
            case TextureFormat.NV12() | TextureFormat.P010():
                return (UInt32(2), UInt32(2))
            case _:
                return self.block_dimensions()

    def block_dimensions(self) -> Tuple[UInt32, UInt32]:
        match self:
            case TextureFormat.Bc1RgbaUnorm() | TextureFormat.Bc1RgbaUnormSrgb() | TextureFormat.Bc2RgbaUnorm() | TextureFormat.Bc2RgbaUnormSrgb() | TextureFormat.Bc3RgbaUnorm() | TextureFormat.Bc3RgbaUnormSrgb() | TextureFormat.Bc4RUnorm() | TextureFormat.Bc4RSnorm() | TextureFormat.Bc5RgUnorm() | TextureFormat.Bc5RgSnorm() | TextureFormat.Bc6hRgbUfloat() | TextureFormat.Bc6hRgbFloat() | TextureFormat.Bc7RgbaUnorm() | TextureFormat.Bc7RgbaUnormSrgb() | TextureFormat.Etc2Rgb8Unorm() | TextureFormat.Etc2Rgb8UnormSrgb() | TextureFormat.Etc2Rgb8A1Unorm() | TextureFormat.Etc2Rgb8A1UnormSrgb() | TextureFormat.Etc2Rgba8Unorm() | TextureFormat.Etc2Rgba8UnormSrgb() | TextureFormat.EacR11Unorm() | TextureFormat.EacR11Snorm() | TextureFormat.EacRg11Unorm() | TextureFormat.EacRg11Snorm():
                return (UInt32(4), UInt32(4))
            case TextureFormat.Astc(block, _):
                match block:
                    case AstcBlock.B4x4:
                        return (UInt32(4), UInt32(4))
                    case AstcBlock.B5x4:
                        return (UInt32(5), UInt32(4))
                    case AstcBlock.B5x5:
                        return (UInt32(5), UInt32(5))
                    case AstcBlock.B6x5:
                        return (UInt32(6), UInt32(5))
                    case AstcBlock.B6x6:
                        return (UInt32(6), UInt32(6))
                    case AstcBlock.B8x5:
                        return (UInt32(8), UInt32(5))
                    case AstcBlock.B8x6:
                        return (UInt32(8), UInt32(6))
                    case AstcBlock.B8x8:
                        return (UInt32(8), UInt32(8))
                    case AstcBlock.B10x5:
                        return (UInt32(10), UInt32(5))
                    case AstcBlock.B10x6:
                        return (UInt32(10), UInt32(6))
                    case AstcBlock.B10x8:
                        return (UInt32(10), UInt32(8))
                    case AstcBlock.B10x10:
                        return (UInt32(10), UInt32(10))
                    case AstcBlock.B12x10:
                        return (UInt32(12), UInt32(10))
                    case AstcBlock.B12x12:
                        return (UInt32(12), UInt32(12))
            case _:
                return (UInt32(1), UInt32(1))

    def is_compressed(self) -> Bool:
        var d = self.block_dimensions()
        return not (d[0] == 1 and d[1] == 1)

    def is_bcn(self) -> Bool:
        return self.required_features() == Features.TEXTURE_COMPRESSION_BC

    def is_astc(self) -> Bool:
        return (
            self.required_features() == Features.TEXTURE_COMPRESSION_ASTC
            or self.required_features() == Features.TEXTURE_COMPRESSION_ASTC_HDR
        )

    def block_size(self, aspect: Optional[TextureAspect]) -> Optional[UInt32]:
        """Deprecated alias of `block_copy_size`."""
        return self.block_copy_size(aspect)

    def block_copy_size(self, aspect: Optional[TextureAspect]) -> Optional[UInt32]:
        match self:
            case TextureFormat.R8Unorm() | TextureFormat.R8Snorm() | TextureFormat.R8Uint() | TextureFormat.R8Sint() | TextureFormat.Stencil8():
                return Optional[UInt32](1)
            case TextureFormat.Rg8Unorm() | TextureFormat.Rg8Snorm() | TextureFormat.Rg8Uint() | TextureFormat.Rg8Sint() | TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.R16Uint() | TextureFormat.R16Sint() | TextureFormat.R16Float() | TextureFormat.Depth16Unorm():
                return Optional[UInt32](2)
            case TextureFormat.Rgba8Unorm() | TextureFormat.Rgba8UnormSrgb() | TextureFormat.Rgba8Snorm() | TextureFormat.Rgba8Uint() | TextureFormat.Rgba8Sint() | TextureFormat.Bgra8Unorm() | TextureFormat.Bgra8UnormSrgb() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rg16Uint() | TextureFormat.Rg16Sint() | TextureFormat.Rg16Float() | TextureFormat.R32Uint() | TextureFormat.R32Sint() | TextureFormat.R32Float() | TextureFormat.Rgb9e5Ufloat() | TextureFormat.Rgb10a2Uint() | TextureFormat.Rgb10a2Unorm() | TextureFormat.Rg11b10Ufloat() | TextureFormat.Depth32Float():
                return Optional[UInt32](4)
            case TextureFormat.Rgba16Unorm() | TextureFormat.Rgba16Snorm() | TextureFormat.Rgba16Uint() | TextureFormat.Rgba16Sint() | TextureFormat.Rgba16Float() | TextureFormat.R64Uint() | TextureFormat.Rg32Uint() | TextureFormat.Rg32Sint() | TextureFormat.Rg32Float() | TextureFormat.Bc1RgbaUnorm() | TextureFormat.Bc1RgbaUnormSrgb() | TextureFormat.Bc4RUnorm() | TextureFormat.Bc4RSnorm() | TextureFormat.Etc2Rgb8Unorm() | TextureFormat.Etc2Rgb8UnormSrgb() | TextureFormat.Etc2Rgb8A1Unorm() | TextureFormat.Etc2Rgb8A1UnormSrgb() | TextureFormat.EacR11Unorm() | TextureFormat.EacR11Snorm():
                return Optional[UInt32](8)
            case TextureFormat.Rgba32Uint() | TextureFormat.Rgba32Sint() | TextureFormat.Rgba32Float() | TextureFormat.Bc2RgbaUnorm() | TextureFormat.Bc2RgbaUnormSrgb() | TextureFormat.Bc3RgbaUnorm() | TextureFormat.Bc3RgbaUnormSrgb() | TextureFormat.Bc5RgUnorm() | TextureFormat.Bc5RgSnorm() | TextureFormat.Bc6hRgbUfloat() | TextureFormat.Bc6hRgbFloat() | TextureFormat.Bc7RgbaUnorm() | TextureFormat.Bc7RgbaUnormSrgb() | TextureFormat.Etc2Rgba8Unorm() | TextureFormat.Etc2Rgba8UnormSrgb() | TextureFormat.EacRg11Unorm() | TextureFormat.EacRg11Snorm() | TextureFormat.Astc(_, _):
                return Optional[UInt32](16)
            case TextureFormat.Depth24Plus():
                return None
            case TextureFormat.Depth24PlusStencil8():
                if aspect and aspect.value() == TextureAspect.StencilOnly:
                    return Optional[UInt32](1)
                return None
            case TextureFormat.Depth32FloatStencil8():
                if aspect and aspect.value() == TextureAspect.DepthOnly:
                    return Optional[UInt32](4)
                if aspect and aspect.value() == TextureAspect.StencilOnly:
                    return Optional[UInt32](1)
                return None
            case TextureFormat.NV12():
                if aspect and aspect.value() == TextureAspect.Plane0:
                    return Optional[UInt32](1)
                if aspect and aspect.value() == TextureAspect.Plane1:
                    return Optional[UInt32](2)
                return None
            case TextureFormat.P010():
                if aspect and aspect.value() == TextureAspect.Plane0:
                    return Optional[UInt32](2)
                if aspect and aspect.value() == TextureAspect.Plane1:
                    return Optional[UInt32](4)
                return None

    def target_pixel_byte_cost(self) -> Optional[UInt32]:
        match self:
            case TextureFormat.R8Unorm() | TextureFormat.R8Snorm() | TextureFormat.R8Uint() | TextureFormat.R8Sint():
                return Optional[UInt32](1)
            case TextureFormat.Rg8Unorm() | TextureFormat.Rg8Snorm() | TextureFormat.Rg8Uint() | TextureFormat.Rg8Sint() | TextureFormat.R16Uint() | TextureFormat.R16Sint() | TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.R16Float():
                return Optional[UInt32](2)
            case TextureFormat.Rgba8Uint() | TextureFormat.Rgba8Sint() | TextureFormat.Rg16Uint() | TextureFormat.Rg16Sint() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rg16Float() | TextureFormat.R32Uint() | TextureFormat.R32Sint() | TextureFormat.R32Float():
                return Optional[UInt32](4)
            case TextureFormat.Rgba8Unorm() | TextureFormat.Rgba8UnormSrgb() | TextureFormat.Rgba8Snorm() | TextureFormat.Bgra8Unorm() | TextureFormat.Bgra8UnormSrgb() | TextureFormat.Rgba16Uint() | TextureFormat.Rgba16Sint() | TextureFormat.Rgba16Unorm() | TextureFormat.Rgba16Snorm() | TextureFormat.Rgba16Float() | TextureFormat.R64Uint() | TextureFormat.Rg32Uint() | TextureFormat.Rg32Sint() | TextureFormat.Rg32Float() | TextureFormat.Rgb10a2Uint() | TextureFormat.Rgb10a2Unorm() | TextureFormat.Rg11b10Ufloat():
                return Optional[UInt32](8)
            case TextureFormat.Rgba32Uint() | TextureFormat.Rgba32Sint() | TextureFormat.Rgba32Float():
                return Optional[UInt32](16)
            case _:
                return None

    def target_component_alignment(self) -> Optional[UInt32]:
        match self:
            case TextureFormat.R8Unorm() | TextureFormat.R8Snorm() | TextureFormat.R8Uint() | TextureFormat.R8Sint() | TextureFormat.Rg8Unorm() | TextureFormat.Rg8Snorm() | TextureFormat.Rg8Uint() | TextureFormat.Rg8Sint() | TextureFormat.Rgba8Unorm() | TextureFormat.Rgba8UnormSrgb() | TextureFormat.Rgba8Snorm() | TextureFormat.Rgba8Uint() | TextureFormat.Rgba8Sint() | TextureFormat.Bgra8Unorm() | TextureFormat.Bgra8UnormSrgb():
                return Optional[UInt32](1)
            case TextureFormat.R16Uint() | TextureFormat.R16Sint() | TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.R16Float() | TextureFormat.Rg16Uint() | TextureFormat.Rg16Sint() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rg16Float() | TextureFormat.Rgba16Uint() | TextureFormat.Rgba16Sint() | TextureFormat.Rgba16Unorm() | TextureFormat.Rgba16Snorm() | TextureFormat.Rgba16Float():
                return Optional[UInt32](2)
            case TextureFormat.R32Uint() | TextureFormat.R32Sint() | TextureFormat.R32Float() | TextureFormat.R64Uint() | TextureFormat.Rg32Uint() | TextureFormat.Rg32Sint() | TextureFormat.Rg32Float() | TextureFormat.Rgba32Uint() | TextureFormat.Rgba32Sint() | TextureFormat.Rgba32Float() | TextureFormat.Rgb10a2Uint() | TextureFormat.Rgb10a2Unorm() | TextureFormat.Rg11b10Ufloat():
                return Optional[UInt32](4)
            case _:
                return None

    def components(self) -> UInt8:
        return self.components_with_aspect(TextureAspect.All)

    def components_with_aspect(self, aspect: TextureAspect) -> UInt8:
        match self:
            case TextureFormat.R8Unorm() | TextureFormat.R8Snorm() | TextureFormat.R8Uint() | TextureFormat.R8Sint() | TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.R16Uint() | TextureFormat.R16Sint() | TextureFormat.R16Float() | TextureFormat.R32Uint() | TextureFormat.R32Sint() | TextureFormat.R32Float() | TextureFormat.R64Uint() | TextureFormat.Stencil8() | TextureFormat.Depth16Unorm() | TextureFormat.Depth24Plus() | TextureFormat.Depth32Float() | TextureFormat.Bc4RUnorm() | TextureFormat.Bc4RSnorm() | TextureFormat.EacR11Unorm() | TextureFormat.EacR11Snorm():
                return 1
            case TextureFormat.Rg8Unorm() | TextureFormat.Rg8Snorm() | TextureFormat.Rg8Uint() | TextureFormat.Rg8Sint() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rg16Uint() | TextureFormat.Rg16Sint() | TextureFormat.Rg16Float() | TextureFormat.Rg32Uint() | TextureFormat.Rg32Sint() | TextureFormat.Rg32Float() | TextureFormat.Bc5RgUnorm() | TextureFormat.Bc5RgSnorm() | TextureFormat.EacRg11Unorm() | TextureFormat.EacRg11Snorm():
                return 2
            case TextureFormat.Rgb9e5Ufloat() | TextureFormat.Rg11b10Ufloat() | TextureFormat.Bc6hRgbUfloat() | TextureFormat.Bc6hRgbFloat() | TextureFormat.Etc2Rgb8Unorm() | TextureFormat.Etc2Rgb8UnormSrgb():
                return 3
            case TextureFormat.Depth24PlusStencil8() | TextureFormat.Depth32FloatStencil8():
                if aspect == TextureAspect.DepthOnly or aspect == TextureAspect.StencilOnly:
                    return 1
                return 2
            case TextureFormat.NV12() | TextureFormat.P010():
                if aspect == TextureAspect.Plane0:
                    return 1
                if aspect == TextureAspect.Plane1:
                    return 2
                return 3
            case _:
                return 4

    def remove_srgb_suffix(self) -> TextureFormat:
        match self:
            case TextureFormat.Rgba8UnormSrgb():
                return TextureFormat.Rgba8Unorm()
            case TextureFormat.Bgra8UnormSrgb():
                return TextureFormat.Bgra8Unorm()
            case TextureFormat.Bc1RgbaUnormSrgb():
                return TextureFormat.Bc1RgbaUnorm()
            case TextureFormat.Bc2RgbaUnormSrgb():
                return TextureFormat.Bc2RgbaUnorm()
            case TextureFormat.Bc3RgbaUnormSrgb():
                return TextureFormat.Bc3RgbaUnorm()
            case TextureFormat.Bc7RgbaUnormSrgb():
                return TextureFormat.Bc7RgbaUnorm()
            case TextureFormat.Etc2Rgb8UnormSrgb():
                return TextureFormat.Etc2Rgb8Unorm()
            case TextureFormat.Etc2Rgb8A1UnormSrgb():
                return TextureFormat.Etc2Rgb8A1Unorm()
            case TextureFormat.Etc2Rgba8UnormSrgb():
                return TextureFormat.Etc2Rgba8Unorm()
            case TextureFormat.Astc(block, channel):
                if channel == AstcChannel.UnormSrgb:
                    return TextureFormat.Astc(block, AstcChannel.Unorm)
                return self.copy()
            case _:
                return self.copy()

    def add_srgb_suffix(self) -> TextureFormat:
        match self:
            case TextureFormat.Rgba8Unorm():
                return TextureFormat.Rgba8UnormSrgb()
            case TextureFormat.Bgra8Unorm():
                return TextureFormat.Bgra8UnormSrgb()
            case TextureFormat.Bc1RgbaUnorm():
                return TextureFormat.Bc1RgbaUnormSrgb()
            case TextureFormat.Bc2RgbaUnorm():
                return TextureFormat.Bc2RgbaUnormSrgb()
            case TextureFormat.Bc3RgbaUnorm():
                return TextureFormat.Bc3RgbaUnormSrgb()
            case TextureFormat.Bc7RgbaUnorm():
                return TextureFormat.Bc7RgbaUnormSrgb()
            case TextureFormat.Etc2Rgb8Unorm():
                return TextureFormat.Etc2Rgb8UnormSrgb()
            case TextureFormat.Etc2Rgb8A1Unorm():
                return TextureFormat.Etc2Rgb8A1UnormSrgb()
            case TextureFormat.Etc2Rgba8Unorm():
                return TextureFormat.Etc2Rgba8UnormSrgb()
            case TextureFormat.Astc(block, channel):
                if channel == AstcChannel.Unorm:
                    return TextureFormat.Astc(block, AstcChannel.UnormSrgb)
                return self.copy()
            case _:
                return self.copy()

    def is_srgb(self) -> Bool:
        return self != self.remove_srgb_suffix()

    def theoretical_memory_footprint(self, size: Extent3d) -> UInt64:
        var bd = self.block_dimensions()
        var bw = bd[0]
        var bh = bd[1]
        var approx: UInt32 = 0
        var bcs = self.block_copy_size(None)
        if bcs:
            approx = bcs.value()
        else:
            match self:
                case TextureFormat.Depth16Unorm():
                    approx = 2
                case TextureFormat.Depth24Plus() | TextureFormat.Depth24PlusStencil8() | TextureFormat.Depth32Float():
                    approx = 4
                case TextureFormat.Depth32FloatStencil8():
                    approx = 8
                case TextureFormat.Stencil8():
                    approx = 1
                case TextureFormat.NV12():
                    approx = 3
                case TextureFormat.P010():
                    approx = 6
                case _:
                    abort("Memory footprint for format is not implemented")
        var wb = ((UInt64(size.width) + UInt64(bw) - 1) // UInt64(bw))
        var hb = ((UInt64(size.height) + UInt64(bh) - 1) // UInt64(bh))
        return _sat_mul(_sat_mul(_sat_mul(wb, hb), UInt64(size.depth_or_array_layers)), UInt64(approx))

    def required_features(self) -> Features:
        match self:
            case TextureFormat.Depth32FloatStencil8():
                return Features.DEPTH32FLOAT_STENCIL8
            case TextureFormat.R64Uint():
                return Features.TEXTURE_INT64_ATOMIC
            case TextureFormat.NV12():
                return Features.TEXTURE_FORMAT_NV12
            case TextureFormat.P010():
                return Features.TEXTURE_FORMAT_P010
            case TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rgba16Unorm() | TextureFormat.Rgba16Snorm():
                return Features.TEXTURE_FORMAT_16BIT_NORM
            case TextureFormat.Bc1RgbaUnorm() | TextureFormat.Bc1RgbaUnormSrgb() | TextureFormat.Bc2RgbaUnorm() | TextureFormat.Bc2RgbaUnormSrgb() | TextureFormat.Bc3RgbaUnorm() | TextureFormat.Bc3RgbaUnormSrgb() | TextureFormat.Bc4RUnorm() | TextureFormat.Bc4RSnorm() | TextureFormat.Bc5RgUnorm() | TextureFormat.Bc5RgSnorm() | TextureFormat.Bc6hRgbUfloat() | TextureFormat.Bc6hRgbFloat() | TextureFormat.Bc7RgbaUnorm() | TextureFormat.Bc7RgbaUnormSrgb():
                return Features.TEXTURE_COMPRESSION_BC
            case TextureFormat.Etc2Rgb8Unorm() | TextureFormat.Etc2Rgb8UnormSrgb() | TextureFormat.Etc2Rgb8A1Unorm() | TextureFormat.Etc2Rgb8A1UnormSrgb() | TextureFormat.Etc2Rgba8Unorm() | TextureFormat.Etc2Rgba8UnormSrgb() | TextureFormat.EacR11Unorm() | TextureFormat.EacR11Snorm() | TextureFormat.EacRg11Unorm() | TextureFormat.EacRg11Snorm():
                return Features.TEXTURE_COMPRESSION_ETC2
            case TextureFormat.Astc(_, channel):
                if channel == AstcChannel.Hdr:
                    return Features.TEXTURE_COMPRESSION_ASTC_HDR
                return Features.TEXTURE_COMPRESSION_ASTC
            case _:
                return Features.empty()

    def guaranteed_format_features(self, device_features: Features) -> TextureFormatFeatures:
        if not device_features.contains(self.required_features()):
            return TextureFormatFeatures(TextureUsages.empty(), TextureFormatFeatureFlags.empty())
        var none = TextureFormatFeatureFlags.empty()
        var msaa = TextureFormatFeatureFlags.MULTISAMPLE_X4
        var msaa_resolve = msaa | TextureFormatFeatureFlags.MULTISAMPLE_RESOLVE
        var s_ro_wo = TextureFormatFeatureFlags.STORAGE_READ_ONLY | TextureFormatFeatureFlags.STORAGE_WRITE_ONLY
        var s_all = s_ro_wo | TextureFormatFeatureFlags.STORAGE_READ_WRITE

        var basic = TextureUsages.COPY_SRC | TextureUsages.COPY_DST | TextureUsages.TEXTURE_BINDING
        var attachment = basic | TextureUsages.RENDER_ATTACHMENT | TextureUsages.TRANSIENT_ATTACHMENT
        var storage = basic | TextureUsages.STORAGE_BINDING
        var binding = TextureUsages.TEXTURE_BINDING
        var all_flags = attachment | storage | binding
        var atomic_64 = storage | binding
        var atomic = attachment | atomic_64
        var rg11b10f_f = msaa
        var rg11b10f_u = basic
        if device_features.contains(Features.RG11B10UFLOAT_RENDERABLE):
            rg11b10f_f = msaa_resolve
            rg11b10f_u = attachment
        var bgra8unorm_f = msaa_resolve
        var bgra8unorm = attachment
        if device_features.contains(Features.BGRA8UNORM_STORAGE):
            bgra8unorm_f = msaa_resolve | TextureFormatFeatureFlags.STORAGE_WRITE_ONLY
            bgra8unorm = attachment | TextureUsages.STORAGE_BINDING

        var flags: TextureFormatFeatureFlags
        var allowed_usages: TextureUsages
        match self:
            case TextureFormat.R8Unorm() | TextureFormat.R16Float() | TextureFormat.Rg8Unorm() | TextureFormat.Rg16Float() | TextureFormat.Rgba8UnormSrgb() | TextureFormat.Bgra8UnormSrgb() | TextureFormat.Rgb10a2Unorm():
                flags = msaa_resolve
                allowed_usages = attachment
            case TextureFormat.R8Snorm() | TextureFormat.Rg8Snorm() | TextureFormat.Rgb9e5Ufloat() | TextureFormat.Bc1RgbaUnorm() | TextureFormat.Bc1RgbaUnormSrgb() | TextureFormat.Bc2RgbaUnorm() | TextureFormat.Bc2RgbaUnormSrgb() | TextureFormat.Bc3RgbaUnorm() | TextureFormat.Bc3RgbaUnormSrgb() | TextureFormat.Bc4RUnorm() | TextureFormat.Bc4RSnorm() | TextureFormat.Bc5RgUnorm() | TextureFormat.Bc5RgSnorm() | TextureFormat.Bc6hRgbUfloat() | TextureFormat.Bc6hRgbFloat() | TextureFormat.Bc7RgbaUnorm() | TextureFormat.Bc7RgbaUnormSrgb() | TextureFormat.Etc2Rgb8Unorm() | TextureFormat.Etc2Rgb8UnormSrgb() | TextureFormat.Etc2Rgb8A1Unorm() | TextureFormat.Etc2Rgb8A1UnormSrgb() | TextureFormat.Etc2Rgba8Unorm() | TextureFormat.Etc2Rgba8UnormSrgb() | TextureFormat.EacR11Unorm() | TextureFormat.EacR11Snorm() | TextureFormat.EacRg11Unorm() | TextureFormat.EacRg11Snorm() | TextureFormat.Astc(_, _):
                flags = none
                allowed_usages = basic
            case TextureFormat.R8Uint() | TextureFormat.R8Sint() | TextureFormat.R16Uint() | TextureFormat.R16Sint() | TextureFormat.Rg8Uint() | TextureFormat.Rg8Sint() | TextureFormat.Rg16Uint() | TextureFormat.Rg16Sint() | TextureFormat.Rgb10a2Uint() | TextureFormat.Stencil8() | TextureFormat.Depth16Unorm() | TextureFormat.Depth24Plus() | TextureFormat.Depth24PlusStencil8() | TextureFormat.Depth32Float() | TextureFormat.Depth32FloatStencil8():
                flags = msaa
                allowed_usages = attachment
            case TextureFormat.R32Uint() | TextureFormat.R32Sint():
                flags = s_all
                allowed_usages = atomic
            case TextureFormat.R32Float():
                flags = msaa | s_all
                allowed_usages = all_flags
            case TextureFormat.Rgba8Unorm() | TextureFormat.Rgba16Float():
                flags = msaa_resolve | s_ro_wo
                allowed_usages = all_flags
            case TextureFormat.Rgba8Snorm():
                flags = s_ro_wo
                allowed_usages = storage
            case TextureFormat.Rgba8Uint() | TextureFormat.Rgba8Sint() | TextureFormat.Rgba16Uint() | TextureFormat.Rgba16Sint():
                flags = msaa | s_ro_wo
                allowed_usages = all_flags
            case TextureFormat.Bgra8Unorm():
                flags = bgra8unorm_f
                allowed_usages = bgra8unorm
            case TextureFormat.Rg11b10Ufloat():
                flags = rg11b10f_f
                allowed_usages = rg11b10f_u
            case TextureFormat.R64Uint():
                flags = s_ro_wo
                allowed_usages = atomic_64
            case TextureFormat.Rg32Uint() | TextureFormat.Rg32Sint() | TextureFormat.Rg32Float() | TextureFormat.Rgba32Uint() | TextureFormat.Rgba32Sint() | TextureFormat.Rgba32Float():
                flags = s_ro_wo
                allowed_usages = all_flags
            case TextureFormat.NV12() | TextureFormat.P010():
                flags = none
                allowed_usages = binding
            case TextureFormat.R16Unorm() | TextureFormat.R16Snorm() | TextureFormat.Rg16Unorm() | TextureFormat.Rg16Snorm() | TextureFormat.Rgba16Unorm() | TextureFormat.Rgba16Snorm():
                flags = msaa | s_ro_wo
                allowed_usages = storage

        var sample_type1 = self.sample_type(None, Optional[Features](device_features))
        var is_filterable = False
        if sample_type1:
            is_filterable = sample_type1.value() == TextureSampleType.Float(True)
        var sample_type2 = self.sample_type(None, None)
        var is_blendable = False
        if sample_type2 and sample_type2.value() == TextureSampleType.Float(True):
            is_blendable = True
        if device_features.contains(Features.FLOAT32_BLENDABLE):
            match self:
                case TextureFormat.R32Float() | TextureFormat.Rg32Float() | TextureFormat.Rgba32Float():
                    is_blendable = True
                case _:
                    pass
        flags.set(TextureFormatFeatureFlags.FILTERABLE, is_filterable)
        flags.set(TextureFormatFeatureFlags.BLENDABLE, is_blendable)
        flags.set(TextureFormatFeatureFlags.STORAGE_ATOMIC, allowed_usages.contains(TextureUsages.STORAGE_ATOMIC))
        return TextureFormatFeatures(allowed_usages, flags)

    def sample_type(self, aspect: Optional[TextureAspect], device_features: Optional[Features]) -> Optional[TextureSampleType]:
        var float = TextureSampleType.Float(True)
        var unfilterable_float = TextureSampleType.Float(False)
        var df = Features.empty()
        if device_features:
            df = device_features.value()
        var float32 = TextureSampleType.Float(df.contains(Features.FLOAT32_FILTERABLE))
        match self:
            case TextureFormat.R32Float() | TextureFormat.Rg32Float() | TextureFormat.Rgba32Float():
                return Optional[TextureSampleType](float32^)
            case TextureFormat.R8Uint() | TextureFormat.Rg8Uint() | TextureFormat.Rgba8Uint() | TextureFormat.R16Uint() | TextureFormat.Rg16Uint() | TextureFormat.Rgba16Uint() | TextureFormat.R32Uint() | TextureFormat.R64Uint() | TextureFormat.Rg32Uint() | TextureFormat.Rgba32Uint() | TextureFormat.Rgb10a2Uint() | TextureFormat.Stencil8():
                return Optional[TextureSampleType](TextureSampleType.Uint())
            case TextureFormat.R8Sint() | TextureFormat.Rg8Sint() | TextureFormat.Rgba8Sint() | TextureFormat.R16Sint() | TextureFormat.Rg16Sint() | TextureFormat.Rgba16Sint() | TextureFormat.R32Sint() | TextureFormat.Rg32Sint() | TextureFormat.Rgba32Sint():
                return Optional[TextureSampleType](TextureSampleType.Sint())
            case TextureFormat.Depth16Unorm() | TextureFormat.Depth24Plus() | TextureFormat.Depth32Float():
                return Optional[TextureSampleType](TextureSampleType.Depth())
            case TextureFormat.Depth24PlusStencil8() | TextureFormat.Depth32FloatStencil8():
                if aspect and aspect.value() == TextureAspect.DepthOnly:
                    return Optional[TextureSampleType](TextureSampleType.Depth())
                if aspect and aspect.value() == TextureAspect.StencilOnly:
                    return Optional[TextureSampleType](TextureSampleType.Uint())
                return None
            case TextureFormat.NV12() | TextureFormat.P010():
                if aspect and (aspect.value() == TextureAspect.Plane0 or aspect.value() == TextureAspect.Plane1):
                    return Optional[TextureSampleType](unfilterable_float^)
                return None
            case _:
                return Optional[TextureSampleType](float^)


def _sat_mul(a: UInt64, b: UInt64) -> UInt64:
    if a == 0 or b == 0:
        return 0
    var r = a * b
    if r // a != b:
        return UInt64.max
    return r


@fieldwise_init
struct Extent3d(Copyable, ImplicitlyCopyable, Equatable):
    var width: UInt32
    var height: UInt32
    var depth_or_array_layers: UInt32

    def __init__(out self):
        self.width = 1
        self.height = 1
        self.depth_or_array_layers = 1

    def physical_size(self, format: TextureFormat) -> Extent3d:
        var bd = format.block_dimensions()
        var bw = bd[0]
        var bh = bd[1]
        var w = ((UInt64(self.width) + UInt64(bw) - 1) // UInt64(bw)) * UInt64(bw)
        var h = ((UInt64(self.height) + UInt64(bh) - 1) // UInt64(bh)) * UInt64(bh)
        if w > UInt64(UInt32.max):
            w = UInt64(UInt32.max)
        if h > UInt64(UInt32.max):
            h = UInt64(UInt32.max)
        return Extent3d(UInt32(w), UInt32(h), self.depth_or_array_layers)

    def max_mips(self, dim: TextureDimension) -> UInt32:
        match dim:
            case TextureDimension.D1:
                return 1
            case TextureDimension.D2:
                return 32 - _leading_zeros(max(self.width, self.height))
            case TextureDimension.D3:
                return 32 - _leading_zeros(max(self.width, max(self.height, self.depth_or_array_layers)))

    def mip_level_size(self, level: UInt32, dim: TextureDimension) -> Extent3d:
        var w = max(UInt32(1), _shr(self.width, level))
        var h: UInt32
        var d: UInt32
        match dim:
            case TextureDimension.D1:
                h = 1
                d = 1
            case TextureDimension.D2:
                h = max(UInt32(1), _shr(self.height, level))
                d = self.depth_or_array_layers
            case TextureDimension.D3:
                h = max(UInt32(1), _shr(self.height, level))
                d = max(UInt32(1), _shr(self.depth_or_array_layers, level))
        return Extent3d(w, h, d)

    def debug(self) -> String:
        return String("(") + String(self.width) + ", " + String(self.height) + ", " + String(self.depth_or_array_layers) + ")"


def _leading_zeros(v: UInt32) -> UInt32:
    if v == 0:
        return 32
    var n: UInt32 = 0
    var x = v
    while (x & 0x80000000) == 0:
        n += 1
        x = x << 1
    return n


def _shr(v: UInt32, level: UInt32) -> UInt32:
    """`checked_shr(level).unwrap_or(0)`."""
    if level >= 32:
        return 0
    return v >> level


@fieldwise_init
struct TextureFormatFeatures(Copyable, ImplicitlyCopyable, Equatable):
    var allowed_usages: TextureUsages
    var flags: TextureFormatFeatureFlags


enum VertexFormat(Copyable, ImplicitlyCopyable, Equatable):
    case Uint8
    case Uint8x2
    case Uint8x4
    case Sint8
    case Sint8x2
    case Sint8x4
    case Unorm8
    case Unorm8x2
    case Unorm8x4
    case Snorm8
    case Snorm8x2
    case Snorm8x4
    case Uint16
    case Uint16x2
    case Uint16x4
    case Sint16
    case Sint16x2
    case Sint16x4
    case Unorm16
    case Unorm16x2
    case Unorm16x4
    case Snorm16
    case Snorm16x2
    case Snorm16x4
    case Float16
    case Float16x2
    case Float16x4
    case Float32
    case Float32x2
    case Float32x3
    case Float32x4
    case Uint32
    case Uint32x2
    case Uint32x3
    case Uint32x4
    case Sint32
    case Sint32x2
    case Sint32x3
    case Sint32x4
    case Float64
    case Float64x2
    case Float64x3
    case Float64x4
    case Unorm10_10_10_2
    case Unorm8x4Bgra

    @staticmethod
    def all_formats() -> List[VertexFormat]:
        var l = List[VertexFormat]()
        l.append(VertexFormat.Uint8)
        l.append(VertexFormat.Uint8x2)
        l.append(VertexFormat.Uint8x4)
        l.append(VertexFormat.Sint8)
        l.append(VertexFormat.Sint8x2)
        l.append(VertexFormat.Sint8x4)
        l.append(VertexFormat.Unorm8)
        l.append(VertexFormat.Unorm8x2)
        l.append(VertexFormat.Unorm8x4)
        l.append(VertexFormat.Snorm8)
        l.append(VertexFormat.Snorm8x2)
        l.append(VertexFormat.Snorm8x4)
        l.append(VertexFormat.Uint16)
        l.append(VertexFormat.Uint16x2)
        l.append(VertexFormat.Uint16x4)
        l.append(VertexFormat.Sint16)
        l.append(VertexFormat.Sint16x2)
        l.append(VertexFormat.Sint16x4)
        l.append(VertexFormat.Unorm16)
        l.append(VertexFormat.Unorm16x2)
        l.append(VertexFormat.Unorm16x4)
        l.append(VertexFormat.Snorm16)
        l.append(VertexFormat.Snorm16x2)
        l.append(VertexFormat.Snorm16x4)
        l.append(VertexFormat.Float16)
        l.append(VertexFormat.Float16x2)
        l.append(VertexFormat.Float16x4)
        l.append(VertexFormat.Float32)
        l.append(VertexFormat.Float32x2)
        l.append(VertexFormat.Float32x3)
        l.append(VertexFormat.Float32x4)
        l.append(VertexFormat.Uint32)
        l.append(VertexFormat.Uint32x2)
        l.append(VertexFormat.Uint32x3)
        l.append(VertexFormat.Uint32x4)
        l.append(VertexFormat.Sint32)
        l.append(VertexFormat.Sint32x2)
        l.append(VertexFormat.Sint32x3)
        l.append(VertexFormat.Sint32x4)
        l.append(VertexFormat.Float64)
        l.append(VertexFormat.Float64x2)
        l.append(VertexFormat.Float64x3)
        l.append(VertexFormat.Float64x4)
        l.append(VertexFormat.Unorm10_10_10_2)
        l.append(VertexFormat.Unorm8x4Bgra)
        return l^

    def code(self) -> UInt32:
        """The `repr(u32)` discriminant."""
        match self:
            case VertexFormat.Uint8:
                return 0
            case VertexFormat.Uint8x2:
                return 1
            case VertexFormat.Uint8x4:
                return 2
            case VertexFormat.Sint8:
                return 3
            case VertexFormat.Sint8x2:
                return 4
            case VertexFormat.Sint8x4:
                return 5
            case VertexFormat.Unorm8:
                return 6
            case VertexFormat.Unorm8x2:
                return 7
            case VertexFormat.Unorm8x4:
                return 8
            case VertexFormat.Snorm8:
                return 9
            case VertexFormat.Snorm8x2:
                return 10
            case VertexFormat.Snorm8x4:
                return 11
            case VertexFormat.Uint16:
                return 12
            case VertexFormat.Uint16x2:
                return 13
            case VertexFormat.Uint16x4:
                return 14
            case VertexFormat.Sint16:
                return 15
            case VertexFormat.Sint16x2:
                return 16
            case VertexFormat.Sint16x4:
                return 17
            case VertexFormat.Unorm16:
                return 18
            case VertexFormat.Unorm16x2:
                return 19
            case VertexFormat.Unorm16x4:
                return 20
            case VertexFormat.Snorm16:
                return 21
            case VertexFormat.Snorm16x2:
                return 22
            case VertexFormat.Snorm16x4:
                return 23
            case VertexFormat.Float16:
                return 24
            case VertexFormat.Float16x2:
                return 25
            case VertexFormat.Float16x4:
                return 26
            case VertexFormat.Float32:
                return 27
            case VertexFormat.Float32x2:
                return 28
            case VertexFormat.Float32x3:
                return 29
            case VertexFormat.Float32x4:
                return 30
            case VertexFormat.Uint32:
                return 31
            case VertexFormat.Uint32x2:
                return 32
            case VertexFormat.Uint32x3:
                return 33
            case VertexFormat.Uint32x4:
                return 34
            case VertexFormat.Sint32:
                return 35
            case VertexFormat.Sint32x2:
                return 36
            case VertexFormat.Sint32x3:
                return 37
            case VertexFormat.Sint32x4:
                return 38
            case VertexFormat.Float64:
                return 39
            case VertexFormat.Float64x2:
                return 40
            case VertexFormat.Float64x3:
                return 41
            case VertexFormat.Float64x4:
                return 42
            case VertexFormat.Unorm10_10_10_2:
                return 43
            case VertexFormat.Unorm8x4Bgra:
                return 44

    def debug(self) -> String:
        match self:
            case VertexFormat.Uint8:
                return "Uint8"
            case VertexFormat.Uint8x2:
                return "Uint8x2"
            case VertexFormat.Uint8x4:
                return "Uint8x4"
            case VertexFormat.Sint8:
                return "Sint8"
            case VertexFormat.Sint8x2:
                return "Sint8x2"
            case VertexFormat.Sint8x4:
                return "Sint8x4"
            case VertexFormat.Unorm8:
                return "Unorm8"
            case VertexFormat.Unorm8x2:
                return "Unorm8x2"
            case VertexFormat.Unorm8x4:
                return "Unorm8x4"
            case VertexFormat.Snorm8:
                return "Snorm8"
            case VertexFormat.Snorm8x2:
                return "Snorm8x2"
            case VertexFormat.Snorm8x4:
                return "Snorm8x4"
            case VertexFormat.Uint16:
                return "Uint16"
            case VertexFormat.Uint16x2:
                return "Uint16x2"
            case VertexFormat.Uint16x4:
                return "Uint16x4"
            case VertexFormat.Sint16:
                return "Sint16"
            case VertexFormat.Sint16x2:
                return "Sint16x2"
            case VertexFormat.Sint16x4:
                return "Sint16x4"
            case VertexFormat.Unorm16:
                return "Unorm16"
            case VertexFormat.Unorm16x2:
                return "Unorm16x2"
            case VertexFormat.Unorm16x4:
                return "Unorm16x4"
            case VertexFormat.Snorm16:
                return "Snorm16"
            case VertexFormat.Snorm16x2:
                return "Snorm16x2"
            case VertexFormat.Snorm16x4:
                return "Snorm16x4"
            case VertexFormat.Float16:
                return "Float16"
            case VertexFormat.Float16x2:
                return "Float16x2"
            case VertexFormat.Float16x4:
                return "Float16x4"
            case VertexFormat.Float32:
                return "Float32"
            case VertexFormat.Float32x2:
                return "Float32x2"
            case VertexFormat.Float32x3:
                return "Float32x3"
            case VertexFormat.Float32x4:
                return "Float32x4"
            case VertexFormat.Uint32:
                return "Uint32"
            case VertexFormat.Uint32x2:
                return "Uint32x2"
            case VertexFormat.Uint32x3:
                return "Uint32x3"
            case VertexFormat.Uint32x4:
                return "Uint32x4"
            case VertexFormat.Sint32:
                return "Sint32"
            case VertexFormat.Sint32x2:
                return "Sint32x2"
            case VertexFormat.Sint32x3:
                return "Sint32x3"
            case VertexFormat.Sint32x4:
                return "Sint32x4"
            case VertexFormat.Float64:
                return "Float64"
            case VertexFormat.Float64x2:
                return "Float64x2"
            case VertexFormat.Float64x3:
                return "Float64x3"
            case VertexFormat.Float64x4:
                return "Float64x4"
            case VertexFormat.Unorm10_10_10_2:
                return "Unorm10_10_10_2"
            case VertexFormat.Unorm8x4Bgra:
                return "Unorm8x4Bgra"

    def size(self) -> UInt64:
        match self:
            case VertexFormat.Uint8 | VertexFormat.Sint8 | VertexFormat.Unorm8 | VertexFormat.Snorm8:
                return 1
            case VertexFormat.Uint8x2 | VertexFormat.Sint8x2 | VertexFormat.Unorm8x2 | VertexFormat.Snorm8x2 | VertexFormat.Uint16 | VertexFormat.Sint16 | VertexFormat.Unorm16 | VertexFormat.Snorm16 | VertexFormat.Float16:
                return 2
            case VertexFormat.Uint8x4 | VertexFormat.Sint8x4 | VertexFormat.Unorm8x4 | VertexFormat.Snorm8x4 | VertexFormat.Uint16x2 | VertexFormat.Sint16x2 | VertexFormat.Unorm16x2 | VertexFormat.Snorm16x2 | VertexFormat.Float16x2 | VertexFormat.Float32 | VertexFormat.Uint32 | VertexFormat.Sint32 | VertexFormat.Unorm10_10_10_2 | VertexFormat.Unorm8x4Bgra:
                return 4
            case VertexFormat.Uint16x4 | VertexFormat.Sint16x4 | VertexFormat.Unorm16x4 | VertexFormat.Snorm16x4 | VertexFormat.Float16x4 | VertexFormat.Float32x2 | VertexFormat.Uint32x2 | VertexFormat.Sint32x2 | VertexFormat.Float64:
                return 8
            case VertexFormat.Float32x3 | VertexFormat.Uint32x3 | VertexFormat.Sint32x3:
                return 12
            case VertexFormat.Float32x4 | VertexFormat.Uint32x4 | VertexFormat.Sint32x4 | VertexFormat.Float64x2:
                return 16
            case VertexFormat.Float64x3:
                return 24
            case VertexFormat.Float64x4:
                return 32

