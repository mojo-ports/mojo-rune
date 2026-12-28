# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# PORT STATUS (111.3). Ported: Shape, Rgb, rgb, Phase, Heat, OneShot, OneShots, Place, Source, NO_CLIP,
# FxBlend, FxCost, FxSlot, Fx (union of the eleven effects), FxLayer.
# `cpu::hu` is in cpu/mod.mojo (111.6); `pack::fin` is `fin` here. pack.mojo (InstRaw, pack_layer,
# layer_fill_tables) is ported (111.3 run 3). The FxLayer builders and is_animating/silent are methods here.
# Not in this file: the `pub use` re-exports (Mojo imports from the owning module instead), and the
# `renderer` module (FxRenderer, FxFrame, FxOptions, FxStats, MaskPyramid), which needs rune_gpu.
# Circular imports between lib.mojo, params.mojo, cpu/mod.mojo and fill/ are fine in Mojo 1.3.
#
# 2026-12-28 (111.3): Fx and FxLayer added, with params (111.10) and fill types (111.6, 111.18 styles)
# ported in their own files. The catalog's fill-bound remainder stays with 111.18 (plan cycle break).

from std.math import exp, isfinite
from rune_motion.value import Rect, srgb_decode, srgb_encode
from rune_fx.params import (
    GlowParams,
    GlowStyle,
    PulseParams,
    PulseStyle,
    ELECTRIC_ZAP_LIFE,
    ElectricParams,
    ElectricStyle,
    FireParams,
    FireStyle,
    DistortParams,
    MotionBlurParams,
    MotionSamples,
    ShimmerParams,
    SparkleParams,
    AuroraParams,
    GrainParams,
)
from rune_fx.fill.mod import FillParams
from rune_fx.cpu.mod import hu


def fin(x: Float32, fallback: Float32) -> Float32:
    """rune-fx `pack::fin`: `x` when finite, else `fallback`."""
    if isfinite(x):
        return x
    return fallback


comptime PI32: Float32 = 3.1415927410125732
comptime TAU32: Float32 = 6.2831854820251465
comptime FRAC_PI_2_32: Float32 = 1.5707963705062866


def clampf(x: Float32, lo: Float32, hi: Float32) -> Float32:
    """`f32::clamp`: `x` limited to [lo, hi]."""
    return min(max(x, lo), hi)


# ---------------------------------------------------------------- geometry / colour


@fieldwise_init
struct Shape(Copyable, ImplicitlyCopyable):
    """The node's shape, in points. Capsules and circles are rounded rects with radius = min(w, h) / 2."""

    var rect: Rect
    var radius: Float32

    @staticmethod
    def rounded(x: Float32, y: Float32, w: Float32, h: Float32, radius: Float32) -> Shape:
        return Shape(Rect.new(x, y, w, h), radius)

    @staticmethod
    def capsule(x: Float32, y: Float32, w: Float32, h: Float32) -> Shape:
        return Shape(Rect.new(x, y, w, h), min(w, h) * 0.5)

    @staticmethod
    def circle(cx: Float32, cy: Float32, r: Float32) -> Shape:
        return Shape(Rect.new(cx - r, cy - r, 2.0 * r, 2.0 * r), r)


@fieldwise_init
struct Rgb(Copyable, ImplicitlyCopyable):
    """Linear-light RGB."""

    var r: Float32
    var g: Float32
    var b: Float32

    def hex(self) -> UInt32:
        """To sRGB hex (0xRRGGBB), rounding."""
        return (_srgb_byte(self.r) << 16) | (_srgb_byte(self.g) << 8) | _srgb_byte(self.b)

    def v4(self) -> SIMD[DType.float32, 4]:
        """(r, g, b, 1) with non-finite channels set to 0 (`Rgb::v4`)."""
        return SIMD[DType.float32, 4](fin(self.r, 0.0), fin(self.g, 0.0), fin(self.b, 0.0), 1.0)


def _srgb_byte(c: Float32) -> UInt32:
    var x = srgb_encode(min(max(c, 0.0), 1.0)) * 255.0
    return UInt32(Int(round(x)))


def rgb(hex: UInt32) -> Rgb:
    """Convert sRGB hex (0xRRGGBB) to linear."""
    var r = srgb_decode(Float32((hex >> 16) & 0xFF) / 255.0)
    var g = srgb_decode(Float32((hex >> 8) & 0xFF) / 255.0)
    var b = srgb_decode(Float32(hex & 0xFF) / 255.0)
    return Rgb(r, g, b)


