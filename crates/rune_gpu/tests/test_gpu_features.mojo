# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/features_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# (also features/pipeline_cache_tests.rs)
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_gpu.gpu_features import *
from rune_gpu.gpu_flags import Features, TextureFormatFeatureFlags, TextureUsages
from rune_gpu.gpu_format import (
    AstcBlock,
    AstcChannel,
    Extent3d,
    TextureDimension,
    TextureFormat,
    VertexFormat,
)
from rune_gpu.gpu_texture import TextureDescriptor
from rune_gpu.gpu_types import Origin3d

comptime ALL_THREE = Features.FLOAT32_FILTERABLE | Features.RG11B10UFLOAT_RENDERABLE | Features.SHADER_F16
comptime ALL_COMPRESSION = (
    Features.TEXTURE_COMPRESSION_BC
    | Features.TEXTURE_COMPRESSION_BC_SLICED_3D
    | Features.TEXTURE_COMPRESSION_ETC2
    | Features.TEXTURE_COMPRESSION_ASTC
    | Features.TEXTURE_COMPRESSION_ASTC_HDR
    | Features.TEXTURE_COMPRESSION_ASTC_SLICED_3D
)
comptime BASELINE = (
    Features.IMMEDIATES
    | Features.DEPTH32FLOAT_STENCIL8
    | Features.DEPTH_CLIP_CONTROL
    | Features.CLEAR_TEXTURE
    | Features.EXTERNAL_TEXTURE
)
comptime NON_CACHE_BASELINE = BASELINE


def all_samples() -> SampleCounts:
    return SampleCounts(True, True, True)


def msl(a: Int, b: Int) -> Tuple[UInt8, UInt8]:
    return (UInt8(a), UInt8(b))


def caps(
    ts: Bool, blit: Bool, draw: Bool, dispatch: Bool, stat: Bool,
    a1: Bool, a2: Bool, a3: Bool, a6: Bool, a9: Bool, mac2: Bool, m3: Bool,
    f32: Optional[Bool], bc: Optional[Bool], ba: Optional[Bool],
    ab2: Bool, rt: Bool, v: Tuple[UInt8, UInt8],
) -> MetalCapabilities:
    return MetalCapabilities(ts, blit, draw, dispatch, stat, a1, a2, a3, a6, a9, mac2, m3, f32, bc, ba, ab2, rt, v)


def some(b: Bool) -> Optional[Bool]:
    return Optional[Bool](b)


def none_b() -> Optional[Bool]:
    return None


def all_compressed_formats() -> List[TextureFormat]:
    var out = List[TextureFormat]()
    out.append(TextureFormat.Bc1RgbaUnorm())
    out.append(TextureFormat.Bc1RgbaUnormSrgb())
    out.append(TextureFormat.Bc2RgbaUnorm())
    out.append(TextureFormat.Bc2RgbaUnormSrgb())
    out.append(TextureFormat.Bc3RgbaUnorm())
    out.append(TextureFormat.Bc3RgbaUnormSrgb())
    out.append(TextureFormat.Bc4RUnorm())
    out.append(TextureFormat.Bc4RSnorm())
    out.append(TextureFormat.Bc5RgUnorm())
    out.append(TextureFormat.Bc5RgSnorm())
    out.append(TextureFormat.Bc6hRgbUfloat())
    out.append(TextureFormat.Bc6hRgbFloat())
    out.append(TextureFormat.Bc7RgbaUnorm())
    out.append(TextureFormat.Bc7RgbaUnormSrgb())
    out.append(TextureFormat.Etc2Rgb8Unorm())
    out.append(TextureFormat.Etc2Rgb8UnormSrgb())
    out.append(TextureFormat.Etc2Rgb8A1Unorm())
    out.append(TextureFormat.Etc2Rgb8A1UnormSrgb())
    out.append(TextureFormat.Etc2Rgba8Unorm())
    out.append(TextureFormat.Etc2Rgba8UnormSrgb())
    out.append(TextureFormat.EacR11Unorm())
    out.append(TextureFormat.EacR11Snorm())
    out.append(TextureFormat.EacRg11Unorm())
    out.append(TextureFormat.EacRg11Snorm())
    var blocks = List[AstcBlock]()
    blocks.append(AstcBlock.B4x4)
    blocks.append(AstcBlock.B5x4)
    blocks.append(AstcBlock.B5x5)
    blocks.append(AstcBlock.B6x5)
    blocks.append(AstcBlock.B6x6)
    blocks.append(AstcBlock.B8x5)
    blocks.append(AstcBlock.B8x6)
    blocks.append(AstcBlock.B8x8)
    blocks.append(AstcBlock.B10x5)
    blocks.append(AstcBlock.B10x6)
    blocks.append(AstcBlock.B10x8)
    blocks.append(AstcBlock.B10x10)
    blocks.append(AstcBlock.B12x10)
    blocks.append(AstcBlock.B12x12)
    for b in blocks:
        out.append(TextureFormat.Astc(b, AstcChannel.Unorm))
        out.append(TextureFormat.Astc(b, AstcChannel.UnormSrgb))
        out.append(TextureFormat.Astc(b, AstcChannel.Hdr))
    return out^


