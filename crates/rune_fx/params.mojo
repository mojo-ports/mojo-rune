# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/params.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Effect parameter structs (`*Params`), their defaults, and their knob tables (`KNOBS`).
#
# PARTIAL PORT (111.10). Ported: Knob, GlowParams, PulseParams, ElectricParams, FireParams,
# LensParams, DistortParams, BlurMode, MotionBlurParams, Pose (affine/apply), MotionSamples (struct),
# invert, corners, ShimmerParams, SparkleParams, AuroraParams, GrainParams, is_moving.
# `MotionSamples::from_track` (111.3 run 3): a generic plain function `motion_samples_from_track[T: PoseTrack]`
# over the trait `PoseTrack` (`pose_at(t) -> Pose`), in place of the `impl Fn(f32) -> Pose` closure. Its unit
# test lives in params_tests.rs (111.10).
# `knob_defaults!` macro: each struct's `Default` is `default()` and its `KNOBS` is `knobs()`.
# Upstream `const` helpers (`ElectricParams::ZAP_LIFE`, `LensParams::DEFAULT_FROST_SIGMA`) are
# module-level `comptime` values here, since Mojo associated consts are not used in this port.

from std.math import ceil, cos, isfinite, sin, sqrt
from rune_fx.cpu.mod import SPARKLE_STAGGER, BURST_LIFE
from rune_fx.lib import Rgb, Shape, TAU32, rgb
from rune_motion.value import Rect

comptime F2 = SIMD[DType.float32, 2]
comptime F8 = SIMD[DType.float32, 8]
comptime MAX_MOTION_SAMPLES: Int = 64
comptime ELECTRIC_ZAP_LIFE: Float32 = 0.5
comptime LENS_DEFAULT_FROST_SIGMA: Float32 = 18.0
comptime _IDENTITY_AFFINE = F8(1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0)


@fieldwise_init
struct Knob(Copyable, ImplicitlyCopyable):
    """A tunable parameter with its range, for knobs panels."""

    var name: String
    var min: Float32
    var max: Float32
    var default: Float32


# ---------------------------------------------------------------- glow

enum GlowStyle(Copyable, ImplicitlyCopyable, Equatable):
    """Soft bloom, neon tube, aura flow, or mask bloom (`GlowStyle`)."""

    case Soft
    case Neon
    case Aura
    case Mask


@fieldwise_init
struct GlowParams(Copyable, ImplicitlyCopyable):
    var style: GlowStyle
    var color: Rgb
    var core: Rgb
    var third: Rgb
    var radius: Float32
    var intensity: Float32
    var inner: Float32
    var occlusion: Float32
    var breathe: Float32
    var breathe_period: Float32
    var heat: Float32
    var hot: Float32
    var aura_speed: Float32
    var rim_width: Float32
    var reach: Float32

    @staticmethod
    def default() -> GlowParams:
        return GlowParams(
            GlowStyle.Soft, rgb(0x7C5CFF), rgb(0xF4F0FF), rgb(0x22D3EE), 14.0, 1.0, 0.0, 0.15, 0.0, 2.6,
            1.0, 0.6, 0.12, 0.6, 4.5,
        )

    @staticmethod
    def knobs() -> List[Knob]:
        return [
            Knob("radius", 1.0, 64.0, 14.0),
            Knob("intensity", 0.0, 3.0, 1.0),
            Knob("inner", 0.0, 1.0, 0.0),
            Knob("occlusion", 0.0, 1.0, 0.15),
            Knob("breathe", 0.0, 1.0, 0.0),
            Knob("breathe_period", 0.4, 8.0, 2.6),
            Knob("heat", 0.0, 1.0, 1.0),
            Knob("hot", 0.0, 1.0, 0.6),
            Knob("aura_speed", 0.0, 1.0, 0.12),
            Knob("rim_width", 0.2, 3.0, 0.6),
            Knob("reach", 2.0, 8.0, 4.5),
        ]


# ---------------------------------------------------------------- pulse

union PulseStyle(Copyable, ImplicitlyCopyable):
    """Rings from the edge, a breathing halo, a heartbeat, a comet ping, or a tap ripple."""

    case Radar()
    case Breathe()
    case Heartbeat()
    case Ping(F2, F2, Float32)  # from, dir, travel
    case Ripple(F2)  # at