# ---------------------------------------------------------------- time helpers


@fieldwise_init
struct Phase(Copyable, ImplicitlyCopyable):
    """Continuous phase clock for effects whose speed animates: `at(t)` never jumps when
    `set_speed` is called (no phase jump when a speed changes)."""

    var speed: Float32
    var offset: Float32

    @staticmethod
    def new(speed: Float32) -> Phase:
        return Phase(fin(speed, 0.0), 0.0)

    def at(self, t: Float32) -> Float32:
        """Effect time to pass as the layer's time (the shaders multiply by their own nominal rates)."""
        var offset = fin(self.offset, 0.0)
        if not isfinite(t) or not isfinite(self.speed):
            return offset
        return fin(t * self.speed + offset, offset)

    def set_speed(mut self, t: Float32, speed: Float32):
        if not isfinite(t) or not isfinite(speed):
            return
        var next_offset = fin(self.offset, 0.0) + t * (fin(self.speed, 0.0) - speed)
        if isfinite(next_offset):
            self.offset = next_offset
            self.speed = speed


@fieldwise_init
struct Heat(Copyable, ImplicitlyCopyable):
    """Heat of a light that is switched on/off: rises over `attack` s, cools exponentially with
    time constant `cool` s once off. Feed into `GlowParams::heat`: lights cool, never cut.

    Upstream keeps the switch as `enum Switch { Off { since, from }, On { since, from } }`. Both
    variants carry the same two fields, so this port stores them as `is_on` + `since` + `from_`."""

    var attack: Float32
    var cool: Float32
    var is_on: Bool
    var since: Float32
    var from_: Float32

    @staticmethod
    def new(attack: Float32, cool: Float32) -> Heat:
        return Heat(fin(attack, 1e-3), fin(cool, 1e-3), False, 0.0, 0.0)

    def set(mut self, t: Float32, on: Bool):
        if not isfinite(t):
            return
        var cur = self.at(t)
        if not self.is_on and on:
            self.is_on = True
            self.since = t
            self.from_ = cur
        elif self.is_on and not on:
            self.is_on = False
            self.since = t
            self.from_ = cur

    def at(self, t: Float32) -> Float32:
        var from_ = min(max(fin(self.from_, 0.0), 0.0), 1.0)
        if not isfinite(t) or not isfinite(self.since):
            return from_
        if self.is_on:
            var k: Float32 = 0.0
            if t >= self.since:
                k = min(max((t - self.since) / self._attack(), 0.0), 1.0)
            var inv = 1.0 - k
            var e = 1.0 - inv * inv * inv
            return from_ + (1.0 - from_) * e
        return from_ * exp(-max(t - self.since, 0.0) / self._cool())

    def is_active(self, t: Float32) -> Bool:
        """Still changing, so worth ticking frames for: warming up, or not yet cooled to nothing.
        A light that has finished warming holds still."""
        if not isfinite(t):
            return False
        if self.is_on:
            return isfinite(self.since) and t < self.since + self._attack()
        return self.at(t) > 1.0 / 512.0

    def _attack(self) -> Float32:
        return max(fin(self.attack, 1e-3), 1e-3)

    def _cool(self) -> Float32:
        return max(fin(self.cool, 1e-3), 1e-3)


# ---------------------------------------------------------------- one-shot instances

# How long a retired instance takes to fade out (`OneShots::FADE`).
comptime ONE_SHOT_FADE: Float32 = 0.16


