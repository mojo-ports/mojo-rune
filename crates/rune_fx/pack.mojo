# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/pack.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Per-layer state over time (the builders and `is_animating` / `silent` live on `FxLayer` in lib.mojo)
# and packing into GPU instances: `InstRaw` (256 bytes), `pack_layer` (Rust `FxLayer::pack`) and
# `layer_fill_tables` (Rust `FxLayer::fill_with_scratch`).
#
# Deviations: `pack` and `fill_with_scratch` are free functions (`pack_layer`, `layer_fill_tables`),
# since Mojo methods must live in the struct's module. The `Option<(kind, InstRaw, Rect)>` return is
# `Optional[PackedLayer]`. The `#[cfg(test)] fill` wrapper is not ported (unit tests use the free
# functions directly). `to_words` returns a `List[UInt32]` of 64 words.

from std.math import isfinite, sqrt
from std.memory import bitcast
from rune_fx.lib import Fx, FxLayer, NO_CLIP, PING_LIFE, fin, in_window, clampf
from rune_fx.params import (
    BlurMode,
    DistortParams,
    ELECTRIC_ZAP_LIFE,
    ElectricStyle,
    FireStyle,
    GlowStyle,
    LENS_DEFAULT_FROST_SIGMA,
    MAX_MOTION_SAMPLES,
    PulseStyle,
    corners,
)
from rune_fx.cpu.mod import (
    AURORA_SAMPLES,
    EMBER_DRAG,
    SPARKLE_MAX_SCALE,
    aurora,
    embers,
    sparkles,
)
from rune_fx.cpu.lightning import LightningScratch, arc_reach, electric_with_scratch
from rune_fx.fill.mod import FillParams
from rune_fx.fill.pack import fill_pack, fill_tables
from rune_motion.value import Rect

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]
comptime U4 = SIMD[DType.uint32, 4]
comptime F32_MAX: Float32 = 3.4028234663852886e38

comptime KIND_GLOW: Int = 0
comptime KIND_PULSE: Int = 1
comptime KIND_ELECTRIC: Int = 2
comptime KIND_FIRE: Int = 3
comptime KIND_DISTORT: Int = 4
comptime KIND_MOTION: Int = 5
comptime KIND_EXTRAS: Int = 6
comptime KIND_FILL: Int = 7
comptime KINDS: Int = 8

# Default blur sigma (pt) of a fully frosted lens (`LensParams::frost = 1`) and fluted glass.
comptime LENS_FROST_SIGMA: Float32 = LENS_DEFAULT_FROST_SIGMA

# Calm pose for looping noise effects under reduced motion: frozen at a fixed, pleasant time.
comptime CALM_T: Float32 = 2.37


@fieldwise_init
struct InstRaw(Copyable, ImplicitlyCopyable):
    """One GPU instance (Rust `#[repr(C)] InstRaw`, 256 bytes, sixteen lanes of 16 bytes)."""

    var rect: F4
    var shape: F4
    var bounds: F4
    var c0: F4
    var c1: F4
    var c2: F4
    var p0: F4
    var p1: F4
    var p2: F4
    var p3: F4
    var t: F4
    var aux: F4
    var aux2: F4
    var xf: F4
    var clip: F4
    var fade: U4

    @staticmethod
    def zero() -> InstRaw:
        return InstRaw(
            F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0),
            F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0), F4(0.0), U4(0),
        )

    def to_words(self) -> List[UInt32]:
        """The 64 words of the instance, in field order (`to_bits` of each float lane)."""
        var out = List[UInt32]()
        for v in [self.rect, self.shape, self.bounds, self.c0, self.c1, self.c2, self.p0, self.p1,
                  self.p2, self.p3, self.t, self.aux, self.aux2, self.xf, self.clip]:
            var w = bitcast[DType.uint32, 4](v)
            for k in range(4):
                out.append(w[k])
        for k in range(4):
            out.append(self.fade[k])
        return out^