@fieldwise_init
struct PulseParams(Copyable, ImplicitlyCopyable):
    var style: PulseStyle
    var color: Rgb
    var core: Rgb
    var count: UInt32
    var period: Float32
    var reach: Float32
    var width: Float32
    var intensity: Float32
    var t0: Float32
    var duration: Float32
    var repeat: Float32
    var lag: Float32
    var head_radius: Float32
    var occlusion: Float32

    @staticmethod
    def default() -> PulseParams:
        return PulseParams(
            PulseStyle.Radar(), rgb(0x3B82F6), rgb(0xE8F1FF), 3, 2.4, 36.0, 1.6, 1.0, 0.0, 0.75, 0.0,
            0.16, 2.6, 0.15,
        )

    @staticmethod
    def knobs() -> List[Knob]:
        return [
            Knob("count", 1.0, 6.0, 3.0),
            Knob("period", 0.3, 6.0, 2.4),
            Knob("reach", 4.0, 200.0, 36.0),
            Knob("width", 0.3, 8.0, 1.6),
            Knob("intensity", 0.0, 3.0, 1.0),
            Knob("duration", 0.1, 3.0, 0.75),
            Knob("repeat", 0.0, 6.0, 0.0),
            Knob("lag", 0.02, 0.5, 0.16),
            Knob("head_radius", 0.5, 12.0, 2.6),
            Knob("occlusion", 0.0, 1.0, 0.15),
        ]


# ---------------------------------------------------------------- electric

union ElectricStyle(Copyable, ImplicitlyCopyable):
    case Arc(F2, F2)  # a, b
    case Border()
    case Charged()


@fieldwise_init
struct ElectricParams(Copyable, ImplicitlyCopyable):
    var style: ElectricStyle
    var color: Rgb
    var core: Rgb
    var cool: Rgb
    var amplitude: Float32
    var frequency: Float32
    var speed: Float32
    var core_width: Float32
    var intensity: Float32
    var glow: Float32
    var forks: Float32
    var flicker: Float32
    var strands: UInt32
    var gap: Float32
    var fork_len: Float32
    var occlusion: Float32
    var zap: Optional[Float32]

    @staticmethod
    def default() -> ElectricParams:
        return ElectricParams(
            ElectricStyle.Border(), rgb(0x4F8DFF), rgb(0xEAF3FF), rgb(0x7A4DFF), 5.0, 2.4, 3.2, 0.6, 1.0,
            5.0, 0.55, 0.45, 2, 2.0, 20.0, 0.12, Optional[Float32](),
        )

    @staticmethod
    def charged() -> ElectricParams:
        """The calm border for UI: a charged hairline that crawls."""
        var d = ElectricParams.default()
        d.style = ElectricStyle.Charged()
        d.amplitude = 1.1
        d.frequency = 3.0
        d.speed = 2.0
        d.core_width = 0.5
        d.glow = 4.0
        d.forks = 0.25
        d.flicker = 0.0
        d.strands = 1
        d.gap = 0.5
        d.fork_len = 14.0
        d.intensity = 0.9
        return d^

    @staticmethod
    def knobs() -> List[Knob]:
        return [
            Knob("amplitude", 0.0, 24.0, 5.0),
            Knob("frequency", 0.5, 8.0, 2.4),
            Knob("speed", 0.0, 10.0, 3.2),
            Knob("core_width", 0.2, 3.0, 0.6),
            Knob("intensity", 0.0, 3.0, 1.0),
            Knob("glow", 1.0, 20.0, 5.0),
            Knob("forks", 0.0, 1.0, 0.55),
            Knob("flicker", 0.0, 1.0, 0.45),
            Knob("strands", 1.0, 3.0, 2.0),
            Knob("gap", -6.0, 12.0, 2.0),
            Knob("fork_len", 2.0, 60.0, 20.0),
            Knob("occlusion", 0.0, 1.0, 0.12),
        ]


# ---------------------------------------------------------------- fire

enum FireStyle(Copyable, ImplicitlyCopyable, Equatable):
    case Top
    case Border
    case Heat
    case Embers