@fieldwise_init
struct OneShot[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    """One triggered instance. `retired` is the time it started fading out, if it has."""

    var t0: Float32
    var data: Self.T
    var seed: UInt32
    var retired: Optional[Float32]


struct OneShots[T: ImplicitlyCopyable & Deinitable](Movable):
    """Capped set of short-lived instances (sparkles, pulses) on a layer's clock.

    `trigger` retires the oldest live instance when over `cap`, and drops the most faded
    instances first under a storm of triggers. `live` returns each instance with its opacity."""

    var cap: Int
    var shots: List[OneShot[Self.T]]
    var count: UInt32

    def __init__(out self, cap: Int):
        self.cap = max(cap, 1)
        self.shots = List[OneShot[Self.T]]()
        self.count = 0

    def trigger(mut self, t: Float32, data: Self.T):
        if not isfinite(t):
            return
        var kept = List[OneShot[Self.T]]()
        for s in self.shots:
            if s.retired.__bool__() == False or t - s.retired.value() < ONE_SHOT_FADE:
                kept.append(s)
        self.shots = kept^

        var active = 0
        for s in self.shots:
            if s.retired.__bool__() == False:
                active += 1
        if active >= self.cap:
            var best = -1
            for i in range(len(self.shots)):
                if self.shots[i].retired.__bool__() == False:
                    if best < 0 or self.shots[i].t0 < self.shots[best].t0:
                        best = i
            if best >= 0:
                self.shots[best].retired = Optional[Float32](t)

        # Retired instances are fading; under a storm of triggers drop the most faded first.
        var max_shots = self.cap * 2
        while len(self.shots) >= max_shots:
            var idx = 0
            var idx_key = _retired_key(self.shots[0].retired)
            for i in range(1, len(self.shots)):
                var key = _retired_key(self.shots[i].retired)
                if key < idx_key:
                    idx = i
                    idx_key = key
            _ = self.shots.pop(idx)

        self.count = self.count + 1
        self.shots.append(OneShot[Self.T](t, data, hu(self.count, 0x51ED), Optional[Float32]()))

    def live(self, t: Float32, life: Float32) -> List[Tuple[OneShot[Self.T], Float32]]:
        """Instances alive at `t` (started less than `life` seconds ago) with their opacity."""
        var out = List[Tuple[OneShot[Self.T], Float32]]()
        for s in self.shots:
            var k: Float32 = 1.0
            if s.retired.__bool__():
                var x = min(max((t - s.retired.value()) / ONE_SHOT_FADE, 0.0), 1.0)
                k = 1.0 - x * x * (3.0 - 2.0 * x)
            if t - s.t0 < life and k > 0.0:
                out.append((s, k))
        return out^

    def prune(mut self, t: Float32, life: Float32):
        """Drop instances that finished (older than `life`) or faded out."""
        var kept = List[OneShot[Self.T]]()
        for s in self.shots:
            var faded_out = False
            if s.retired.__bool__():
                faded_out = not (t - s.retired.value() < ONE_SHOT_FADE)
            if t - s.t0 < life and not faded_out:
                kept.append(s)
        self.shots = kept^

    def is_animating(self, t: Float32, life: Float32) -> Bool:
        return len(self.live(t, life)) > 0

    def clear(mut self):
        self.shots = List[OneShot[Self.T]]()


def _retired_key(r: Optional[Float32]) -> Float32:
    """Sort key for the drop-most-faded pass: `f32::MAX` for an instance still live."""
    if r.__bool__():
        return r.value()
    return 3.4028234663852886e38


# ---------------------------------------------------------------- Fx / layers


enum Place(Copyable, ImplicitlyCopyable):
    case Under
    case Over


@fieldwise_init
struct Source(Copyable, ImplicitlyCopyable):
    """Which texture a layer samples (`FxFrame::sources[slot]`) and the rect (pt) it covers."""

    var slot: UInt32
    var rect: Rect


def NO_CLIP() -> SIMD[DType.float32, 4]:
    """Default unclipped rectangle for `FxSlot.clip`, matching `rune::render::NO_CLIP`."""
    return SIMD[DType.float32, 4](-1e6, -1e6, 1e6, 1e6)


enum FxBlend(Copyable, ImplicitlyCopyable):
    """How an effect layer composites onto the target beneath it (`FxSlot.blend`).

    `Normal` is premultiplied source-over. `Multiply`, `Screen`, `Overlay` and `SoftLight`
    evaluate the W3C separable formulas in the frame's working colour space."""

    case Normal
    case Multiply
    case Screen
    case Overlay
    case SoftLight

    def needs_backdrop(self) -> Bool:
        """True when the blend mode samples the backdrop texture in the fragment shader."""
        match self:
            case Self.Multiply:
                return True
            case Self.Overlay:
                return True
            case Self.SoftLight:
                return True
            case _:
                return False

    def cost(self) -> FxCost:
        """Additional per-pixel cost of this blend mode on top of the effect's own `Fx.cost`."""
        match self:
            case Self.Normal:
                return FxCost(0, 0, 0, False, False)
            case Self.Screen:
                return FxCost(0, 0, 0, False, False)
            case _:
                return FxCost(0, 1, 1, True, False)

    def code(self) -> UInt32:
        match self:
            case Self.Normal:
                return 0
            case Self.Multiply:
                return 1
            case Self.Screen:
                return 2
            case Self.Overlay:
                return 3
            case _:
                return 4


@fieldwise_init
struct FxCost(Copyable, ImplicitlyCopyable, Equatable):
    """What a layer costs per covered pixel (plus the quad area reported by `FxStats`)."""

    var passes: UInt32
    var samples: UInt32
    var alu: UInt32
    var backdrop: Bool
    var source: Bool


@fieldwise_init
struct FxSlot(Copyable, ImplicitlyCopyable):
    """Per-layer placement in a Rune effect slot. Passed separately to
    `FxRenderer.prepare_with_slots` so existing `FxLayer` and `FxFrame` literals stay valid.

    Rust field names `scale`, `clip`, `backdrop_srgb` clash with the builder methods of the same
    name, so the Mojo fields carry a suffix."""

    var scale_px: Float32
    var clip_box: SIMD[DType.float32, 4]
    var fade_words: SIMD[DType.uint32, 4]
    var srgb_override: Bool
    var srgb_on: Bool
    var blend_mode: FxBlend

    @staticmethod
    def default() -> FxSlot:
        return FxSlot(0.0, NO_CLIP(), SIMD[DType.uint32, 4](0, 0, 0, 0), False, False, FxBlend.Normal)

    def backdrop_srgb(var self, on: Bool) -> FxSlot:
        """Whether backdrop samples need software sRGB decoding. Set False for an `*Srgb` view
        (which hardware decodes) or a linear `Rgba16Float` input, even in sRGB mode."""
        self.srgb_override = True
        self.srgb_on = on
        return self^

    def scale(var self, scale: Float32) -> FxSlot:
        """Device pixels per point (`EffectSite.scale`); zero uses `FxFrame.scale`."""
        self.scale_px = scale
        return self^

    def clip(var self, clip: SIMD[DType.float32, 4], fade: SIMD[DType.uint32, 4]) -> FxSlot:
        """Window device-pixel clip and packed soft-edge / rounded-clip words."""
        self.clip_box = clip
        self.fade_words = fade
        return self^

    def blend(var self, blend: FxBlend) -> FxSlot:
        """Blend mode for compositing this layer onto the target beneath it."""
        self.blend_mode = blend
        return self^


def _c(samples: UInt32, alu: UInt32) -> FxCost:
    """A single-pass cost with the given per-pixel samples and ALU (`c` in `Fx::cost`)."""
    return FxCost(1, samples, alu, False, False)


union Fx(Copyable):
    """An effect and its params (`Fx`). A layer's effect is one of these."""

    case Glow(GlowParams)
    case Pulse(PulseParams)
    case Electric(ElectricParams)
    case Fire(FireParams)
    case Distort(DistortParams)
    case MotionBlur(MotionBlurParams, MotionSamples)
    case Shimmer(ShimmerParams)
    case Sparkles(SparkleParams)
    case Aurora(AuroraParams)
    case Grain(GrainParams)
    case Fill(FillParams)

    @staticmethod
    def glow(p: GlowParams) -> Fx:
        return Fx.Glow(p)

    @staticmethod
    def pulse(p: PulseParams) -> Fx:
        return Fx.Pulse(p)

    @staticmethod
    def electric(p: ElectricParams) -> Fx:
        return Fx.Electric(p)

    @staticmethod
    def fire(p: FireParams) -> Fx:
        return Fx.Fire(p)

    @staticmethod
    def distort(p: DistortParams) -> Fx:
        return Fx.Distort(p)

    @staticmethod
    def motion_blur(p: MotionBlurParams, s: MotionSamples) -> Fx:
        return Fx.MotionBlur(p, s)

    @staticmethod
    def shimmer(p: ShimmerParams) -> Fx:
        return Fx.Shimmer(p)

    @staticmethod
    def sparkles(p: SparkleParams) -> Fx:
        return Fx.Sparkles(p)

    @staticmethod
    def aurora(p: AuroraParams) -> Fx:
        return Fx.Aurora(p)

    @staticmethod
    def grain(p: GrainParams) -> Fx:
        return Fx.Grain(p)

    @staticmethod
    def fill(var p: FillParams) -> Fx:
        return Fx.Fill(p^)

    def on(self, shape: Shape) -> FxLayer:
        """A layer of this effect on `shape`. Fills go under the node, as its background, unless they
        read the backdrop (glass, or a fill that samples it); electric arcs go over."""
        var place = Place.Over
        match self:
            case Fx.Glow(_):
                place = Place.Under
            case Fx.Pulse(_):
                place = Place.Under
            case Fx.Fire(_):
                place = Place.Under
            case Fx.Aurora(_):
                place = Place.Under
            case Fx.Fill(p):
                if not p.needs_backdrop():
                    place = Place.Under
            case _:
                place = Place.Over
        return FxLayer(self.copy(), shape, place, 0.0, 1, False, Optional[Source](), 1.0)

    def needs_backdrop(self) -> Bool:
        match self:
            case Fx.Distort(_):
                return True
            case Fx.Fill(p):
                return p.needs_backdrop()
            case _:
                return False

    def cost(self) -> FxCost:
        match self:
            case Fx.Glow(p):
                if p.style == GlowStyle.Mask:
                    return FxCost(1, 13, 0, False, True)
                if p.style == GlowStyle.Aura:
                    return _c(0, 1)
                return _c(0, 0)
            case Fx.Pulse(_):
                return _c(0, 0)
            case Fx.Electric(p):
                # Paths/forks are CPU tables: per pixel = table reads, no noise.
                var s = min(max(p.strands, 1), 3)
                match p.style:
                    case ElectricStyle.Arc(_, _):
                        return _c(1 + s * 4 + 4 * 6, 0)
                    case ElectricStyle.Border():
                        return _c(1 + s * 6 + 5 * 6, 0)
                    case _:
                        return _c(1 + 6 + 5 * 6, 0)
            case Fx.Fire(p):
                var alu: UInt32 = 8
                if p.style == FireStyle.Embers:
                    alu = 0
                elif p.style == FireStyle.Border:
                    alu = 3
                return _c(min(p.embers, 40) * 2, alu)
            case Fx.Distort(d):
                # Frosted reads the blur pyramid at each of the refracted three channels; the clear lens
                # reads the backdrop there alone.
                match d:
                    case DistortParams.HeatHaze(_, _, _, _, _):
                        return FxCost(1, 1, 6, True, False)
                    case DistortParams.Lens(l):
                        var lens_samples: UInt32 = 12 if l.frost > 0.0 else 4
                        return FxCost(1, lens_samples, 0, True, False)
                    case DistortParams.Crt(_, _, _, _, _, _, _, _):
                        return FxCost(1, 7, 0, True, False)
                    case _:
                        return FxCost(1, 3, 0, True, False)
            case Fx.MotionBlur(_, s):
                return FxCost(1, s.count, 0, False, True)
            case Fx.Shimmer(p):
                var m: UInt32 = 1 if p.use_mask else 0
                return FxCost(1, m, 0, False, p.use_mask)
            case Fx.Sparkles(p):
                return _c(min(p.count, 64) * 2, 0)
            case Fx.Aurora(_):
                return _c(12, 3)
            case Fx.Grain(_):
                return _c(0, 0)
            case Fx.Fill(p):
                return p.cost()


@fieldwise_init
struct FxLayer(Copyable):
    """One effect on one node: the effect, its shape, placement and clock."""

    var fx: Fx
    var shape: Shape
    var place: Place
    var time: Float32
    var seed: UInt32
    var reduced_motion: Bool
    var source: Optional[Source]
    var opacity: Float32

    # Builders and clock queries (`impl FxLayer` in pack.rs). Deviation: Mojo forbids a method and a field
    # with one name, so the Rust builders `at`, `seed`, `source`, `opacity` and `reduced` are `with_time`,
    # `with_seed`, `with_source`, `with_opacity` and `with_reduced` here.

    def with_time(var self, t: Float32) -> FxLayer:
        self.time = t
        return self^

    def with_seed(var self, s: UInt32) -> FxLayer:
        self.seed = s
        return self^

    def over(var self) -> FxLayer:
        self.place = Place.Over
        return self^

    def under(var self) -> FxLayer:
        self.place = Place.Under
        return self^

    def with_reduced(var self, on: Bool) -> FxLayer:
        self.reduced_motion = on
        return self^

    def with_source(var self, slot: UInt32, rect: Rect) -> FxLayer:
        self.source = Optional[Source](Source(slot, rect))
        return self^

    def with_opacity(var self, k: Float32) -> FxLayer:
        self.opacity = k
        return self^

    def is_animating(self) -> Bool:
        """Whether this layer still changes over time (the frame loop may stop ticking when false).
        A layer that draws nothing at any time (zero opacity or amplitude) is not animating."""
        if self.silent():
            return False
        var t = self.time
        var rm = self.reduced_motion
        match self.fx:
            case Fx.Glow(p):
                return (p.breathe > 0.0 and not rm) or (p.style == GlowStyle.Aura and p.aura_speed > 0.0 and not rm)
            case Fx.Pulse(p):
                match p.style:
                    case PulseStyle.Ping(_, _, _):
                        return (isfinite(p.repeat) and p.repeat > 0.0) or before_end(
                            t, p.t0, p.duration * PING_LIFE
                        )
                    case PulseStyle.Ripple(_):
                        return before_end(t, p.t0, p.duration)
                    case _:
                        return not rm
            case Fx.Distort(d):
                match d:
                    case DistortParams.Shockwave(_, _, _, _, _, t0, duration):
                        return before_end(t, t0, duration)
                    case DistortParams.Lens(_):
                        return False
                    case DistortParams.ChromaSplit(_, glitch, _):
                        return glitch > 0.0 and not rm
                    case _:
                        return not rm
            case Fx.MotionBlur(_, s):
                return s.is_moving()
            case Fx.Grain(g):
                return g.fps > 0.0 and not rm
            case Fx.Fill(p):
                return p.animates() and not rm
            case Fx.Electric(p):
                if p.zap.__bool__():
                    return before_end(t, p.zap.value(), ELECTRIC_ZAP_LIFE)
                return not rm
            case Fx.Sparkles(p):
                if p.burst.__bool__():
                    return isfinite(p.life) and p.life > 0.0 and before_end(
                        t, p.burst.value(), p.burst_life()
                    )
                return not rm
            case _:
                return not rm

    def silent(self) -> Bool:
        """Whether the layer draws nothing whatever the time: no opacity, or an amplitude of zero."""
        if empty(self.opacity):
            return True
        match self.fx:
            case Fx.Glow(p):
                return empty(p.intensity) or empty(p.heat)
            case Fx.Pulse(p):
                return empty(p.intensity)
            case Fx.Electric(p):
                return empty(p.intensity)
            case Fx.Fire(p):
                return empty(p.intensity)
            case Fx.Distort(d):
                match d:
                    case DistortParams.HeatHaze(_, _, _, amount, _):
                        return empty(amount)
                    case DistortParams.Shockwave(_, _, _, amount, _, _, _):
                        return empty(amount)
                    case DistortParams.ChromaSplit(offset, glitch, _):
                        return empty(abs(offset[0])) and empty(abs(offset[1])) and empty(glitch)
                    case _:
                        return False
            case Fx.MotionBlur(_, _):
                return not self.source.__bool__()
            case Fx.Shimmer(p):
                return empty(p.intensity) and empty(p.base_alpha)
            case Fx.Sparkles(p):
                return empty(p.intensity) or p.count == 0
            case Fx.Aurora(p):
                return empty(p.intensity)
            case Fx.Grain(p):
                return empty(p.amount)
            case Fx.Fill(p):
                return p.draws_nothing(self.shape.rect)


# ---------------------------------------------------------------- layer time windows (pack.rs)

# A ping's life in multiples of its duration: the head arrives at 1, then blooms and cools.
# `pulse.wgsl` stops drawing a shot at the same age.
comptime PING_LIFE: Float32 = 2.2


def empty(x: Float32) -> Bool:
    """Equivalent to `!(x > 0.0)` so NaN amplitudes are treated as zero (pack.rs `empty`)."""
    return x != x or x <= 0.0


def window_end(t0: Float32, length: Float32) -> Optional[Float32]:
    """Inclusive end `t0 + len` of a finite, positive-length one-shot window, or None if invalid."""
    if not isfinite(t0) or not isfinite(length) or length <= 0.0:
        return Optional[Float32]()
    var end = t0 + length
    if isfinite(end):
        return Optional[Float32](end)
    return Optional[Float32]()


def in_window(t: Float32, t0: Float32, length: Float32) -> Bool:
    """Whether `t` lies inside a finite, positive-length one-shot window `[t0, t0 + len]`."""
    if not isfinite(t):
        return False
    var end = window_end(t0, length)
    if end.__bool__():
        return t >= t0 and t <= end.value()
    return False


def before_end(t: Float32, t0: Float32, length: Float32) -> Bool:
    """Whether a finite, positive-length one-shot window has not yet ended at finite time `t`."""
    if not isfinite(t):
        return False
    var end = window_end(t0, length)
    if end.__bool__():
        return t < end.value()
    return False