def desc_2d(format: TextureFormat, width: UInt32, height: UInt32, usage: TextureUsages) -> TextureDescriptor:
    return TextureDescriptor(
        "test-compressed", Extent3d(width, height, 1), 1, 1, TextureDimension.D2, format, usage
    )


def test_metal_features_constant_includes_baseline_float_f16_and_compression_features() raises:
    assert_true(METAL_FEATURES.contains(BASELINE))
    assert_true(METAL_FEATURES.contains(Features.PIPELINE_CACHE))
    assert_true(METAL_FEATURES.contains(Features.EXTERNAL_TEXTURE))
    assert_true(METAL_FEATURES.contains(Features.TIMESTAMP_QUERY))
    assert_true(METAL_FEATURES.contains(Features.TIMESTAMP_QUERY_INSIDE_ENCODERS))
    assert_true(METAL_FEATURES.contains(Features.TIMESTAMP_QUERY_INSIDE_PASSES))
    assert_true(METAL_FEATURES.contains(Features.INDIRECT_FIRST_INSTANCE))
    assert_true(METAL_FEATURES.contains(ALL_THREE))
    assert_true(METAL_FEATURES.contains(ALL_COMPRESSION))
    assert_true(SHADER_F16_MIN_MSL == msl(2, 3))


def test_apple_silicon_m3_and_m4_macos_offer_all_features_including_compression() raises:
    var m3 = caps(True, False, False, False, False, True, True, True, True, True, True, True,
                  some(True), some(True), some(True), True, True, msl(4, 0))
    var offered = metal_features(m3)
    var expected = METAL_FEATURES - Features.TIMESTAMP_QUERY_INSIDE_PASSES
    assert_true(offered == expected)
    assert_true(supports_timestamp_query_inside_encoders(m3))
    assert_false(supports_timestamp_query_inside_passes(m3))
    assert_true(supports_indirect_first_instance(m3))
    assert_true(supports_pipeline_cache(m3))
    assert_true(supports_float32_filterable(m3))
    assert_true(supports_rg11b10ufloat_renderable(m3))
    assert_true(supports_shader_f16(m3))
    assert_true(supports_texture_compression_bc(m3))
    assert_true(supports_texture_compression_etc2(m3))
    assert_true(supports_texture_compression_astc(m3))
    assert_true(supports_texture_compression_astc_hdr(m3))
    assert_true(supports_texture_compression_astc_sliced_3d(m3))


def test_apple_silicon_m1_and_m2_macos_and_capture_proxy_offer_all_features() raises:
    var m1 = caps(True, False, False, False, False, True, True, True, True, False, True, True,
                  some(True), some(True), some(True), True, True, msl(3, 2))
    var expected = METAL_FEATURES - Features.TIMESTAMP_QUERY_INSIDE_PASSES
    assert_true(metal_features(m1) == expected)
    var proxy = m1
    proxy.float32_filtering = none_b()
    proxy.bc_texture_compression = none_b()
    proxy.binary_archive = none_b()
    assert_true(metal_features(proxy) == expected - Features.PIPELINE_CACHE)


def test_ios_apple_gpu_families_gate_float32_rg11b10_and_compression_accurately() raises:
    comptime F = Features
    var a17 = caps(True, False, False, False, False, True, True, True, True, True, False, True,
                   none_b(), some(False), some(True), True, True, msl(3, 2))
    var a17f = metal_features(a17)
    assert_true(a17f.contains(ALL_THREE))
    assert_false(a17f.intersects(F.TEXTURE_COMPRESSION_BC | F.TEXTURE_COMPRESSION_BC_SLICED_3D))
    assert_true(a17f.contains(
        F.TEXTURE_COMPRESSION_ETC2 | F.TEXTURE_COMPRESSION_ASTC | F.TEXTURE_COMPRESSION_ASTC_HDR | F.TEXTURE_COMPRESSION_ASTC_SLICED_3D
    ))

    var a15 = caps(True, False, False, False, False, True, True, True, True, False, False, True,
                   some(False), some(False), some(True), True, True, msl(3, 1))
    var a15f = metal_features(a15)
    assert_false(a15f.contains(F.FLOAT32_FILTERABLE))
    assert_true(a15f.contains(F.RG11B10UFLOAT_RENDERABLE))
    assert_true(a15f.contains(F.SHADER_F16))
    assert_true(a15f.contains(F.TEXTURE_COMPRESSION_ASTC_HDR))
    assert_false(a15f.contains(F.TEXTURE_COMPRESSION_BC))

    var a12 = a15
    a12.apple6 = False
    a12.metal3 = False
    a12.argument_buffers_tier2 = False
    var a12f = metal_features(a12)
    assert_true(a12f.contains(F.TEXTURE_COMPRESSION_ETC2 | F.TEXTURE_COMPRESSION_ASTC | F.TEXTURE_COMPRESSION_ASTC_SLICED_3D))
    assert_false(a12f.contains(F.TEXTURE_COMPRESSION_ASTC_HDR))

    var a8 = caps(False, False, False, False, False, True, True, False, False, False, False, False,
                  some(False), some(False), none_b(), False, False, msl(2, 3))
    var a8f = metal_features(a8)
    assert_false(a8f.contains(F.TIMESTAMP_QUERY))
    assert_false(a8f.contains(F.FLOAT32_FILTERABLE))
    assert_false(a8f.contains(F.INDIRECT_FIRST_INSTANCE))
    assert_false(a8f.contains(F.RG11B10UFLOAT_RENDERABLE))
    assert_true(a8f.contains(F.SHADER_F16))
    assert_true(a8f.contains(F.TEXTURE_COMPRESSION_ETC2 | F.TEXTURE_COMPRESSION_ASTC))
    assert_false(a8f.intersects(
        F.TEXTURE_COMPRESSION_BC | F.TEXTURE_COMPRESSION_BC_SLICED_3D | F.TEXTURE_COMPRESSION_ASTC_HDR | F.TEXTURE_COMPRESSION_ASTC_SLICED_3D
    ))
    assert_true(a8f.contains(BASELINE))

    var a7 = a8
    a7.apple2 = False
    assert_false(metal_features(a7).intersects(ALL_COMPRESSION))


