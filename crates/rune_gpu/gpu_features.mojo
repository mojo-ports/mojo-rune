# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/features.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-device optional `Features`, texture format capability gating and compressed texture
copy/validation helpers (features.rs, features/compressed.rs and features/texture_format.rs).

Deviations: `TextureDescriptor.label` is a `String`, so an empty label stands for `None` ("texture");
`is_paravirtual_metal_device_name` / `encode_msl_version` are the small helpers from
`shared_texture.rs` / `msl_version.rs`, copied here (those modules are not in this port).
"""

from rune_gpu.gpu_flags import (
    Features,
    TextureFormatFeatureFlags,
    TextureUsages,
)
from rune_gpu.gpu_format import (
    AstcChannel,
    Extent3d,
    TextureDimension,
    TextureFormat,
    TextureFormatFeatures,
    VertexFormat,
)
from rune_gpu.gpu_str import contains_ascii_ignore_case
from rune_gpu.gpu_texture import TextureDescriptor
from rune_gpu.gpu_texture_class import TextureFormatClass, classify_texture_format
from rune_gpu.gpu_types import Origin3d

comptime SHADER_F16_MIN_MSL: Tuple[UInt8, UInt8] = (UInt8(2), UInt8(3))

comptime SAMPLE_AND_COPY_USAGES = TextureUsages.COPY_SRC | TextureUsages.COPY_DST | TextureUsages.TEXTURE_BINDING
comptime COMPRESSED_TEXTURE_USAGES = SAMPLE_AND_COPY_USAGES

comptime METAL_FEATURES = (
    Features.TIMESTAMP_QUERY
    | Features.TIMESTAMP_QUERY_INSIDE_ENCODERS
    | Features.TIMESTAMP_QUERY_INSIDE_PASSES
    | Features.INDIRECT_FIRST_INSTANCE
    | Features.IMMEDIATES
    | Features.DEPTH32FLOAT_STENCIL8
    | Features.DEPTH_CLIP_CONTROL
    | Features.PIPELINE_CACHE
    | Features.CLEAR_TEXTURE
    | Features.EXTERNAL_TEXTURE
    | Features.FLOAT32_FILTERABLE
    | Features.RG11B10UFLOAT_RENDERABLE
    | Features.SHADER_F16
    | Features.TEXTURE_COMPRESSION_BC
    | Features.TEXTURE_COMPRESSION_BC_SLICED_3D
    | Features.TEXTURE_COMPRESSION_ETC2
    | Features.TEXTURE_COMPRESSION_ASTC
    | Features.TEXTURE_COMPRESSION_ASTC_HDR
    | Features.TEXTURE_COMPRESSION_ASTC_SLICED_3D
)


@fieldwise_init
struct MetalCapabilities(Copyable, ImplicitlyCopyable, Equatable):
    var timestamp_query: Bool
    var timestamp_at_blit_boundary: Bool
    var timestamp_at_draw_boundary: Bool
    var timestamp_at_dispatch_boundary: Bool
    var statistic_counter_set: Bool
    var apple1: Bool
    var apple2: Bool
    var apple3: Bool
    var apple6: Bool
    var apple9: Bool
    var mac2: Bool
    var metal3: Bool
    var float32_filtering: Optional[Bool]
    var bc_texture_compression: Optional[Bool]
    var binary_archive: Optional[Bool]
    var argument_buffers_tier2: Bool
    var supports_raytracing: Bool
    var msl_version: Tuple[UInt8, UInt8]

    def __init__(out self):
        self.timestamp_query = False
        self.timestamp_at_blit_boundary = False
        self.timestamp_at_draw_boundary = False
        self.timestamp_at_dispatch_boundary = False
        self.statistic_counter_set = False
        self.apple1 = False
        self.apple2 = False
        self.apple3 = False
        self.apple6 = False
        self.apple9 = False
        self.mac2 = False
        self.metal3 = False
        self.float32_filtering = None
        self.bc_texture_compression = None
        self.binary_archive = None
        self.argument_buffers_tier2 = False
        self.supports_raytracing = False
        self.msl_version = (UInt8(0), UInt8(0))


@fieldwise_init
struct SampleCounts(Copyable, ImplicitlyCopyable, Equatable):
    var x2: Bool
    var x4: Bool
    var x8: Bool

    def __init__(out self):
        self.x2 = False
        self.x4 = False
        self.x8 = False


def encode_msl_version(lang: Tuple[UInt8, UInt8]) -> UInt16:
    return (UInt16(lang[0]) << 8) | UInt16(lang[1])


def is_paravirtual_metal_device_name(name: String) -> Bool:
    return contains_ascii_ignore_case(name, "paravirtual")


def supports_pipeline_cache(caps: MetalCapabilities) -> Bool:
    if not caps.apple1:
        return False
    if caps.binary_archive:
        return caps.binary_archive.value()
    return False


def supports_float32_filterable(caps: MetalCapabilities) -> Bool:
    if caps.float32_filtering:
        return caps.float32_filtering.value()
    return caps.mac2 or caps.apple9


def supports_indirect_first_instance(caps: MetalCapabilities) -> Bool:
    return caps.apple3 or caps.mac2 or caps.metal3


def supports_rg11b10ufloat_renderable(caps: MetalCapabilities) -> Bool:
    return caps.apple3 or caps.mac2 or caps.metal3


def supports_shader_f16(caps: MetalCapabilities) -> Bool:
    return (caps.apple1 or caps.mac2 or caps.metal3) and encode_msl_version(
        caps.msl_version
    ) >= encode_msl_version(SHADER_F16_MIN_MSL)


def supports_texture_compression_bc(caps: MetalCapabilities) -> Bool:
    if caps.bc_texture_compression:
        return caps.bc_texture_compression.value()
    return caps.mac2


def supports_texture_compression_etc2(caps: MetalCapabilities) -> Bool:
    return caps.apple2


def supports_texture_compression_astc(caps: MetalCapabilities) -> Bool:
    return caps.apple2


def supports_texture_compression_astc_hdr(caps: MetalCapabilities) -> Bool:
    return caps.apple6


def supports_texture_compression_astc_sliced_3d(caps: MetalCapabilities) -> Bool:
    return caps.apple3


def supports_timestamp_query_inside_encoders(caps: MetalCapabilities) -> Bool:
    return caps.timestamp_query


def supports_timestamp_query_inside_passes(caps: MetalCapabilities) -> Bool:
    return caps.timestamp_query and caps.timestamp_at_draw_boundary and caps.timestamp_at_dispatch_boundary


def metal_features(caps: MetalCapabilities) -> Features:
    var features = METAL_FEATURES
    var bc = supports_texture_compression_bc(caps)
    features.set(Features.TIMESTAMP_QUERY, caps.timestamp_query)
    features.set(Features.TIMESTAMP_QUERY_INSIDE_ENCODERS, supports_timestamp_query_inside_encoders(caps))
    features.set(Features.TIMESTAMP_QUERY_INSIDE_PASSES, supports_timestamp_query_inside_passes(caps))
    features.set(Features.INDIRECT_FIRST_INSTANCE, supports_indirect_first_instance(caps))
    features.set(Features.PIPELINE_CACHE, supports_pipeline_cache(caps))
    features.set(Features.FLOAT32_FILTERABLE, supports_float32_filterable(caps))
    features.set(Features.RG11B10UFLOAT_RENDERABLE, supports_rg11b10ufloat_renderable(caps))
    features.set(Features.SHADER_F16, supports_shader_f16(caps))
    features.set(Features.TEXTURE_COMPRESSION_BC, bc)
    features.set(Features.TEXTURE_COMPRESSION_BC_SLICED_3D, bc)
    features.set(Features.TEXTURE_COMPRESSION_ETC2, supports_texture_compression_etc2(caps))
    features.set(Features.TEXTURE_COMPRESSION_ASTC, supports_texture_compression_astc(caps))
    features.set(Features.TEXTURE_COMPRESSION_ASTC_HDR, supports_texture_compression_astc_hdr(caps))
    features.set(Features.TEXTURE_COMPRESSION_ASTC_SLICED_3D, supports_texture_compression_astc_sliced_3d(caps))
    return features


def max_color_attachments(caps: MetalCapabilities) -> UInt32:
    if caps.apple2 or caps.mac2 or caps.metal3:
        return 8
    return 4


def max_color_attachment_bytes_per_sample(apple4: Bool, caps: MetalCapabilities) -> UInt32:
    if apple4:
        return 64
    if caps.apple2:
        return 32
    if caps.mac2:
        return 8 * TextureFormat.MAX_TARGET_PIXEL_BYTE_COST
    return 16


# -- compressed.rs --------------------------------------------------------------------------
def validate_compressed_texture(desc: TextureDescriptor, device_features: Features) -> Optional[String]:
    """`Ok(())` is `None`; `Err(message)` is `Some(message)`."""
    if not desc.format.is_compressed():
        return None
    var name = desc.label.copy()
    if name.byte_length() == 0:
        name = "texture"
    var fmt = desc.format.debug()
    var required = desc.format.required_features()
    if required.is_empty() or not device_features.contains(required):
        return Optional[String](
            name + ": texture format " + fmt + " requires " + required.debug() + ", which is not enabled on this Metal device"
        )
    match desc.dimension:
        case TextureDimension.D2:
            pass
        case TextureDimension.D3:
            var has_sliced = True
            var feat = Features.empty()
            if desc.format.is_bcn():
                feat = Features.TEXTURE_COMPRESSION_BC_SLICED_3D
            elif desc.format.is_astc():
                feat = Features.TEXTURE_COMPRESSION_ASTC_SLICED_3D
            else:
                has_sliced = False
            if has_sliced:
                if not device_features.contains(feat):
                    return Optional[String](
                        name + ": 3D compressed texture format " + fmt + " requires " + feat.debug() + ", which is not enabled on this Metal device"
                    )
            else:
                return Optional[String](
                    name + ": compressed texture format " + fmt + " cannot be created with dimension D3"
                )
        case TextureDimension.D1:
            return Optional[String](
                name + ": compressed texture format " + fmt + " cannot be created with dimension D1"
            )
    if desc.usage.is_empty():
        return Optional[String](name + ": texture usage must not be empty")
    var disallowed = desc.usage - COMPRESSED_TEXTURE_USAGES
    if not disallowed.is_empty():
        return Optional[String](
            name + ": compressed texture format " + fmt + " does not allow usages " + disallowed.debug() + " (only COPY_SRC | COPY_DST | TEXTURE_BINDING)"
        )
    if desc.sample_count > 1:
        return Optional[String](
            name + ": compressed texture format " + fmt + " cannot be multisampled (sample_count=" + String(desc.sample_count) + ")"
        )
    if desc.size.width == 0 or desc.size.height == 0 or desc.size.depth_or_array_layers == 0:
        return Optional[String](
            name + ": compressed texture format " + fmt + " has zero extent " + String(desc.size.width) + "x" + String(desc.size.height) + "x" + String(desc.size.depth_or_array_layers)
        )
    var bd = desc.format.block_dimensions()
    var bw = bd[0]
    var bh = bd[1]
    if desc.size.width % bw != 0 or desc.size.height % bh != 0:
        return Optional[String](
            name + ": compressed texture format " + fmt + " extent " + String(desc.size.width) + "x" + String(desc.size.height) + " must be a multiple of block size " + String(bw) + "x" + String(bh)
        )
    var max_mips = desc.size.max_mips(desc.dimension)
    if desc.mip_level_count == 0 or desc.mip_level_count > max_mips:
        return Optional[String](
            name + ": compressed texture format " + fmt + " mip_level_count " + String(desc.mip_level_count) + " out of range 1..=" + String(max_mips)
        )
    for i in range(len(desc.view_formats)):
        if desc.view_formats[i].remove_srgb_suffix() != desc.format.remove_srgb_suffix():
            return Optional[String](
                name + ": view format " + desc.view_formats[i].debug() + " is incompatible with compressed texture format " + fmt
            )
    return None


def clamp_copy_size_to_mip_virtual(
    texture_size: Extent3d, mip: UInt32, origin: Origin3d, size: Extent3d
) -> Tuple[UInt32, UInt32]:
    var mip_w = _max1(_shr(texture_size.width, mip))
    var mip_h = _max1(_shr(texture_size.height, mip))
    var max_w = _sat_sub(mip_w, origin.x)
    var max_h = _sat_sub(mip_h, origin.y)
    return (min(size.width, max_w), min(size.height, max_h))


def _shr(v: UInt32, level: UInt32) -> UInt32:
    if level >= 32:
        return 0
    return v >> level


def _max1(v: UInt32) -> UInt32:
    if v < 1:
        return 1
    return v


def _sat_sub(a: UInt32, b: UInt32) -> UInt32:
    if a < b:
        return 0
    return a - b


struct PackedRows(Copyable):
    var packed: List[UInt8]
    var row_bytes: Int
    var image_bytes: Int

    def __init__(out self, var packed: List[UInt8], row_bytes: Int, image_bytes: Int):
        self.packed = packed^
        self.row_bytes = row_bytes
        self.image_bytes = image_bytes


def pack_block_rows(
    data: List[UInt8],
    format: TextureFormat,
    size: Extent3d,
    row_stride: Int,
    image_stride: Int,
) -> Optional[PackedRows]:
    if not format.is_compressed():
        return None
    var bcs = format.block_copy_size(None)
    if not bcs:
        return None
    var block = Int(bcs.value())
    var bd = format.block_dimensions()
    var width_blocks = Int((size.width + bd[0] - 1) // bd[0])
    var height_blocks = Int((size.height + bd[1] - 1) // bd[1])
    var slices = Int(size.depth_or_array_layers)
    var row_bytes = width_blocks * block
    if row_stride % block == 0 or (height_blocks <= 1 and slices <= 1):
        return None
    var image_bytes = row_bytes * height_blocks
    var packed = List[UInt8](capacity=image_bytes * slices)
    for slice in range(slices):
        var slice_base = slice * image_stride
        for row in range(height_blocks):
            var start = slice_base + row * row_stride
            var end = start + row_bytes
            if end > len(data):
                return None
            for k in range(start, end):
                packed.append(data[k])
    return Optional[PackedRows](PackedRows(packed^, row_bytes, image_bytes))


# -- texture_format.rs ------------------------------------------------------------------------
def is_mapped_texture_format(format: TextureFormat) -> Bool:
    var c = classify_texture_format(format)
    return not (
        c == TextureFormatClass.Norm16Snorm or c == TextureFormatClass.UnmappedOther
    )


def is_supported_texture_format(format: TextureFormat, adapter_features: Features) -> Bool:
    if not is_mapped_texture_format(format):
        return False
    var required = format.required_features()
    return required.is_empty() or (adapter_features & METAL_FEATURES).contains(required)


def is_supported_vertex_format(format: VertexFormat) -> Bool:
    return not (
        format == VertexFormat.Float64
        or format == VertexFormat.Float64x2
        or format == VertexFormat.Float64x3
        or format == VertexFormat.Float64x4
    )


def texture_format_features(
    format: TextureFormat, adapter_features: Features, samples: SampleCounts
) -> TextureFormatFeatures:
    comptime F = TextureFormatFeatureFlags
    comptime U = TextureUsages
    var empty = TextureFormatFeatures(U.empty(), F.empty())
    if not is_supported_texture_format(format, adapter_features):
        return empty
    var msaa = F.empty()
    if samples.x2:
        msaa = msaa | F.MULTISAMPLE_X2
    if samples.x4:
        msaa = msaa | F.MULTISAMPLE_X4
    if samples.x8:
        msaa = msaa | F.MULTISAMPLE_X8
    var attachment = SAMPLE_AND_COPY_USAGES | U.RENDER_ATTACHMENT | U.TRANSIENT_ATTACHMENT
    var attachment_storage = attachment | U.STORAGE_BINDING
    var s_ro_wo = F.STORAGE_READ_ONLY | F.STORAGE_WRITE_ONLY
    var s_all = s_ro_wo | F.STORAGE_READ_WRITE
    var filter_blend_resolve = F.FILTERABLE | F.BLENDABLE | F.MULTISAMPLE_RESOLVE
    var f32_filter = F.empty()
    if adapter_features.contains(Features.FLOAT32_FILTERABLE):
        f32_filter = F.FILTERABLE
    var klass = classify_texture_format(format)
    if klass == TextureFormatClass.SampleCopyFilter:
        return TextureFormatFeatures(SAMPLE_AND_COPY_USAGES, F.FILTERABLE)
    if klass == TextureFormatClass.DepthStencil or klass == TextureFormatClass.Rgb10a2Uint:
        return TextureFormatFeatures(attachment, msaa)
    if klass == TextureFormatClass.ColorSrgb or klass == TextureFormatClass.Rgb10a2Unorm:
        return TextureFormatFeatures(attachment, filter_blend_resolve | msaa)
    if klass == TextureFormatClass.Rg11b10Ufloat:
        if adapter_features.contains(Features.RG11B10UFLOAT_RENDERABLE):
            return TextureFormatFeatures(attachment_storage, filter_blend_resolve | s_ro_wo | msaa)
        return TextureFormatFeatures(SAMPLE_AND_COPY_USAGES, F.FILTERABLE)
    if klass == TextureFormatClass.Float32Single:
        return TextureFormatFeatures(attachment_storage, f32_filter | s_all | msaa)
    if klass == TextureFormatClass.Float32Multi:
        return TextureFormatFeatures(attachment_storage, f32_filter | s_ro_wo | msaa)
    if klass == TextureFormatClass.Int32Single:
        return TextureFormatFeatures(attachment_storage, s_all | msaa)
    if klass == TextureFormatClass.IntColor:
        return TextureFormatFeatures(attachment_storage, s_ro_wo | msaa)
    if klass == TextureFormatClass.ColorLinearFull:
        return TextureFormatFeatures(attachment_storage, filter_blend_resolve | s_ro_wo | msaa)
    return empty
