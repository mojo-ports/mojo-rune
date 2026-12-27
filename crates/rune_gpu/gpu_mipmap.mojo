# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/mipmap.rs
# (also mipmap/cache.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-backend mip-chain generator for compositor textures (render-pass path) plus the
per-device downsample cache.

Native Metal's `generateMipmapsForTexture:` blit is out of scope (the metal backend is not ported),
so `is_native_metal_device` is always false and a `Strategy.MetalBlit` selection reports
`UnsupportedFormat`, exactly like the Rust non-Metal build. Upstream has no CPU downsample: the
filtering runs in the `DOWNSAMPLE_WGSL` fragment shader on the GPU, so this port (like the Rust
noop backend) records the passes, views and bind groups and never produces filtered texels.

Deviations: operates on the concrete `NoopDevice` (the only in-scope backend, so no generic trait);
the cache logic is free functions over `NoopDevice` (`gpu_noop.DeviceMipmapCache` holds the data);
`Shared<DownsampleCore>`/`Drop` become explicit release: `acquire_with` returns what is cached and
what the caller must release with `release_acquired`; the injectable `is_core_valid` /
`is_pipeline_valid` closures are two `Bool`s; `MipmapChain` handles that belong to another device
cannot be released (their arena is out of reach) and are only forgotten.
"""

from rune_gpu.gpu_features import *
from rune_gpu.gpu_flags import Features, TextureUsages
from rune_gpu.gpu_format import TextureDimension, TextureFormat, TextureViewDimension
from rune_gpu.gpu_noop import (
    DeviceMipmapCache,
    DownsampleCache,
    DownsampleCore,
    NoopCommandEncoder,
    NoopDevice,
    cmul,
)
from rune_gpu.gpu_texture import TextureViewDescriptor
from rune_gpu.gpu_texture_class import TextureFormatClass, classify_texture_format
from rune_gpu.gpu_types import DeviceKey, NO_HANDLE

comptime RENDER_DOWNSAMPLE_USAGES = TextureUsages.TEXTURE_BINDING | TextureUsages.RENDER_ATTACHMENT

comptime DOWNSAMPLE_WGSL: String = """
struct VsOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
}

@vertex
fn vs_main(@builtin(vertex_index) idx: u32) -> VsOut {
    let x = f32((idx & 1u) << 2u) - 1.0;
    let y = f32((idx & 2u) << 1u) - 1.0;
    var out: VsOut;
    out.pos = vec4<f32>(x, y, 0.0, 1.0);
    out.uv = vec2<f32>(x * 0.5 + 0.5, 0.5 - y * 0.5);
    return out;
}