def test_intel_amd_and_legacy_mac_gpus_never_falsely_advertise_unsupported_features() raises:
    comptime F = Features
    var intel = caps(True, True, True, True, True, False, False, False, False, False, True, False,
                     some(True), some(True), some(True), True, False, msl(3, 1))
    var f = metal_features(intel)
    assert_true(f.contains(ALL_THREE | F.INDIRECT_FIRST_INSTANCE))
    assert_false(f.contains(F.PIPELINE_CACHE))
    assert_true(f.contains(F.TEXTURE_COMPRESSION_BC | F.TEXTURE_COMPRESSION_BC_SLICED_3D))
    assert_false(f.intersects(
        F.TEXTURE_COMPRESSION_ETC2 | F.TEXTURE_COMPRESSION_ASTC | F.TEXTURE_COMPRESSION_ASTC_HDR | F.TEXTURE_COMPRESSION_ASTC_SLICED_3D
    ))
    var restricted_caps = intel
    restricted_caps.float32_filtering = some(False)
    restricted_caps.bc_texture_compression = some(False)
    var restricted = metal_features(restricted_caps)
    assert_false(restricted.contains(F.FLOAT32_FILTERABLE))
    assert_false(restricted.intersects(F.TEXTURE_COMPRESSION_BC | F.TEXTURE_COMPRESSION_BC_SLICED_3D))
    assert_true(restricted.contains(F.RG11B10UFLOAT_RENDERABLE | F.SHADER_F16))

    var legacy = MetalCapabilities()
    legacy.msl_version = msl(2, 3)
    var lf = metal_features(legacy)
    assert_false(lf.intersects(ALL_THREE | ALL_COMPRESSION))
    assert_true(lf == BASELINE)


def test_paravirtual_gpu_and_low_msl_version_gating() raises:
    comptime F = Features
    var pv = caps(False, False, False, False, False, True, True, True, False, False, False, False,
                  some(False), some(False), some(False), False, False, msl(3, 1))
    var pvf = metal_features(pv)
    assert_false(pvf.contains(F.PIPELINE_CACHE))
    assert_false(pvf.contains(F.FLOAT32_FILTERABLE))
    assert_false(pvf.contains(F.TEXTURE_COMPRESSION_BC))
    assert_false(pvf.contains(F.TEXTURE_COMPRESSION_ASTC_HDR))
    assert_true(pvf.contains(
        F.RG11B10UFLOAT_RENDERABLE | F.SHADER_F16 | F.TEXTURE_COMPRESSION_ETC2 | F.TEXTURE_COMPRESSION_ASTC | F.TEXTURE_COMPRESSION_ASTC_SLICED_3D
    ))
    var pv2 = pv
    pv2.float32_filtering = some(True)
    pv2.bc_texture_compression = some(True)
    assert_true(metal_features(pv2).contains(ALL_THREE | F.TEXTURE_COMPRESSION_BC))

    var old = MetalCapabilities()
    old.apple1 = True
    old.apple3 = True
    old.mac2 = True
    old.float32_filtering = some(True)
    old.bc_texture_compression = some(True)
    old.msl_version = msl(2, 2)
    assert_false(metal_features(old).contains(F.SHADER_F16))
    assert_true(metal_features(old).contains(F.FLOAT32_FILTERABLE | F.RG11B10UFLOAT_RENDERABLE))


