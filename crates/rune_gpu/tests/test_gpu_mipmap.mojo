# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/mipmap_tests.rs
# (also mipmap/cache_tests.rs and the chain_tests module of mipmap.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: `mipmap_generator_and_device_cache_are_send_and_sync` (no threads) and
# `native_null_raw_pipeline_is_not_cached_and_recovers` (native backends only).
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_gpu.gpu_flags import Backends, Features, TextureUsages
from rune_gpu.gpu_format import AstcBlock, AstcChannel, Extent3d, TextureDimension, TextureFormat
from rune_gpu.gpu_mipmap import *
from rune_gpu.gpu_noop import NoopCommandEncoder, NoopDevice, NoopInstance
from rune_gpu.gpu_texture import TextureDescriptor
from rune_gpu.gpu_types import DeviceDescriptor, DeviceKeySource, InstanceDescriptor, PollType, RequestAdapterOptions


def fmts(*f: TextureFormat) -> List[TextureFormat]:
    var l = List[TextureFormat]()
    for x in f:
        l.append(x.copy())
    return l^


def core_linear() -> List[TextureFormat]:
    return fmts(
        TextureFormat.R8Unorm(), TextureFormat.R8Snorm(), TextureFormat.Rg8Unorm(), TextureFormat.Rg8Snorm(),
        TextureFormat.Rgba8Unorm(), TextureFormat.Rgba8Snorm(), TextureFormat.Bgra8Unorm(),
        TextureFormat.Rgb10a2Unorm(), TextureFormat.R16Float(), TextureFormat.Rg16Float(), TextureFormat.Rgba16Float(),
    )


def unsupported_both() -> List[TextureFormat]:
    return fmts(
        TextureFormat.Rgb9e5Ufloat(), TextureFormat.R8Uint(), TextureFormat.R8Sint(), TextureFormat.Rgba8Uint(),
        TextureFormat.Rgba8Sint(), TextureFormat.Rgba16Uint(), TextureFormat.Rgba32Uint(), TextureFormat.Rgb10a2Uint(),
        TextureFormat.Stencil8(), TextureFormat.Depth16Unorm(), TextureFormat.Depth24Plus(),
        TextureFormat.Depth24PlusStencil8(), TextureFormat.Depth32Float(), TextureFormat.Depth32FloatStencil8(),
        TextureFormat.Bc7RgbaUnorm(),
    )


def is_strategy(r: StrategyResult, s: Strategy) -> Bool:
    return r.ok and Bool(r.strategy) and r.strategy.value() == s


def is_none_ok(r: StrategyResult) -> Bool:
    return r.ok and not r.strategy


def is_err(r: StrategyResult, e: MipmapError) -> Bool:
    return (not r.ok) and r.err == e


comptime NONE = Features.empty()
comptime D2 = TextureDimension.D2
comptime RU = RENDER_DOWNSAMPLE_USAGES
comptime COPY_BOTH = TextureUsages.COPY_DST | TextureUsages.COPY_SRC


def test_linear_filterable_color_formats_use_metal_blit_without_extra_features() raises:
    for fmt in core_linear():
        assert_true(supports_metal_blit_format(fmt, NONE))
        assert_true(supports_render_downsample_format(fmt, NONE))


def test_srgb_formats_are_excluded_from_metal_blit_and_routed_to_render_pass() raises:
    for fmt in fmts(TextureFormat.Rgba8UnormSrgb(), TextureFormat.Bgra8UnormSrgb()):
        assert_false(supports_metal_blit_format(fmt, Features.all()))
        assert_true(supports_render_downsample_format(fmt, NONE))
        var v = validate_metal_blit(fmt, D2, 1, Features.all())
        assert_true(Bool(v) and v.value() == MipmapError.UnsupportedFormat(fmt.copy()))
        assert_true(is_strategy(select_strategy(True, fmt, D2, 1, 4, RU, NONE), Strategy.RenderPass))
        assert_true(is_err(
            select_strategy(True, fmt, D2, 1, 4, COPY_BOTH, NONE), MipmapError.MissingUsage(RU, COPY_BOTH)
        ))
        assert_true(is_err(
            select_strategy(True, fmt, TextureDimension.D3, 1, 4, RU, NONE),
            MipmapError.UnsupportedDimension(TextureDimension.D3),
        ))