@group(0) @binding(0) var src_tex: texture_2d<f32>;
@group(0) @binding(1) var src_sampler: sampler;

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    return textureSampleLevel(src_tex, src_sampler, in.uv, 0.0);
}
"""


union MipmapError(Copyable, Equatable):
    case UnsupportedFormat(TextureFormat)
    case UnsupportedDimension(TextureDimension)
    case Multisampled(UInt32)
    case MissingUsage(TextureUsages, TextureUsages)  # required, actual
    case InvalidTexture()
    case DeviceMismatch()

    def display(self) -> String:
        match self:
            case MipmapError.UnsupportedFormat(format):
                return String("generate_mipmaps: texture format ") + format.debug() + " is not supported for mipmap generation with the enabled device features"
            case MipmapError.UnsupportedDimension(dim):
                return String("generate_mipmaps: texture dimension ") + _dim_debug(dim) + " is not supported on this mipmap path"
            case MipmapError.Multisampled(samples):
                return String("generate_mipmaps: multisampled texture (sample_count=") + String(samples) + ") cannot have mipmaps generated"
            case MipmapError.MissingUsage(required, actual):
                return String("generate_mipmaps: render-pass downsample requires usages ") + required.debug() + ", got " + actual.debug()
            case MipmapError.InvalidTexture():
                return "generate_mipmaps: texture handle is invalid"
            case MipmapError.DeviceMismatch():
                return "generate_mipmaps: device, command encoder, and texture belong to different devices"


def _dim_debug(d: TextureDimension) -> String:
    match d:
        case TextureDimension.D1:
            return "D1"
        case TextureDimension.D2:
            return "D2"
        case TextureDimension.D3:
            return "D3"


enum Strategy(Copyable, ImplicitlyCopyable, Equatable):
    case MetalBlit
    case RenderPass


struct MipmapResult(Copyable):
    """`Result<(), MipmapError>`."""
    var ok: Bool
    var err: MipmapError

    def __init__(out self):
        self.ok = True
        self.err = MipmapError.InvalidTexture()

    def __init__(out self, var err: MipmapError):
        self.ok = False
        self.err = err^


struct StrategyResult(Copyable):
    """`Result<Option<Strategy>, MipmapError>`."""
    var ok: Bool
    var strategy: Optional[Strategy]
    var err: MipmapError

    def __init__(out self, strategy: Optional[Strategy]):
        self.ok = True
        self.strategy = strategy
        self.err = MipmapError.InvalidTexture()

    def __init__(out self, var err: MipmapError):
        self.ok = False
        self.strategy = None
        self.err = err^


def supports_metal_blit_format(format: TextureFormat, features: Features) -> Bool:
    var c = classify_texture_format(format)
    if c == TextureFormatClass.ColorLinearFull or c == TextureFormatClass.Rgb10a2Unorm:
        return True
    if c == TextureFormatClass.Rg11b10Ufloat:
        return features.contains(Features.RG11B10UFLOAT_RENDERABLE)
    if c == TextureFormatClass.Float32Single or c == TextureFormatClass.Float32Multi:
        return features.contains(Features.FLOAT32_FILTERABLE)
    return False


def supports_render_downsample_format(format: TextureFormat, features: Features) -> Bool:
    if supports_metal_blit_format(format, features):
        return True
    var c = classify_texture_format(format)
    if c == TextureFormatClass.ColorSrgb:
        return True
    if c == TextureFormatClass.Norm16Unorm or c == TextureFormatClass.Norm16Snorm:
        return features.contains(Features.TEXTURE_FORMAT_16BIT_NORM)
    return False


def validate_metal_blit(
    format: TextureFormat, dimension: TextureDimension, sample_count: UInt32, features: Features
) -> Optional[MipmapError]:
    if sample_count > 1:
        return Optional[MipmapError](MipmapError.Multisampled(sample_count))
    if dimension == TextureDimension.D1:
        return Optional[MipmapError](MipmapError.UnsupportedDimension(dimension))
    if not supports_metal_blit_format(format, features):
        return Optional[MipmapError](MipmapError.UnsupportedFormat(format.copy()))
    return None


def select_strategy(
    native_metal: Bool,
    format: TextureFormat,
    dimension: TextureDimension,
    sample_count: UInt32,
    mip_level_count: UInt32,
    usage: TextureUsages,
    features: Features,
) -> StrategyResult:
    if sample_count > 1:
        return StrategyResult(MipmapError.Multisampled(sample_count))
    if dimension == TextureDimension.D1:
        return StrategyResult(MipmapError.UnsupportedDimension(dimension))
    if native_metal and supports_metal_blit_format(format, features):
        if mip_level_count > 1:
            return StrategyResult(Optional[Strategy](Strategy.MetalBlit))
        return StrategyResult(Optional[Strategy]())
    if not supports_render_downsample_format(format, features):
        return StrategyResult(MipmapError.UnsupportedFormat(format.copy()))
    if dimension != TextureDimension.D2:
        return StrategyResult(MipmapError.UnsupportedDimension(dimension))
    if mip_level_count <= 1:
        return StrategyResult(Optional[Strategy]())
    if not usage.contains(RENDER_DOWNSAMPLE_USAGES):
        return StrategyResult(MipmapError.MissingUsage(RENDER_DOWNSAMPLE_USAGES, usage))
    return StrategyResult(Optional[Strategy](Strategy.RenderPass))


# -- chain ----------------------------------------------------------------------------------
@fieldwise_init
struct MipmapChainKey(Copyable, Equatable):
    var device: DeviceKey
    var cache_id: UInt64
    var format: TextureFormat
    var mip_level_count: UInt32
    var array_layers: UInt32

    @staticmethod
    def for_texture(device: DeviceKey, cache_id: UInt64, dev: NoopDevice, texture: Int) -> MipmapChainKey:
        ref t = dev.textures[texture]
        return MipmapChainKey(device, cache_id, t.format.copy(), t.mip_level_count, t.size.depth_or_array_layers)


struct CachedMipmapChain(Copyable):
    var key: MipmapChainKey
    var texture: Int
    var views: List[Int]
    var bind_groups: List[Int]

    def __init__(out self, var key: MipmapChainKey, texture: Int):
        self.key = key^
        self.texture = texture
        self.views = List[Int]()
        self.bind_groups = List[Int]()

    def handles_valid(self, dev: NoopDevice) -> Bool:
        for v in self.views:
            if dev.views[v].released:
                return False
        for b in self.bind_groups:
            if not dev.bind_groups[b]:
                return False
        return True


struct MipmapChain(Copyable):
    var entry: Optional[CachedMipmapChain]

    def __init__(out self):
        self.entry = None

    def is_empty(self) -> Bool:
        return not self.entry

    def clear(mut self, mut dev: NoopDevice):
        if self.entry:
            var e = self.entry.take()
            if e.key.device == dev.key:
                for v in e.views:
                    dev.release_view(v)
                for b in e.bind_groups:
                    dev.release_bind_group(b)

    def matches(self, dev: NoopDevice, device: DeviceKey, cache_id: UInt64, texture: Int) -> Bool:
        if not self.entry:
            return False
        ref e = self.entry.value()
        return (
            e.key == MipmapChainKey.for_texture(device, cache_id, dev, texture)
            and len(e.views) > 0
            and dev.views[e.views[0]].texture == texture
            and e.handles_valid(dev)
        )


def reserve_chain_storage(array_layers: UInt32, mip_level_count: UInt32) -> Optional[Tuple[UInt64, UInt64]]:
    """`try_reserve_exact` of the view and bind-group vectors; `None` is `InvalidTexture`."""
    if mip_level_count == 0:
        return None
    var view_count = cmul(UInt64(array_layers), UInt64(mip_level_count))
    var bg_count = cmul(UInt64(array_layers), UInt64(mip_level_count - 1))
    if not view_count or not bg_count:
        return None
    var elem: UInt64 = 16
    var vb = cmul(view_count.value(), elem)
    var bb = cmul(bg_count.value(), elem)
    if not vb or not bb or vb.value() > UInt64(Int.max) or bb.value() > UInt64(Int.max):
        return None
    return Optional[Tuple[UInt64, UInt64]]((view_count.value(), bg_count.value()))


# -- device cache (mipmap/cache.rs) ---------------------------------------------------------
def new_core(mut dev: NoopDevice) -> DownsampleCore:
    var shader = dev.create_shader_module()
    var sampler = dev.create_sampler()
    var bgl = dev.create_bind_group_layout()
    var layout = dev.create_pipeline_layout()
    var id = dev.mipmap_cache.next_cache_id
    dev.mipmap_cache.next_cache_id += 1
    return DownsampleCore(id, shader, sampler, bgl, layout)


def release_core(mut dev: NoopDevice, core: DownsampleCore):
    dev.release_shader_module(core.shader)
    dev.release_sampler(core.sampler)
    dev.release_bind_group_layout(core.bind_group_layout)
    dev.release_pipeline_layout(core.pipeline_layout)


def cache_id(dev: NoopDevice) -> Optional[UInt64]:
    if dev.mipmap_cache.entry:
        return Optional[UInt64](dev.mipmap_cache.entry.value().core.id)
    return None


def pipeline_count(dev: NoopDevice) -> Int:
    if dev.mipmap_cache.entry:
        return len(dev.mipmap_cache.entry.value().pipelines)
    return 0


def find_pipeline(dev: NoopDevice, format: TextureFormat) -> Optional[Int]:
    if not dev.mipmap_cache.entry:
        return None
    ref pipes = dev.mipmap_cache.entry.value().pipelines
    for i in range(len(pipes)):
        if pipes[i][0] == format:
            return Optional[Int](pipes[i][1])
    return None


struct Acquired(Copyable):
    var core: DownsampleCore
    var pipeline: Int
    var core_cached: Bool
    var pipeline_cached: Bool

    def __init__(out self, var core: DownsampleCore, pipeline: Int, core_cached: Bool, pipeline_cached: Bool):
        self.core = core^
        self.pipeline = pipeline
        self.core_cached = core_cached
        self.pipeline_cached = pipeline_cached


def release_acquired(mut dev: NoopDevice, a: Acquired):
    """The `Drop` of the returned `Shared<DownsampleCore>` and `RenderPipeline`."""
    if not a.core_cached:
        release_core(dev, a.core)
    if not a.pipeline_cached:
        dev.release_render_pipeline(a.pipeline)


def acquire(mut dev: NoopDevice, format: TextureFormat) -> Acquired:
    return acquire_with(dev, format, True, True)


def acquire_with(
    mut dev: NoopDevice, format: TextureFormat, core_is_valid: Bool, pipeline_is_valid: Bool
) -> Acquired:
    var destroyed = dev.mipmap_cache.destroyed
    var start_epoch = dev.mipmap_cache.epoch
    var existing_core = Optional[DownsampleCore]()
    var existing_pipe = Optional[Int]()
    if dev.mipmap_cache.entry:
        existing_core = Optional[DownsampleCore](dev.mipmap_cache.entry.value().core.copy())
        existing_pipe = find_pipeline(dev, format)
    if destroyed:
        var core = new_core(dev)
        var p = dev.create_render_pipeline(format)
        return Acquired(core^, p, False, False)
    var core: DownsampleCore
    var core_cached: Bool
    if existing_core:
        if existing_pipe:
            return Acquired(existing_core.take(), existing_pipe.value(), True, True)
        core = existing_core.take()
        core_cached = True
    else:
        var candidate = new_core(dev)
        var lost = dev.is_lost()
        if dev.mipmap_cache.destroyed:
            core_cached = False
        elif dev.mipmap_cache.entry:
            # another caller installed an entry meanwhile (cannot happen single-threaded)
            core_cached = False
        elif lost or dev.mipmap_cache.epoch != start_epoch or not core_is_valid:
            core_cached = False
        else:
            dev.mipmap_cache.entry = Optional[DownsampleCache](DownsampleCache(candidate.copy()))
            core_cached = True
        core = candidate^
    var candidate_pipe = dev.create_render_pipeline(format)
    if not pipeline_is_valid:
        if dev.mipmap_cache.entry:
            ref e = dev.mipmap_cache.entry.value()
            if e.core.id == core.id and len(e.pipelines) == 0:
                dev.mipmap_cache.epoch += 1
                dev.mipmap_cache.entry = None
                core_cached = False
        return Acquired(core^, candidate_pipe, core_cached, False)
    var lost2 = dev.is_lost()
    var cached_here = False
    if dev.mipmap_cache.entry and not dev.mipmap_cache.destroyed and not lost2:
        ref e = dev.mipmap_cache.entry.value()
        if e.core.id == core.id:
            var other = find_pipeline(dev, format)
            if other:
                dev.release_render_pipeline(candidate_pipe)
                return Acquired(core^, other.value(), core_cached, True)
            dev.mipmap_cache.entry.value().pipelines.append((format.copy(), candidate_pipe))
            cached_here = True
    return Acquired(core^, candidate_pipe, core_cached, cached_here)


def cache_clear(mut dev: NoopDevice):
    dev.mipmap_cache.epoch += 1
    dev.take_cache_entry()


def clear_if_id(mut dev: NoopDevice, id: UInt64):
    if dev.mipmap_cache.entry and dev.mipmap_cache.entry.value().core.id == id:
        dev.mipmap_cache.epoch += 1
        dev.take_cache_entry()


def drop_device(mut dev: NoopDevice):
    """Dropping the last `Device` handle: releases every cached object (not terminal)."""
    dev.take_cache_entry()


# -- generator ------------------------------------------------------------------------------
struct MipmapGenerator(Copyable):
    def __init__(out self):
        pass

    def cached_pipeline_count(self, dev: NoopDevice) -> Int:
        return pipeline_count(dev)

    def generate(mut self, mut dev: NoopDevice, mut encoder: NoopCommandEncoder, texture: Int) -> MipmapResult:
        var scratch = MipmapChain()
        return self._generate(dev, encoder, texture, False, scratch)

    def generate_cached(
        mut self, mut dev: NoopDevice, mut encoder: NoopCommandEncoder, texture: Int, mut chain: MipmapChain
    ) -> MipmapResult:
        var res = self.generate_with_chain(dev, encoder, texture, chain)
        if not res.ok:
            chain.clear(dev)
        return res^

    def generate_with_chain(
        mut self, mut dev: NoopDevice, mut encoder: NoopCommandEncoder, texture: Int, mut chain: MipmapChain
    ) -> MipmapResult:
        return self._generate(dev, encoder, texture, True, chain)

    def _generate(
        mut self,
        mut dev: NoopDevice,
        mut encoder: NoopCommandEncoder,
        texture: Int,
        has_chain: Bool,
        mut chain: MipmapChain,
    ) -> MipmapResult:
        # `texture_is_valid` is always true on the noop backend; `is_native_metal_device` is false.
        var fmt = dev.textures[texture].format.copy()
        var sel = select_strategy(
            False,
            fmt,
            dev.textures[texture].dimension,
            dev.textures[texture].sample_count,
            dev.textures[texture].mip_level_count,
            dev.textures[texture].usage,
            dev.features,
        )
        if not sel.ok:
            return MipmapResult(sel.err.copy())
        if not sel.strategy:
            if has_chain:
                chain.clear(dev)
            return MipmapResult()
        var strategy = sel.strategy.value()
        if strategy == Strategy.MetalBlit:
            if has_chain:
                chain.clear(dev)
            return MipmapResult(MipmapError.UnsupportedFormat(fmt^))
        var layers = dev.textures[texture].size.depth_or_array_layers
        var mips = dev.textures[texture].mip_level_count
        if layers == 0:
            if has_chain:
                chain.clear(dev)
            return MipmapResult()
        if has_chain:
            var cid = cache_id(dev)
            var matched = False
            if cid:
                matched = chain.matches(dev, dev.key, cid.value(), texture)
            if not matched:
                if not reserve_chain_storage(layers, mips):
                    return MipmapResult(MipmapError.InvalidTexture())
        return self._encode_render_pass(dev, encoder, texture, has_chain, chain)

    def _encode_render_pass(
        mut self,
        mut dev: NoopDevice,
        mut encoder: NoopCommandEncoder,
        texture: Int,
        has_chain: Bool,
        mut chain: MipmapChain,
    ) -> MipmapResult:
        var format = dev.textures[texture].format.copy()
        var acq = acquire(dev, format)
        var need_build = False
        if has_chain:
            if not chain.matches(dev, dev.key, acq.core.id, texture):
                need_build = True
                if not reserve_chain_storage(
                    dev.textures[texture].size.depth_or_array_layers, dev.textures[texture].mip_level_count
                ):
                    release_acquired(dev, acq)
                    return MipmapResult(MipmapError.InvalidTexture())
        var res = encode_render_pass_with_core(dev, acq.core, acq.pipeline, encoder, texture, has_chain, chain, need_build)
        if not res.ok:
            clear_if_id(dev, acq.core.id)
        release_acquired(dev, acq)
        return res^


def generate_mipmaps(mut dev: NoopDevice, mut encoder: NoopCommandEncoder, texture: Int) -> MipmapResult:
    var g = MipmapGenerator()
    return g.generate(dev, encoder, texture)


def create_mip_view(mut dev: NoopDevice, texture: Int, layer: UInt32, mip: UInt32) -> Int:
    var d = TextureViewDescriptor()
    d.label = "rune_gpu mipmap level"
    d.dimension = Optional[TextureViewDimension](TextureViewDimension.D2)
    d.base_mip_level = mip
    d.mip_level_count = Optional[UInt32](1)
    d.base_array_layer = layer
    d.array_layer_count = Optional[UInt32](1)
    return dev.create_view(texture, d)


def create_downsample_bind_group(mut dev: NoopDevice, core: DownsampleCore, src_view: Int) -> Int:
    return dev.create_bind_group()


def encode_downsample_pass(
    mut dev: NoopDevice, mut encoder: NoopCommandEncoder, pipeline: Int, bind_group: Int, dst_view: Int
):
    var views = List[Int]()
    views.append(dst_view)
    var pass_ = encoder.begin_render_pass(dev, views^)
    pass_.set_pipeline(pipeline)
    pass_.set_bind_group(0, bind_group)
    pass_.draw(3, 1)
    encoder.end_render_pass(pass_^)


def build_chain(
    mut dev: NoopDevice, core: DownsampleCore, texture: Int, key: MipmapChainKey
) -> CachedMipmapChain:
    var e = CachedMipmapChain(key.copy(), texture)
    for layer in range(key.array_layers):
        var base = len(e.views)
        e.views.append(create_mip_view(dev, texture, UInt32(layer), 0))
        for mip in range(1, Int(key.mip_level_count)):
            var dst_view = create_mip_view(dev, texture, UInt32(layer), UInt32(mip))
            var src_view = e.views[base + mip - 1]
            e.bind_groups.append(create_downsample_bind_group(dev, core, src_view))
            e.views.append(dst_view)
    return e^


def encode_cached_chain(
    mut dev: NoopDevice, mut encoder: NoopCommandEncoder, pipeline: Int, entry: CachedMipmapChain
):
    var layers = Int(entry.key.array_layers)
    var mips = Int(entry.key.mip_level_count)
    var bg_index = 0
    for layer in range(layers):
        var base = layer * mips
        for mip in range(1, Int(mips)):
            encode_downsample_pass(dev, encoder, pipeline, entry.bind_groups[bg_index], entry.views[base + mip])
            bg_index += 1


def encode_render_pass_with_core(
    mut dev: NoopDevice,
    core: DownsampleCore,
    pipeline: Int,
    mut encoder: NoopCommandEncoder,
    texture: Int,
    has_chain: Bool,
    mut chain: MipmapChain,
    need_build: Bool,
) -> MipmapResult:
    var layers = dev.textures[texture].size.depth_or_array_layers
    var mips = dev.textures[texture].mip_level_count
    if has_chain:
        if need_build:
            chain.clear(dev)
            var key = MipmapChainKey.for_texture(dev.key, core.id, dev, texture)
            chain.entry = Optional[CachedMipmapChain](build_chain(dev, core, texture, key))
        if chain.entry:
            var entry = chain.entry.value().copy()
            encode_cached_chain(dev, encoder, pipeline, entry)
        return MipmapResult()
    for layer in range(layers):
        var made_views = List[Int]()
        var made_bgs = List[Int]()
        var prev_view = create_mip_view(dev, texture, UInt32(layer), 0)
        made_views.append(prev_view)
        for mip in range(1, Int(mips)):
            var dst_view = create_mip_view(dev, texture, UInt32(layer), UInt32(mip))
            made_views.append(dst_view)
            var bg = create_downsample_bind_group(dev, core, prev_view)
            made_bgs.append(bg)
            encode_downsample_pass(dev, encoder, pipeline, bg, dst_view)
            prev_view = dst_view
        for v in made_views:
            dev.release_view(v)
        for b in made_bgs:
            dev.release_bind_group(b)
    return MipmapResult()