def test_compressed_texture_format_features_are_strictly_sample_filter_copy_only() raises:
    comptime FF = TextureFormatFeatureFlags
    comptime U = TextureUsages
    var forbidden_usages = U.RENDER_ATTACHMENT | U.TRANSIENT_ATTACHMENT | U.STORAGE_BINDING | U.STORAGE_ATOMIC
    var forbidden_flags = (
        FF.BLENDABLE | FF.MULTISAMPLE_RESOLVE | FF.MULTISAMPLE_X2 | FF.MULTISAMPLE_X4 | FF.MULTISAMPLE_X8
        | FF.MULTISAMPLE_X16 | FF.STORAGE_READ_ONLY | FF.STORAGE_WRITE_ONLY | FF.STORAGE_READ_WRITE | FF.STORAGE_ATOMIC
    )
    var all = all_compressed_formats()
    assert_equal(len(all), 66)
    for fmt in all:
        assert_true(fmt.is_compressed())
        var req = fmt.required_features()
        assert_false(req.is_empty())
        var on = texture_format_features(fmt, METAL_FEATURES, all_samples())
        assert_true(on.allowed_usages == COMPRESSED_TEXTURE_USAGES)
        assert_false(on.allowed_usages.intersects(forbidden_usages))
        assert_true(on.flags == FF.FILTERABLE)
        assert_false(on.flags.intersects(forbidden_flags))
        var off = texture_format_features(fmt, METAL_FEATURES - req, all_samples())
        assert_true(off.allowed_usages == U.empty())
        assert_true(off.flags == FF.empty())
    var ldr = TextureFormat.Astc(AstcBlock.B4x4, AstcChannel.UnormSrgb)
    var hdr = TextureFormat.Astc(AstcBlock.B4x4, AstcChannel.Hdr)
    assert_true(texture_format_features(hdr, Features.TEXTURE_COMPRESSION_ASTC, all_samples()).allowed_usages == U.empty())
    assert_true(texture_format_features(ldr, Features.TEXTURE_COMPRESSION_ASTC_HDR, all_samples()).allowed_usages == U.empty())


def test_texture_format_features_gate_float32_filtering_and_rg11b10_renderability() raises:
    comptime F = TextureFormatFeatureFlags
    comptime U = TextureUsages
    var f32s = List[TextureFormat]()
    f32s.append(TextureFormat.R32Float())
    f32s.append(TextureFormat.Rg32Float())
    f32s.append(TextureFormat.Rgba32Float())
    for fmt in f32s:
        var w = texture_format_features(fmt, METAL_FEATURES, all_samples())
        assert_true(w.flags.contains(F.FILTERABLE))
        var wo = texture_format_features(fmt, METAL_FEATURES - Features.FLOAT32_FILTERABLE, all_samples())
        assert_false(wo.flags.contains(F.FILTERABLE))
    var f16 = texture_format_features(TextureFormat.Rgba16Float(), METAL_FEATURES - Features.FLOAT32_FILTERABLE, all_samples())
    assert_true(f16.flags.contains(F.FILTERABLE))
    var on = texture_format_features(TextureFormat.Rg11b10Ufloat(), METAL_FEATURES, all_samples())
    assert_true(on.allowed_usages.contains(U.RENDER_ATTACHMENT | U.STORAGE_BINDING | U.TEXTURE_BINDING))
    assert_true(on.flags.contains(F.FILTERABLE | F.BLENDABLE | F.MULTISAMPLE_RESOLVE | F.MULTISAMPLE_X4))
    var off = texture_format_features(TextureFormat.Rg11b10Ufloat(), METAL_FEATURES - Features.RG11B10UFLOAT_RENDERABLE, all_samples())
    assert_true(off.allowed_usages.contains(U.TEXTURE_BINDING | U.COPY_SRC | U.COPY_DST))
    assert_false(off.allowed_usages.intersects(U.RENDER_ATTACHMENT | U.STORAGE_BINDING))
    assert_true(off.flags.contains(F.FILTERABLE))
    assert_false(off.flags.intersects(F.BLENDABLE | F.MULTISAMPLE_RESOLVE | F.MULTISAMPLE_X2 | F.MULTISAMPLE_X4 | F.MULTISAMPLE_X8))
    var uint = texture_format_features(TextureFormat.Rgba8Uint(), METAL_FEATURES, SampleCounts(False, True, False))
    assert_false(uint.flags.intersects(F.FILTERABLE | F.BLENDABLE | F.MULTISAMPLE_RESOLVE))
    assert_true(uint.flags.contains(F.MULTISAMPLE_X4))
    assert_false(uint.flags.intersects(F.MULTISAMPLE_X2 | F.MULTISAMPLE_X8))