def test_float32_and_rg11b10_respect_device_feature_gates() raises:
    for fmt in fmts(TextureFormat.R32Float(), TextureFormat.Rg32Float(), TextureFormat.Rgba32Float()):
        assert_false(supports_metal_blit_format(fmt, NONE))
        assert_false(supports_render_downsample_format(fmt, NONE))
        assert_true(supports_metal_blit_format(fmt, Features.FLOAT32_FILTERABLE))
        assert_true(supports_render_downsample_format(fmt, Features.FLOAT32_FILTERABLE))
    var rg = TextureFormat.Rg11b10Ufloat()
    assert_false(supports_metal_blit_format(rg, NONE))
    assert_false(supports_render_downsample_format(rg, NONE))
    assert_true(supports_metal_blit_format(rg, Features.RG11B10UFLOAT_RENDERABLE))
    assert_true(supports_render_downsample_format(rg, Features.RG11B10UFLOAT_RENDERABLE))
    var n16 = TextureFormat.Rgba16Unorm()
    assert_false(supports_metal_blit_format(n16, Features.all()))
    assert_false(supports_render_downsample_format(n16, NONE))
    assert_true(supports_render_downsample_format(n16, Features.TEXTURE_FORMAT_16BIT_NORM))


def test_unsupported_formats_and_dimensions_and_msaa_fail_cleanly() raises:
    for fmt in unsupported_both():
        assert_false(supports_metal_blit_format(fmt, Features.all()))
        assert_false(supports_render_downsample_format(fmt, Features.all()))
        assert_true(is_err(
            select_strategy(True, fmt, D2, 1, 4, RU, Features.all()), MipmapError.UnsupportedFormat(fmt.copy())
        ))
    assert_true(is_err(
        select_strategy(True, TextureFormat.Rgba8Unorm(), TextureDimension.D1, 1, 1, RU, NONE),
        MipmapError.UnsupportedDimension(TextureDimension.D1),
    ))
    assert_true(is_strategy(
        select_strategy(True, TextureFormat.Rgba16Float(), TextureDimension.D3, 1, 4, COPY_BOTH, NONE),
        Strategy.MetalBlit,
    ))
    assert_true(is_err(
        select_strategy(False, TextureFormat.Rgba16Float(), TextureDimension.D3, 1, 4, RU, NONE),
        MipmapError.UnsupportedDimension(TextureDimension.D3),
    ))
    assert_true(is_err(
        select_strategy(True, TextureFormat.Rgba8Unorm(), D2, 4, 1, RU, NONE), MipmapError.Multisampled(4)
    ))


def test_single_mip_valid_textures_are_noops_and_metal_blit_skips_usage_requirement() raises:
    var f = TextureFormat.Rgba16Float()
    assert_true(is_none_ok(select_strategy(True, f, D2, 1, 1, TextureUsages.TEXTURE_BINDING, NONE)))
    assert_true(is_none_ok(select_strategy(False, f, D2, 1, 1, TextureUsages.TEXTURE_BINDING, NONE)))
    assert_true(is_strategy(select_strategy(True, f, D2, 1, 5, COPY_BOTH, NONE), Strategy.MetalBlit))
    assert_true(is_err(select_strategy(False, f, D2, 1, 5, COPY_BOTH, NONE), MipmapError.MissingUsage(RU, COPY_BOTH)))


def test_compressed_astc_and_etc2_and_planar_formats_are_rejected() raises:
    var extra = fmts(
        TextureFormat.Etc2Rgb8Unorm(), TextureFormat.EacRg11Snorm(),
        TextureFormat.Astc(AstcBlock.B4x4, AstcChannel.Hdr), TextureFormat.NV12(), TextureFormat.P010(),
        TextureFormat.R64Uint(),
    )
    for fmt in extra:
        assert_false(supports_metal_blit_format(fmt, Features.all()))
        assert_false(supports_render_downsample_format(fmt, Features.all()))


