# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/uber_wgsl.rs
# and the checked-in constants of uber_wgsl_gen.rs.inc. Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Uber WGSL digests used by the Vulkan uber pipeline cache key (`vku-*.bin`).

Port notes (partial, part 107.3):
- Ported: `CLASSIC_BLAKE3`, `WINDFOIL_BLAKE3` (checked-in values from uber_wgsl_gen.rs.inc),
  `classic_blake3()`, `windfoil_blake3()`, `vulkan_uber_shader_fingerprint()`, the 14 embedded WGSL
  texts (`IMAGE_FAST` .. `GLYPH_LCD_ATLAS`, `FX_*` from rune-render-fx `src/shaders/`, `SURFACE_ALPHA`;
  byte-exact copies of the upstream `.wgsl` files), and `vulkan_shader_fingerprint()` (test-cfg feed order:
  the 8 uber-adjacent texts, the 5 FX texts that `fx_shader_sources` returns under test, then
  `SURFACE_ALPHA` last).
- The Rust `lean_native_select!` / `OnceLock` live-digest path (BLAKE3 of the embedded
  `shaders/clip.wgsl` + `shader.wgsl` / `outline.wgsl`) is NOT ported: Mojo 1.3 has no compile-time
  `include_str!`, so the checked-in constants are returned. The generator's own parity test
  (`generated_uber_wgsl_is_up_to_date`) is what keeps them equal to the live digest upstream.
- `same()`, `pinned_classic_b3` / `pinned_windfoil_b3`, the `flat_core_stub` branch, and
  `UBER_NATIVE_METALLIB_BYTES` are not ported (metallib bytes need `metallib.mojo`, also deferred).
"""

from rune_core.blake3.mod import Hasher

comptime CLASSIC_BLAKE3 = "a4d2cbc0597675fb0dfc0c8d97d659b5598afc5074124137595d059a231a6169"
comptime WINDFOIL_BLAKE3 = "d55d28a918db7a1555c89e6b671c52841b90f37fc2e9d0ffda661c060cb3fc3c"

# Embedded WGSL texts (byte-exact copies; upstream `include_str!` order). `FX_*` are the rune-render-fx
# texts returned by `fx_shader_sources` under test cfg.
comptime IMAGE_FAST = """// Specialized vertex + fragment shader for clamped, premultiplied, linear-filtered sRGB
// `Kind::Image` instances with non-negative (circular or square) corners, no soft clip fade
// (`fade.xyz == 0`), and absent or non-negative circular clip radii (`fade.w`).
//
// Shares the uber pipeline layout (group 0) and vertex layout (`UBER_VERTEX_ATTRS`) so switching
// pipelines within a frame pass needs zero bind-group or vertex-buffer changes. Drops all other
// primitive kinds, `outline.wgsl`, continuous corners (`atan2`), wrap modulo (`%`), 4-tap
// straight-alpha `textureLoad`, Display P3 matrix conversion, and scroll-fade decoding to keep
// fragment VGPR count minimal and wave occupancy high on mobile TBDR GPUs (e.g. Adreno).

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(2) var images: texture_2d<f32>;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
@group(0) @binding(4) var image_sampler: sampler;
// Plain `Rgba8Unorm` alias of the image atlas (sRGB-encoded bytes; active when `g.pad.x > 0.5`).
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(6) var images_plain: texture_2d<f32>;
@group(0) @binding(7) var<uniform> spatial: SpatialTable;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) radii: vec4<f32>,
    @location(2) fill: vec4<f32>,
    @location(4) params: vec4<f32>,
    @location(5) uv: vec4<f32>,
    @location(6) clip: vec4<f32>,
    @location(7) fade: vec4<u32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `rect.xy` (origin) in `.xy` and `half.xy` (`rect.zw * 0.5`) in `.zw`.
    @location(0) @interpolate(flat) rect_half: vec4<f32>,
    // Corner radii already clamped to `min(half.x, half.y)`.
    @location(1) @interpolate(flat) radii: vec4<f32>,
    // Clamped texel-centre bounds `[lo.x + 0.5, lo.y + 0.5, hi.x + 0.5, hi.y + 0.5]`.
    @location(2) @interpolate(flat) uv_bounds: vec4<f32>,
    // Texel origin `lo_f` in `.xy` and source span `i.uv.zw` in `.zw`.
    @location(3) @interpolate(flat) uv_xform: vec4<f32>,
    @location(4) @interpolate(flat) clip: vec4<f32>,
    // Unpacked non-negative clip corner radii clamped to clip half-size (valid when `img_meta.y > 0.5`).
    @location(5) @interpolate(flat) clip_radii: vec4<f32>,
    // `.x` = `fill.a` (opacity), `.y` = `1.0` when `fade.w != 0u` (rounded clip active),
    // `.z` = `1.0` when `IMAGE_FLAG_OPAQUE` (bit 128) is set on `params.z`.
    @location(6) @interpolate(flat) img_meta: vec3<f32>,
    @location(7) @interpolate(flat) spatial_id: u32,
};

fn unpack_clip_radii_pos(w: u32) -> vec4<f32> {
    if (w == 0u) { return vec4<f32>(0.0); }
    if ((w & 0x60000000u) != 0x60000000u) {
        return vec4<f32>(bitcast<f32>(w));
    }
    let step = select(0.5, 2.0, (w & 0x10000000u) != 0u);
    return vec4<f32>(
        f32(w & 0x7fu),
        f32((w >> 7u) & 0x7fu),
        f32((w >> 14u) & 0x7fu),
        f32((w >> 21u) & 0x7fu),
    ) * step;
}