def test_validate_compressed_texture_accepts_valid_and_rejects_invalid_descriptors() raises:
    comptime F = Features
    comptime U = TextureUsages
    comptime Tf = TextureFormat
    var sample_copy = U.TEXTURE_BINDING | U.COPY_DST | U.COPY_SRC

    var valid_bc7 = desc_2d(Tf.Bc7RgbaUnorm(), 12, 12, sample_copy)
    valid_bc7.mip_level_count = 4
    valid_bc7.view_formats.append(Tf.Bc7RgbaUnormSrgb())
    assert_false(Bool(validate_compressed_texture(valid_bc7, F.TEXTURE_COMPRESSION_BC)))

    var astc_5x4 = Tf.Astc(AstcBlock.B5x4, AstcChannel.Unorm)
    assert_false(Bool(validate_compressed_texture(desc_2d(astc_5x4, 10, 8, sample_copy), F.TEXTURE_COMPRESSION_ASTC)))

    assert_true(Bool(validate_compressed_texture(valid_bc7, F.empty())))
    var astc_hdr = Tf.Astc(AstcBlock.B4x4, AstcChannel.Hdr)
    assert_true(Bool(validate_compressed_texture(desc_2d(astc_hdr, 4, 4, sample_copy), F.TEXTURE_COMPRESSION_ASTC)))
    assert_false(Bool(validate_compressed_texture(desc_2d(astc_hdr, 4, 4, sample_copy), F.TEXTURE_COMPRESSION_ASTC_HDR)))

    var bads = List[TextureUsages]()
    bads.append(U.RENDER_ATTACHMENT)
    bads.append(U.STORAGE_BINDING)
    bads.append(U.TRANSIENT_ATTACHMENT)
    bads.append(U.STORAGE_ATOMIC)
    for bad in bads:
        var d = desc_2d(Tf.Bc7RgbaUnormSrgb(), 8, 8, U.TEXTURE_BINDING | bad)
        assert_true(Bool(validate_compressed_texture(d, METAL_FEATURES)))
    assert_true(Bool(validate_compressed_texture(desc_2d(Tf.Bc1RgbaUnorm(), 4, 4, U.empty()), METAL_FEATURES)))

    var msaa = desc_2d(Tf.Bc7RgbaUnorm(), 8, 8, sample_copy)
    msaa.sample_count = 4
    assert_true(Bool(validate_compressed_texture(msaa, METAL_FEATURES)))

    var d1 = desc_2d(Tf.Bc1RgbaUnorm(), 4, 1, sample_copy)
    d1.dimension = TextureDimension.D1
    assert_true(Bool(validate_compressed_texture(d1, METAL_FEATURES)))

    var d3_bc = desc_2d(Tf.Bc7RgbaUnorm(), 8, 8, sample_copy)
    d3_bc.dimension = TextureDimension.D3
    d3_bc.size.depth_or_array_layers = 2
    assert_true(Bool(validate_compressed_texture(d3_bc, F.TEXTURE_COMPRESSION_BC)))
    assert_false(Bool(validate_compressed_texture(d3_bc, F.TEXTURE_COMPRESSION_BC | F.TEXTURE_COMPRESSION_BC_SLICED_3D)))

    var d3_astc = desc_2d(astc_5x4, 10, 8, sample_copy)
    d3_astc.dimension = TextureDimension.D3
    d3_astc.size.depth_or_array_layers = 2
    assert_true(Bool(validate_compressed_texture(d3_astc, F.TEXTURE_COMPRESSION_ASTC)))
    assert_false(Bool(validate_compressed_texture(d3_astc, F.TEXTURE_COMPRESSION_ASTC | F.TEXTURE_COMPRESSION_ASTC_SLICED_3D)))

    var d3_etc = desc_2d(Tf.Etc2Rgb8Unorm(), 8, 8, sample_copy)
    d3_etc.dimension = TextureDimension.D3
    assert_true(Bool(validate_compressed_texture(d3_etc, METAL_FEATURES)))

    assert_true(Bool(validate_compressed_texture(desc_2d(Tf.Bc7RgbaUnorm(), 0, 4, sample_copy), METAL_FEATURES)))
    assert_true(Bool(validate_compressed_texture(desc_2d(Tf.Bc7RgbaUnorm(), 6, 8, sample_copy), METAL_FEATURES)))
    assert_true(Bool(validate_compressed_texture(desc_2d(astc_5x4, 8, 8, sample_copy), METAL_FEATURES)))
    assert_true(Bool(validate_compressed_texture(desc_2d(astc_5x4, 10, 6, sample_copy), METAL_FEATURES)))

    var bad_mips = desc_2d(Tf.Bc7RgbaUnorm(), 8, 8, sample_copy)
    bad_mips.mip_level_count = 0
    assert_true(Bool(validate_compressed_texture(bad_mips, METAL_FEATURES)))
    bad_mips.mip_level_count = 5
    assert_true(Bool(validate_compressed_texture(bad_mips, METAL_FEATURES)))

    var bad_view = desc_2d(Tf.Bc7RgbaUnorm(), 8, 8, sample_copy)
    bad_view.view_formats.append(Tf.Bc1RgbaUnorm())
    assert_true(Bool(validate_compressed_texture(bad_view, METAL_FEATURES)))

    assert_false(Bool(validate_compressed_texture(desc_2d(Tf.Rgba8Unorm(), 5, 3, U.RENDER_ATTACHMENT), F.empty())))


def ext(w: UInt32, h: UInt32) -> Extent3d:
    return Extent3d(w, h, 1)


def at(x: UInt32, y: UInt32) -> Origin3d:
    return Origin3d(x, y, 0)