# -- cache tests ------------------------------------------------------------------------------
def open_test_device(mut keys: DeviceKeySource) raises -> NoopDevice:
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.NOOP
    desc.backend_options.noop.enable = True
    var instance = NoopInstance(keys, desc)
    var r = instance.request_adapter(RequestAdapterOptions())
    assert_true(r.ok)
    return r.adapter.request_device(keys, DeviceDescriptor())


def make_tex(
    mut dev: NoopDevice, w: UInt32, h: UInt32, layers: UInt32, mips: UInt32, format: TextureFormat, usage: TextureUsages
) -> Int:
    return dev.create_texture(
        TextureDescriptor("mipmap test", Extent3d(w, h, layers), mips, 1, TextureDimension.D2, format, usage)
    )


def make_srgb_tex(mut dev: NoopDevice, format: TextureFormat) -> Int:
    return make_tex(dev, 4, 4, 1, 2, format, RU)


def enc_for(mut dev: NoopDevice) -> NoopCommandEncoder:
    return dev.create_command_encoder()


def gen_ok(mut g: MipmapGenerator, mut dev: NoopDevice, tex: Int) -> Bool:
    var enc = enc_for(dev)
    return g.generate(dev, enc, tex).ok


def gm_ok(mut dev: NoopDevice, tex: Int) -> Bool:
    var enc = enc_for(dev)
    return generate_mipmaps(dev, enc, tex).ok


def test_device_cache_shares_pipelines_across_generators_and_clears_on_destroy() raises:
    var keys = DeviceKeySource()
    var d1 = open_test_device(keys)
    var tex_rgba = make_srgb_tex(d1, TextureFormat.Rgba8UnormSrgb())
    var tex_bgra = make_srgb_tex(d1, TextureFormat.Bgra8UnormSrgb())
    var gen_a = MipmapGenerator()
    assert_false(Bool(cache_id(d1)))
    assert_equal(gen_a.cached_pipeline_count(d1), 0)
    assert_true(gen_ok(gen_a, d1, tex_rgba))
    var id_a = cache_id(d1).value()
    var shader_a = d1.mipmap_cache.entry.value().core.shader
    var pipe_rgba_a = find_pipeline(d1, TextureFormat.Rgba8UnormSrgb()).value()
    assert_equal(gen_a.cached_pipeline_count(d1), 1)

    var gen_b = MipmapGenerator()
    assert_equal(gen_b.cached_pipeline_count(d1), 1)
    assert_true(gen_ok(gen_b, d1, tex_rgba))
    assert_equal(cache_id(d1).value(), id_a)
    assert_equal(d1.mipmap_cache.entry.value().core.shader, shader_a)
    assert_equal(find_pipeline(d1, TextureFormat.Rgba8UnormSrgb()).value(), pipe_rgba_a)
    assert_equal(gen_b.cached_pipeline_count(d1), 1)

    assert_true(gm_ok(d1, tex_rgba))
    assert_true(gm_ok(d1, tex_bgra))
    assert_equal(cache_id(d1).value(), id_a)
    assert_equal(d1.mipmap_cache.entry.value().core.shader, shader_a)
    assert_equal(pipeline_count(d1), 2)
    var pipe_bgra = find_pipeline(d1, TextureFormat.Bgra8UnormSrgb()).value()
    assert_equal(find_pipeline(d1, TextureFormat.Rgba8UnormSrgb()).value(), pipe_rgba_a)
    assert_true(pipe_bgra != pipe_rgba_a)

    clear_if_id(d1, id_a + 1)
    assert_equal(cache_id(d1).value(), id_a)
    assert_equal(pipeline_count(d1), 2)

    var d2 = open_test_device(keys)
    var tex_d2 = make_srgb_tex(d2, TextureFormat.Rgba8UnormSrgb())
    assert_true(gm_ok(d2, tex_d2))
    var id_2 = cache_id(d2).value()
    var pipe_2 = find_pipeline(d2, TextureFormat.Rgba8UnormSrgb()).value()
    assert_true(id_2 != id_a or d2.key != d1.key)  # ids are per-device counters in this port
    assert_true(d2.key != d1.key)

    d1.destroy()
    assert_false(Bool(cache_id(d1)))
    assert_equal(pipeline_count(d1), 0)
    _ = gm_ok(d1, tex_rgba)
    assert_false(Bool(cache_id(d1)))
    assert_equal(pipeline_count(d1), 0)
    assert_equal(cache_id(d2).value(), id_2)
    assert_equal(pipeline_count(d2), 1)

    clear_if_id(d2, id_2)
    assert_false(Bool(cache_id(d2)))
    assert_true(gm_ok(d2, tex_d2))
    var id_2_new = cache_id(d2).value()
    var pipe_2_new = find_pipeline(d2, TextureFormat.Rgba8UnormSrgb()).value()
    assert_true(id_2_new != id_2)
    assert_true(pipe_2_new != pipe_2)

    cache_clear(d2)
    assert_false(Bool(cache_id(d2)))
    assert_true(gm_ok(d2, tex_d2))
    assert_true(cache_id(d2).value() != id_2_new)