@fieldwise_init
struct FireParams(Copyable, ImplicitlyCopyable):
    var style: FireStyle
    var low: Rgb
    var mid: Rgb
    var hot: Rgb
    var height: Float32
    var scale: Float32
    var speed: Float32
    var intensity: Float32
    var embers: UInt32
    var ember_rise: Float32
    var ember_size: Float32
    var ember_life: Float32
    var warp: Float32
    var sides: Float32
    var base_glow: Float32
    var occlusion: Float32
    var swirl: Float32
    var smoke: Float32

    @staticmethod
    def default() -> FireParams:
        return FireParams(
            FireStyle.Top, rgb(0x8A1405), rgb(0xFF5A14), rgb(0xFFC65A), 54.0, 20.0, 1.5, 1.0, 16, 58.0,
            0.8, 1.5, 1.0, 0.32, 0.5, 0.25, 0.0, 0.5,
        )

    @staticmethod
    def heat() -> FireParams:
        var d = FireParams.default()
        d.style = FireStyle.Heat
        d.low = rgb(0x7A1606)
        d.mid = rgb(0xF0601A)
        d.hot = rgb(0xFFC062)
        d.height = 15.0
        d.scale = 7.0
        d.speed = 1.3
        d.intensity = 0.8
        d.embers = 4
        d.ember_rise = 30.0
        d.ember_size = 0.55
        d.ember_life = 1.1
        d.warp = 0.8
        d.base_glow = 0.35
        d.occlusion = 0.1
        return d^

    @staticmethod
    def plasma() -> FireParams:
        """Plasma: cool palette, swirling, around the border."""
        var d = FireParams.default()
        d.style = FireStyle.Border
        d.low = rgb(0x3A1690)
        d.mid = rgb(0x7B5CFF)
        d.hot = rgb(0x9FE8FF)
        d.height = 30.0
        d.scale = 16.0
        d.speed = 1.1
        d.intensity = 0.95
        d.embers = 0
        d.warp = 1.0
        d.sides = 0.55
        d.base_glow = 0.6
        d.swirl = 0.8
        return d^

    @staticmethod
    def knobs() -> List[Knob]:
        return [
            Knob("height", 4.0, 160.0, 54.0),
            Knob("scale", 4.0, 80.0, 20.0),
            Knob("speed", 0.0, 5.0, 1.5),
            Knob("intensity", 0.0, 3.0, 1.0),
            Knob("embers", 0.0, 40.0, 16.0),
            Knob("ember_rise", 0.0, 200.0, 58.0),
            Knob("ember_size", 0.2, 3.0, 0.8),
            Knob("ember_life", 0.2, 4.0, 1.5),
            Knob("warp", 0.0, 3.0, 1.0),
            Knob("sides", 0.0, 1.0, 0.32),
            Knob("base_glow", 0.0, 2.0, 0.5),
            Knob("occlusion", 0.0, 1.0, 0.25),
            Knob("swirl", 0.0, 3.0, 0.0),
            Knob("smoke", 0.0, 2.0, 0.5),
        ]


# ---------------------------------------------------------------- lens and distortion


@fieldwise_init
struct LensParams(Copyable, ImplicitlyCopyable):
    var bevel: Float32
    var depth: Float32
    var dispersion: Float32
    var magnification: Float32
    var presence: Float32
    var frost: Float32
    var shadow: Float32
    var rim: Float32
    var light_angle: Float32
    var tint: Rgb
    var tint_amount: Float32
    var second: Optional[Shape]
    var union_k: Float32
    var morph: Float32
    var frost_sigma: Float32
    var veil: Float32
    var preserve_backdrop_alpha: Bool

    @staticmethod
    def default() -> LensParams:
        return LensParams(
            14.0, 16.0, 0.14, 1.04, 1.0, 0.0, 0.35, 1.6, -2.09, rgb(0xFFFFFF), 0.0,
            Optional[Shape](), 22.0, 0.0, LENS_DEFAULT_FROST_SIGMA, 0.0, False,
        )

    def frost_blur_pt(self) -> Float32:
        """Effective backdrop blur sigma in points; 0 when non-finite or non-positive."""
        if not isfinite(self.frost) or not isfinite(self.frost_sigma):
            return 0.0
        var blur = clampf01(self.frost) * max(self.frost_sigma, 0.0)
        if isfinite(blur):
            return blur
        return 0.0


def clampf01(x: Float32) -> Float32:
    return min(max(x, 0.0), 1.0)