def pair_eq(p: Tuple[UInt32, UInt32], w: UInt32, h: UInt32) -> Bool:
    return p[0] == w and p[1] == h


def test_clamp_copy_size_to_mip_virtual_handles_small_and_npot_compressed_mips() raises:
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(8, 8), 0, at(0, 0), ext(8, 8)), 8, 8))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(8, 8), 1, at(0, 0), ext(4, 4)), 4, 4))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(8, 8), 2, at(0, 0), ext(4, 4)), 2, 2))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(8, 8), 3, at(0, 0), ext(4, 4)), 1, 1))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(12, 12), 1, at(0, 0), ext(8, 8)), 6, 6))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(12, 12), 1, at(4, 0), ext(4, 4)), 2, 4))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(12, 12), 1, at(4, 4), ext(4, 4)), 2, 2))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(12, 12), 2, at(0, 0), ext(4, 4)), 3, 3))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(10, 8), 1, at(0, 0), ext(5, 4)), 5, 4))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(10, 8), 2, at(0, 0), ext(5, 4)), 2, 2))
    assert_true(pair_eq(clamp_copy_size_to_mip_virtual(ext(10, 8), 3, at(0, 0), ext(5, 4)), 1, 1))


def zeros(n: Int, v: UInt8 = 0) -> List[UInt8]:
    var l = List[UInt8]()
    for _ in range(n):
        l.append(v)
    return l^


def fill(mut buf: List[UInt8], at: Int, tag: Int):
    for i in range(16):
        buf[at + i] = UInt8(tag + i)


def test_pack_block_rows_repacks_only_unaligned_multi_row_or_multi_slice_compressed_writes() raises:
    var bc7 = TextureFormat.Bc7RgbaUnorm()
    var size_2rows = Extent3d(4, 8, 1)
    assert_false(Bool(pack_block_rows(zeros(32), bc7, size_2rows, 16, 32)))
    assert_false(Bool(pack_block_rows(zeros(272), bc7, size_2rows, 256, 512)))
    assert_false(Bool(pack_block_rows(zeros(16), bc7, Extent3d(4, 4, 1), 20, 20)))
    assert_false(Bool(pack_block_rows(zeros(64), TextureFormat.Rgba8Unorm(), size_2rows, 18, 144)))

    var src = zeros(96, 0xAA)
    fill(src, 0, 0x10)
    fill(src, 20, 0x20)
    fill(src, 60, 0x30)
    fill(src, 80, 0x40)
    var r = pack_block_rows(src, bc7, Extent3d(4, 8, 2), 20, 60)
    assert_true(Bool(r))
    var p = r.take()
    assert_equal(p.row_bytes, 16)
    assert_equal(p.image_bytes, 32)
    assert_equal(len(p.packed), 64)
    for i in range(16):
        assert_equal(p.packed[i], src[i])
        assert_equal(p.packed[16 + i], src[20 + i])
        assert_equal(p.packed[32 + i], src[60 + i])
        assert_equal(p.packed[48 + i], src[80 + i])


def core_formats() -> List[TextureFormat]:
    var l = List[TextureFormat]()
    l.append(TextureFormat.R8Unorm())
    l.append(TextureFormat.R8Snorm())
    l.append(TextureFormat.R8Uint())
    l.append(TextureFormat.R8Sint())
    l.append(TextureFormat.R16Uint())
    l.append(TextureFormat.R16Sint())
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
    l.append(TextureFormat.Rg32Uint())
    l.append(TextureFormat.Rg32Sint())
    l.append(TextureFormat.Rg32Float())
    l.append(TextureFormat.Rgba16Uint())
    l.append(TextureFormat.Rgba16Sint())
    l.append(TextureFormat.Rgba16Float())
    l.append(TextureFormat.Rgba32Uint())
    l.append(TextureFormat.Rgba32Sint())
    l.append(TextureFormat.Rgba32Float())
    l.append(TextureFormat.Stencil8())
    l.append(TextureFormat.Depth16Unorm())
    l.append(TextureFormat.Depth24Plus())
    l.append(TextureFormat.Depth24PlusStencil8())
    l.append(TextureFormat.Depth32Float())
    return l^


