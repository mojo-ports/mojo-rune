# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/texture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Texture, view, transfer, external-texture and sampler descriptors (wgpu-types 30.0.1).

Deviations: generic label/view-format parameters (`L`, `V`) are fixed to `String` and
`List[TextureFormat]`; `TexelCopyBufferInfo<B>` / `TexelCopyTextureInfo<T>` carry `Int` handles;
`Range<u32>` is a `(start, end)` pair of `UInt32`; `bytemuck` Pod casts are explicit byte packing
(`ExternalTextureParams.as_bytes`).
"""

from std.os import abort

from rune_gpu.gpu_flags import BufferUses, TextureUsages, TextureUses
from rune_gpu.gpu_format import (
    Extent3d,
    TextureAspect,
    TextureDimension,
    TextureFormat,
    TextureViewDimension,
)
from rune_gpu.gpu_types import BufferAddress, NO_HANDLE, Origin3d


enum TextureDataOrder(Copyable, ImplicitlyCopyable, Equatable):
    case LayerMajor
    case MipMajor


@fieldwise_init
struct TextureSelector(Copyable, ImplicitlyCopyable, Equatable):
    var mips_start: UInt32
    var mips_end: UInt32
    var layers_start: UInt32
    var layers_end: UInt32


@fieldwise_init
struct TextureTransition(Copyable):
    var texture: Int
    var selector: Optional[TextureSelector]
    var state: TextureUses


struct TextureDescriptor(Copyable):
    var label: String
    var size: Extent3d
    var mip_level_count: UInt32
    var sample_count: UInt32
    var dimension: TextureDimension
    var format: TextureFormat
    var usage: TextureUsages
    var view_formats: List[TextureFormat]

    def __init__(
        out self,
        label: String,
        size: Extent3d,
        mip_level_count: UInt32,
        sample_count: UInt32,
        dimension: TextureDimension,
        format: TextureFormat,
        usage: TextureUsages,
    ):
        self.label = label
        self.size = size
        self.mip_level_count = mip_level_count
        self.sample_count = sample_count
        self.dimension = dimension
        self.format = format.copy()
        self.usage = usage
        self.view_formats = List[TextureFormat]()

    def mip_level_size(self, level: UInt32) -> Optional[Extent3d]:
        if level < self.mip_level_count:
            return Optional[Extent3d](self.size.mip_level_size(level, self.dimension))
        return None

    def compute_render_extent(self, mip_level: UInt32, plane: Optional[UInt32]) -> Extent3d:
        var sz = self.mip_level_size(mip_level)
        if not sz:
            abort("invalid mip level")
        var ss = self.format.subsampling_factors(plane)
        return Extent3d(sz.value().width // ss[0], sz.value().height // ss[1], 1)

    def array_layer_count(self) -> UInt32:
        match self.dimension:
            case TextureDimension.D1 | TextureDimension.D3:
                return 1
            case TextureDimension.D2:
                return self.size.depth_or_array_layers


struct TextureViewDescriptor(Copyable):
    var label: String
    var format: Optional[TextureFormat]
    var dimension: Optional[TextureViewDimension]
    var usage: Optional[TextureUsages]
    var aspect: TextureAspect
    var base_mip_level: UInt32
    var mip_level_count: Optional[UInt32]
    var base_array_layer: UInt32
    var array_layer_count: Optional[UInt32]

    def __init__(out self):
        self.label = String("")
        self.format = None
        self.dimension = None
        self.usage = None
        self.aspect = TextureAspect.All
        self.base_mip_level = 0
        self.mip_level_count = None
        self.base_array_layer = 0
        self.array_layer_count = None


@fieldwise_init
struct ImageSubresourceRange(Copyable, ImplicitlyCopyable, Equatable):
    var aspect: TextureAspect
    var base_mip_level: UInt32
    var mip_level_count: Optional[UInt32]
    var base_array_layer: UInt32
    var array_layer_count: Optional[UInt32]

    def __init__(out self):
        self.aspect = TextureAspect.All
        self.base_mip_level = 0
        self.mip_level_count = None
        self.base_array_layer = 0
        self.array_layer_count = None

    def is_full_resource(self, format: TextureFormat, mip_levels: UInt32, array_layers: UInt32) -> Bool:
        var mips = self.mip_level_count.or_else(mip_levels)
        var layers = self.array_layer_count.or_else(array_layers)
        var asp = format.aspect_specific_format(self.aspect)
        var same = False
        if asp:
            same = asp.value() == format
        return (
            same
            and self.base_mip_level == 0
            and mips == mip_levels
            and self.base_array_layer == 0
            and layers == array_layers
        )

    def mip_range(self, mip_level_count: UInt32) -> Tuple[UInt32, UInt32]:
        var end = mip_level_count
        if self.mip_level_count:
            end = _sat_add(self.base_mip_level, self.mip_level_count.value())
        return (self.base_mip_level, end)

    def layer_range(self, array_layer_count: UInt32) -> Tuple[UInt32, UInt32]:
        var end = array_layer_count
        if self.array_layer_count:
            end = _sat_add(self.base_array_layer, self.array_layer_count.value())
        return (self.base_array_layer, end)


def _sat_add(a: UInt32, b: UInt32) -> UInt32:
    var r = UInt64(a) + UInt64(b)
    if r > UInt64(UInt32.max):
        return UInt32.max
    return UInt32(r)


@fieldwise_init
struct TexelCopyBufferLayout(Copyable, ImplicitlyCopyable):
    var offset: BufferAddress
    var bytes_per_row: Optional[UInt32]
    var rows_per_image: Optional[UInt32]

    def __init__(out self):
        self.offset = 0
        self.bytes_per_row = None
        self.rows_per_image = None


@fieldwise_init
struct BufferTextureCopyInfo(Copyable, ImplicitlyCopyable, Equatable):
    var copy_width: UInt64
    var copy_height: UInt64
    var depth_or_array_layers: UInt64
    var offset: UInt64
    var block_size_bytes: UInt64
    var block_width_texels: UInt64
    var block_height_texels: UInt64
    var width_blocks: UInt64
    var height_blocks: UInt64
    var row_bytes_dense: UInt64
    var row_stride_bytes: UInt64
    var image_stride_rows: UInt64
    var image_stride_bytes: UInt64
    var image_rows_dense: UInt64
    var image_bytes_dense: UInt64
    var bytes_in_copy: UInt64


enum BufferTextureCopyInfoError(Copyable, ImplicitlyCopyable, Equatable):
    case InvalidBytesPerRow
    case InvalidRowsPerImage
    case ImageStrideOverflow
    case ImageBytesOverflow_false
    case ImageBytesOverflow_true
    case ArraySizeOverflow_false
    case ArraySizeOverflow_true
    case UnknownFormatCopySize

    def debug(self) -> String:
        match self:
            case BufferTextureCopyInfoError.InvalidBytesPerRow:
                return "InvalidBytesPerRow"
            case BufferTextureCopyInfoError.InvalidRowsPerImage:
                return "InvalidRowsPerImage"
            case BufferTextureCopyInfoError.ImageStrideOverflow:
                return "ImageStrideOverflow"
            case BufferTextureCopyInfoError.ImageBytesOverflow_false:
                return "ImageBytesOverflow(false)"
            case BufferTextureCopyInfoError.ImageBytesOverflow_true:
                return "ImageBytesOverflow(true)"
            case BufferTextureCopyInfoError.ArraySizeOverflow_false:
                return "ArraySizeOverflow(false)"
            case BufferTextureCopyInfoError.ArraySizeOverflow_true:
                return "ArraySizeOverflow(true)"
            case BufferTextureCopyInfoError.UnknownFormatCopySize:
                return "UnknownFormatCopySize"


struct CopyInfoResult(Copyable):
    """`Result<BufferTextureCopyInfo, BufferTextureCopyInfoError>`."""
    var ok: Bool
    var info: BufferTextureCopyInfo
    var err: BufferTextureCopyInfoError

    def __init__(out self, info: BufferTextureCopyInfo):
        self.ok = True
        self.info = info
        self.err = BufferTextureCopyInfoError.InvalidBytesPerRow

    def __init__(out self, err: BufferTextureCopyInfoError):
        self.ok = False
        self.info = BufferTextureCopyInfo(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        self.err = err


def _checked_mul(a: UInt64, b: UInt64) -> Optional[UInt64]:
    if a == 0 or b == 0:
        return Optional[UInt64](0)
    var r = a * b
    if r // a != b:
        return None
    return Optional[UInt64](r)


def _checked_add(a: UInt64, b: UInt64) -> Optional[UInt64]:
    var r = a + b
    if r < a:
        return None
    return Optional[UInt64](r)


def get_buffer_texture_copy_info(
    layout: TexelCopyBufferLayout,
    format: TextureFormat,
    aspect: TextureAspect,
    copy_size: Extent3d,
) -> CopyInfoResult:
    """`TexelCopyBufferLayout::get_buffer_texture_copy_info`."""
    var copy_width = UInt64(copy_size.width)
    var copy_height = UInt64(copy_size.height)
    var depth_or_array_layers = UInt64(copy_size.depth_or_array_layers)
    var bcs = format.block_copy_size(Optional[TextureAspect](aspect))
    if not bcs:
        return CopyInfoResult(BufferTextureCopyInfoError.UnknownFormatCopySize)
    var block_size_bytes = UInt64(bcs.value())
    var bd = format.block_dimensions()
    var block_width_texels = UInt64(bd[0])
    var block_height_texels = UInt64(bd[1])
    var width_blocks = (copy_width + block_width_texels - 1) // block_width_texels
    var height_blocks = (copy_height + block_height_texels - 1) // block_height_texels
    var row_bytes_dense = width_blocks * block_size_bytes
    var row_stride_bytes: UInt64
    if layout.bytes_per_row:
        var bpr = UInt64(layout.bytes_per_row.value())
        if bpr >= row_bytes_dense:
            row_stride_bytes = bpr
        else:
            return CopyInfoResult(BufferTextureCopyInfoError.InvalidBytesPerRow)
    else:
        row_stride_bytes = row_bytes_dense
    var image_rows_dense = height_blocks
    var image_stride_rows: UInt64
    if layout.rows_per_image:
        var rpi = UInt64(layout.rows_per_image.value())
        if rpi >= image_rows_dense:
            image_stride_rows = rpi
        else:
            return CopyInfoResult(BufferTextureCopyInfoError.InvalidRowsPerImage)
    else:
        image_stride_rows = image_rows_dense
    var image_bytes_dense: UInt64 = 0
    if image_rows_dense != 0:
        var r = image_rows_dense - 1
        var m = _checked_mul(r, row_stride_bytes)
        if not m:
            return CopyInfoResult(BufferTextureCopyInfoError.ImageBytesOverflow_false)
        var a = _checked_add(m.value(), row_bytes_dense)
        if not a:
            return CopyInfoResult(BufferTextureCopyInfoError.ImageBytesOverflow_true)
        image_bytes_dense = a.value()
    var ism = _checked_mul(row_stride_bytes, image_stride_rows)
    if not ism:
        return CopyInfoResult(BufferTextureCopyInfoError.ImageStrideOverflow)
    var image_stride_bytes = ism.value()
    var bytes_in_copy: UInt64
    if depth_or_array_layers <= 1:
        bytes_in_copy = depth_or_array_layers * image_bytes_dense
    else:
        var m2 = _checked_mul(depth_or_array_layers - 1, image_stride_bytes)
        if not m2:
            return CopyInfoResult(BufferTextureCopyInfoError.ArraySizeOverflow_false)
        var a2 = _checked_add(m2.value(), image_bytes_dense)
        if not a2:
            return CopyInfoResult(BufferTextureCopyInfoError.ArraySizeOverflow_true)
        bytes_in_copy = a2.value()
    return CopyInfoResult(
        BufferTextureCopyInfo(
            copy_width,
            copy_height,
            depth_or_array_layers,
            layout.offset,
            block_size_bytes,
            block_width_texels,
            block_height_texels,
            width_blocks,
            height_blocks,
            row_bytes_dense,
            row_stride_bytes,
            image_stride_rows,
            image_stride_bytes,
            image_rows_dense,
            image_bytes_dense,
            bytes_in_copy,
        )
    )


@fieldwise_init
struct TexelCopyBufferInfo(Copyable, ImplicitlyCopyable):
    var buffer: Int
    var layout: TexelCopyBufferLayout


@fieldwise_init
struct TexelCopyTextureInfo(Copyable, ImplicitlyCopyable):
    var texture: Int
    var mip_level: UInt32
    var origin: Origin3d
    var aspect: TextureAspect

    @staticmethod
    def whole(texture: Int) -> TexelCopyTextureInfo:
        """`Texture::as_image_copy`."""
        return TexelCopyTextureInfo(texture, 0, Origin3d.ZERO, TextureAspect.All)


enum PredefinedColorSpace(Copyable, ImplicitlyCopyable, Equatable):
    case Srgb
    case DisplayP3


@fieldwise_init
struct CopyExternalImageDestInfo(Copyable, ImplicitlyCopyable):
    var texture: Int
    var mip_level: UInt32
    var origin: Origin3d
    var aspect: TextureAspect
    var color_space: PredefinedColorSpace
    var premultiplied_alpha: Bool

    def to_untagged(self) -> TexelCopyTextureInfo:
        return TexelCopyTextureInfo(self.texture, self.mip_level, self.origin, self.aspect)


enum ExternalTextureFormat(Copyable, ImplicitlyCopyable, Equatable):
    case Rgba
    case Nv12
    case Yu12


@fieldwise_init
struct ExternalTextureTransferFunction(Copyable, ImplicitlyCopyable, Equatable):
    var a: Float32
    var b: Float32
    var g: Float32
    var k: Float32

    def __init__(out self):
        self.a = 1.0
        self.b = 1.0
        self.g = 1.0
        self.k = 1.0


struct ExternalTextureDescriptor(Copyable):
    var label: String
    var width: UInt32
    var height: UInt32
    var format: ExternalTextureFormat
    var yuv_conversion_matrix: List[Float32]  # 16
    var gamut_conversion_matrix: List[Float32]  # 9
    var src_transfer_function: ExternalTextureTransferFunction
    var dst_transfer_function: ExternalTextureTransferFunction
    var sample_transform: List[Float32]  # 6
    var load_transform: List[Float32]  # 6

    def __init__(out self, width: UInt32, height: UInt32, format: ExternalTextureFormat):
        self.label = String("")
        self.width = width
        self.height = height
        self.format = format
        self.yuv_conversion_matrix = List[Float32](length=16, fill=0.0)
        self.gamut_conversion_matrix = List[Float32](length=9, fill=0.0)
        self.src_transfer_function = ExternalTextureTransferFunction()
        self.dst_transfer_function = ExternalTextureTransferFunction()
        self.sample_transform = List[Float32](length=6, fill=0.0)
        self.load_transform = List[Float32](length=6, fill=0.0)

    def num_planes(self) -> Int:
        match self.format:
            case ExternalTextureFormat.Rgba:
                return 1
            case ExternalTextureFormat.Nv12:
                return 2
            case ExternalTextureFormat.Yu12:
                return 3


comptime EXTERNAL_TEXTURE_PARAMS_BYTES = 208


struct ExternalTextureParams(Copyable):
    """The 208-byte uniform block: see the offsets in the Rust doc comment."""
    var yuv_conversion_matrix: List[Float32]  # 16
    var gamut_conversion_matrix: List[Float32]  # 12
    var src_transfer_function: ExternalTextureTransferFunction
    var dst_transfer_function: ExternalTextureTransferFunction
    var sample_transform: List[Float32]  # 6
    var load_transform: List[Float32]  # 6
    var size0: UInt32
    var size1: UInt32
    var num_planes: UInt32

    @staticmethod
    def from_desc(desc: ExternalTextureDescriptor) -> ExternalTextureParams:
        var g = desc.gamut_conversion_matrix.copy()
        var gm = List[Float32]()
        for c in range(3):
            gm.append(g[c * 3])
            gm.append(g[c * 3 + 1])
            gm.append(g[c * 3 + 2])
            gm.append(0.0)
        return ExternalTextureParams(
            desc.yuv_conversion_matrix.copy(),
            gm^,
            desc.src_transfer_function,
            desc.dst_transfer_function,
            desc.sample_transform.copy(),
            desc.load_transform.copy(),
            desc.width,
            desc.height,
            UInt32(desc.num_planes()),
        )

    @staticmethod
    def default_for_texture_view() -> ExternalTextureParams:
        var yuv: List[Float32] = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]
        var gm: List[Float32] = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0]
        var st: List[Float32] = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
        var lt: List[Float32] = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
        return ExternalTextureParams(
            yuv^,
            gm^,
            ExternalTextureTransferFunction(),
            ExternalTextureTransferFunction(),
            st^,
            lt^,
            0,
            0,
            1,
        )

    def __init__(
        out self,
        var yuv: List[Float32],
        var gamut: List[Float32],
        src: ExternalTextureTransferFunction,
        dst: ExternalTextureTransferFunction,
        var sample_transform: List[Float32],
        var load_transform: List[Float32],
        size0: UInt32,
        size1: UInt32,
        num_planes: UInt32,
    ):
        self.yuv_conversion_matrix = yuv^
        self.gamut_conversion_matrix = gamut^
        self.src_transfer_function = src
        self.dst_transfer_function = dst
        self.sample_transform = sample_transform^
        self.load_transform = load_transform^
        self.size0 = size0
        self.size1 = size1
        self.num_planes = num_planes

    def as_bytes(self) -> List[UInt8]:
        var out = List[UInt8]()
        for v in self.yuv_conversion_matrix:
            _push_f32(out, v)
        for v in self.gamut_conversion_matrix:
            _push_f32(out, v)
        _push_tf(out, self.src_transfer_function)
        _push_tf(out, self.dst_transfer_function)
        for v in self.sample_transform:
            _push_f32(out, v)
        for v in self.load_transform:
            _push_f32(out, v)
        _push_u32(out, self.size0)
        _push_u32(out, self.size1)
        _push_u32(out, self.num_planes)
        _push_u32(out, 0)
        return out^


def _push_u32(mut out: List[UInt8], v: UInt32):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 24) & 0xFF))


def _push_f32(mut out: List[UInt8], v: Float32):
    _push_u32(out, v.to_bits[DType.uint32]())


def _push_tf(mut out: List[UInt8], t: ExternalTextureTransferFunction):
    _push_f32(out, t.a)
    _push_f32(out, t.b)
    _push_f32(out, t.g)
    _push_f32(out, t.k)


enum AddressMode(Copyable, ImplicitlyCopyable, Equatable):
    case ClampToEdge
    case Repeat
    case MirrorRepeat
    case ClampToBorder


enum FilterMode(Copyable, ImplicitlyCopyable, Equatable):
    case Nearest
    case Linear


enum MipmapFilterMode(Copyable, ImplicitlyCopyable, Equatable):
    case Nearest
    case Linear


enum SamplerBorderColor(Copyable, ImplicitlyCopyable, Equatable):
    case TransparentBlack
    case OpaqueBlack
    case OpaqueWhite
    case Zero


struct SamplerDescriptor(Copyable):
    var label: String
    var address_mode_u: AddressMode
    var address_mode_v: AddressMode
    var address_mode_w: AddressMode
    var mag_filter: FilterMode
    var min_filter: FilterMode
    var mipmap_filter: MipmapFilterMode
    var lod_min_clamp: Float32
    var lod_max_clamp: Float32
    var compare: Optional[UInt8]  # CompareFunction code (see gpu_pipeline.mojo)
    var anisotropy_clamp: UInt16
    var border_color: Optional[SamplerBorderColor]

    def __init__(out self):
        self.label = String("")
        self.address_mode_u = AddressMode.ClampToEdge
        self.address_mode_v = AddressMode.ClampToEdge
        self.address_mode_w = AddressMode.ClampToEdge
        self.mag_filter = FilterMode.Nearest
        self.min_filter = FilterMode.Nearest
        self.mipmap_filter = MipmapFilterMode.Nearest
        self.lod_min_clamp = 0.0
        self.lod_max_clamp = 32.0
        self.compare = None
        self.anisotropy_clamp = 1
        self.border_color = None