union DistortParams(Copyable, ImplicitlyCopyable):
    case HeatHaze(Float32, Float32, Float32, Float32, Bool)  # height, scale, speed, amount, whole_shape
    case Shockwave(F2, Float32, Float32, Float32, Float32, Float32, Float32)  # at, reach, width, amount, chroma, t0, duration
    case Lens(LensParams)
    case Crt(Float32, Float32, Float32, Float32, Float32, Float32, Float32, Float32)  # bulge, scanline, scan_depth, chroma, vignette, glow, roll, feather
    case ChromaSplit(F2, Float32, Float32)  # offset, glitch, feather


def distort_shockwave(at: F2, t0: Float32) -> DistortParams:
    return DistortParams.Shockwave(at, 160.0, 14.0, 9.0, 0.35, t0, 0.9)


def distort_crt() -> DistortParams:
    return DistortParams.Crt(0.08, 1.5, 0.28, 0.8, 0.6, 0.35, 1.0, 2.0)


def distort_chroma_split(offset: F2) -> DistortParams:
    return DistortParams.ChromaSplit(offset, 0.0, 2.0)


# ---------------------------------------------------------------- motion blur

enum BlurMode(Copyable, ImplicitlyCopyable, Equatable):
    case Shutter
    case Directional


@fieldwise_init
struct MotionBlurParams(Copyable, ImplicitlyCopyable):
    var mode: BlurMode
    var shutter_angle: Float32
    var frame_dt: Float32
    var max_samples: UInt32
    var px_per_sample: Float32
    var smooth_shutter: Bool

    @staticmethod
    def default() -> MotionBlurParams:
        return MotionBlurParams(BlurMode.Shutter, 180.0, Float32(1.0) / Float32(60.0), 48, 1.25, True)

    @staticmethod
    def knobs() -> List[Knob]:
        return [
            Knob("shutter_angle", 0.0, 360.0, 180.0),
            Knob("max_samples", 1.0, 64.0, 48.0),
            Knob("px_per_sample", 0.5, 6.0, 1.25),
        ]


@fieldwise_init
struct Pose(Copyable, ImplicitlyCopyable, Equatable):
    var x: Float32
    var y: Float32
    var rotation: Float32
    var scale: Float32
    var opacity: Float32

    @staticmethod
    def default() -> Pose:
        return Pose(0.0, 0.0, 0.0, 1.0, 1.0)

    def affine(self, rest: Rect) -> F8:
        """Affine [a, b, c, d, tx, ty] about the rect's centre (lanes 0..5)."""
        var c0 = rest.center()
        var cx = c0.x
        var cy = c0.y
        var s = sin(self.rotation)
        var c = cos(self.rotation)
        var a = c * self.scale
        var b = s * self.scale
        var cc = -s * self.scale
        var d = c * self.scale
        var tx = cx + self.x - (a * cx + cc * cy)
        var ty = cy + self.y - (b * cx + d * cy)
        return F8(a, b, cc, d, tx, ty, 0.0, 0.0)

    def apply(self, rest: Rect, px: Float32, py: Float32) -> F2:
        var m = self.affine(rest)
        return F2(m[0] * px + m[2] * py + m[4], m[1] * px + m[3] * py + m[5])


def invert(m: F8) -> F8:
    """Inverse of the affine in lanes 0..5, or identity when singular or non-finite."""
    for i in range(6):
        if not isfinite(m[i]):
            return _IDENTITY_AFFINE
    var a = m[0]
    var b = m[1]
    var c = m[2]
    var d = m[3]
    var tx = m[4]
    var ty = m[5]
    var det = a * d - b * c
    if not isfinite(det) or abs(det) < 1e-9:
        return _IDENTITY_AFFINE
    var idv = 1.0 / det
    var ia = d * idv
    var ib = -b * idv
    var ic = -c * idv
    var idd = a * idv
    var out = F8(ia, ib, ic, idd, -(ia * tx + ic * ty), -(ib * tx + idd * ty), 0.0, 0.0)
    for i in range(6):
        if not isfinite(out[i]):
            return _IDENTITY_AFFINE
    return out


def corners(r: Rect) -> List[F2]:
    var out = List[F2]()
    out.append(F2(r.x, r.y))
    out.append(F2(r.x + r.w, r.y))
    out.append(F2(r.x, r.y + r.h))
    out.append(F2(r.x + r.w, r.y + r.h))
    return out^