@fieldwise_init
struct PackedLayer(Copyable, ImplicitlyCopyable):
    """Rust `(kind, InstRaw, Rect)`: the pipeline family, the instance, and its bounds in pt."""

    var kind: Int
    var inst: InstRaw
    var bounds: Rect


def pack_layer(layer: FxLayer) -> Optional[PackedLayer]:
    """Pack into an instance; None when the layer is idle (intensity 0, finished one-shot)."""
    if layer.silent():
        return Optional[PackedLayer]()
    var s = layer.shape
    var r = s.rect
    var time = fin(layer.time, 0.0)
    var opacity = clampf(fin(layer.opacity, 0.0), 0.0, 1.0)
    var radius: Float32 = 0.0
    if isfinite(r.w) and isfinite(r.h):
        radius = max(min(min(fin(s.radius, 0.0), r.w * 0.5), r.h * 0.5), 0.0)
    var i = InstRaw.zero()
    i.rect = F4(fin(r.x, 0.0), fin(r.y, 0.0), fin(r.w, 0.0), fin(r.h, 0.0))
    i.shape = F4(radius, 1.0, opacity, 0.0)
    var rm = layer.reduced_motion
    i.t = F4(time, Float32(layer.seed % 65536), 0.0, Float32(1.0) if rm else Float32(0.0))
    if layer.source.__bool__():
        var src = layer.source.value()
        i.aux2 = F4(fin(src.rect.x, 0.0), fin(src.rect.y, 0.0), fin(src.rect.w, 1.0), fin(src.rect.h, 1.0))
    else:
        i.aux2 = F4(0.0, 0.0, 1.0, 1.0)
    i.clip = NO_CLIP()
    var looped_t = CALM_T if rm else time
    var kind: Int
    var bounds: Rect

    match layer.fx:
        case Fx.Glow(p):
            var style_lane: Float32
            match p.style:
                case GlowStyle.Soft:
                    style_lane = 0.0
                case GlowStyle.Neon:
                    style_lane = 1.0
                case GlowStyle.Aura:
                    style_lane = 2.0
                case _:
                    style_lane = 3.0
            i.t[2] = style_lane
            i.c0 = p.color.v4()
            i.c1 = p.core.v4()
            i.c2 = p.third.v4()
            i.p0 = F4(fin(p.radius, 0.0), fin(p.intensity, 0.0), fin(p.inner, 0.0), fin(p.occlusion, 0.0))
            i.p1 = F4(fin(p.breathe, 0.0), fin(p.breathe_period, 2.6), clampf(fin(p.heat, 0.0), 0.0, 1.0), fin(p.hot, 0.0))
            i.p2 = F4(fin(p.aura_speed, 0.0), fin(p.rim_width, 0.6), fin(p.reach, 0.0), 0.0)
            kind = KIND_GLOW
            bounds = r.inflate(fin(i.p0[0] * i.p2[2] * (1.0 + 0.22 * i.p1[0]), 0.0))
        case Fx.Pulse(p):
            var repeat = fin(p.repeat, 0.0)
            i.c0 = p.color.v4()
            i.c1 = p.core.v4()
            i.p0 = F4(Float32(p.count), fin(p.period, 2.4), fin(p.reach, 0.0), fin(p.width, 0.0))
            i.p1 = F4(fin(p.intensity, 0.0), fin(p.t0, 0.0), fin(p.duration, 0.75), repeat)
            i.p2 = F4(0.0, fin(p.lag, 0.16), fin(p.head_radius, 0.0), fin(p.occlusion, 0.0))
            var v: Float32
            match p.style:
                case PulseStyle.Radar():
                    v = 0.0
                    bounds = r.inflate(fin(i.p0[2] + i.p0[3] * 3.2 * 4.0, 0.0))
                case PulseStyle.Breathe():
                    v = 1.0
                    bounds = r.inflate(fin(i.p0[2] * 5.0, 0.0))
                case PulseStyle.Heartbeat():
                    v = 2.0
                    bounds = r.inflate(fin(i.p0[2] + i.p0[3] * 16.0 + 2.0, 0.0))
                case PulseStyle.Ping(from_, dir, travel):
                    if repeat <= 0.0 and not in_window(layer.time, p.t0, p.duration * PING_LIFE):
                        return Optional[PackedLayer]()
                    # A zero direction points right rather than nowhere (the shader would normalise it to NaN).
                    var from_p = F2(fin(from_[0], 0.0), fin(from_[1], 0.0))
                    var dx = Float64(fin(dir[0], 0.0))
                    var dy = Float64(fin(dir[1], 0.0))
                    var l = sqrt(dx * dx + dy * dy)
                    var d = F2(1.0, 0.0)
                    if l > 1e-6:
                        d = F2(Float32(dx / l), Float32(dy / l))
                    var travel_v = fin(travel, 0.0)
                    i.aux = F4(from_p[0], from_p[1], d[0], d[1])
                    i.p2[0] = travel_v
                    var to_x = from_[0] + d[0] * travel_v
                    var to_y = from_[1] + d[1] * travel_v
                    var back_x = from_[0] - d[0] * travel_v * 0.06
                    var back_y = from_[1] - d[1] * travel_v * 0.06
                    v = 3.0
                    bounds = Rect.from_points(back_x, back_y, to_x, to_y).inflate(fin(i.p2[2] * 10.0 + 30.0, 30.0))
                case PulseStyle.Ripple(at):
                    if not in_window(layer.time, p.t0, p.duration):
                        return Optional[PackedLayer]()
                    var at_p = F2(fin(at[0], 0.0), fin(at[1], 0.0))
                    i.aux = F4(at_p[0], at_p[1], 0.0, 0.0)
                    if i.p0[2] <= 0.0:
                        var far: Float64 = 0.0
                        for c in corners(r):
                            var ddx = Float64(fin(c[0], 0.0)) - Float64(at_p[0])
                            var ddy = Float64(fin(c[1], 0.0)) - Float64(at_p[1])
                            far = max(far, sqrt(ddx * ddx + ddy * ddy))
                        i.p0[2] = fin(Float32(far), F32_MAX)
                    v = 4.0
                    bounds = r.inflate(1.0)
            i.t[2] = v
            kind = KIND_PULSE
        case Fx.Electric(p):
            i.t[0] = looped_t
            if p.zap.__bool__():
                var t0 = p.zap.value()
                if not in_window(layer.time, t0, ELECTRIC_ZAP_LIFE):
                    return Optional[PackedLayer]()
                i.t[0] = layer.time
            i.c0 = p.color.v4()
            i.c1 = p.core.v4()
            i.c2 = p.cool.v4()
            i.p0 = F4(fin(p.amplitude, 0.0), fin(p.frequency, 2.4), fin(p.speed, 0.0), fin(p.core_width, 0.6))
            i.p1 = F4(fin(p.intensity, 0.0), fin(p.glow, 0.0), fin(p.forks, 0.0), fin(p.flicker, 0.0))
            i.p2 = F4(Float32(min(max(Int(p.strands), 1), 3)), fin(p.gap, 0.0), fin(p.fork_len, 0.0), fin(p.occlusion, 0.0))
            var m = fin(i.p0[0] * 1.7 + i.p1[1] * 5.0, 0.0)
            kind = KIND_ELECTRIC
            match p.style:
                case ElectricStyle.Arc(a, b):
                    i.t[2] = 0.0
                    var fa = F2(fin(a[0], 0.0), fin(a[1], 0.0))
                    var fb = F2(fin(b[0], 0.0), fin(b[1], 0.0))
                    i.aux = F4(fa[0], fa[1], fb[0], fb[1])
                    var ddx = Float64(fb[0]) - Float64(fa[0])
                    var ddy = Float64(fb[1]) - Float64(fa[1])
                    var blen = fin(Float32(max(sqrt(ddx * ddx + ddy * ddy), 1.0)), F32_MAX)
                    bounds = Rect.from_points(a[0], a[1], b[0], b[1]).inflate(
                        fin(i.p1[1] * 5.0 + i.p0[3] * 3.0 + arc_reach(p, blen), 0.0)
                    )
                case ElectricStyle.Border():
                    i.t[2] = 1.0
                    bounds = r.inflate(fin(m + max(i.p2[1], 0.0) + i.p2[2] * 1.3, 0.0))
                case _:
                    i.t[2] = 2.0
                    bounds = r.inflate(fin(m + max(i.p2[1], 0.0) + i.p2[2] * 0.6, 0.0))
        case Fx.Fire(p):
            i.t[0] = looped_t
            var style_lane: Float32
            match p.style:
                case FireStyle.Top:
                    style_lane = 0.0
                case FireStyle.Border:
                    style_lane = 1.0
                case FireStyle.Heat:
                    style_lane = 0.0
                case _:
                    style_lane = 3.0
            i.t[2] = style_lane
            i.c0 = p.low.v4()
            i.c1 = p.mid.v4()
            i.c2 = p.hot.v4()
            var height = fin(p.height, 0.0)
            var ember_rise = fin(p.ember_rise, 0.0)
            var ember_size = fin(p.ember_size, 0.0)
            var ember_life = fin(p.ember_life, 0.1)
            var sides = fin(p.sides, 0.0)
            i.p0 = F4(height, fin(p.scale, 20.0), fin(p.speed, 0.0), fin(p.intensity, 0.0))
            var embers_lane: Float32 = Float32(0.0) if rm else Float32(min(p.embers, 40))
            i.p1 = F4(embers_lane, ember_rise, ember_size, ember_life)
            i.p2 = F4(fin(p.warp, 0.0), sides, fin(p.base_glow, 0.0), fin(p.occlusion, 0.0))
            i.p3 = F4(fin(p.swirl, 0.0), 0.0, 0.0, 0.0)
            # Embers: spawn up to 0.55 H, fly (v0 - vt) / drag, then drift vt for the rest of life.
            var ember_up: Float32 = 0.0
            var ember_side: Float32 = 0.0
            if p.embers > 0 and not rm:
                var life = max(ember_life, 0.1) * 1.4
                ember_up = fin(height * 0.55 + ember_rise * (1.48 / EMBER_DRAG + 0.32 * life) + ember_size * 4.0, 0.0)
                ember_side = fin(7.5 * max(ember_life, 0.1) * 1.4 + 9.0, 0.0)
            kind = KIND_FIRE
            if p.style == FireStyle.Border:
                bounds = r.inflate(fin(max(height * sides * 0.3, 2.5) * 4.6 + 2.0, 0.0))
            else:
                # Room above the flames for the smoke they leave (simulated fire).
                var up = fin(max(height * 2.6 + 8.0, ember_up) + 4.0, 0.0)
                bounds = Rect.new(r.x - ember_side, r.y - up, r.w + 2.0 * ember_side, up + 4.0)
        case Fx.Distort(d):
            kind = KIND_DISTORT
            match d:
                case DistortParams.HeatHaze(height, scale, speed, amount, whole_shape):
                    var h = fin(height, 0.0)
                    var am = fin(amount, 0.0)
                    i.t[0] = looped_t
                    i.t[2] = 0.0
                    i.p0 = F4(h, fin(scale, 14.0), fin(speed, 0.0), am)
                    i.p1 = F4(Float32(1.0) if whole_shape else Float32(0.0), 0.0, 0.0, 0.0)
                    if whole_shape:
                        bounds = r.inflate(fin(am + 2.0, 2.0))
                    else:
                        bounds = Rect.new(r.x - 4.0, r.y - h - 4.0, r.w + 8.0, fin(h + 12.0, 12.0))
                case DistortParams.Shockwave(at, reach, width, amount, chroma, t0, duration):
                    if not in_window(layer.time, t0, duration):
                        return Optional[PackedLayer]()
                    var at_p = F2(fin(at[0], 0.0), fin(at[1], 0.0))
                    var reach_f = fin(reach, 0.0)
                    var width_f = fin(width, 0.0)
                    var amount_f = fin(amount, 0.0)
                    var chroma_f = fin(chroma, 0.0)
                    i.t[2] = 1.0
                    i.aux = F4(at_p[0], at_p[1], 0.0, 0.0)
                    i.p0 = F4(reach_f, width_f, amount_f, chroma_f)
                    i.p1 = F4(t0, duration, 0.0, 0.0)
                    bounds = Rect.new(at[0], at[1], 0.0, 0.0).inflate(fin(reach_f + width_f * 5.0 + amount_f, 0.0))
                case DistortParams.Lens(l):
                    i.t[2] = 2.0
                    var veil = clampf(fin(l.veil, 0.0), 0.0, 1.0)
                    var frost: Float32 = l.frost if l.frost_blur_pt() > 0.0 else Float32(0.0)
                    i.xf[2] = Float32(1.0) if l.preserve_backdrop_alpha else Float32(0.0)
                    i.c0 = F4(fin(l.tint.r, 0.0), fin(l.tint.g, 0.0), fin(l.tint.b, 0.0), veil)
                    i.p0 = F4(fin(l.bevel, 0.0), fin(l.depth, 0.0), fin(l.dispersion, 0.0), fin(l.magnification, 1.0))
                    i.p1 = F4(clampf(fin(l.presence, 0.0), 0.0, 1.0), frost, fin(l.shadow, 0.0), fin(l.rim, 0.0))
                    var b = r
                    if l.second.__bool__():
                        var s2 = l.second.value()
                        var r2: Float32 = 0.0
                        if isfinite(s2.rect.w) and isfinite(s2.rect.h):
                            r2 = max(min(min(fin(s2.radius, 0.0), s2.rect.w * 0.5), s2.rect.h * 0.5), 0.0)
                        i.p2 = F4(fin(l.light_angle, 0.0), fin(l.tint_amount, 0.0), fin(l.union_k, 0.0), r2)
                        i.p3 = F4(fin(s2.rect.x, 0.0), fin(s2.rect.y, 0.0), fin(s2.rect.w, 0.0), fin(s2.rect.h, 0.0))
                        i.shape[3] = fin(l.morph, 0.0)
                        b = b.union(s2.rect)
                    else:
                        i.p2 = F4(fin(l.light_angle, 0.0), fin(l.tint_amount, 0.0), 0.0, 0.0)
                    bounds = b.inflate(28.0)
                case DistortParams.Crt(bulge, scanline, scan_depth, chroma, vignette, glow, roll, feather_raw):
                    var feather = fin(feather_raw, 0.0)
                    i.t[2] = 3.0
                    i.p0 = F4(fin(bulge, 0.0), fin(scanline, 0.0), fin(scan_depth, 0.0), fin(chroma, 0.0))
                    i.p1 = F4(fin(vignette, 0.0), fin(glow, 0.0), fin(roll, 0.0), feather)
                    bounds = r.inflate(feather)
                case DistortParams.ChromaSplit(offset, glitch, feather_raw):
                    var feather = fin(feather_raw, 0.0)
                    i.t[2] = 4.0
                    i.p0 = F4(fin(offset[0], 0.0), fin(offset[1], 0.0), fin(glitch, 0.0), feather)
                    bounds = r.inflate(feather)
        case Fx.MotionBlur(_, ms):
            var count = Float32(min(Int(ms.count), MAX_MOTION_SAMPLES))
            i.xf = F4(0.0, count, Float32(0.0) if ms.mode == BlurMode.Shutter else Float32(1.0), 0.0)
            i.aux = F4(fin(ms.blur[0], 0.0), fin(ms.blur[1], 0.0), 0.0, 0.0)
            kind = KIND_MOTION
            bounds = ms.bounds.inflate(2.0)
        case Fx.Shimmer(p):
            i.t[2] = 0.0
            i.c0 = p.color.v4()
            i.c1 = F4(fin(p.base.r, 0.0), fin(p.base.g, 0.0), fin(p.base.b, 0.0), fin(p.base_alpha, 0.0))
            i.p0 = F4(fin(p.period, 1.8), fin(p.band, 28.0), fin(p.angle, 0.0), fin(p.intensity, 0.0))
            i.p1 = F4(Float32(1.0) if p.use_mask else Float32(0.0), fin(p.pause, 0.0), fin(p.feather, 0.0), 0.0)
            kind = KIND_EXTRAS
            bounds = r.inflate(1.0)
        case Fx.Sparkles(p):
            if p.burst.__bool__():
                var t0 = p.burst.value()
                if not isfinite(p.life) or p.life <= 0.0 or not in_window(layer.time, t0, p.burst_life()):
                    return Optional[PackedLayer]()
            var margin = fin(p.margin, 0.0)
            var size = fin(p.size, 0.0)
            i.t[2] = 1.0
            i.c0 = p.color.v4()
            i.p0 = F4(Float32(min(p.count, 64)), fin(p.life, 0.0), size, fin(p.intensity, 0.0))
            i.p1 = F4(margin, 0.0, 0.0, 0.0)
            kind = KIND_EXTRAS
            bounds = r.inflate(fin(margin + size * SPARKLE_MAX_SCALE + 2.0, 2.0))
        case Fx.Aurora(p):
            i.t[2] = 2.0
            i.c0 = p.a.v4()
            i.c1 = p.b.v4()
            i.c2 = p.c.v4()
            i.p0 = F4(fin(p.scale, 120.0), fin(p.speed, 0.0), fin(p.intensity, 0.0), fin(p.feather, 0.0))
            kind = KIND_EXTRAS
            bounds = r.inflate(1.0)
        case Fx.Grain(p):
            i.t[2] = 3.0
            i.p0 = F4(fin(p.amount, 0.0), fin(p.fps, 0.0), fin(p.feather, 0.0), 0.0)
            kind = KIND_EXTRAS
            bounds = r.inflate(1.0)
        case Fx.Fill(p):
            var fb = fill_pack(p, i, rm, layer.time)
            if not fb.__bool__():
                return Optional[PackedLayer]()
            var b = fb.value()
            if not (isfinite(r.x) and isfinite(r.y) and isfinite(r.w) and isfinite(r.h)):
                b = r
            kind = KIND_FILL
            bounds = b

    return Optional[PackedLayer](PackedLayer(kind, i, bounds))


