# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/shader_spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Element-shader ABI constants, `ShaderSpec`, pending policy and compile-status enums.

Deviation (spec_hash): Rust's `ShaderSpec::content_hash` is the first 8 bytes (little-endian) of
BLAKE3 over `"rune-element-shader-v1\0" + entry_point + "\0" + source`. rune_core has no BLAKE3
in Mojo and porting it (about 700 lines in rune_core/blake3.rs) was not worth it for a cache key.
Here the hash is 64-bit FNV-1a over the same byte stream. The values differ from Rust, but the
property the GPU pipeline cache needs is kept: equal source and entry point give equal hashes.
`ShaderSpec.__eq__` also compares the source and entry text, so a hash collision cannot make two
different shaders equal.

Not ported: the wasm32 minified prelude and `shader_spec_fast_tests.rs` (it reads the Rust source
file and checks the minified copy; wasm32 is not a target of this port).
"""

comptime MAX_MASK_STOPS: Int = 16
comptime MAX_MOTION_BLUR_RADIUS: Float32 = 128.0
comptime MAX_SHADER_UNIFORM_FLOATS: Int = 64
comptime MAX_SHADER_UNIFORM_BYTES: Int = MAX_SHADER_UNIFORM_FLOATS * 4
comptime MAX_SHADER_TEXTURES: Int = 4


enum ShaderPending(Copyable, ImplicitlyCopyable, Equatable):
    """What is drawn for an `El::shader` layer while its pipeline compiles."""

    case Unshaded
    case Hidden


enum ShaderStatus(Copyable, ImplicitlyCopyable, Equatable):
    """Compile readiness of a custom element shader on a renderer."""

    case Pending
    case Ready
    case Failed

    def is_pending(self) -> Bool:
        return self == ShaderStatus.Pending

    def is_ready(self) -> Bool:
        return self == ShaderStatus.Ready

    def is_failed(self) -> Bool:
        return self == ShaderStatus.Failed


comptime _SHADER_SPEC_DOMAIN = "rune-element-shader-v1"


def _fnv1a64(source: String, entry_point: String) -> UInt64:
    """Deviation stand-in for the Rust BLAKE3 spec hash (see module docstring)."""
    var h = UInt64(0xCBF29CE484222325)
    for b in _SHADER_SPEC_DOMAIN.as_bytes():
        h = (h ^ UInt64(b)) * UInt64(0x100000001B3)
    h = (h ^ UInt64(0)) * UInt64(0x100000001B3)
    for b in entry_point.as_bytes():
        h = (h ^ UInt64(b)) * UInt64(0x100000001B3)
    h = (h ^ UInt64(0)) * UInt64(0x100000001B3)
    for b in source.as_bytes():
        h = (h ^ UInt64(b)) * UInt64(0x100000001B3)
    return h


@fieldwise_init
struct ShaderSpec(Copyable, Equatable):
    """Content-addressed WGSL fragment shader spec for `ElementShader`.

    Build with `ShaderSpec.new(source)` (entry point `fs_main`) or
    `ShaderSpec.with_entry_point(source, entry)`. Equal specs share a compiled pipeline.
    """

    var _source: String
    var _entry_point: String
    var _hash: UInt64

    @staticmethod
    def with_entry_point(source: String, entry_point: String) -> ShaderSpec:
        var h = _fnv1a64(source, entry_point)
        return ShaderSpec(source, entry_point, h)

    @staticmethod
    def new(source: String) -> ShaderSpec:
        return ShaderSpec.with_entry_point(source, "fs_main")

    def source(self) -> String:
        return self._source

    def entry_point(self) -> String:
        return self._entry_point

    def content_hash(self) -> UInt64:
        return self._hash

    def __eq__(self, other: ShaderSpec) -> Bool:
        return self._hash == other._hash and self._entry_point == other._entry_point and self._source == other._source


# WGSL prelude prepended before every caller-supplied element fragment shader (native target).
comptime ELEMENT_SHADER_PRELUDE_WGSL = """
struct RuneShaderTex {
    atlas_uv: vec4<f32>,
    place_rect: vec4<f32>,
    size: vec2<f32>,
    flags: u32,
    _pad: u32,
};

struct RuneShaderUniforms {
    size: vec2<f32>,
    pixel_size: vec2<f32>,
    layer_offset: vec2<f32>,
    layer_size: vec2<f32>,
    scale: f32,
    time: f32,
    param_count: u32,
    srgb_blend: u32,
    params: array<vec4<f32>, 16>,
    tex: array<RuneShaderTex, 4>,
};