def test_all_42_core_texture_formats_are_mapped_and_expose_accurate_features() raises:
    comptime F = Features
    comptime FF = TextureFormatFeatureFlags
    comptime U = TextureUsages
    var msaa4 = SampleCounts(True, True, False)
    var core = core_formats()
    assert_equal(len(core), 42)
    for fmt in core:
        assert_true(fmt.required_features().is_empty())
        assert_true(is_mapped_texture_format(fmt))
        assert_true(is_supported_texture_format(fmt, F.empty()))
        var ff = texture_format_features(fmt, F.empty(), msaa4)
        assert_true(ff.allowed_usages.contains(SAMPLE_AND_COPY_USAGES))
        assert_false(ff.allowed_usages.contains(U.STORAGE_ATOMIC))
        assert_false(ff.flags.contains(FF.STORAGE_ATOMIC))
        var guaranteed = fmt.guaranteed_format_features(F.empty())
        assert_true(ff.allowed_usages.contains(guaranteed.allowed_usages))
        var expected_flags = guaranteed.flags
        if fmt == TextureFormat.Rgb9e5Ufloat() or fmt == TextureFormat.Rg11b10Ufloat():
            expected_flags.remove(FF.BLENDABLE | FF.MULTISAMPLE_X4)
        assert_true(ff.flags.contains(expected_flags))

    var rgb9e5 = texture_format_features(TextureFormat.Rgb9e5Ufloat(), METAL_FEATURES, all_samples())
    assert_true(rgb9e5.allowed_usages == SAMPLE_AND_COPY_USAGES)
    assert_true(rgb9e5.flags == FF.FILTERABLE)

    var ds = List[TextureFormat]()
    ds.append(TextureFormat.Stencil8())
    ds.append(TextureFormat.Depth16Unorm())
    ds.append(TextureFormat.Depth24Plus())
    ds.append(TextureFormat.Depth24PlusStencil8())
    ds.append(TextureFormat.Depth32Float())
    ds.append(TextureFormat.Depth32FloatStencil8())
    for fmt in ds:
        var ff = texture_format_features(fmt, METAL_FEATURES, msaa4)
        assert_true(ff.allowed_usages.contains(U.RENDER_ATTACHMENT | U.TRANSIENT_ATTACHMENT))
        assert_false(ff.allowed_usages.contains(U.STORAGE_BINDING))
        assert_true(ff.flags == (FF.MULTISAMPLE_X2 | FF.MULTISAMPLE_X4))

    var nostore = List[TextureFormat]()
    nostore.append(TextureFormat.Rgba8UnormSrgb())
    nostore.append(TextureFormat.Bgra8UnormSrgb())
    nostore.append(TextureFormat.Rgb10a2Unorm())
    nostore.append(TextureFormat.Rgb10a2Uint())
    for fmt in nostore:
        var ff = texture_format_features(fmt, METAL_FEATURES, all_samples())
        assert_false(ff.allowed_usages.contains(U.STORAGE_BINDING))

    var ints = List[TextureFormat]()
    ints.append(TextureFormat.Rg8Sint())
    ints.append(TextureFormat.Rg16Sint())
    ints.append(TextureFormat.Rgba8Sint())
    ints.append(TextureFormat.Rgb10a2Uint())
    ints.append(TextureFormat.Rg32Sint())
    ints.append(TextureFormat.Rgba16Sint())
    ints.append(TextureFormat.Rgba32Sint())
    for fmt in ints:
        var ff = texture_format_features(fmt, METAL_FEATURES, msaa4)
        assert_false(ff.flags.intersects(FF.FILTERABLE | FF.BLENDABLE | FF.MULTISAMPLE_RESOLVE))
        assert_true(ff.flags.contains(FF.MULTISAMPLE_X4))


def test_unmapped_and_missing_feature_texture_formats_report_empty_features() raises:
    comptime F = Features
    comptime FF = TextureFormatFeatureFlags
    comptime U = TextureUsages
    var l = List[TextureFormat]()
    l.append(TextureFormat.NV12())
    l.append(TextureFormat.P010())
    l.append(TextureFormat.R64Uint())
    l.append(TextureFormat.R16Snorm())
    l.append(TextureFormat.Rg16Snorm())
    l.append(TextureFormat.Rgba16Snorm())
    l.append(TextureFormat.R16Unorm())
    l.append(TextureFormat.Rg16Unorm())
    l.append(TextureFormat.Rgba16Unorm())
    for fmt in l:
        assert_false(is_supported_texture_format(fmt, F.all()))
        var ff = texture_format_features(fmt, F.all(), all_samples())
        assert_true(ff.allowed_usages == U.empty())
        assert_true(ff.flags == FF.empty())
    var no_ds = texture_format_features(TextureFormat.Depth32FloatStencil8(), F.empty(), all_samples())
    assert_true(no_ds.allowed_usages == U.empty())
    assert_true(no_ds.flags == FF.empty())
    var with_ds = texture_format_features(TextureFormat.Depth32FloatStencil8(), F.DEPTH32FLOAT_STENCIL8, all_samples())
    assert_true(with_ds.allowed_usages.contains(U.RENDER_ATTACHMENT))


def test_all_45_vertex_formats_classified_with_only_float64_unsupported() raises:
    var supported = 0
    var unsupported = 0
    var all = VertexFormat.all_formats()
    assert_equal(len(all), 45)
    for f in all:
        if is_supported_vertex_format(f):
            supported += 1
        else:
            unsupported += 1
    assert_equal(supported, 41)
    assert_equal(unsupported, 4)
    assert_false(is_supported_vertex_format(VertexFormat.Float64))
    assert_false(is_supported_vertex_format(VertexFormat.Float64x4))
    assert_true(is_supported_vertex_format(VertexFormat.Unorm8x4Bgra))