def test_invalid_core_and_pipeline_are_not_cached_and_recover() raises:
    var keys = DeviceKeySource()
    var d1 = open_test_device(keys)
    var tex_rgba = make_srgb_tex(d1, TextureFormat.Rgba8UnormSrgb())
    var tex_bgra = make_srgb_tex(d1, TextureFormat.Bgra8UnormSrgb())
    var g = MipmapGenerator()

    var bad_core = acquire_with(d1, TextureFormat.Rgba8UnormSrgb(), False, True)
    release_acquired(d1, bad_core)
    assert_false(Bool(cache_id(d1)))
    assert_equal(pipeline_count(d1), 0)

    var bad_pipe = acquire_with(d1, TextureFormat.Rgba8UnormSrgb(), True, False)
    release_acquired(d1, bad_pipe)
    assert_false(Bool(cache_id(d1)))
    assert_equal(pipeline_count(d1), 0)

    assert_true(gen_ok(g, d1, tex_rgba))
    var id_a = cache_id(d1).value()
    var pipe_rgba = find_pipeline(d1, TextureFormat.Rgba8UnormSrgb()).value()
    assert_equal(pipeline_count(d1), 1)

    var bad_bgra = acquire_with(d1, TextureFormat.Bgra8UnormSrgb(), True, False)
    release_acquired(d1, bad_bgra)
    assert_equal(cache_id(d1).value(), id_a)
    assert_equal(pipeline_count(d1), 1)
    assert_false(Bool(find_pipeline(d1, TextureFormat.Bgra8UnormSrgb())))
    assert_equal(find_pipeline(d1, TextureFormat.Rgba8UnormSrgb()).value(), pipe_rgba)

    assert_true(gen_ok(g, d1, tex_bgra))
    assert_equal(cache_id(d1).value(), id_a)
    assert_equal(pipeline_count(d1), 2)
    assert_true(Bool(find_pipeline(d1, TextureFormat.Bgra8UnormSrgb())))


def live(d: NoopDevice) -> Tuple[Int, Int, Int, Int, Int]:
    return (d.n_shader_modules, d.n_samplers, d.n_bind_group_layouts, d.n_pipeline_layouts, d.n_render_pipelines)


def assert_live(d: NoopDevice, a: Int, b: Int, c: Int, e: Int, f: Int) raises:
    var l = live(d)
    assert_equal(l[0], a)
    assert_equal(l[1], b)
    assert_equal(l[2], c)
    assert_equal(l[3], e)
    assert_equal(l[4], f)


def test_noop_device_cache_counts_stay_bounded_and_drop_without_cycle() raises:
    var keys = DeviceKeySource()
    var d1 = open_test_device(keys)
    assert_live(d1, 0, 0, 0, 0, 0)
    var gen_a = MipmapGenerator()
    var gen_b = MipmapGenerator()
    assert_live(d1, 0, 0, 0, 0, 0)
    var tex_rgba = make_srgb_tex(d1, TextureFormat.Rgba8UnormSrgb())
    var tex_bgra = make_srgb_tex(d1, TextureFormat.Bgra8UnormSrgb())
    var enc = enc_for(d1)
    assert_true(gen_a.generate(d1, enc, tex_rgba).ok)
    assert_live(d1, 1, 1, 1, 1, 1)
    assert_true(gen_b.generate(d1, enc, tex_rgba).ok)
    assert_live(d1, 1, 1, 1, 1, 1)
    assert_true(generate_mipmaps(d1, enc, tex_rgba).ok)
    assert_live(d1, 1, 1, 1, 1, 1)
    var enc2 = enc_for(d1)
    assert_true(generate_mipmaps(d1, enc2, tex_bgra).ok)
    assert_live(d1, 1, 1, 1, 1, 2)
    drop_device(d1)
    assert_live(d1, 0, 0, 0, 0, 0)