struct RuneShaderIn {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@group(0) @binding(0) var t_src: texture_2d<f32>;
@group(0) @binding(1) var s_src: sampler;
@group(0) @binding(2) var<uniform> u_rune: RuneShaderUniforms;
@group(0) @binding(3) var t_tex0: texture_2d<f32>;
@group(0) @binding(4) var t_tex1: texture_2d<f32>;
@group(0) @binding(5) var t_tex2: texture_2d<f32>;
@group(0) @binding(6) var t_tex3: texture_2d<f32>;

@vertex
fn rune_vs_main(@builtin(vertex_index) vi: u32) -> RuneShaderIn {
    let x = f32((vi << 1u) & 2u);
    let y = f32(vi & 2u);
    let layer_uv = vec2<f32>(x, 1.0 - y);
    let el_px = layer_uv * u_rune.layer_size + u_rune.layer_offset;
    let safe_size = max(u_rune.pixel_size, vec2<f32>(1.0));
    var out: RuneShaderIn;
    out.pos = vec4<f32>(x * 2.0 - 1.0, y * 2.0 - 1.0, 0.0, 1.0);
    out.uv = el_px / safe_size;
    return out;
}

fn rune_src_uv(uv: vec2<f32>) -> vec2<f32> {
    let tex_px = uv * u_rune.pixel_size - u_rune.layer_offset;
    let max_px = max(u_rune.layer_size - vec2<f32>(0.5), vec2<f32>(0.5));
    let clamped = clamp(tex_px, vec2<f32>(0.5), max_px);
    return clamped / vec2<f32>(textureDimensions(t_src));
}

fn rune_sample(uv: vec2<f32>) -> vec4<f32> {
    let tex_px = uv * u_rune.pixel_size - u_rune.layer_offset;
    if (tex_px.x < 0.0 || tex_px.y < 0.0 || tex_px.x > u_rune.layer_size.x || tex_px.y > u_rune.layer_size.y) {
        return vec4<f32>(0.0);
    }
    return textureSampleLevel(t_src, s_src, rune_src_uv(uv), 0.0);
}

fn rune_linear_to_srgb(x: vec3<f32>) -> vec3<f32> {
    let v = clamp(x, vec3<f32>(0.0), vec3<f32>(1.0));
    return select(1.055 * pow(v, vec3<f32>(1.0 / 2.4)) - 0.055, v * 12.92, v <= vec3<f32>(0.0031308));
}

fn rune_srgb_to_linear(x: vec3<f32>) -> vec3<f32> {
    let v = clamp(x, vec3<f32>(0.0), vec3<f32>(1.0));
    return select(pow((v + 0.055) / 1.055, vec3<f32>(2.4)), v / 12.92, v <= vec3<f32>(0.04045));
}

fn rune_to_srgb(c: vec4<f32>) -> vec4<f32> {
    if (c.a <= 0.0) {
        return vec4<f32>(0.0);
    }
    let straight = c.rgb / c.a;
    if (u_rune.srgb_blend != 0u) {
        return vec4<f32>(straight, c.a);
    }
    return vec4<f32>(rune_linear_to_srgb(straight), c.a);
}

fn rune_from_srgb(c: vec4<f32>) -> vec4<f32> {
    let a = clamp(c.a, 0.0, 1.0);
    if (u_rune.srgb_blend != 0u) {
        return vec4<f32>(clamp(c.rgb, vec3<f32>(0.0), vec3<f32>(1.0)) * a, a);
    }
    return vec4<f32>(rune_srgb_to_linear(c.rgb) * a, a);
}

fn rune_sample_srgb(uv: vec2<f32>) -> vec4<f32> {
    return rune_to_srgb(rune_sample(uv));
}

fn rune_p3_to_srgb_linear(c: vec3<f32>) -> vec3<f32> {
    return vec3<f32>(
        1.2249402 * c.r - 0.22494018 * c.g,
        -0.042056955 * c.r + 1.042057 * c.g,
        -0.019637555 * c.r - 0.07863605 * c.g + 1.0982736 * c.b,
    );
}

fn rune_tex_convert(c: vec4<f32>, premultiplied: bool, display_p3: bool) -> vec4<f32> {
    if (u_rune.srgb_blend != 0u) {
        if (c.a <= 0.0) {
            return vec4<f32>(0.0);
        }
        let lin = select(c.rgb, c.rgb / c.a, premultiplied && c.a < 1.0);
        let srgb_lin = select(lin, rune_p3_to_srgb_linear(lin), display_p3);
        return vec4<f32>(rune_linear_to_srgb(srgb_lin) * c.a, c.a);
    }
    if (premultiplied) {
        return c;
    }
    return vec4<f32>(c.rgb * c.a, c.a);
}

fn rune_tex_sample(tex: texture_2d<f32>, slot: RuneShaderTex, uv: vec2<f32>) -> vec4<f32> {
    if (slot.atlas_uv.z <= 0.0 || slot.atlas_uv.w <= 0.0 || slot.place_rect.z <= 0.0 || slot.place_rect.w <= 0.0) {
        return vec4<f32>(0.0);
    }
    let local_px = uv * u_rune.pixel_size - slot.place_rect.xy;
    if (local_px.x < 0.0 || local_px.y < 0.0 || local_px.x > slot.place_rect.z || local_px.y > slot.place_rect.w) {
        return vec4<f32>(0.0);
    }
    let premultiplied = (slot.flags & 1u) != 0u;
    let nearest = (slot.flags & 4u) != 0u;
    let display_p3 = (slot.flags & 8u) != 0u;
    let srgb_blend = u_rune.srgb_blend != 0u;
    let lo = vec2<i32>(slot.atlas_uv.xy);
    let hi = max(lo + vec2<i32>(slot.atlas_uv.zw) - vec2<i32>(1), lo);
    let uv_pos = local_px * slot.atlas_uv.zw / slot.place_rect.zw;
    var c: vec4<f32>;
    if (nearest) {
        let t = clamp(lo + vec2<i32>(floor(uv_pos)), lo, hi);
        c = rune_tex_convert(textureLoad(tex, t, 0), premultiplied, display_p3);
    } else if (premultiplied && !srgb_blend) {
        let tex_dim = vec2<f32>(textureDimensions(tex, 0));
        let lo_f = vec2<f32>(lo);
        let hi_f = vec2<f32>(hi);
        let sample_uv = clamp(lo_f + uv_pos, lo_f + vec2<f32>(0.5), hi_f + vec2<f32>(0.5)) / tex_dim;
        c = textureSampleLevel(tex, s_src, sample_uv, 0.0);
    } else {
        let local = uv_pos - vec2<f32>(0.5);
        let base = floor(local);
        let f = local - base;
        let t0 = clamp(lo + vec2<i32>(base), lo, hi);
        let t1 = clamp(lo + vec2<i32>(base) + vec2<i32>(1, 1), lo, hi);
        let c00 = rune_tex_convert(textureLoad(tex, t0, 0), premultiplied, display_p3);
        let c10 = rune_tex_convert(textureLoad(tex, vec2<i32>(t1.x, t0.y), 0), premultiplied, display_p3);
        let c01 = rune_tex_convert(textureLoad(tex, vec2<i32>(t0.x, t1.y), 0), premultiplied, display_p3);
        let c11 = rune_tex_convert(textureLoad(tex, t1, 0), premultiplied, display_p3);
        c = mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
    }
    if (display_p3 && !srgb_blend) {
        c = vec4<f32>(rune_p3_to_srgb_linear(c.rgb), c.a);
    }
    return c;
}

fn rune_tex0(uv: vec2<f32>) -> vec4<f32> { return rune_tex_sample(t_tex0, u_rune.tex[0], uv); }
fn rune_tex1(uv: vec2<f32>) -> vec4<f32> { return rune_tex_sample(t_tex1, u_rune.tex[1], uv); }
fn rune_tex2(uv: vec2<f32>) -> vec4<f32> { return rune_tex_sample(t_tex2, u_rune.tex[2], uv); }
fn rune_tex3(uv: vec2<f32>) -> vec4<f32> { return rune_tex_sample(t_tex3, u_rune.tex[3], uv); }

fn rune_tex0_srgb(uv: vec2<f32>) -> vec4<f32> { return rune_to_srgb(rune_tex0(uv)); }
fn rune_tex1_srgb(uv: vec2<f32>) -> vec4<f32> { return rune_to_srgb(rune_tex1(uv)); }
fn rune_tex2_srgb(uv: vec2<f32>) -> vec4<f32> { return rune_to_srgb(rune_tex2(uv)); }
fn rune_tex3_srgb(uv: vec2<f32>) -> vec4<f32> { return rune_to_srgb(rune_tex3(uv)); }

fn rune_tex0_size() -> vec2<f32> { return u_rune.tex[0].size; }
fn rune_tex1_size() -> vec2<f32> { return u_rune.tex[1].size; }
fn rune_tex2_size() -> vec2<f32> { return u_rune.tex[2].size; }
fn rune_tex3_size() -> vec2<f32> { return u_rune.tex[3].size; }

fn rune_tex_size(index: u32) -> vec2<f32> {
    return u_rune.tex[min(index, 3u)].size;
}

fn rune_param(index: u32) -> f32 {
    let clamped = min(index, 63u);
    let v = u_rune.params[clamped >> 2u];
    let lane = clamped & 3u;
    if (lane == 0u) { return v.x; }
    if (lane == 1u) { return v.y; }
    if (lane == 2u) { return v.z; }
    return v.w;
}
"""
