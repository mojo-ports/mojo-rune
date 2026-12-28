# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/fill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Fills: styles that paint a node's whole shape, or a band inside its edge as a stroke. They share
# the shape mask (`FillParams.border`), colour lists (`Stops`, blended in OKLab) and one input for the
# styles that re-tone something (`FillInput`: a ramp, noise, the backdrop or an image).
#
# PARTIAL PORT (111.6). Ported: MAX_STOPS, Stops, FillInput, DitherPattern, GradientKind, FillAnchor,
# FillStyle (union), FillParams with needs_backdrop, needs_source, animates, cost, draws_nothing,
# border, intensity.
# Moved (111.3 run 3): the `choices!` tables and `params!` metadata, FillStyle get/set/rust, and
# FillParams get/set/to_rust are in catalog.mojo (free functions). fill/pack.mojo is ported (fill_pack,
# fill_tables). Still open: fill/tests.rs (14 tests, 111.18).
# The `From<$p>` impls are free functions: `fill_params_from(style)`.
# Deviation: Mojo 1.3 has no closures, so `input` in `cost` is an inner match in `_input_cost`.

from std.math import isfinite
from rune_fx.lib import FxCost, Rgb, rgb
from rune_fx.fill.styles import (
    LiquidMetalParams,
    MeshGradientParams,
    DitherParams,
    GrainGradientParams,
    FlutedGlassParams,
    MetaballParams,
    SwirlParams,
    VoronoiParams,
    WaveParams,
    HalftoneParams,
    PlasticParams,
)
from rune_motion.value import Rect

comptime MAX_STOPS: Int = 6


@fieldwise_init
struct Stops(Copyable):
    """An ordered colour list, 1 to `MAX_STOPS` long. Stored as its own `n` entries."""

    var c: List[Rgb]

    @staticmethod
    def new(colors: List[Rgb]) -> Stops:
        var out = List[Rgb]()
        var n = min(max(len(colors), 1), MAX_STOPS)
        for i in range(n):
            if i < len(colors):
                out.append(colors[i])
            else:
                out.append(Rgb(0.0, 0.0, 0.0))
        return Stops(out^)

    @staticmethod
    def hex(hexes: List[UInt32]) -> Stops:
        var out = List[Rgb]()
        var n = min(max(len(hexes), 1), MAX_STOPS)
        for i in range(n):
            if i < len(hexes):
                out.append(rgb(hexes[i]))
            else:
                out.append(Rgb(0.0, 0.0, 0.0))
        return Stops(out^)

    def as_slice(self) -> List[Rgb]:
        return self.c.copy()

    def len(self) -> Int:
        return len(self.c)

    def is_empty(self) -> Bool:
        return False


# ---------------------------------------------------------------- shared choices


enum FillInput(Copyable, ImplicitlyCopyable, Equatable):
    case Linear
    case Radial
    case Noise
    case Backdrop
    case Image

    def code(self) -> Float32:
        match self:
            case Self.Linear:
                return 0.0
            case Self.Radial:
                return 1.0
            case Self.Noise:
                return 2.0
            case Self.Backdrop:
                return 3.0
            case _:
                return 4.0

    def animates(self) -> Bool:
        return self == FillInput.Noise


enum DitherPattern(Copyable, ImplicitlyCopyable, Equatable):
    case Bayer2
    case Bayer4
    case Bayer8
    case BlueNoise
    case White


enum GradientKind(Copyable, ImplicitlyCopyable, Equatable):
    case Linear
    case Radial
    case Conic


enum FillAnchor(Copyable, ImplicitlyCopyable, Equatable):
    case World
    case Element


# ---------------------------------------------------------------- FillStyle / FillParams


union FillStyle(Copyable):
    """One fill style and its params. Index order matches the Rust `FillStyle::index` (0..10)."""

    case LiquidMetal(LiquidMetalParams)
    case MeshGradient(MeshGradientParams)
    case Dither(DitherParams)
    case GrainGradient(GrainGradientParams)
    case FlutedGlass(FlutedGlassParams)
    case Metaballs(MetaballParams)
    case Swirl(SwirlParams)
    case Voronoi(VoronoiParams)
    case Waves(WaveParams)
    case Halftone(HalftoneParams)
    case Plastic(PlasticParams)

    def index(self) -> Int:
        match self:
            case Self.LiquidMetal(_):
                return 0
            case Self.MeshGradient(_):
                return 1
            case Self.Dither(_):
                return 2
            case Self.GrainGradient(_):
                return 3
            case Self.FlutedGlass(_):
                return 4
            case Self.Metaballs(_):
                return 5
            case Self.Swirl(_):
                return 6
            case Self.Voronoi(_):
                return 7
            case Self.Waves(_):
                return 8
            case Self.Halftone(_):
                return 9
            case _:
                return 10