def test_noop_destroyed_device_does_not_repopulate_before_or_after_poll() raises:
    var keys = DeviceKeySource()
    var d1 = open_test_device(keys)
    var tex = make_srgb_tex(d1, TextureFormat.Rgba8UnormSrgb())
    assert_true(gm_ok(d1, tex))
    assert_equal(d1.n_shader_modules, 1)
    assert_equal(d1.n_render_pipelines, 1)
    d1.destroy()
    assert_false(d1.is_lost())
    assert_false(Bool(cache_id(d1)))
    assert_equal(d1.n_shader_modules, 0)
    assert_equal(d1.n_render_pipelines, 0)
    assert_true(gm_ok(d1, tex))
    assert_true(gm_ok(d1, tex))
    assert_false(Bool(cache_id(d1)))
    assert_equal(pipeline_count(d1), 0)
    assert_equal(d1.n_shader_modules, 0)
    assert_equal(d1.n_render_pipelines, 0)
    _ = d1.poll(PollType.poll())
    assert_true(d1.is_lost())
    assert_true(gm_ok(d1, tex))
    assert_false(Bool(cache_id(d1)))
    assert_equal(pipeline_count(d1), 0)
    assert_equal(d1.n_shader_modules, 0)
    assert_equal(d1.n_render_pipelines, 0)


# -- chain tests ------------------------------------------------------------------------------
def test_mipmap_chain_key_invalidates_on_any_field_mismatch() raises:
    var keys = DeviceKeySource()
    var dev_a = keys.next()
    var dev_b = keys.next()
    var base = MipmapChainKey(dev_a, 1, TextureFormat.Rgba8Unorm(), 4, 2)
    var same = base.copy()
    assert_true(base == same)
    assert_true(base != MipmapChainKey(dev_b, 1, TextureFormat.Rgba8Unorm(), 4, 2))
    assert_true(base != MipmapChainKey(dev_a, 2, TextureFormat.Rgba8Unorm(), 4, 2))
    assert_true(base != MipmapChainKey(dev_a, 1, TextureFormat.Bgra8Unorm(), 4, 2))
    assert_true(base != MipmapChainKey(dev_a, 1, TextureFormat.Rgba8Unorm(), 5, 2))
    assert_true(base != MipmapChainKey(dev_a, 1, TextureFormat.Rgba8Unorm(), 4, 1))


def test_mipmap_chain_default_is_empty_and_noop_or_metal_blit_skip_render_pass() raises:
    var keys = DeviceKeySource()
    var dev = open_test_device(keys)
    var chain = MipmapChain()
    assert_true(chain.is_empty())
    chain.clear(dev)
    assert_true(chain.is_empty())
    assert_true(is_none_ok(select_strategy(
        False, TextureFormat.Rgba8Unorm(), D2, 1, 1, TextureUsages.TEXTURE_BINDING, NONE
    )))
    assert_true(is_none_ok(select_strategy(
        True, TextureFormat.Rgba8Unorm(), D2, 1, 0, TextureUsages.TEXTURE_BINDING, NONE
    )))
    assert_true(is_strategy(
        select_strategy(True, TextureFormat.Bgra8Unorm(), D2, 1, 8, TextureUsages.COPY_DST, NONE),
        Strategy.MetalBlit,
    ))


def test_reserve_chain_storage_rejects_excessive_counts() raises:
    var small = reserve_chain_storage(2, 4)
    assert_true(Bool(small))
    assert_equal(small.value()[0], 8)
    assert_equal(small.value()[1], 6)
    assert_false(Bool(reserve_chain_storage(UInt32.max, UInt32.max)))
    assert_false(Bool(reserve_chain_storage(1, 0)))