def layer_fill_tables(
    layer: FxLayer,
    mut i: InstRaw,
    mut data: List[F4],
    mut blue_noise: Optional[UInt32],
    mut scratch: LightningScratch,
):
    """Second stage, only for layers that survived culling: per-frame CPU tables into `data`
    (Rust `fill_with_scratch`)."""
    var t = i.t[0]
    var rm = layer.reduced_motion
    var rect = layer.shape.rect
    match layer.fx:
        case Fx.MotionBlur(_, ms):
            i.xf[0] = Float32(len(data))
            var count = min(Int(ms.count), MAX_MOTION_SAMPLES)
            for k in range(count):
                var x = ms.xforms[k]
                data.append(F4(fin(x[0], 1.0), fin(x[1], 0.0), fin(x[2], 0.0), fin(x[3], 1.0)))
                data.append(F4(fin(x[4], 0.0), fin(x[5], 0.0), fin(x[6], 0.0), fin(x[7], 0.0)))
        case Fx.Electric(p):
            i.xf = electric_with_scratch(p, layer.shape, t, layer.seed, rm, data, scratch)
        case Fx.Fire(p):
            if not rm and p.embers > 0:
                var fres = embers(p, rect, i.shape[0], t, layer.seed, data)
                i.xf = F4(fres[0], fres[1], 0.0, 0.0)
        case Fx.Sparkles(p):
            var fres = sparkles(p, rect, t, layer.seed, rm, data)
            i.xf = F4(fres[0], fres[1], 0.0, 0.0)
        case Fx.Aurora(p):
            var tt = CALM_T if rm else t
            i.xf = F4(aurora(p, rect, tt, layer.seed, data), Float32(AURORA_SAMPLES), 0.0, 0.0)
        case Fx.Fill(p):
            fill_tables(p, i, rect, t, layer.seed, data, blue_noise)
        case _:
            pass