@fieldwise_init
struct FillParams(Copyable):
    """A fill: its style, the band width drawn inside the shape edge (0 = the whole shape), and an
    intensity multiplier."""

    var style: FillStyle
    var border: Float32
    var intensity: Float32

    @staticmethod
    def new(style: FillStyle) -> FillParams:
        return FillParams(style.copy(), 0.0, 1.0)

    def with_border(self, width: Float32) -> FillParams:
        var out = self.copy()
        out.border = width
        return out^

    def with_intensity(self, k: Float32) -> FillParams:
        var out = self.copy()
        out.intensity = k
        return out^

    def needs_backdrop(self) -> Bool:
        match self.style:
            case FillStyle.FlutedGlass(_):
                return True
            case FillStyle.Dither(p):
                return p.input == FillInput.Backdrop
            case FillStyle.Halftone(p):
                return p.input == FillInput.Backdrop
            case _:
                return False

    def needs_source(self) -> Bool:
        match self.style:
            case FillStyle.Dither(p):
                return p.input == FillInput.Image
            case FillStyle.Halftone(p):
                return p.input == FillInput.Image
            case _:
                return False

    def animates(self) -> Bool:
        match self.style:
            case FillStyle.LiquidMetal(p):
                return p.speed > 0.0 and p.flow > 0.0
            case FillStyle.MeshGradient(p):
                return p.speed > 0.0 and (p.drift > 0.0 or p.warp > 0.0)
            case FillStyle.Dither(p):
                return p.input.animates() and p.speed > 0.0
            case FillStyle.GrainGradient(p):
                return p.fps > 0.0 and p.amount > 0.0
            case FillStyle.FlutedGlass(_):
                return False
            case FillStyle.Metaballs(p):
                return p.speed > 0.0
            case FillStyle.Swirl(p):
                return p.speed > 0.0
            case FillStyle.Voronoi(p):
                return p.speed > 0.0
            case FillStyle.Waves(p):
                return p.speed > 0.0 and p.amplitude > 0.0
            case FillStyle.Halftone(p):
                return p.input.animates() and p.speed > 0.0
            case _:
                return False

    def cost(self) -> FxCost:
        """Per-pixel cost. A ramp reads two stops; mesh and metaballs read every stop or ball."""
        var ramp: UInt32 = 2
        var samples: UInt32
        var alu: UInt32
        match self.style:
            case FillStyle.LiquidMetal(p):
                samples = 0
                alu = 8 if p.flow > 0.0 else 0
            case FillStyle.MeshGradient(p):
                samples = UInt32(p.colors.len()) * 2
                alu = 2 if p.warp > 0.0 else 0
            case FillStyle.Dither(p):
                var sa = _input_cost(p.input)
                var bn: UInt32 = 1 if p.pattern == DitherPattern.BlueNoise else 0
                samples = sa[0] + 1 + bn
                alu = sa[1]
            case FillStyle.GrainGradient(_):
                samples = ramp
                alu = 0
            case FillStyle.FlutedGlass(p):
                samples = 6 if p.frost > 0.0 else 3
                alu = 0
            case FillStyle.Metaballs(p):
                var n = min(max(p.count, 1), 8)
                samples = n * 2
                alu = 0
            case FillStyle.Swirl(_):
                samples = ramp
                alu = 9
            case FillStyle.Voronoi(_):
                samples = 1
                alu = 0
            case FillStyle.Waves(p):
                samples = UInt32(p.colors.len())
                alu = 0
            case FillStyle.Halftone(p):
                var sa = _input_cost(p.input)
                samples = sa[0] * 4
                alu = sa[1] * 4
            case _:
                samples = 0
                alu = 0
        return FxCost(1, samples, alu, self.needs_backdrop(), self.needs_source())

    def draws_nothing(self, r: Rect) -> Bool:
        """A NaN intensity or extent draws nothing, as `!(x > 0.0)` did."""
        return (
            _empty(self.intensity)
            or not (isfinite(self.border) and self.border >= 0.0)
            or _empty(r.w)
            or _empty(r.h)
        )


def _empty(x: Float32) -> Bool:
    return x != x or x <= 0.0


def _input_cost(i: FillInput) -> Tuple[UInt32, UInt32]:
    """(samples, alu) that a tone input adds per read."""
    match i:
        case FillInput.Noise:
            return (0, 3)
        case FillInput.Backdrop:
            return (1, 0)
        case FillInput.Image:
            return (1, 0)
        case _:
            return (0, 0)


def fill_params_from(style: FillStyle) -> FillParams:
    """`From<$p> for FillParams`: a fill of this style with the default border and intensity."""
    return FillParams.new(style.copy())