def test_generate_cached_reuses_and_invalidates_chain() raises:
    var keys = DeviceKeySource()
    var d1 = open_test_device(keys)
    var rgba = TextureFormat.Rgba8Unorm()
    var tex_a = make_tex(d1, 16, 16, 2, 4, rgba, RU)
    var tex_b = make_tex(d1, 16, 16, 2, 4, rgba, RU)
    var single = make_tex(d1, 16, 16, 1, 1, rgba, TextureUsages.TEXTURE_BINDING)
    var bad = make_tex(d1, 16, 16, 1, 4, TextureFormat.Rgba8Uint(), RU)

    var gen_a = MipmapGenerator()
    var chain = MipmapChain()
    var enc = enc_for(d1)
    assert_true(gen_a.generate_cached(d1, enc, tex_a, chain).ok)
    var first_view = chain.entry.value().views[0]
    var cache_id_a = chain.entry.value().key.cache_id
    assert_equal(len(chain.entry.value().views), 8)
    assert_equal(len(chain.entry.value().bind_groups), 6)
    assert_equal(d1.n_texture_views, 8)
    assert_equal(d1.n_bind_groups, 6)

    assert_true(gen_a.generate_cached(d1, enc, tex_a, chain).ok)
    assert_equal(chain.entry.value().views[0], first_view)

    assert_true(gen_a.generate_cached(d1, enc, tex_b, chain).ok)
    var second_view = chain.entry.value().views[0]
    assert_true(second_view != first_view)
    assert_equal(d1.views[second_view].texture, tex_b)

    var gen_b = MipmapGenerator()
    assert_true(gen_b.generate_cached(d1, enc, tex_b, chain).ok)
    assert_equal(chain.entry.value().key.cache_id, cache_id_a)
    assert_equal(chain.entry.value().views[0], second_view)

    cache_clear(d1)
    assert_true(gen_b.generate_cached(d1, enc, tex_b, chain).ok)
    assert_true(chain.entry.value().key.cache_id != cache_id_a)
    assert_true(chain.entry.value().views[0] != second_view)

    var d2 = open_test_device(keys)
    var tex_d2 = make_tex(d2, 16, 16, 1, 2, rgba, RU)
    var gen_d2 = MipmapGenerator()
    var enc2 = enc_for(d2)
    assert_true(gen_d2.generate_cached(d2, enc2, tex_d2, chain).ok)
    assert_true(chain.entry.value().key.device == d2.key)
    assert_true(chain.entry.value().key.device != d1.key)
    assert_equal(len(chain.entry.value().views), 2)
    assert_equal(len(chain.entry.value().bind_groups), 1)

    assert_true(gen_a.generate_cached(d1, enc, single, chain).ok)
    assert_true(chain.is_empty())
    assert_true(gen_a.generate_cached(d1, enc, tex_a, chain).ok)
    assert_false(chain.is_empty())
    var r = gen_a.generate_cached(d1, enc, bad, chain)
    assert_false(r.ok)
    assert_true(r.err == MipmapError.UnsupportedFormat(TextureFormat.Rgba8Uint()))
    assert_true(gen_a.generate(d1, enc, tex_a).ok)
    assert_true(chain.is_empty())

    var d3 = open_test_device(keys)
    var huge_d3 = make_tex(d3, 16, 16, UInt32.max, UInt32.max, rgba, RU)
    var fresh = MipmapGenerator()
    var enc3 = enc_for(d3)
    var r3 = fresh.generate_cached(d3, enc3, huge_d3, chain)
    assert_false(r3.ok)
    assert_true(r3.err == MipmapError.InvalidTexture())
    assert_true(not Bool(cache_id(d3)) and fresh.cached_pipeline_count(d3) == 0 and chain.is_empty())
    var huge_d1 = make_tex(d1, 16, 16, UInt32.max, UInt32.max, rgba, RU)
    var on_warm = MipmapGenerator()
    var r4 = on_warm.generate_cached(d1, enc, huge_d1, chain)
    assert_false(r4.ok)
    assert_true(r4.err == MipmapError.InvalidTexture())
    assert_equal(on_warm.cached_pipeline_count(d1), 1)
    assert_true(chain.is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
