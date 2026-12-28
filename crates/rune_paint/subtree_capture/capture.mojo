# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture.rs (ElementShaderDraw, SubtreeCapture, CaptureTile)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Subtree-capture container and the per-frame element-shader draw descriptor.

Deviations from upstream:
- `ElementShaderDraw` takes the shader's content hash as `spec_hash: UInt64`. `ShaderSpec` is not
  ported (its hash is BLAKE3 of the WGSL source), so the caller supplies the value.
- `SubtreeCapture.font_smoothing` is a type parameter `S: Copyable` (upstream `S = ()` by default).
- `shifted_tile` and `tile_culler` are free functions in `subtree_capture/cull/mod.mojo`, because
  Mojo cannot add methods from another module and this file must not import the cull code.
- `params` is a `List[V4]` of 16 entries and `textures` a `List` of `MAX_SHADER_TEXTURES`.
"""
from std.math import isfinite
from std.memory import bitcast
from rune_paint.instance import Instance
from rune_paint.shader_spec import MAX_SHADER_TEXTURES, ShaderPending
from rune_paint.effects_pod import (
    Fx, LayerMaskDraw, LayerMotionBlurDraw, LayerScrollFadeBlurDraw, LayerDropShadowDraw,
)
from rune_paint.backdrop_math import BackdropFilterDraw, EffectBackdropDraw
from rune_paint.types import V4

comptime LAYER_SHADER_PARAM: Float32 = 2.0


@fieldwise_init
struct ElementShaderTexture(Copyable, ImplicitlyCopyable):
    """Resolved per-frame auxiliary `Pixels` texture slot (`page` is `None` when unbound)."""

    var has_page: Bool
    var page: UInt32
    var atlas_uv: V4
    var place_rect: V4
    var size: SIMD[DType.float32, 2]
    var flags: UInt32
    var content_tag: SIMD[DType.uint64, 2]

    @staticmethod
    def unbound() -> ElementShaderTexture:
        return ElementShaderTexture(
            False, 0, V4(0), V4(0), SIMD[DType.float32, 2](0), 0, SIMD[DType.uint64, 2](0)
        )


@fieldwise_init
struct ElementShaderDraw(Copyable, Movable):
    """Resolved per-frame draw descriptor emitted for one `El::shader` layer."""

    var layer_instance: UInt32
    var spec_hash: UInt64
    var logical_size: SIMD[DType.float32, 2]
    var element_rect: V4
    var scale: Float32
    var time: Float32
    var params: List[V4]
    var param_count: UInt32
    var pending: ShaderPending
    var textures: List[ElementShaderTexture]
    var state_hash: UInt64

    def __init__(out self, *, copy: Self):
        self.layer_instance = copy.layer_instance
        self.spec_hash = copy.spec_hash
        self.logical_size = copy.logical_size
        self.element_rect = copy.element_rect
        self.scale = copy.scale
        self.time = copy.time
        self.params = copy.params.copy()
        self.param_count = copy.param_count
        self.pending = copy.pending
        self.textures = copy.textures.copy()
        self.state_hash = copy.state_hash

    @staticmethod
    def new(
        layer_instance: UInt32,
        spec_hash: UInt64,
        logical_size: SIMD[DType.float32, 2],
        element_rect: V4,
        scale: Float32,
        time: Float32,
        var params: List[V4],
        param_count: UInt32,
    ) -> ElementShaderDraw:
        """Builds a draw with default pending behaviour and unbound textures."""
        var textures = List[ElementShaderTexture]()
        for _ in range(MAX_SHADER_TEXTURES):
            textures.append(ElementShaderTexture.unbound())
        var d = ElementShaderDraw(
            layer_instance, spec_hash, logical_size, element_rect, scale, time, params^,
            param_count, ShaderPending.Unshaded, textures^, 0,
        )
        d.refresh_hash()
        return d^

    def with_pending(var self, pending: ShaderPending) -> ElementShaderDraw:
        self.pending = pending
        self.refresh_hash()
        return self^

    def with_textures(var self, var textures: List[ElementShaderTexture]) -> ElementShaderDraw:
        self.textures = textures^
        self.refresh_hash()
        return self^

    def translate(mut self, dx: Float32, dy: Float32):
        """Translates the element rect in device pixels; non-finite steps are ignored."""
        var changed = False
        if isfinite(dx):
            var nxt = self.element_rect[0] + dx
            if isfinite(nxt):
                self.element_rect[0] = nxt
                changed = True
        if isfinite(dy):
            var nxt = self.element_rect[1] + dy
            if isfinite(nxt):
                self.element_rect[1] = nxt
                changed = True
        if changed:
            self.refresh_hash()

    def refresh_hash(mut self):
        var h = Fx()
        h.add(self.spec_hash)
        h.write_u32(bits32(self.logical_size[0]))
        h.write_u32(bits32(self.logical_size[1]))
        for k in range(4):
            h.write_u32(bits32(self.element_rect[k]))
        h.write_u32(bits32(self.scale))
        h.write_u32(bits32(self.time))
        h.write_u32(self.param_count)
        h.write_u8(UInt8(1) if self.pending == ShaderPending.Hidden else UInt8(0))
        var active_vecs = min((Int(self.param_count) + 3) // 4, 16)
        for v in range(active_vecs):
            for lane in range(4):
                h.write_u32(bits32(self.params[v][lane]))
        for t in range(len(self.textures)):
            var tex = self.textures[t]
            if tex.has_page:
                h.write_u32(tex.page)
                for k in range(4):
                    h.write_u32(bits32(tex.atlas_uv[k]))
                for k in range(4):
                    h.write_u32(bits32(tex.place_rect[k]))
                h.write_u32(bits32(tex.size[0]))
                h.write_u32(bits32(tex.size[1]))
                h.write_u32(tex.flags)
                h.add(tex.content_tag[0])
                h.add(tex.content_tag[1])
            else:
                h.write_u32(UInt32(0xFFFFFFFF))
        self.state_hash = h.finish()


def bits32(v: Float32) -> UInt32:
    return bitcast[DType.uint32](v)


@fieldwise_init
struct CaptureTile(Copyable, ImplicitlyCopyable, Equatable):
    """One device-pixel sub-rectangle inside a tiled subtree capture."""

    var x: UInt32
    var y: UInt32
    var width: UInt32
    var height: UInt32


@fieldwise_init
struct SubtreeCapture[S: Copyable & Deinitable](Copyable, Movable):
    """Isolated paint stream for a single keyed element subtree, translated so its top-left sits
    at `(0, 0)` in a `size` (device pixels) transparent target."""

    var instances: List[Instance]
    var size_w: UInt32
    var size_h: UInt32
    var srgb_blend: Bool
    var fade_stops: SIMD[DType.float32, 2]
    var font_smoothing: Self.S
    var has_surfaces: Bool
    var element_shaders: List[ElementShaderDraw]
    var layer_masks: List[LayerMaskDraw]
    var layer_motion_blurs: List[LayerMotionBlurDraw]
    var layer_scroll_fade_blurs: List[LayerScrollFadeBlurDraw]
    var layer_drop_shadows: List[LayerDropShadowDraw]
    var backdrop_filters: List[BackdropFilterDraw]
    var effect_backdrops: List[EffectBackdropDraw]

    def __init__(out self, *, copy: Self):
        self.instances = copy.instances.copy()
        self.size_w = copy.size_w
        self.size_h = copy.size_h
        self.srgb_blend = copy.srgb_blend
        self.fade_stops = copy.fade_stops
        self.font_smoothing = copy.font_smoothing.copy()
        self.has_surfaces = copy.has_surfaces
        self.element_shaders = copy.element_shaders.copy()
        self.layer_masks = copy.layer_masks.copy()
        self.layer_motion_blurs = copy.layer_motion_blurs.copy()
        self.layer_scroll_fade_blurs = copy.layer_scroll_fade_blurs.copy()
        self.layer_drop_shadows = copy.layer_drop_shadows.copy()
        self.backdrop_filters = copy.backdrop_filters.copy()
        self.effect_backdrops = copy.effect_backdrops.copy()