def test_max_color_attachments_and_bytes_per_sample_match_metal_gpu_families() raises:
    var empty = MetalCapabilities()
    assert_equal(max_color_attachments(empty), 4)
    assert_equal(max_color_attachment_bytes_per_sample(False, empty), 16)
    var apple1 = empty
    apple1.apple1 = True
    assert_equal(max_color_attachments(apple1), 4)
    assert_equal(max_color_attachment_bytes_per_sample(False, apple1), 16)
    var apple2 = apple1
    apple2.apple2 = True
    assert_equal(max_color_attachments(apple2), 8)
    assert_equal(max_color_attachment_bytes_per_sample(False, apple2), 32)
    var silicon = apple2
    silicon.apple3 = True
    silicon.apple6 = True
    silicon.mac2 = True
    silicon.metal3 = True
    assert_equal(max_color_attachments(silicon), 8)
    assert_equal(max_color_attachment_bytes_per_sample(True, silicon), 64)
    var intel = empty
    intel.mac2 = True
    assert_equal(max_color_attachments(intel), 8)
    assert_equal(max_color_attachment_bytes_per_sample(False, intel), 128)
    var m3only = empty
    m3only.metal3 = True
    assert_equal(max_color_attachments(m3only), 8)


def test_timestamp_and_pipeline_statistics_features_gate_by_counter_sampling_caps() raises:
    comptime F = Features
    var ts_all = F.TIMESTAMP_QUERY | F.TIMESTAMP_QUERY_INSIDE_ENCODERS | F.TIMESTAMP_QUERY_INSIDE_PASSES
    var no_stage = MetalCapabilities()
    no_stage.timestamp_at_blit_boundary = True
    no_stage.timestamp_at_draw_boundary = True
    no_stage.timestamp_at_dispatch_boundary = True
    no_stage.statistic_counter_set = True
    assert_false(metal_features(no_stage).intersects(ts_all))
    var stage_only = MetalCapabilities()
    stage_only.timestamp_query = True
    var sf = metal_features(stage_only)
    assert_true(sf.contains(F.TIMESTAMP_QUERY | F.TIMESTAMP_QUERY_INSIDE_ENCODERS))
    assert_false(sf.intersects(F.TIMESTAMP_QUERY_INSIDE_PASSES))
    var draw_only = stage_only
    draw_only.timestamp_at_draw_boundary = True
    var dispatch_only = stage_only
    dispatch_only.timestamp_at_dispatch_boundary = True
    assert_false(metal_features(draw_only).contains(F.TIMESTAMP_QUERY_INSIDE_PASSES))
    assert_false(metal_features(dispatch_only).contains(F.TIMESTAMP_QUERY_INSIDE_PASSES))
    var full = stage_only
    full.timestamp_at_blit_boundary = True
    full.timestamp_at_draw_boundary = True
    full.timestamp_at_dispatch_boundary = True
    full.statistic_counter_set = True
    assert_true(metal_features(full).contains(ts_all))


def test_pipeline_cache_requires_apple1_and_explicit_binary_archive_probe() raises:
    comptime F = Features
    var apple = MetalCapabilities()
    apple.apple1 = True
    apple.mac2 = True
    apple.metal3 = True
    apple.binary_archive = some(True)
    assert_true(supports_pipeline_cache(apple))
    assert_true(metal_features(apple).contains(F.PIPELINE_CACHE))

    var intel = MetalCapabilities()
    intel.mac2 = True
    intel.binary_archive = some(True)
    assert_false(supports_pipeline_cache(intel))
    assert_false(metal_features(intel).contains(F.PIPELINE_CACHE))
    assert_true(metal_features(intel).contains(NON_CACHE_BASELINE))

    var pv = apple
    pv.binary_archive = some(False)
    assert_false(supports_pipeline_cache(pv))
    assert_false(metal_features(pv).contains(F.PIPELINE_CACHE))
    assert_true(metal_features(pv).contains(NON_CACHE_BASELINE))

    var unprobed = apple
    unprobed.binary_archive = none_b()
    assert_false(supports_pipeline_cache(unprobed))
    assert_false(metal_features(unprobed).contains(F.PIPELINE_CACHE))

    var d = MetalCapabilities()
    assert_false(Bool(d.binary_archive))
    assert_false(supports_pipeline_cache(d))
    assert_false(metal_features(d).contains(F.PIPELINE_CACHE))


def test_paravirtual_metal_device_name_detection() raises:
    assert_true(is_paravirtual_metal_device_name("Apple Paravirtual device"))
    assert_true(is_paravirtual_metal_device_name("Apple Paravirtual device GPU"))
    assert_true(is_paravirtual_metal_device_name("APPLE PARAVIRTUAL DEVICE"))
    assert_true(is_paravirtual_metal_device_name("paravirtual"))
    assert_false(is_paravirtual_metal_device_name("Apple M4 Pro"))
    assert_false(is_paravirtual_metal_device_name("Apple M1"))
    assert_false(is_paravirtual_metal_device_name("Intel(R) Iris(TM) Plus Graphics"))
    assert_false(is_paravirtual_metal_device_name(""))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