@vertex
fn vs(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = i.rect.xy - vec2<f32>(1.0);
    var hi = lo + (i.rect.zw + vec2<f32>(2.0));
    // Clip the axis-aligned quad against `i.clip` (±1 px AA apron); `fs` derives UVs from `i.pos.xy`.
    let clip_finite = all((bitcast<vec4<u32>>(i.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (i.clip.z <= i.clip.x || i.clip.w <= i.clip.y) {
            hi = lo;
        } else {
            lo = max(lo, i.clip.xy - vec2<f32>(1.0));
            hi = min(hi, i.clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let pb = bitcast<u32>(i.params.y);
    let has_sp = (pb & 0xFFF00000u) == 0x4B200000u && (pb & 0x000FFFF0u) != 0u;
    let raw_sid = (pb >> 4u) & 0xFFFFu;
    let sid = select(0u, raw_sid, has_sp && raw_sid < 256u);
    var sp_off = vec2<f32>(0.0);
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        sp_off = sn.offset;
        if (!(sn.opacity > 0.0)) {
            hi = lo;
        } else if (quad_finite) {
            let sn_clip_finite = all((bitcast<vec4<u32>>(sn.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
            let sp_off_finite = all((bitcast<vec2<u32>>(sp_off) & vec2<u32>(0x7F800000u)) < vec2<u32>(0x71000000u));
            if (sn_clip_finite && sp_off_finite) {
                if (sn.clip.z <= sn.clip.x || sn.clip.w <= sn.clip.y) {
                    hi = lo;
                } else {
                    lo = max(lo, sn.clip.xy - sp_off - vec2<f32>(1.0));
                    hi = min(hi, sn.clip.zw - sp_off + vec2<f32>(1.0));
                    if (hi.x <= lo.x || hi.y <= lo.y) {
                        hi = lo;
                    }
                }
            }
        }
    }
    var screen = select(lo, hi, corner > vec2<f32>(0.5));
    if (sid != 0u) {
        screen = screen + sp_off;
    }
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    let half = i.rect.zw * 0.5;
    let lo_i = vec2<i32>(i.uv.xy);
    let hi_i = max(lo_i + vec2<i32>(i.uv.zw) - vec2<i32>(1), lo_i);
    let lo_f = vec2<f32>(lo_i);
    let hi_f = vec2<f32>(hi_i);

    var clip_r = vec4<f32>(0.0);
    var has_clip_r = 0.0;
    if (i.fade.w != 0u) {
        let ch = max((i.clip.zw - i.clip.xy) * 0.5, vec2<f32>(0.0));
        clip_r = min(unpack_clip_radii_pos(i.fade.w), vec4<f32>(min(ch.x, ch.y)));
        has_clip_r = 1.0;
    }

    let is_opaque = select(0.0, 1.0, (u32(max(i.params.z, 0.0) + 0.5) & 128u) != 0u);

    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect_half = vec4<f32>(i.rect.xy, half);
    o.radii = min(i.radii, vec4<f32>(min(half.x, half.y)));
    o.uv_bounds = vec4<f32>(lo_f + vec2<f32>(0.5), hi_f + vec2<f32>(0.5));
    o.uv_xform = vec4<f32>(lo_f, i.uv.zw);
    o.clip = i.clip;
    o.clip_radii = clip_r;
    o.img_meta = vec3<f32>(i.fill.a, has_clip_r, is_opaque);
    o.spatial_id = sid;
    return o;
}

fn sd_rounded_clamped(p: vec2<f32>, half: vec2<f32>, radii: vec4<f32>) -> f32 {
    var r = radii.x;
    if (p.x > 0.0) {
        r = select(radii.y, radii.z, p.y > 0.0);
    } else {
        r = select(radii.x, radii.w, p.y > 0.0);
    }
    let q = abs(p) - half + vec2<f32>(r);
    if (q.x <= 0.0 && q.y <= 0.0) {
        return max(q.x, q.y) - r;
    }
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2<f32>(0.0))) - r;
}

fn srgb_encode(x: vec3<f32>) -> vec3<f32> {
    let v = clamp(x, vec3<f32>(0.0), vec3<f32>(1.0));
    return select(1.055 * pow(v, vec3<f32>(1.0 / 2.4)) - 0.055, v * 12.92, v <= vec3<f32>(0.0031308));
}

fn image_texel_srgb(t: vec2<i32>) -> vec4<f32> {
    if (g.pad.x > 0.5) {
        let e = textureLoad(images_plain, t, 0);
        if (e.a <= 0.0) {
            return vec4<f32>(0.0);
        }
        if (e.a >= 1.0) {
            return e;
        }
    }
    let c = textureLoad(images, t, 0);
    if (c.a <= 0.0) {
        return vec4<f32>(0.0);
    }
    let lin = select(c.rgb / c.a, c.rgb, c.a >= 1.0);
    return vec4<f32>(srgb_encode(lin) * c.a, c.a);
}

@fragment
fn fs(i: Out) -> @location(0) vec4<f32> {
    let screen_win = i.pos.xy + projection.xy;
    var screen = screen_win;
    var spatial_a = 1.0;
    if (i.spatial_id != 0u) {
        let sn = spatial.nodes[min(i.spatial_id, 255u)];
        spatial_a = sn.opacity;
        if (!(spatial_a > 0.0) || !(sn.clip.z > sn.clip.x && sn.clip.w > sn.clip.y)) {
            return vec4<f32>(0.0);
        }
        let sh = vec4<f32>(screen_win - sn.clip.xy, sn.clip.zw - screen_win);
        spatial_a *= clamp(sh.x + 0.5, 0.0, 1.0)
            * clamp(sh.y + 0.5, 0.0, 1.0)
            * clamp(sh.z + 0.5, 0.0, 1.0)
            * clamp(sh.w + 0.5, 0.0, 1.0);
        if (!(spatial_a > 0.0)) {
            return vec4<f32>(0.0);
        }
        screen = screen_win - sn.offset;
    }
    let d = sd_rounded_clamped(screen - (i.rect_half.xy + i.rect_half.zw), i.rect_half.zw, i.radii);
    let cov = clamp(0.5 - d, 0.0, 1.0);
    if (cov <= 0.0 || !(i.clip.z > i.clip.x && i.clip.w > i.clip.y)) {
        return vec4<f32>(0.0);
    }
    let hard = clamp(vec4<f32>(screen - i.clip.xy, i.clip.zw - screen) + vec4<f32>(0.5), vec4<f32>(0.0), vec4<f32>(1.0));
    var alpha = (hard.x * hard.y) * (hard.z * hard.w);
    if (i.img_meta.y > 0.5) {
        let ch = (i.clip.zw - i.clip.xy) * 0.5;
        alpha *= clamp(0.5 - sd_rounded_clamped(screen - i.clip.xy - ch, ch, i.clip_radii), 0.0, 1.0);
    }
    if (alpha <= 0.0) {
        return vec4<f32>(0.0);
    }
    // Match `shader.wgsl`'s `(screen - rect.xy) * uv.zw / rect.zw` operation order bit-for-bit.
    let uv_pos = (screen - i.rect_half.xy) * i.uv_xform.zw / (i.rect_half.zw * 2.0);
    var col: vec4<f32>;
    if (g.flags.x > 0.5) {
        if (i.img_meta.z > 0.5 && g.pad.x > 0.5) {
            // Verified opaque premultiplied sRGB image: 1 hardware bilinear tap via `images_plain`.
            let tex_dim = vec2<f32>(textureDimensions(images, 0));
            let sample_uv = clamp(i.uv_xform.xy + uv_pos, i.uv_bounds.xy, i.uv_bounds.zw) / tex_dim;
            col = textureSampleLevel(images_plain, image_sampler, sample_uv, 0.0);
        } else {
            // Translucent premultiplied sRGB (or backend without plain alias): 4-tap premul sRGB.
            let lo = vec2<i32>(i.uv_xform.xy);
            let hi = vec2<i32>(i.uv_bounds.zw - vec2<f32>(0.5));
            let local = uv_pos - vec2<f32>(0.5);
            let base = floor(local);
            let f = local - base;
            let t0 = clamp(lo + vec2<i32>(base), lo, hi);
            let t1 = clamp(lo + vec2<i32>(base) + vec2<i32>(1, 1), lo, hi);
            col = mix(
                mix(image_texel_srgb(t0), image_texel_srgb(vec2<i32>(t1.x, t0.y)), f.x),
                mix(image_texel_srgb(vec2<i32>(t0.x, t1.y)), image_texel_srgb(t1), f.x),
                f.y,
            );
        }
    } else {
        let tex_dim = vec2<f32>(textureDimensions(images, 0));
        let sample_uv = clamp(i.uv_xform.xy + uv_pos, i.uv_bounds.xy, i.uv_bounds.zw) / tex_dim;
        col = textureSampleLevel(images, image_sampler, sample_uv, 0.0);
    }
    return ((col * (i.img_meta.x * cov)) * alpha) * spatial_a;
}
"""

comptime RECT_OPAQUE = """// Ultra-tiny vertex + fragment shader for integer-aligned, fully opaque (`fill.a == 1.0`),
// unrounded (`radii == 0`), borderless (`border == 0`, `params.x == 0`), non-feathered
// (`params.z == 0`), plain (`uv == 0`), hard-clipped (`fade == 0`) `Kind::Rect` instances drawn
// with `blend: None` (write-only 4 B/px instead of 8 B/px RMW).
//
// Shares the uber pipeline layout (group 0) and vertex layout (`UBER_VERTEX_ATTRS`) so switching
// pipelines within a frame pass needs zero bind-group or vertex-buffer changes. Emits the exact
// integer intersection `rect ∩ clip` with zero ±1 px AA apron so every rasterized fragment has
// coverage 1.0 and clip alpha 1.0, matching `shader.wgsl`'s output (`i.fill`) bit-for-bit.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(3) var<uniform> projection: vec4<f32>;
@group(0) @binding(7) var<uniform> spatial: SpatialTable;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(2) fill: vec4<f32>,
    @location(4) params: vec4<f32>,
    @location(6) clip: vec4<f32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    @location(0) @interpolate(flat) fill: vec4<f32>,
};

@vertex
fn vs(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let pb = bitcast<u32>(i.params.y);
    let has_sp = (pb & 0xFFF00000u) == 0x4B200000u && (pb & 0x000FFFF0u) != 0u;
    let raw_sid = (pb >> 4u) & 0xFFFFu;
    let sid = select(0u, raw_sid, has_sp && raw_sid < 256u);
    var lo_w = max(i.rect.xy, i.clip.xy);
    var hi_w = min(i.rect.xy + i.rect.zw, i.clip.zw);
    var empty = i.clip.z <= i.clip.x || i.clip.w <= i.clip.y;
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        lo_w = max(lo_w + sn.offset, sn.clip.xy);
        hi_w = min(hi_w + sn.offset, sn.clip.zw);
        empty = empty || sn.clip.z <= sn.clip.x || sn.clip.w <= sn.clip.y || !(sn.opacity > 0.0);
    }
    var lo = max(lo_w - projection.xy, vec2<f32>(0.0));
    var hi = min(hi_w - projection.xy, ceil(size_px));
    if (empty || hi.x <= lo.x || hi.y <= lo.y || size_px.x <= 0.0 || size_px.y <= 0.0) {
        hi = lo;
    }
    let local = select(lo, hi, corner > vec2<f32>(0.5));
    let safe_size = max(size_px, vec2<f32>(1.0));
    var o: Out;
    o.pos = vec4<f32>(local.x / safe_size.x * 2.0 - 1.0, 1.0 - local.y / safe_size.y * 2.0, 0.0, 1.0);
    o.fill = i.fill;
    return o;
}

@fragment
fn fs(i: Out) -> @location(0) vec4<f32> {
    return i.fill;
}
"""

comptime RECT_FAST = """// Dedicated vertex + fragment shader for plain solid and circular-rounded `Kind::Rect` instances
// (with optional uniform border, optional feather `params.z`, and banded border rings `uv.z < 0`),
// excluding slanted rects, continuous superellipse corners (`radii < 0`), per-side border widths,
// soft clip fades, and rounded clip masks (`fade != 0`).
//
// Shares the uber pipeline layout (group 0) and vertex layout (`UBER_VERTEX_ATTRS`) so switching
// pipelines within a frame pass needs zero bind-group or vertex-buffer changes. Drops `sd_slanted`,
// `sd_continuous` (`atan2`), per-side inner SDF, `clip_alpha_stops` loops, `unpack_f16x2`, and all
// other primitive kinds while matching `shader.wgsl` (including `border_over` and direct-byte
// `flat_fill` rounding) bit-for-bit.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(3) var<uniform> projection: vec4<f32>;
@group(0) @binding(7) var<uniform> spatial: SpatialTable;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) radii: vec4<f32>,
    @location(2) fill: vec4<f32>,
    @location(3) border: vec4<f32>,
    @location(4) params: vec4<f32>,
    @location(5) uv: vec4<f32>,
    @location(6) clip: vec4<f32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `center` (`rect.xy + half`) in `.xy` and `half` (`rect.zw * 0.5`) in `.zw`.
    @location(0) @interpolate(flat) center_half: vec4<f32>,
    // Non-negative circular corner radii clamped to `min(half.x, half.y)`.
    @location(1) @interpolate(flat) radii: vec4<f32>,
    @location(2) @interpolate(flat) fill: vec4<f32>,
    @location(3) @interpolate(flat) border: vec4<f32>,
    // `.x` = `bw`, `.y` = `1.0` when `any(i.radii != 0)` before clamping (`border_over` `shrink`),
    // `.z` = `max(params.z, 0.5) * 2.0` (`soft * 2.0`), `.w` = `clamp(params.w, 1e-6, 1.0)`.
    @location(4) @interpolate(flat) params: vec4<f32>,
    @location(5) @interpolate(flat) clip: vec4<f32>,
};

@vertex
fn vs(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    let pb = bitcast<u32>(i.params.y);
    let has_sp = (pb & 0xFFF00000u) == 0x4B200000u && (pb & 0x000FFFF0u) != 0u;
    let raw_sid = (pb >> 4u) & 0xFFFFu;
    let sid = select(0u, raw_sid, has_sp && raw_sid < 256u);
    var rect_xy = i.rect.xy;
    var eff_clip = i.clip;
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        rect_xy = rect_xy + sn.offset;
        let shifted_clip = vec4<f32>(
            select(i.clip.x, i.clip.x + sn.offset.x, abs(i.clip.x) < 1.0e6),
            select(i.clip.y, i.clip.y + sn.offset.y, abs(i.clip.y) < 1.0e6),
            select(i.clip.z, i.clip.z + sn.offset.x, abs(i.clip.z) < 1.0e6),
            select(i.clip.w, i.clip.w + sn.offset.y, abs(i.clip.w) < 1.0e6),
        );
        eff_clip = vec4<f32>(max(shifted_clip.xy, sn.clip.xy), min(shifted_clip.zw, sn.clip.zw));
        if (!(sn.opacity > 0.0)) {
            eff_clip = vec4<f32>(0.0);
        }
    }
    let grow = 1.0 + i.params.z * 2.0;
    var lo = rect_xy - vec2<f32>(grow);
    var hi = lo + (i.rect.zw + vec2<f32>(2.0 * grow));
    if (i.uv.z < 0.0) {
        lo = max(lo, rect_xy + i.uv.xy);
        hi = max(min(hi, rect_xy + vec2<f32>(-i.uv.z, i.uv.w)), lo);
    }
    let clip_finite = all((bitcast<vec4<u32>>(eff_clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (eff_clip.z <= eff_clip.x || eff_clip.w <= eff_clip.y) {
            hi = lo;
        } else {
            lo = max(lo, eff_clip.xy - vec2<f32>(1.0));
            hi = min(hi, eff_clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let screen = select(lo, hi, corner > vec2<f32>(0.5));
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    let half = i.rect.zw * 0.5;
    let shrink = select(0.0, 1.0, any(i.radii != vec4<f32>(0.0)));
    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.center_half = vec4<f32>(rect_xy + half, half);
    o.radii = min(i.radii, vec4<f32>(min(half.x, half.y)));
    o.fill = i.fill;
    o.border = i.border;
    o.params = vec4<f32>(i.params.x, shrink, max(i.params.z, 0.5) * 2.0, clamp(i.params.w, 1e-6, 1.0));
    o.clip = eff_clip;
    return o;
}

fn sd_rounded_fast(p: vec2<f32>, half: vec2<f32>, radii: vec4<f32>) -> f32 {
    var r = radii.x;
    if (p.x > 0.0) {
        r = select(radii.y, radii.z, p.y > 0.0);
    } else {
        r = select(radii.x, radii.w, p.y > 0.0);
    }
    let q = abs(p) - half + vec2<f32>(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2<f32>(0.0))) - r;
}

@fragment
fn fs(i: Out) -> @location(0) vec4<f32> {
    let screen = i.pos.xy + projection.xy;
    var clip_a = 0.0;
    if (i.clip.z > i.clip.x && i.clip.w > i.clip.y) {
        let hard = vec4<f32>(screen - i.clip.xy, i.clip.zw - screen);
        clip_a = clamp(hard.x + 0.5, 0.0, 1.0)
            * clamp(hard.y + 0.5, 0.0, 1.0)
            * clamp(hard.z + 0.5, 0.0, 1.0)
            * clamp(hard.w + 0.5, 0.0, 1.0);
    }
    if (clip_a <= 0.0) {
        return vec4<f32>(0.0);
    }
    let d = sd_rounded_fast(screen - i.center_half.xy, i.center_half.zw, i.radii);
    let soft2 = i.params.z;
    let bw = i.params.x;
    var col: vec4<f32>;
    if (bw > 0.0) {
        let cov = clamp(0.5 - d / soft2, 0.0, 1.0);
        let ring = max(cov - clamp(0.5 - (d + bw) / soft2, 0.0, 1.0), 0.0);
        let hide = clamp(i.border.a / i.params.w, 0.0, 1.0);
        let under = clamp(0.5 - (d + select(0.0, bw * 0.5, i.params.y > 0.5 && hide > 0.999)) / soft2, 0.0, 1.0);
        col = i.border * ring + i.fill * (under * (1.0 - hide * ring));
    } else {
        col = i.fill * clamp(0.5 - d / soft2, 0.0, 1.0);
    }
    let source = col * clip_a;
    if (g.flags.y > 0.5 && projection.z == 0.0 && bw == 0.0 && i.fill.a > 0.0 && i.fill.a < 1.0) {
        return round(clamp(source, vec4<f32>(0.0), vec4<f32>(1.0)) * 255.0) / 255.0;
    }
    return source;
}
"""

comptime GLYPH_COMPACT = """// Specialized 24 B compact gray-glyph vertex + fragment shader (`128 B -> 24 B` per glyph).
//
// Appended after `clip.wgsl` (`uber_wgsl::glyph_compact()`) so scroll-faded and rounded-clip
// glyphs (`fade != [0; 4]`) share the canonical `clip_alpha_stops` maths bit-for-bit while plain
// rectangular clips (`fade == [0; 4]`) fast-path past `clip_alpha_stops` with zero divergence.
//
// Shares the uber pipeline's group 0 bind layout (Globals @ binding 0, glyph atlas @ binding 1,
// projection @ binding 3) so switching between uber/pinned pipelines and the compact gray-glyph
// pipeline inside a frame pass requires zero group-0 rebinds. Deduplicated per-run style entries
// (`fill`, `clip`, `fade`, `gamma_and_pad`) live in a 4 KiB (`64 * 64 B`) dynamic uniform block
// at group 1 binding 0 — strictly under the 16 KiB WebGL2 / GLES 3.0 `MAX_UNIFORM_BLOCK_SIZE`
// floor and using zero vertex-stage storage buffers for full cross-backend parity (DX12, Metal,
// Vulkan, OpenGL/GLES3, WebGPU, and WebGL2).

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

struct CompactGlyphStyle {
    fill: vec4<f32>,
    clip: vec4<f32>,
    fade: vec4<u32>,
    gamma_and_pad: vec4<f32>,
};

struct CompactStyleBlock {
    styles: array<CompactGlyphStyle, 64>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var atlas: texture_2d<f32>;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(7) var<uniform> spatial: SpatialTable;
@group(1) @binding(0) var<uniform> style_block: CompactStyleBlock;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) uv_origin: vec2<u32>,
    @location(2) style_index: u32,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `rect.xy` in `.xy` and exact integer atlas texel origin `uv_origin` in `.zw`.
    @location(0) @interpolate(flat) rect_uv: vec4<f32>,
    @location(1) @interpolate(flat) fill: vec4<f32>,
    @location(2) @interpolate(flat) clip: vec4<f32>,
    @location(3) @interpolate(flat) gamma: f32,
    @location(4) @interpolate(flat) fade: vec4<u32>,
    @location(5) @interpolate(flat) spatial_id: u32,
};

@vertex
fn vs_glyph_compact(i: In) -> Out {
    let style_idx = i.style_index & 0xFFu;
    let raw_sid = (i.style_index >> 8u) & 0xFFFFu;
    let sid = select(0u, raw_sid, raw_sid < 256u);
    let style = style_block.styles[min(style_idx, 63u)];
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = i.rect.xy;
    var hi = lo + i.rect.zw;
    // Match `shader.wgsl`'s `base_vs` axis-aligned clip clamp (±1 px AA apron).
    let clip_finite = all((bitcast<vec4<u32>>(style.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (style.clip.z <= style.clip.x || style.clip.w <= style.clip.y) {
            hi = lo;
        } else {
            lo = max(lo, style.clip.xy - vec2<f32>(1.0));
            hi = min(hi, style.clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    var sp_off = vec2<f32>(0.0);
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        sp_off = sn.offset;
        if (!(sn.opacity > 0.0)) {
            hi = lo;
        } else if (quad_finite) {
            let sn_clip_finite = all((bitcast<vec4<u32>>(sn.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
            let sp_off_finite = all((bitcast<vec2<u32>>(sp_off) & vec2<u32>(0x7F800000u)) < vec2<u32>(0x71000000u));
            if (sn_clip_finite && sp_off_finite) {
                if (sn.clip.z <= sn.clip.x || sn.clip.w <= sn.clip.y) {
                    hi = lo;
                } else {
                    lo = max(lo, sn.clip.xy - sp_off - vec2<f32>(1.0));
                    hi = min(hi, sn.clip.zw - sp_off + vec2<f32>(1.0));
                    if (hi.x <= lo.x || hi.y <= lo.y) {
                        hi = lo;
                    }
                }
            }
        }
    }
    var screen = select(lo, hi, corner > vec2<f32>(0.5));
    if (sid != 0u) {
        screen = screen + sp_off;
    }
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect_uv = vec4<f32>(i.rect.xy, vec2<f32>(i.uv_origin));
    o.fill = style.fill;
    o.clip = style.clip;
    o.gamma = style.gamma_and_pad.x;
    o.fade = style.fade;
    o.spatial_id = sid;
    return o;
}

fn eval_spatial(sid: u32, screen_win: vec2<f32>) -> vec3<f32> {
    var cur = min(sid, 255u);
    let sn0 = spatial.nodes[cur];
    let sp_off = sn0.offset;
    var spatial_a = sn0.opacity;
    if (!(spatial_a > 0.0)) {
        return vec3<f32>(sp_off, 0.0);
    }
    for (var depth = 0u; depth < 4u; depth = depth + 1u) {
        let sn = spatial.nodes[cur];
        if ((sn.sp_meta & 3u) != 0u || (sn.fade.x | sn.fade.y | sn.fade.z | sn.fade.w) != 0u) {
            spatial_a *= clip_alpha_stops(screen_win, sn.clip, sn.fade, g.flags.zw);
        } else if (sn.clip.z > sn.clip.x && sn.clip.w > sn.clip.y) {
            let hard = vec4<f32>(screen_win - sn.clip.xy, sn.clip.zw - screen_win);
            spatial_a *= clamp(hard.x + 0.5, 0.0, 1.0)
                * clamp(hard.y + 0.5, 0.0, 1.0)
                * clamp(hard.z + 0.5, 0.0, 1.0)
                * clamp(hard.w + 0.5, 0.0, 1.0);
        } else {
            return vec3<f32>(sp_off, 0.0);
        }
        if (!(spatial_a > 0.0)) {
            return vec3<f32>(sp_off, 0.0);
        }
        let parent = (sn.sp_meta >> 8u) & 0xFFu;
        if (parent == 0u) {
            break;
        }
        cur = parent;
    }
    return vec3<f32>(sp_off, spatial_a);
}

fn compact_clip_alpha(screen: vec2<f32>, clip: vec4<f32>, fade: vec4<u32>) -> f32 {
    if ((fade.x | fade.y | fade.z | fade.w) == 0u) {
        if (clip.z > clip.x && clip.w > clip.y) {
            let hard = vec4<f32>(screen - clip.xy, clip.zw - screen);
            return clamp(hard.x + 0.5, 0.0, 1.0)
                * clamp(hard.y + 0.5, 0.0, 1.0)
                * clamp(hard.z + 0.5, 0.0, 1.0)
                * clamp(hard.w + 0.5, 0.0, 1.0);
        }
        return 0.0;
    }
    return clip_alpha_stops(screen, clip, fade, g.flags.zw);
}

@fragment
fn fs_glyph_compact(i: Out) -> @location(0) vec4<f32> {
    let screen_win = i.pos.xy + projection.xy;
    var screen = screen_win;
    var spatial_a = 1.0;
    if (i.spatial_id != 0u) {
        let sp = eval_spatial(i.spatial_id, screen_win);
        spatial_a = sp.z;
        if (!(spatial_a > 0.0)) {
            return vec4<f32>(0.0);
        }
        screen = screen_win - sp.xy;
    }
    let texel = vec2<i32>(i.rect_uv.zw + floor(screen - i.rect_uv.xy));
    let cov = textureLoad(atlas, texel, 0).r;
    var cov_g = cov;
    if (i.gamma != 1.0) {
        cov_g = pow(cov, i.gamma);
    }
    let col = i.fill * cov_g;
    let source = col * compact_clip_alpha(screen, i.clip, i.fade) * spatial_a;
    if (g.flags.y > 0.5 && projection.z == 0.0) {
        return round(clamp(source, vec4<f32>(0.0), vec4<f32>(1.0)) * 255.0) / 255.0;
    }
    return source;
}

// Lazy single-source grayscale fallback for packed 3-texel LCD atlas runs when drawn onto a
// non-LCD target (for example after `set_format` or `add_format` without an intervening `prepare`).
@fragment
fn fs_glyph_compact_lcd_gray(i: Out) -> @location(0) vec4<f32> {
    let screen_win = i.pos.xy + projection.xy;
    var screen = screen_win;
    var spatial_a = 1.0;
    if (i.spatial_id != 0u) {
        let sp = eval_spatial(i.spatial_id, screen_win);
        spatial_a = sp.z;
        if (!(spatial_a > 0.0)) {
            return vec4<f32>(0.0);
        }
        screen = screen_win - sp.xy;
    }
    let p = floor(screen - i.rect_uv.xy);
    let t = vec2<i32>(i.rect_uv.zw) + vec2<i32>(i32(p.x) * 3, i32(p.y));
    let c = vec3<f32>(
        textureLoad(atlas, t, 0).r,
        textureLoad(atlas, t + vec2<i32>(1, 0), 0).r,
        textureLoad(atlas, t + vec2<i32>(2, 0), 0).r,
    );
    let cov = (c.x + c.y + c.z) / 3.0;
    var cov_g = cov;
    if (i.gamma != 1.0) {
        cov_g = pow(cov, i.gamma);
    }
    return (i.fill * cov_g) * compact_clip_alpha(screen, i.clip, i.fade) * spatial_a;
}
"""

comptime GLYPH_COMPACT_UNFADED = """// Standalone SIMD32-friendly 24 B compact gray-glyph vertex + fragment shader for plain
// rectangular-clip runs (`fade == [0; 4]` on every glyph in the run).
//
// Omits `clip.wgsl` (`clip_alpha_stops`) and `@location(4) fade` so DX12 FXC compiles to a tiny
// fragment shader (~2 KB DXBC, ~30 instructions, 2-3 temp registers -> SIMD32 on Intel HD 630 &
// Iris Xe) while remaining 0-LSB bit-identical to `glyph_compact.wgsl`'s `fade == [0; 4]` fast
// path. Shares the exact same group 0 uber bind layout, group 1 dynamic 4 KiB `CompactStyleBlock`
// uniform, and `24 B` `CompactGlyphInstance` vertex buffer as `glyph_compact.wgsl`.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

struct CompactGlyphStyle {
    fill: vec4<f32>,
    clip: vec4<f32>,
    fade: vec4<u32>,
    gamma_and_pad: vec4<f32>,
};

struct CompactStyleBlock {
    styles: array<CompactGlyphStyle, 64>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var atlas: texture_2d<f32>;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(7) var<uniform> spatial: SpatialTable;
@group(1) @binding(0) var<uniform> style_block: CompactStyleBlock;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) uv_origin: vec2<u32>,
    @location(2) style_index: u32,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `rect.xy` in `.xy` and exact integer atlas texel origin `uv_origin` in `.zw`.
    @location(0) @interpolate(flat) rect_uv: vec4<f32>,
    @location(1) @interpolate(flat) fill: vec4<f32>,
    @location(2) @interpolate(flat) clip: vec4<f32>,
    @location(3) @interpolate(flat) gamma: f32,
};

@vertex
fn vs_glyph_compact_unfaded(i: In) -> Out {
    let style_idx = i.style_index & 0xFFu;
    let raw_sid = (i.style_index >> 8u) & 0xFFFFu;
    let sid = select(0u, raw_sid, raw_sid < 256u);
    let style = style_block.styles[min(style_idx, 63u)];
    var rect_xy = i.rect.xy;
    var eff_clip = style.clip;
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        rect_xy = rect_xy + sn.offset;
        let shifted_clip = vec4<f32>(
            select(style.clip.x, style.clip.x + sn.offset.x, abs(style.clip.x) < 1.0e6),
            select(style.clip.y, style.clip.y + sn.offset.y, abs(style.clip.y) < 1.0e6),
            select(style.clip.z, style.clip.z + sn.offset.x, abs(style.clip.z) < 1.0e6),
            select(style.clip.w, style.clip.w + sn.offset.y, abs(style.clip.w) < 1.0e6),
        );
        eff_clip = vec4<f32>(max(shifted_clip.xy, sn.clip.xy), min(shifted_clip.zw, sn.clip.zw));
        if (!(sn.opacity > 0.0)) {
            eff_clip = vec4<f32>(0.0);
        }
    }
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = rect_xy;
    var hi = lo + i.rect.zw;
    // Match `shader.wgsl`'s `base_vs` axis-aligned clip clamp (±1 px AA apron).
    let clip_finite = all((bitcast<vec4<u32>>(eff_clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (eff_clip.z <= eff_clip.x || eff_clip.w <= eff_clip.y) {
            hi = lo;
        } else {
            lo = max(lo, eff_clip.xy - vec2<f32>(1.0));
            hi = min(hi, eff_clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let screen = select(lo, hi, corner > vec2<f32>(0.5));
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect_uv = vec4<f32>(rect_xy, vec2<f32>(i.uv_origin));
    o.fill = style.fill;
    o.clip = eff_clip;
    o.gamma = style.gamma_and_pad.x;
    return o;
}

fn compact_hard_clip_alpha(screen: vec2<f32>, clip: vec4<f32>) -> f32 {
    if (clip.z > clip.x && clip.w > clip.y) {
        let hard = vec4<f32>(screen - clip.xy, clip.zw - screen);
        return clamp(hard.x + 0.5, 0.0, 1.0)
            * clamp(hard.y + 0.5, 0.0, 1.0)
            * clamp(hard.z + 0.5, 0.0, 1.0)
            * clamp(hard.w + 0.5, 0.0, 1.0);
    }
    return 0.0;
}

@fragment
fn fs_glyph_compact_unfaded(i: Out) -> @location(0) vec4<f32> {
    let screen = i.pos.xy + projection.xy;
    let texel = vec2<i32>(i.rect_uv.zw + floor(screen - i.rect_uv.xy));
    let cov = textureLoad(atlas, texel, 0).r;
    var cov_g = cov;
    if (i.gamma != 1.0) {
        cov_g = pow(cov, i.gamma);
    }
    let col = i.fill * cov_g;
    let source = col * compact_hard_clip_alpha(screen, i.clip);
    if (g.flags.y > 0.5 && projection.z == 0.0) {
        return round(clamp(source, vec4<f32>(0.0), vec4<f32>(1.0)) * 255.0) / 255.0;
    }
    return source;
}
"""

comptime GLYPH_COMPACT_LCD = """// Specialized 24 B compact subpixel LCD atlas glyph shader (`128 B -> 24 B` per glyph).
//
// Assembled by `uber_wgsl::glyph_compact_lcd()` with `enable dual_source_blending;` and `clip.wgsl`
// prepended ahead of this body. Shares the exact same group 0 bind layout, group 1 dynamic 4 KiB
// `CompactStyleBlock` uniform, and `24 B` `CompactGlyphInstance` vertex buffer as
// `glyph_compact.wgsl`, emitting dual-source `SRC1_COLOR` channel coverage for ClearType /
// Windfoil `lcd_mask` atlas runs with zero `outline.wgsl` curve loops and zero non-glyph kinds.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

struct CompactGlyphStyle {
    fill: vec4<f32>,
    clip: vec4<f32>,
    fade: vec4<u32>,
    gamma_and_pad: vec4<f32>,
};

struct CompactStyleBlock {
    styles: array<CompactGlyphStyle, 64>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var atlas: texture_2d<f32>;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(7) var<uniform> spatial: SpatialTable;
@group(1) @binding(0) var<uniform> style_block: CompactStyleBlock;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) uv_origin: vec2<u32>,
    @location(2) style_index: u32,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `rect.xy` in `.xy` and exact integer atlas texel origin `uv_origin` in `.zw`.
    @location(0) @interpolate(flat) rect_uv: vec4<f32>,
    @location(1) @interpolate(flat) fill: vec4<f32>,
    @location(2) @interpolate(flat) clip: vec4<f32>,
    @location(3) @interpolate(flat) gamma: f32,
    @location(4) @interpolate(flat) fade: vec4<u32>,
    @location(5) @interpolate(flat) spatial_id: u32,
};

struct DualOut {
    @location(0) @blend_src(0) color: vec4<f32>,
    @location(0) @blend_src(1) blend: vec4<f32>,
};

@vertex
fn vs_glyph_compact_lcd(i: In) -> Out {
    let style_idx = i.style_index & 0xFFu;
    let raw_sid = (i.style_index >> 8u) & 0xFFFFu;
    let sid = select(0u, raw_sid, raw_sid < 256u);
    let style = style_block.styles[min(style_idx, 63u)];
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = i.rect.xy;
    var hi = lo + i.rect.zw;
    // Match `shader.wgsl`'s `base_vs` axis-aligned clip clamp (±1 px AA apron).
    let clip_finite = all((bitcast<vec4<u32>>(style.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (style.clip.z <= style.clip.x || style.clip.w <= style.clip.y) {
            hi = lo;
        } else {
            lo = max(lo, style.clip.xy - vec2<f32>(1.0));
            hi = min(hi, style.clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    var sp_off = vec2<f32>(0.0);
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        sp_off = sn.offset;
        if (!(sn.opacity > 0.0)) {
            hi = lo;
        } else if (quad_finite) {
            let sn_clip_finite = all((bitcast<vec4<u32>>(sn.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
            let sp_off_finite = all((bitcast<vec2<u32>>(sp_off) & vec2<u32>(0x7F800000u)) < vec2<u32>(0x71000000u));
            if (sn_clip_finite && sp_off_finite) {
                if (sn.clip.z <= sn.clip.x || sn.clip.w <= sn.clip.y) {
                    hi = lo;
                } else {
                    lo = max(lo, sn.clip.xy - sp_off - vec2<f32>(1.0));
                    hi = min(hi, sn.clip.zw - sp_off + vec2<f32>(1.0));
                    if (hi.x <= lo.x || hi.y <= lo.y) {
                        hi = lo;
                    }
                }
            }
        }
    }
    var screen = select(lo, hi, corner > vec2<f32>(0.5));
    if (sid != 0u) {
        screen = screen + sp_off;
    }
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect_uv = vec4<f32>(i.rect.xy, vec2<f32>(i.uv_origin));
    o.fill = style.fill;
    o.clip = style.clip;
    o.gamma = style.gamma_and_pad.x;
    o.fade = style.fade;
    o.spatial_id = sid;
    return o;
}

fn eval_spatial(sid: u32, screen_win: vec2<f32>) -> vec3<f32> {
    var cur = min(sid, 255u);
    let sn0 = spatial.nodes[cur];
    let sp_off = sn0.offset;
    var spatial_a = sn0.opacity;
    if (!(spatial_a > 0.0)) {
        return vec3<f32>(sp_off, 0.0);
    }
    for (var depth = 0u; depth < 4u; depth = depth + 1u) {
        let sn = spatial.nodes[cur];
        if ((sn.sp_meta & 3u) != 0u || (sn.fade.x | sn.fade.y | sn.fade.z | sn.fade.w) != 0u) {
            spatial_a *= clip_alpha_stops(screen_win, sn.clip, sn.fade, g.flags.zw);
        } else if (sn.clip.z > sn.clip.x && sn.clip.w > sn.clip.y) {
            let hard = vec4<f32>(screen_win - sn.clip.xy, sn.clip.zw - screen_win);
            spatial_a *= clamp(hard.x + 0.5, 0.0, 1.0)
                * clamp(hard.y + 0.5, 0.0, 1.0)
                * clamp(hard.z + 0.5, 0.0, 1.0)
                * clamp(hard.w + 0.5, 0.0, 1.0);
        } else {
            return vec3<f32>(sp_off, 0.0);
        }
        if (!(spatial_a > 0.0)) {
            return vec3<f32>(sp_off, 0.0);
        }
        let parent = (sn.sp_meta >> 8u) & 0xFFu;
        if (parent == 0u) {
            break;
        }
        cur = parent;
    }
    return vec3<f32>(sp_off, spatial_a);
}

fn compact_lcd_clip_alpha(screen: vec2<f32>, clip: vec4<f32>, fade: vec4<u32>) -> f32 {
    if ((fade.x | fade.y | fade.z | fade.w) == 0u) {
        if (clip.z > clip.x && clip.w > clip.y) {
            let hard = vec4<f32>(screen - clip.xy, clip.zw - screen);
            return clamp(hard.x + 0.5, 0.0, 1.0)
                * clamp(hard.y + 0.5, 0.0, 1.0)
                * clamp(hard.z + 0.5, 0.0, 1.0)
                * clamp(hard.w + 0.5, 0.0, 1.0);
        }
        return 0.0;
    }
    return clip_alpha_stops(screen, clip, fade, g.flags.zw);
}

@fragment
fn fs_glyph_compact_lcd(i: Out) -> DualOut {
    let screen_win = i.pos.xy + projection.xy;
    var screen = screen_win;
    var spatial_a = 1.0;
    if (i.spatial_id != 0u) {
        let sp = eval_spatial(i.spatial_id, screen_win);
        spatial_a = sp.z;
        if (!(spatial_a > 0.0)) {
            return DualOut(vec4<f32>(0.0), vec4<f32>(0.0));
        }
        screen = screen_win - sp.xy;
    }
    let p = floor(screen - i.rect_uv.xy);
    let t = vec2<i32>(i.rect_uv.zw) + vec2<i32>(i32(p.x) * 3, i32(p.y));
    let cov = vec3<f32>(
        textureLoad(atlas, t, 0).r,
        textureLoad(atlas, t + vec2<i32>(1, 0), 0).r,
        textureLoad(atlas, t + vec2<i32>(2, 0), 0).r,
    );
    let raw_mean = (cov.x + cov.y + cov.z) / 3.0;
    var mean = raw_mean;
    if (i.gamma != 1.0) {
        mean = pow(raw_mean, i.gamma);
    }
    if (mean < 1.0e-5) {
        return DualOut(vec4<f32>(0.0), vec4<f32>(0.0));
    }
    var cov_g = cov;
    if (i.gamma != 1.0) {
        cov_g = pow(cov, vec3<f32>(i.gamma));
    }
    // Match `shader.wgsl` + `variant.rs` `DUAL_ENTRY` operation-for-operation so f32 rounding
    // stays 0-LSB bit-identical to the monolithic dual-source uber shader.
    let col = i.fill * mean;
    let c = col * compact_lcd_clip_alpha(screen, i.clip, i.fade) * spatial_a;
    let k = cov_g / mean;
    return DualOut(vec4<f32>(c.rgb * k, c.a), vec4<f32>(c.a * k, c.a));
}
"""

comptime GLYPH_COMPACT_LCD_UNFADED = """// Standalone SIMD32-friendly 24 B compact subpixel LCD atlas glyph shader for plain
// rectangular-clip runs (`fade == [0; 4]` on every glyph in the run).
//
// Assembled by `uber_wgsl::glyph_compact_lcd_unfaded()` with `enable dual_source_blending;`
// prepended and WITHOUT `clip.wgsl`, omitting `clip_alpha_stops` and `@location(4) fade`.
// Preserves the exact 4-edge hard clip product and dual-source `(c.rgb * k, c.a)` /
// `(c.a * k, c.a)` operation order so f32 rounding stays 0-LSB bit-identical to
// `glyph_compact_lcd.wgsl` and the monolithic dual-source uber shader.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

struct CompactGlyphStyle {
    fill: vec4<f32>,
    clip: vec4<f32>,
    fade: vec4<u32>,
    gamma_and_pad: vec4<f32>,
};

struct CompactStyleBlock {
    styles: array<CompactGlyphStyle, 64>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var atlas: texture_2d<f32>;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(7) var<uniform> spatial: SpatialTable;
@group(1) @binding(0) var<uniform> style_block: CompactStyleBlock;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) uv_origin: vec2<u32>,
    @location(2) style_index: u32,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `rect.xy` in `.xy` and exact integer atlas texel origin `uv_origin` in `.zw`.
    @location(0) @interpolate(flat) rect_uv: vec4<f32>,
    @location(1) @interpolate(flat) fill: vec4<f32>,
    @location(2) @interpolate(flat) clip: vec4<f32>,
    @location(3) @interpolate(flat) gamma: f32,
};

struct DualOut {
    @location(0) @blend_src(0) color: vec4<f32>,
    @location(0) @blend_src(1) blend: vec4<f32>,
};

@vertex
fn vs_glyph_compact_lcd_unfaded(i: In) -> Out {
    let style_idx = i.style_index & 0xFFu;
    let raw_sid = (i.style_index >> 8u) & 0xFFFFu;
    let sid = select(0u, raw_sid, raw_sid < 256u);
    let style = style_block.styles[min(style_idx, 63u)];
    var rect_xy = i.rect.xy;
    var eff_clip = style.clip;
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        rect_xy = rect_xy + sn.offset;
        let shifted_clip = vec4<f32>(
            select(style.clip.x, style.clip.x + sn.offset.x, abs(style.clip.x) < 1.0e6),
            select(style.clip.y, style.clip.y + sn.offset.y, abs(style.clip.y) < 1.0e6),
            select(style.clip.z, style.clip.z + sn.offset.x, abs(style.clip.z) < 1.0e6),
            select(style.clip.w, style.clip.w + sn.offset.y, abs(style.clip.w) < 1.0e6),
        );
        eff_clip = vec4<f32>(max(shifted_clip.xy, sn.clip.xy), min(shifted_clip.zw, sn.clip.zw));
        if (!(sn.opacity > 0.0)) {
            eff_clip = vec4<f32>(0.0);
        }
    }
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = rect_xy;
    var hi = lo + i.rect.zw;
    // Match `shader.wgsl`'s `base_vs` axis-aligned clip clamp (±1 px AA apron).
    let clip_finite = all((bitcast<vec4<u32>>(eff_clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (eff_clip.z <= eff_clip.x || eff_clip.w <= eff_clip.y) {
            hi = lo;
        } else {
            lo = max(lo, eff_clip.xy - vec2<f32>(1.0));
            hi = min(hi, eff_clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let screen = select(lo, hi, corner > vec2<f32>(0.5));
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect_uv = vec4<f32>(rect_xy, vec2<f32>(i.uv_origin));
    o.fill = style.fill;
    o.clip = eff_clip;
    o.gamma = style.gamma_and_pad.x;
    return o;
}

fn compact_lcd_hard_clip_alpha(screen: vec2<f32>, clip: vec4<f32>) -> f32 {
    if (clip.z > clip.x && clip.w > clip.y) {
        let hard = vec4<f32>(screen - clip.xy, clip.zw - screen);
        return clamp(hard.x + 0.5, 0.0, 1.0)
            * clamp(hard.y + 0.5, 0.0, 1.0)
            * clamp(hard.z + 0.5, 0.0, 1.0)
            * clamp(hard.w + 0.5, 0.0, 1.0);
    }
    return 0.0;
}

@fragment
fn fs_glyph_compact_lcd_unfaded(i: Out) -> DualOut {
    let screen = i.pos.xy + projection.xy;
    let p = floor(screen - i.rect_uv.xy);
    let t = vec2<i32>(i.rect_uv.zw) + vec2<i32>(i32(p.x) * 3, i32(p.y));
    let cov = vec3<f32>(
        textureLoad(atlas, t, 0).r,
        textureLoad(atlas, t + vec2<i32>(1, 0), 0).r,
        textureLoad(atlas, t + vec2<i32>(2, 0), 0).r,
    );
    let raw_mean = (cov.x + cov.y + cov.z) / 3.0;
    var mean = raw_mean;
    if (i.gamma != 1.0) {
        mean = pow(raw_mean, i.gamma);
    }
    if (mean < 1.0e-5) {
        return DualOut(vec4<f32>(0.0), vec4<f32>(0.0));
    }
    var cov_g = cov;
    if (i.gamma != 1.0) {
        cov_g = pow(cov, vec3<f32>(i.gamma));
    }
    // Match `shader.wgsl` + `variant.rs` `DUAL_ENTRY` operation-for-operation so f32 rounding
    // stays 0-LSB bit-identical to the monolithic dual-source uber shader.
    let col = i.fill * mean;
    let c = col * compact_lcd_hard_clip_alpha(screen, i.clip);
    let k = cov_g / mean;
    return DualOut(vec4<f32>(c.rgb * k, c.a), vec4<f32>(c.a * k, c.a));
}
"""

comptime GLYPH_LCD_ATLAS = """// Specialized outline-free dual-source LCD atlas glyph shader for the wide `128 B` stream.
//
// Assembled by `uber_wgsl::glyph_lcd_atlas()` with `enable dual_source_blending;` and `clip.wgsl`
// prepended ahead of this body. Shares the uber pipeline's group 0 bind layout and `128 B`
// `Instance` vertex layout (`UBER_VERTEX_ATTRS`), so switching between uber/pinned pipelines and
// this LCD atlas pipeline inside a frame pass needs zero bind-group or vertex-buffer changes.
// Drops `outline.wgsl` curve loops and all non-glyph primitive kinds for short ClearType runs,
// retained-pose scrolls, and compact-build fallback frames.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var atlas: texture_2d<f32>;
struct SpatialNode {
    offset: vec2<f32>,
    opacity: f32,
    sp_meta: u32,
    clip: vec4<f32>,
    fade: vec4<u32>,
};

struct SpatialTable {
    nodes: array<SpatialNode, 256>,
};

@group(0) @binding(3) var<uniform> projection: vec4<f32>;
@group(0) @binding(7) var<uniform> spatial: SpatialTable;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(2) fill: vec4<f32>,
    @location(4) params: vec4<f32>,
    @location(5) uv: vec4<f32>,
    @location(6) clip: vec4<f32>,
    @location(7) fade: vec4<u32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    // `rect.xy` in `.xy` and atlas texel origin `uv.xy` in `.zw`.
    @location(0) @interpolate(flat) rect_uv: vec4<f32>,
    @location(1) @interpolate(flat) fill: vec4<f32>,
    @location(2) @interpolate(flat) clip: vec4<f32>,
    @location(3) @interpolate(flat) gamma: f32,
    @location(4) @interpolate(flat) fade: vec4<u32>,
    @location(5) @interpolate(flat) spatial_id: u32,
};

struct DualOut {
    @location(0) @blend_src(0) color: vec4<f32>,
    @location(0) @blend_src(1) blend: vec4<f32>,
};

@vertex
fn vs_glyph_lcd_atlas(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = i.rect.xy;
    var hi = lo + i.rect.zw;
    // Match `shader.wgsl`'s `base_vs` axis-aligned clip clamp (±1 px AA apron, `grow = 0.0`).
    let clip_finite = all((bitcast<vec4<u32>>(i.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (i.clip.z <= i.clip.x || i.clip.w <= i.clip.y) {
            hi = lo;
        } else {
            lo = max(lo, i.clip.xy - vec2<f32>(1.0));
            hi = min(hi, i.clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let pb = bitcast<u32>(i.params.y);
    let has_sp = (pb & 0xFFF00000u) == 0x4B200000u && (pb & 0x000FFFF0u) != 0u;
    let raw_sid = (pb >> 4u) & 0xFFFFu;
    let sid = select(0u, raw_sid, has_sp && raw_sid < 256u);
    var sp_off = vec2<f32>(0.0);
    if (sid != 0u) {
        let sn = spatial.nodes[sid];
        sp_off = sn.offset;
        if (!(sn.opacity > 0.0)) {
            hi = lo;
        } else if (quad_finite) {
            let sn_clip_finite = all((bitcast<vec4<u32>>(sn.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
            let sp_off_finite = all((bitcast<vec2<u32>>(sp_off) & vec2<u32>(0x7F800000u)) < vec2<u32>(0x71000000u));
            if (sn_clip_finite && sp_off_finite) {
                if (sn.clip.z <= sn.clip.x || sn.clip.w <= sn.clip.y) {
                    hi = lo;
                } else {
                    lo = max(lo, sn.clip.xy - sp_off - vec2<f32>(1.0));
                    hi = min(hi, sn.clip.zw - sp_off + vec2<f32>(1.0));
                    if (hi.x <= lo.x || hi.y <= lo.y) {
                        hi = lo;
                    }
                }
            }
        }
    }
    var screen = select(lo, hi, corner > vec2<f32>(0.5));
    if (sid != 0u) {
        screen = screen + sp_off;
    }
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;

    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect_uv = vec4<f32>(i.rect.xy, i.uv.xy);
    o.fill = i.fill;
    o.clip = i.clip;
    o.gamma = i.params.w;
    o.fade = i.fade;
    o.spatial_id = sid;
    return o;
}

fn eval_spatial(sid: u32, screen_win: vec2<f32>) -> vec3<f32> {
    var cur = min(sid, 255u);
    let sn0 = spatial.nodes[cur];
    let sp_off = sn0.offset;
    var spatial_a = sn0.opacity;
    if (!(spatial_a > 0.0)) {
        return vec3<f32>(sp_off, 0.0);
    }
    for (var depth = 0u; depth < 4u; depth = depth + 1u) {
        let sn = spatial.nodes[cur];
        if ((sn.sp_meta & 3u) != 0u || (sn.fade.x | sn.fade.y | sn.fade.z | sn.fade.w) != 0u) {
            spatial_a *= clip_alpha_stops(screen_win, sn.clip, sn.fade, g.flags.zw);
        } else if (sn.clip.z > sn.clip.x && sn.clip.w > sn.clip.y) {
            let hard = vec4<f32>(screen_win - sn.clip.xy, sn.clip.zw - screen_win);
            spatial_a *= clamp(hard.x + 0.5, 0.0, 1.0)
                * clamp(hard.y + 0.5, 0.0, 1.0)
                * clamp(hard.z + 0.5, 0.0, 1.0)
                * clamp(hard.w + 0.5, 0.0, 1.0);
        } else {
            return vec3<f32>(sp_off, 0.0);
        }
        if (!(spatial_a > 0.0)) {
            return vec3<f32>(sp_off, 0.0);
        }
        let parent = (sn.sp_meta >> 8u) & 0xFFu;
        if (parent == 0u) {
            break;
        }
        cur = parent;
    }
    return vec3<f32>(sp_off, spatial_a);
}

fn lcd_atlas_clip_alpha(screen: vec2<f32>, clip: vec4<f32>, fade: vec4<u32>) -> f32 {
    if ((fade.x | fade.y | fade.z | fade.w) == 0u) {
        if (clip.z > clip.x && clip.w > clip.y) {
            let hard = vec4<f32>(screen - clip.xy, clip.zw - screen);
            return clamp(hard.x + 0.5, 0.0, 1.0)
                * clamp(hard.y + 0.5, 0.0, 1.0)
                * clamp(hard.z + 0.5, 0.0, 1.0)
                * clamp(hard.w + 0.5, 0.0, 1.0);
        }
        return 0.0;
    }
    return clip_alpha_stops(screen, clip, fade, g.flags.zw);
}

@fragment
fn fs_glyph_lcd_atlas(i: Out) -> DualOut {
    let screen_win = i.pos.xy + projection.xy;
    var screen = screen_win;
    var spatial_a = 1.0;
    if (i.spatial_id != 0u) {
        let sp = eval_spatial(i.spatial_id, screen_win);
        spatial_a = sp.z;
        if (!(spatial_a > 0.0)) {
            return DualOut(vec4<f32>(0.0), vec4<f32>(0.0));
        }
        screen = screen_win - sp.xy;
    }
    let p = floor(screen - i.rect_uv.xy);
    let t = vec2<i32>(i.rect_uv.zw) + vec2<i32>(i32(p.x) * 3, i32(p.y));
    let cov = vec3<f32>(
        textureLoad(atlas, t, 0).r,
        textureLoad(atlas, t + vec2<i32>(1, 0), 0).r,
        textureLoad(atlas, t + vec2<i32>(2, 0), 0).r,
    );
    let raw_mean = (cov.x + cov.y + cov.z) / 3.0;
    var mean = raw_mean;
    if (i.gamma != 1.0) {
        mean = pow(raw_mean, i.gamma);
    }
    if (mean < 1.0e-5) {
        return DualOut(vec4<f32>(0.0), vec4<f32>(0.0));
    }
    var cov_g = cov;
    if (i.gamma != 1.0) {
        cov_g = pow(cov, vec3<f32>(i.gamma));
    }
    // Match `shader.wgsl` + `variant.rs` `DUAL_ENTRY` operation-for-operation so f32 rounding
    // stays 0-LSB bit-identical to the monolithic dual-source uber shader.
    let col = i.fill * mean;
    let c = col * lcd_atlas_clip_alpha(screen, i.clip, i.fade) * spatial_a;
    let k = cov_g / mean;
    return DualOut(vec4<f32>(c.rgb * k, c.a), vec4<f32>(c.a * k, c.a));
}
"""

comptime FX_LAYER_BLUR = """struct Uniforms {
    config: vec4<f32>,
    mapping: vec4<f32>,
    taps: array<vec4<f32>, 128>,
};
@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var linear: sampler;
@group(0) @binding(2) var<uniform> u: Uniforms;
override MODE: u32 = 0;
override ADDITIVE: bool = false;

@vertex
fn vs(@builtin(vertex_index) v: u32) -> @builtin(position) vec4<f32> {
    return vec4<f32>(f32((v << 1u) & 2u) * 2.0 - 1.0, f32(v & 2u) * 2.0 - 1.0, 0.0, 1.0);
}

fn sample_zero(p: vec2<f32>) -> vec4<f32> {
    if (ADDITIVE) {
        // Plus-lighter saturates each source texel BEFORE interpolation or convolution.
        let q = p - 0.5;
        let base = vec2<i32>(floor(q));
        let fraction = fract(q);
        let a = bounded_load(base);
        let b = bounded_load(base + vec2(1, 0));
        let c = bounded_load(base + vec2(0, 1));
        let d = bounded_load(base + vec2(1, 1));
        return mix(mix(a, b, fraction.x), mix(c, d, fraction.x), fraction.y);
    }
    // Explicit transparent border, independent of bucket padding. Clamping the sample to the
    // used texel centres then attenuating the edge implements bilinear zero extension exactly.
    let edge = clamp(p + 0.5, vec2(0.0), vec2(1.0)) * clamp(u.config.xy + 0.5 - p, vec2(0.0), vec2(1.0));
    let uv = clamp(p, vec2(0.5), u.config.xy - 0.5) / vec2<f32>(textureDimensions(source));
    return textureSampleLevel(source, linear, uv, 0.0) * edge.x * edge.y;
}

fn bounded_load(p: vec2<i32>) -> vec4<f32> {
    if (any(p < vec2(0)) || any(p >= vec2<i32>(u.config.xy))) { return vec4(0.0); }
    let color = textureLoad(source, p, 0);
    return select(color, clamp(color, vec4(0.0), vec4(1.0)), ADDITIVE);
}

@fragment
fn fs(@builtin(position) p: vec4<f32>) -> @location(0) vec4<f32> {
    if (MODE == 2u) {
        // Exact area prefilter for fractional reductions: no missed pixels or phase-dependent
        // brightness as the continuously animated sigma changes the intermediate dimensions.
        let lo = (p.xy - 0.5) * u.mapping.xy;
        let hi = (p.xy + 0.5) * u.mapping.xy;
        var sum = vec4(0.0);
        for (var y = i32(floor(lo.y)); y < i32(ceil(hi.y)); y++) {
            let wy = max(0.0, min(hi.y, f32(y + 1)) - max(lo.y, f32(y)));
            for (var x = i32(floor(lo.x)); x < i32(ceil(hi.x)); x++) {
                let wx = max(0.0, min(hi.x, f32(x + 1)) - max(lo.x, f32(x)));
                sum += bounded_load(vec2(x, y)) * wx * wy;
            }
        }
        return sum / (u.mapping.x * u.mapping.y);
    }
    if (MODE == 3u) { return sample_zero(p.xy * u.mapping.xy); }
    let axis = select(vec2(1.0, 0.0), vec2(0.0, 1.0), u.config.z > 0.5);
    var color = sample_zero(p.xy) * u.taps[0].y;
    for (var tap = 1u; tap < u32(u.config.w); tap++) {
        let offset = axis * u.taps[tap].x;
        color += (sample_zero(p.xy + offset) + sample_zero(p.xy - offset)) * u.taps[tap].y;
    }
    return color;
}
"""

comptime FX_BLUR_ATLAS = """struct BlurAtlasUniform {
    config: vec4<f32>,
};

@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var linear_sampler: sampler;
@group(0) @binding(2) var<uniform> u: BlurAtlasUniform;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) dst_rect: vec4<f32>,
    @location(1) src_rect: vec4<f32>,
    @location(2) taps0: vec4<f32>,
    @location(3) taps1: vec4<f32>,
    @location(4) taps2: vec4<f32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    @location(0) @interpolate(flat) dst_rect: vec4<f32>,
    @location(1) @interpolate(flat) src_rect: vec4<f32>,
    @location(2) @interpolate(flat) taps0: vec4<f32>,
    @location(3) @interpolate(flat) taps1: vec4<f32>,
    @location(4) @interpolate(flat) taps2: vec4<f32>,
};

@vertex
fn vs_blur_atlas(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    let p = i.dst_rect.xy + corner * i.dst_rect.zw;
    let ndc = vec2<f32>(p.x / u.config.x * 2.0 - 1.0, 1.0 - p.y / u.config.y * 2.0);
    var o: Out;
    o.pos = vec4<f32>(ndc, 0.0, 1.0);
    o.dst_rect = i.dst_rect;
    o.src_rect = i.src_rect;
    o.taps0 = i.taps0;
    o.taps1 = i.taps1;
    o.taps2 = i.taps2;
    return o;
}

fn load_tile_clamped(coord: vec2<i32>, src_origin: vec2<i32>, src_size: vec2<i32>) -> vec4<f32> {
    if (any(coord < vec2<i32>(0)) || any(coord >= src_size)) {
        return vec4<f32>(0.0);
    }
    return clamp(textureLoad(source, src_origin + coord, 0), vec4<f32>(0.0), vec4<f32>(1.0));
}

fn sample_tile(p: vec2<f32>, lo: vec2<f32>, size: vec2<f32>, inv_dim: vec2<f32>, additive: bool) -> vec4<f32> {
    let local = p - lo;
    if (additive) {
        let src_origin = vec2<i32>(lo + vec2<f32>(0.5));
        let src_size = vec2<i32>(size + vec2<f32>(0.5));
        let q = local - vec2<f32>(0.5);
        let base = vec2<i32>(floor(q));
        let frac = q - vec2<f32>(base);
        let a = load_tile_clamped(base, src_origin, src_size);
        let b = load_tile_clamped(base + vec2<i32>(1, 0), src_origin, src_size);
        let c = load_tile_clamped(base + vec2<i32>(0, 1), src_origin, src_size);
        let d = load_tile_clamped(base + vec2<i32>(1, 1), src_origin, src_size);
        return mix(mix(a, b, frac.x), mix(c, d, frac.x), frac.y);
    }
    let edge = clamp(local + vec2<f32>(0.5), vec2<f32>(0.0), vec2<f32>(1.0))
        * clamp(size + vec2<f32>(0.5) - local, vec2<f32>(0.0), vec2<f32>(1.0));
    let hi_center = max(size - vec2<f32>(0.5), vec2<f32>(0.5));
    let clamped = lo + clamp(local, vec2<f32>(0.5), hi_center);
    return textureSampleLevel(source, linear_sampler, clamped * inv_dim, 0.0) * (edge.x * edge.y);
}

@fragment
fn fs_blur_atlas(i: Out) -> @location(0) vec4<f32> {
    let mode = u32(u.config.z + 0.5);
    if (mode == 2u) {
        let additive = i.taps2.w > 0.5;
        let scale = i.src_rect.zw / i.dst_rect.zw;
        let dst_local = i.pos.xy - i.dst_rect.xy;
        let lo = (dst_local - vec2<f32>(0.5)) * scale;
        let hi = (dst_local + vec2<f32>(0.5)) * scale;
        let src_origin = vec2<i32>(i.src_rect.xy + vec2<f32>(0.5));
        let src_size = vec2<i32>(i.src_rect.zw + vec2<f32>(0.5));
        let x0 = max(0, i32(floor(lo.x)));
        let x1 = min(src_size.x, i32(ceil(hi.x)));
        let y0 = max(0, i32(floor(lo.y)));
        let y1 = min(src_size.y, i32(ceil(hi.y)));
        var sum = vec4<f32>(0.0);
        for (var y = y0; y < y1; y = y + 1) {
            let wy = max(0.0, min(hi.y, f32(y + 1)) - max(lo.y, f32(y)));
            for (var x = x0; x < x1; x = x + 1) {
                let wx = max(0.0, min(hi.x, f32(x + 1)) - max(lo.x, f32(x)));
                var tex = textureLoad(source, src_origin + vec2<i32>(x, y), 0);
                if (additive) {
                    tex = clamp(tex, vec4<f32>(0.0), vec4<f32>(1.0));
                }
                sum = sum + tex * (wx * wy);
            }
        }
        return sum / (scale.x * scale.y);
    }
    let inv_dim = vec2<f32>(1.0) / vec2<f32>(textureDimensions(source));
    if (mode == 3u) {
        let dst_local = i.pos.xy - i.dst_rect.xy;
        let src_p = i.src_rect.xy + dst_local * (i.src_rect.zw / i.dst_rect.zw);
        return sample_tile(src_p, i.src_rect.xy, i.src_rect.zw, inv_dim, false);
    }
    let additive = abs(i.taps2.w) >= 50.0;
    let raw_meta = select(i.taps2.w, i.taps2.w - sign(i.taps2.w) * 100.0, additive);
    let lo = i.src_rect.xy;
    let size = i.src_rect.zw;
    let axis = select(vec2<f32>(1.0, 0.0), vec2<f32>(0.0, 1.0), mode == 1u);
    let p = lo + (i.pos.xy - i.dst_rect.xy);
    if (raw_meta < 0.0) {
        let inv_2sigma2 = i.taps0.x;
        let inv_norm = i.taps0.y;
        let radius = min(i32(i.taps0.z + 0.5), 48);
        var color = sample_tile(p, lo, size, inv_dim, additive) * inv_norm;
        var x: i32 = 1;
        loop {
            if (x > radius) {
                break;
            }
            let xf = f32(x);
            let a = exp(xf * xf * inv_2sigma2);
            var b: f32 = 0.0;
            if (x < radius) {
                let x1 = xf + 1.0;
                b = exp(x1 * x1 * inv_2sigma2);
            }
            let w = a + b;
            if (w > 0.0) {
                let off = axis * (xf + b / w);
                let tap_w = w * inv_norm;
                color = color
                    + (sample_tile(p + off, lo, size, inv_dim, additive)
                        + sample_tile(p - off, lo, size, inv_dim, additive))
                        * tap_w;
            }
            x = x + 2;
        }
        return color;
    }
    let pairs = u32(raw_meta + 0.5);
    var color = sample_tile(p, lo, size, inv_dim, additive) * i.taps0.x;
    if (pairs >= 1u) {
        let off = axis * i.taps0.y;
        color = color
            + (sample_tile(p + off, lo, size, inv_dim, additive)
                + sample_tile(p - off, lo, size, inv_dim, additive))
                * i.taps0.z;
    }
    if (pairs >= 2u) {
        let off = axis * i.taps0.w;
        color = color
            + (sample_tile(p + off, lo, size, inv_dim, additive)
                + sample_tile(p - off, lo, size, inv_dim, additive))
                * i.taps1.x;
    }
    if (pairs >= 3u) {
        let off = axis * i.taps1.y;
        color = color
            + (sample_tile(p + off, lo, size, inv_dim, additive)
                + sample_tile(p - off, lo, size, inv_dim, additive))
                * i.taps1.z;
    }
    if (pairs >= 4u) {
        let off = axis * i.taps1.w;
        color = color
            + (sample_tile(p + off, lo, size, inv_dim, additive)
                + sample_tile(p - off, lo, size, inv_dim, additive))
                * i.taps2.x;
    }
    if (pairs >= 5u) {
        let off = axis * i.taps2.y;
        color = color
            + (sample_tile(p + off, lo, size, inv_dim, additive)
                + sample_tile(p - off, lo, size, inv_dim, additive))
                * i.taps2.z;
    }
    return color;
}
"""

comptime FX_BLUR_ATLAS_COMPOSITE = """struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(2) var images: texture_2d<f32>;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
@group(0) @binding(4) var image_sampler: sampler;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) radii: vec4<f32>,
    @location(2) fill: vec4<f32>,
    @location(3) border: vec4<f32>,
    @location(4) params: vec4<f32>,
    @location(5) uv: vec4<f32>,
    @location(6) clip: vec4<f32>,
    @location(7) fade: vec4<u32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    @location(0) @interpolate(flat) rect: vec4<f32>,
    @location(1) @interpolate(flat) radii: vec4<f32>,
    @location(2) @interpolate(flat) fill: vec4<f32>,
    @location(3) @interpolate(flat) border: vec4<f32>,
    @location(4) @interpolate(flat) params: vec4<f32>,
    @location(5) @interpolate(flat) uv: vec4<f32>,
    @location(6) @interpolate(flat) clip: vec4<f32>,
    @location(7) @interpolate(flat) fade: vec4<u32>,
};

@vertex
fn vs_blur_atlas_composite(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = i.rect.xy;
    var hi = lo + i.rect.zw;
    // Clip the axis-aligned quad against `i.clip` (±1 px AA apron, `grow = 0.0`); `fs` derives coords from `i.pos.xy`.
    let clip_finite = all((bitcast<vec4<u32>>(i.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (i.clip.z <= i.clip.x || i.clip.w <= i.clip.y) {
            hi = lo;
        } else {
            lo = max(lo, i.clip.xy - vec2<f32>(1.0));
            hi = min(hi, i.clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let screen = select(lo, hi, corner > vec2<f32>(0.5));
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = screen - projection.xy;
    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect = i.rect;
    o.radii = i.radii;
    o.fill = i.fill;
    o.border = i.border;
    o.params = i.params;
    o.uv = i.uv;
    o.clip = i.clip;
    o.fade = i.fade;
    return o;
}

fn blur_atlas_hole_alpha(p: vec2<f32>, h: vec4<f32>) -> f32 {
    if (h.w <= 0.0) { return 1.0; }
    return clamp((length(p - h.xy) - (h.z + h.w) * 0.5) / max(h.w - h.z, 1.0) + 0.5, 0.0, 1.0);
}

fn load_atlas_clamped(coord: vec2<i32>, src_origin: vec2<i32>, src_size: vec2<i32>) -> vec4<f32> {
    if (any(coord < vec2<i32>(0)) || any(coord >= src_size)) {
        return vec4<f32>(0.0);
    }
    return clamp(textureLoad(images, src_origin + coord, 0), vec4<f32>(0.0), vec4<f32>(1.0));
}

fn sample_atlas_tile(p: vec2<f32>, lo: vec2<f32>, size: vec2<f32>, inv_dim: vec2<f32>, additive: bool) -> vec4<f32> {
    let local = p - lo;
    if (additive) {
        let src_origin = vec2<i32>(lo + vec2<f32>(0.5));
        let src_size = vec2<i32>(size + vec2<f32>(0.5));
        let q = local - vec2<f32>(0.5);
        let base = vec2<i32>(floor(q));
        let frac = q - vec2<f32>(base);
        let a = load_atlas_clamped(base, src_origin, src_size);
        let b = load_atlas_clamped(base + vec2<i32>(1, 0), src_origin, src_size);
        let c = load_atlas_clamped(base + vec2<i32>(0, 1), src_origin, src_size);
        let d = load_atlas_clamped(base + vec2<i32>(1, 1), src_origin, src_size);
        return mix(mix(a, b, frac.x), mix(c, d, frac.x), frac.y);
    }
    let edge = clamp(local + vec2<f32>(0.5), vec2<f32>(0.0), vec2<f32>(1.0))
        * clamp(size + vec2<f32>(0.5) - local, vec2<f32>(0.0), vec2<f32>(1.0));
    let hi_center = max(size - vec2<f32>(0.5), vec2<f32>(0.5));
    let clamped = lo + clamp(local, vec2<f32>(0.5), hi_center);
    return textureSampleLevel(images, image_sampler, clamped * inv_dim, 0.0) * (edge.x * edge.y);
}

fn sample_row3(c: vec2<f32>, lo: vec2<f32>, size: vec2<f32>, inv_dim: vec2<f32>, o1: f32, w0: f32, w1: f32, additive: bool) -> vec4<f32> {
    return sample_atlas_tile(c, lo, size, inv_dim, additive) * w0
        + (sample_atlas_tile(c + vec2<f32>(o1, 0.0), lo, size, inv_dim, additive)
            + sample_atlas_tile(c - vec2<f32>(o1, 0.0), lo, size, inv_dim, additive)) * w1;
}

fn sample_row5(c: vec2<f32>, lo: vec2<f32>, size: vec2<f32>, inv_dim: vec2<f32>, o1: f32, o2: f32, w0: f32, w1: f32, w2: f32, additive: bool) -> vec4<f32> {
    return sample_row3(c, lo, size, inv_dim, o1, w0, w1, additive)
        + (sample_atlas_tile(c + vec2<f32>(o2, 0.0), lo, size, inv_dim, additive)
            + sample_atlas_tile(c - vec2<f32>(o2, 0.0), lo, size, inv_dim, additive)) * w2;
}

@fragment
fn fs_blur_atlas_composite(i: Out) -> @location(0) vec4<f32> {
    let screen = i.pos.xy + projection.xy;
    let p = screen - i.rect.xy;
    if (any(p < vec2<f32>(0.0)) || any(p >= i.rect.zw)) {
        discard;
    }
    let mask = i.fill.a * clip_alpha_stops(screen, i.clip, i.fade, g.flags.zw) * blur_atlas_hole_alpha(screen, i.radii);
    if (mask <= 0.0) {
        discard;
    }
    let lo = i.uv.xy;
    let size = i.uv.zw;
    let mode = u32(i.params.w + 0.5);
    let src_local = p * (size / i.rect.zw);
    let center = lo + src_local;
    let inv_dim = vec2<f32>(1.0) / vec2<f32>(textureDimensions(images));
    var color: vec4<f32>;
    if (mode == 1u) {
        let additive = i.params.x > 0.5;
        let w0 = i.params.z;
        let o1 = i.border.x;
        let w1 = i.border.y;
        let o2 = i.border.z;
        let w2 = i.border.w;
        if (w2 <= 0.0) {
            color = sample_row3(center, lo, size, inv_dim, o1, w0, w1, additive) * w0
                + (sample_row3(center + vec2<f32>(0.0, o1), lo, size, inv_dim, o1, w0, w1, additive)
                    + sample_row3(center - vec2<f32>(0.0, o1), lo, size, inv_dim, o1, w0, w1, additive)) * w1;
        } else {
            color = sample_row5(center, lo, size, inv_dim, o1, o2, w0, w1, w2, additive) * w0
                + (sample_row5(center + vec2<f32>(0.0, o1), lo, size, inv_dim, o1, o2, w0, w1, w2, additive)
                    + sample_row5(center - vec2<f32>(0.0, o1), lo, size, inv_dim, o1, o2, w0, w1, w2, additive)) * w1
                + (sample_row5(center + vec2<f32>(0.0, o2), lo, size, inv_dim, o1, o2, w0, w1, w2, additive)
                    + sample_row5(center - vec2<f32>(0.0, o2), lo, size, inv_dim, o1, o2, w0, w1, w2, additive)) * w2;
        }
    } else if (mode == 2u) {
        let w0 = i.params.z;
        let o1 = i.border.x;
        let w1 = i.border.y;
        let o2 = i.border.z;
        let w2 = i.border.w;
        let o3 = i.fill.x;
        let w3 = i.fill.y;
        let o4 = i.fill.z;
        let w4 = i.params.y;
        let w5 = max(0.0, 0.5 * (1.0 - w0) - (w1 + w2 + w3 + w4));
        color = sample_atlas_tile(center, lo, size, inv_dim, false) * w0;
        if (w1 > 0.0) {
            let off = vec2<f32>(0.0, o1);
            color = color + (sample_atlas_tile(center + off, lo, size, inv_dim, false)
                + sample_atlas_tile(center - off, lo, size, inv_dim, false)) * w1;
        }
        if (w2 > 0.0) {
            let off = vec2<f32>(0.0, o2);
            color = color + (sample_atlas_tile(center + off, lo, size, inv_dim, false)
                + sample_atlas_tile(center - off, lo, size, inv_dim, false)) * w2;
        }
        if (w3 > 0.0) {
            let off = vec2<f32>(0.0, o3);
            color = color + (sample_atlas_tile(center + off, lo, size, inv_dim, false)
                + sample_atlas_tile(center - off, lo, size, inv_dim, false)) * w3;
        }
        if (w4 > 0.0) {
            let off = vec2<f32>(0.0, o4);
            color = color + (sample_atlas_tile(center + off, lo, size, inv_dim, false)
                + sample_atlas_tile(center - off, lo, size, inv_dim, false)) * w4;
        }
        if (w5 > 1e-6) {
            let off = vec2<f32>(0.0, 9.0);
            color = color + (sample_atlas_tile(center + off, lo, size, inv_dim, false)
                + sample_atlas_tile(center - off, lo, size, inv_dim, false)) * w5;
        }
    } else if (mode == 3u) {
        color = sample_atlas_tile(center, lo, size, inv_dim, false);
    } else if (mode == 4u) {
        let inv_2sigma2 = i.border.x;
        let inv_norm = i.border.y;
        let radius = min(i32(i.border.z + 0.5), 48);
        color = sample_atlas_tile(center, lo, size, inv_dim, false) * inv_norm;
        var y: i32 = 1;
        loop {
            if (y > radius) {
                break;
            }
            let yf = f32(y);
            let a = exp(yf * yf * inv_2sigma2);
            var b: f32 = 0.0;
            if (y < radius) {
                let y1 = yf + 1.0;
                b = exp(y1 * y1 * inv_2sigma2);
            }
            let w = a + b;
            if (w > 0.0) {
                let off = vec2<f32>(0.0, yf + b / w);
                let tap_w = w * inv_norm;
                color = color + (sample_atlas_tile(center + off, lo, size, inv_dim, false)
                    + sample_atlas_tile(center - off, lo, size, inv_dim, false)) * tap_w;
            }
            y = y + 2;
        }
    } else {
        let one_to_one = all(size == i.rect.zw) && all(fract(i.rect.xy) == vec2<f32>(0.0));
        if (one_to_one) {
            let texel = vec2<i32>(floor(p)) + vec2<i32>(lo + vec2<f32>(0.5));
            color = textureLoad(images, texel, 0);
        } else {
            color = sample_atlas_tile(center, lo, size, inv_dim, false);
        }
    }
    return color * mask;
}
"""

comptime FX_BACKDROP_BLUR = """// Backdrop blur pyramid (dual filter): a 13-tap downsample chain (Jimenez) from the backdrop
// copy at half resolution, over the region being blurred (`u.map` places level 0 in the copy),
// then a 9-tap tent upsample chain back to half resolution. The level the up chain starts from
// sets the blur width; `u.w.x` crossfades it with the next finer level so the width is
// continuous. Every tap is clamped to the copied region, so texels outside it never leak in and
// edges repeat instead of darkening.
@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var fine: texture_2d<f32>;
@group(0) @binding(2) var smp: sampler;

struct Level {
    // x: share of the coarser level in an up pass.
    w: vec4<f32>,
    // The region's bounds in the source's uv: min xy, max xy.
    region: vec4<f32>,
    // Source uv from target uv: uv * xy + zw.
    map: vec4<f32>,
    place: vec4<f32>,
};
@group(0) @binding(3) var<uniform> u: Level;

struct V {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs(@builtin(vertex_index) vi: u32) -> V {
    let p = vec2<f32>(f32((vi << 1u) & 2u), f32(vi & 2u));
    var o: V;
    o.pos = vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = vec2<f32>(p.x, 1.0 - p.y);
    return o;
}

fn s(uv: vec2<f32>) -> vec4<f32> {
    return textureSampleLevel(src, smp, clamp(uv, u.region.xy, u.region.zw), 0.0);
}

@fragment
fn fs_down(in: V) -> @location(0) vec4<f32> {
    let t = 1.0 / vec2<f32>(textureDimensions(src, 0));
    let uv = in.uv * u.map.xy + u.map.zw;
    let a = s(uv + t * vec2<f32>(-2.0, -2.0));
    let b = s(uv + t * vec2<f32>(0.0, -2.0));
    let c = s(uv + t * vec2<f32>(2.0, -2.0));
    let d = s(uv + t * vec2<f32>(-1.0, -1.0));
    let e = s(uv + t * vec2<f32>(1.0, -1.0));
    let f = s(uv + t * vec2<f32>(-2.0, 0.0));
    let g = s(uv);
    let h = s(uv + t * vec2<f32>(2.0, 0.0));
    let i = s(uv + t * vec2<f32>(-1.0, 1.0));
    let j = s(uv + t * vec2<f32>(1.0, 1.0));
    let k = s(uv + t * vec2<f32>(-2.0, 2.0));
    let l = s(uv + t * vec2<f32>(0.0, 2.0));
    let m = s(uv + t * vec2<f32>(2.0, 2.0));
    return (d + e + i + j) * 0.125 + (a + b + g + f) * 0.03125 + (b + c + h + g) * 0.03125
         + (f + g + l + k) * 0.03125 + (g + h + m + l) * 0.03125;
}

@fragment
fn fs_up(in: V) -> @location(0) vec4<f32> {
    let t = 1.0 / vec2<f32>(textureDimensions(src, 0));
    let uv = in.uv * u.map.xy + u.map.zw;
    var c = s(uv) * 4.0;
    c += (s(uv + vec2<f32>(t.x, 0.0)) + s(uv - vec2<f32>(t.x, 0.0)) + s(uv + vec2<f32>(0.0, t.y)) + s(uv - vec2<f32>(0.0, t.y))) * 2.0;
    c += s(uv + t) + s(uv - t) + s(uv + vec2<f32>(t.x, -t.y)) + s(uv + vec2<f32>(-t.x, t.y));
    c /= 16.0;
    let f = textureSampleLevel(fine, smp, clamp(uv, u.region.xy, u.region.zw), 0.0);
    return mix(f, c, u.w.x);
}
"""

comptime FX_BACKDROP_COMPOSITE = """// Draws a blurred backdrop (`backdrop_blur.wgsl`'s half-resolution result) inside a backdrop
// blur record's rounded rect, cut by its clip, at its opacity (`fill.a`). Group 0 is the uber
// shader's, so the record lands in whichever target (frame or isolated layer) is being drawn.
// Prepended with `clip.wgsl`.

struct Globals {
    viewport: vec2<f32>,
    pad: vec2<f32>,
    flags: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(3) var<uniform> projection: vec4<f32>;
@group(1) @binding(0) var blurred: texture_2d<f32>;
@group(1) @binding(1) var smp: sampler;

struct Level {
    w: vec4<f32>,
    region: vec4<f32>,
    map: vec4<f32>,
    // The pyramid's window origin xy and extent zw, in device pixels.
    place: vec4<f32>,
};
@group(1) @binding(2) var<uniform> u: Level;

struct In {
    @builtin(vertex_index) vi: u32,
    @location(0) rect: vec4<f32>,
    @location(1) radii: vec4<f32>,
    @location(2) fill: vec4<f32>,
    @location(6) clip: vec4<f32>,
    @location(7) fade: vec4<u32>,
};

struct Out {
    @builtin(position) pos: vec4<f32>,
    @location(0) @interpolate(flat) rect: vec4<f32>,
    @location(1) @interpolate(flat) radii: vec4<f32>,
    @location(2) @interpolate(flat) alpha: f32,
    @location(3) @interpolate(flat) clip: vec4<f32>,
    @location(4) @interpolate(flat) fade: vec4<u32>,
};

@vertex
fn vs(i: In) -> Out {
    let corner = vec2<f32>(f32(i.vi & 1u), f32(i.vi >> 1u));
    var lo = i.rect.xy - vec2<f32>(1.0);
    var hi = lo + (i.rect.zw + vec2<f32>(2.0));
    // Clip the axis-aligned quad against `i.clip` (±1 px AA apron); `fs` derives UVs from `i.pos.xy`.
    let clip_finite = all((bitcast<vec4<u32>>(i.clip) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x71000000u));
    let quad_finite = all((bitcast<vec4<u32>>(vec4<f32>(lo, hi)) & vec4<u32>(0x7F800000u)) < vec4<u32>(0x7F800000u));
    if (clip_finite && quad_finite) {
        if (i.clip.z <= i.clip.x || i.clip.w <= i.clip.y) {
            hi = lo;
        } else {
            lo = max(lo, i.clip.xy - vec2<f32>(1.0));
            hi = min(hi, i.clip.zw + vec2<f32>(1.0));
            if (hi.x <= lo.x || hi.y <= lo.y) {
                hi = lo;
            }
        }
    }
    let p = select(lo, hi, corner > vec2<f32>(0.5));
    let size_px = select(g.viewport, projection.zw, projection.z > 0.0);
    let local = p - projection.xy;
    var o: Out;
    o.pos = vec4<f32>(local.x / size_px.x * 2.0 - 1.0, 1.0 - local.y / size_px.y * 2.0, 0.0, 1.0);
    o.rect = i.rect;
    o.radii = i.radii;
    o.alpha = i.fill.a;
    o.clip = i.clip;
    o.fade = i.fade;
    return o;
}

@fragment
fn fs(i: Out) -> @location(0) vec4<f32> {
    // Fragment position is the rasterizer's exact pixel centre; interpolated quad coordinates
    // drift by subpixel ULPs on D3D12, leaving top/left edge coverage below 1.0 in Rgba16Float
    // layers and shifting blur pyramid sample UVs.
    let screen = i.pos.xy + projection.xy;
    let half = i.rect.zw * 0.5;
    let d = sd_rounded(screen - (i.rect.xy + half), half, i.radii);
    let cov = clamp(0.5 - d, 0.0, 1.0) * clip_alpha_stops(screen, i.clip, i.fade, g.flags.zw) * i.alpha;
    let col = textureSampleLevel(blurred, smp, (screen - u.place.xy) / u.place.zw, 0.0);
    return col * cov;
}
"""

comptime SURFACE_ALPHA = """// Premultiplied to straight alpha (render/surface_alpha.rs). Precompiled for DX12 by regen_dxbc.
@group(0) @binding(0) var source: texture_2d<f32>;
@vertex fn vs(@builtin(vertex_index) index: u32) -> @builtin(position) vec4<f32> {
    let points = array(vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
    return vec4(points[index], 0.0, 1.0);
}
@fragment fn fs(@builtin(position) point: vec4<f32>) -> @location(0) vec4<f32> {
    let color = textureLoad(source, vec2<i32>(point.xy), 0);
    if color.a > 0.0 { return vec4(color.rgb / color.a, color.a); }
    return vec4(0.0);
}
"""



def classic_blake3() -> String:
    """Checked-in BLAKE3 hex of Classic uber WGSL (see module note on the live path)."""
    return String(CLASSIC_BLAKE3)


def windfoil_blake3() -> String:
    """Checked-in BLAKE3 hex of Windfoil uber WGSL (see module note on the live path)."""
    return String(WINDFOIL_BLAKE3)


def _feed_len_prefixed(mut h: Hasher, part: String):
    """Feeds `part` as 8-byte little-endian length followed by its UTF-8 bytes (Rust `feed`)."""
    var n = UInt64(part.byte_length())
    var prefix = List[UInt8]()
    for i in range(8):
        prefix.append(UInt8((n >> UInt64(8 * i)) & UInt64(0xFF)))
    h.update(prefix)
    var body = List[UInt8]()
    for c in part.as_bytes():
        body.append(c)
    h.update(body)


def vulkan_shader_fingerprint() -> String:
    """BLAKE3 hex over the 14 non-uber WGSL texts (auxiliary `vk-*.bin` tier), each length-prefixed.

    Feed order matches upstream `vulkan_shader_fingerprint` under test cfg; `SURFACE_ALPHA` is last so
    existing `vk-*.bin` keys stay stable.
    """
    var h = Hasher()
    _feed_len_prefixed(h, String(IMAGE_FAST))
    _feed_len_prefixed(h, String(RECT_OPAQUE))
    _feed_len_prefixed(h, String(RECT_FAST))
    _feed_len_prefixed(h, String(GLYPH_COMPACT))
    _feed_len_prefixed(h, String(GLYPH_COMPACT_UNFADED))
    _feed_len_prefixed(h, String(GLYPH_COMPACT_LCD))
    _feed_len_prefixed(h, String(GLYPH_COMPACT_LCD_UNFADED))
    _feed_len_prefixed(h, String(GLYPH_LCD_ATLAS))
    _feed_len_prefixed(h, String(FX_LAYER_BLUR))
    _feed_len_prefixed(h, String(FX_BLUR_ATLAS))
    _feed_len_prefixed(h, String(FX_BLUR_ATLAS_COMPOSITE))
    _feed_len_prefixed(h, String(FX_BACKDROP_BLUR))
    _feed_len_prefixed(h, String(FX_BACKDROP_COMPOSITE))
    _feed_len_prefixed(h, String(SURFACE_ALPHA))
    return h.finalize().to_hex()


def vulkan_uber_shader_fingerprint() -> String:
    """BLAKE3 hex over `[classic_blake3(), windfoil_blake3()]`, each length-prefixed, so auxiliary
    shader edits never invalidate the `vku-` cache tier."""
    var h = Hasher()
    _feed_len_prefixed(h, classic_blake3())
    _feed_len_prefixed(h, windfoil_blake3())
    return h.finalize().to_hex()