@fieldwise_init
struct MotionSamples(Copyable):
    """Per-sample affine + weight table for a moving layer (`MotionSamples`).

    `xforms[i]` lanes: [inv a, inv b, inv c, inv d, inv tx, inv ty, weight*opacity, 0]. The Rust
    `[[f32; 8]; MAX_MOTION_SAMPLES]` is a `List` of `F8` here, sized by `new`."""

    var count: UInt32
    var mode: BlurMode
    var xforms: List[F8]
    var bounds: Rect
    var blur: F2
    var travel_px: Float32

    @staticmethod
    def still(rest: Rect) -> MotionSamples:
        var xs = List[F8]()
        for _ in range(MAX_MOTION_SAMPLES):
            xs.append(F8(0.0))
        return MotionSamples(1, BlurMode.Shutter, xs^, rest, F2(0.0, 0.0), 0.0)

    def is_moving(self) -> Bool:
        return self.count > 1


# `MotionSamples::from_track` takes `impl Fn(f32) -> Pose`. Mojo 1.3 has no closures, so the track is a
# generic parameter bound to `PoseTrack` (a plain function, no trait objects): any type with a `pose_at`
# method is a track.


trait PoseTrack:
    """A node's analytic track: the pose at any time (`impl Fn(f32) -> Pose` in Rust)."""

    def pose_at(self, t: Float32) -> Pose:
        ...


def _put_sample(rest: Rect, mut s: MotionSamples, i: Int, pose: Pose, w: Float32):
    """`put` in `from_track`: sample `i` is the pose's inverse affine, weighted and opacity-scaled;
    the bounds grow to cover the rest rect's corners under the pose."""
    var inv = invert(pose.affine(rest))
    var op = pose.opacity if isfinite(pose.opacity) else Float32(0.0)
    s.xforms[i] = F8(inv[0], inv[1], inv[2], inv[3], inv[4], inv[5], w * op, 0.0)
    var have = False
    var b = Rect(0.0, 0.0, 0.0, 0.0)
    for c in corners(rest):
        var q = pose.apply(rest, c[0], c[1])
        var r = Rect.new(q[0], q[1], 0.0, 0.0)
        if have:
            b = b.union(r)
        else:
            b = r
            have = True
    if i == 0:
        s.bounds = b
    else:
        s.bounds = s.bounds.union(b)


def motion_samples_from_track[T: PoseTrack](
    p: MotionBlurParams, rest: Rect, t: Float32, scale: Float32, track: T
) -> MotionSamples:
    """Sample `track` inside the shutter interval centred on `t` (`MotionSamples::from_track`).

    The sample count scales with on-screen travel: 1 at rest, so a resting node costs nothing extra
    (`is_moving()` is false and the caller draws the node normally)."""
    var s = MotionSamples.still(rest)
    s.mode = p.mode
    if not isfinite(t):
        s.xforms[0] = F8(1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0)
        return s^
    var pm = track.pose_at(t)
    var open_raw = p.frame_dt * p.shutter_angle / 360.0
    var open: Float32 = 0.0
    if isfinite(p.frame_dt) and isfinite(p.shutter_angle) and isfinite(open_raw) and open_raw > 0.0:
        open = open_raw
    var t0 = t - open * 0.5
    var t1 = t + open * 0.5
    if open <= 0.0 or not isfinite(t0) or not isfinite(t1) or not isfinite(scale) or scale <= 0.0:
        _put_sample(rest, s, 0, pm, 1.0)
        return s^
    var pa = track.pose_at(t0)
    var pb = track.pose_at(t1)
    # Travel: max corner displacement between open, middle and close (catches rotation arcs).
    var travel: Float32 = 0.0
    for c in corners(rest):
        var a = pa.apply(rest, c[0], c[1])
        var m = pm.apply(rest, c[0], c[1])
        var b = pb.apply(rest, c[0], c[1])
        var dx1 = m[0] - a[0]
        var dy1 = m[1] - a[1]
        var dx2 = b[0] - m[0]
        var dy2 = b[1] - m[1]
        var seg = sqrt(dx1 * dx1 + dy1 * dy1) + sqrt(dx2 * dx2 + dy2 * dy2)
        if isfinite(seg):
            travel = max(travel, seg)
    var travel_px = travel * scale
    s.travel_px = travel_px if isfinite(travel_px) else Float32(0.0)
    var px_per_sample = max(p.px_per_sample, Float32(0.25)) if isfinite(p.px_per_sample) else Float32(1.25)
    var mx = min(max(Int(p.max_samples), 1), MAX_MOTION_SAMPLES)
    var want = 1
    if s.travel_px > 0.0:
        var q = min(ceil(s.travel_px / px_per_sample), Float32(mx))
        want = min(max(Int(q), 1), mx)
    if want <= 1:
        _put_sample(rest, s, 0, pm, 1.0)
        return s^
    if p.mode == BlurMode.Shutter:
        var w = List[Float32]()
        var sum: Float32 = 0.0
        for i in range(want):
            var u = (Float32(i) + 0.5) / Float32(want)
            var wi: Float32 = 1.0
            if p.smooth_shutter:
                wi = 0.5 - 0.5 * cos(TAU32 * u)
            w.append(wi)
            sum += wi
        var dt = t1 - t0
        for i in range(want):
            var u = (Float32(i) + 0.5) / Float32(want)
            var ti = t0 + dt * u if isfinite(dt) else t0 * (1.0 - u) + t1 * u
            var pose = track.pose_at(ti if isfinite(ti) else t)
            _put_sample(rest, s, i, pose, w[i] / sum)
        s.count = UInt32(want)
    else:
        _put_sample(rest, s, 0, pm, 1.0)
        var bx = pb.x - pa.x
        var by = pb.y - pa.y
        s.blur = F2(bx, by) if (isfinite(bx) and isfinite(by)) else F2(0.0, 0.0)
        s.count = UInt32(min(want, 32))
        # Bounds: current rect swept along the blur vector.
        var hx = s.blur[0] * 0.5
        var hy = s.blur[1] * 0.5
        var r = s.bounds
        s.bounds = Rect.new(r.x - hx, r.y - hy, r.w, r.h).union(Rect.new(r.x + hx, r.y + hy, r.w, r.h))
    return s^


# ---------------------------------------------------------------- shimmer, sparkles, aurora, grain


@fieldwise_init
struct ShimmerParams(Copyable, ImplicitlyCopyable):
    var color: Rgb
    var base: Rgb
    var base_alpha: Float32
    var period: Float32
    var band: Float32
    var angle: Float32
    var intensity: Float32
    var use_mask: Bool
    var pause: Float32
    var feather: Float32

    @staticmethod
    def default() -> ShimmerParams:
        return ShimmerParams(rgb(0xFFFFFF), rgb(0x1C1F26), 0.0, 1.8, 28.0, 0.35, 0.16, False, 0.3, 0.0)

    @staticmethod
    def knobs() -> List[Knob]:
        return List[Knob]()


@fieldwise_init
struct SparkleParams(Copyable, ImplicitlyCopyable):
    var color: Rgb
    var count: UInt32
    var life: Float32
    var size: Float32
    var intensity: Float32
    var margin: Float32
    var burst: Optional[Float32]

    @staticmethod
    def default() -> SparkleParams:
        return SparkleParams(rgb(0xFFE6A8), 6, 1.5, 7.0, 1.0, 10.0, Optional[Float32]())

    def burst_life(self) -> Float32:
        return SPARKLE_STAGGER + self.life * BURST_LIFE * 1.3

    @staticmethod
    def knobs() -> List[Knob]:
        return List[Knob]()


@fieldwise_init
struct AuroraParams(Copyable, ImplicitlyCopyable):
    var a: Rgb
    var b: Rgb
    var c: Rgb
    var scale: Float32
    var speed: Float32
    var intensity: Float32
    var feather: Float32

    @staticmethod
    def default() -> AuroraParams:
        return AuroraParams(rgb(0x16C79A), rgb(0x3B6CFF), rgb(0xA23BFF), 120.0, 0.25, 0.5, 40.0)

    @staticmethod
    def knobs() -> List[Knob]:
        return List[Knob]()


@fieldwise_init
struct GrainParams(Copyable, ImplicitlyCopyable):
    var amount: Float32
    var fps: Float32
    var feather: Float32

    @staticmethod
    def default() -> GrainParams:
        return GrainParams(0.03, 0.0, 0.0)

    @staticmethod
    def knobs() -> List[Knob]:
        return List[Knob]()
